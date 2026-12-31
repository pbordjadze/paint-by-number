import Foundation

/// A template the generator made with the painter's manual edits laid on it, in order
/// (`TemplateEditor`): what the app's Refine shows, and the way an edit list is put on a template
/// again (after the photo was made into a template anew, or an edit was taken back).
///
/// The shown template is a function of the base and the edits alone: each edit is laid on the
/// template the ones before it made, so the same base and edits give the same template on every
/// device. An edit that does nothing on its ground (it was declined, or it found nothing to
/// change, as an eraser rubbing bare paper does) is left out of the template and stays in the list,
/// where it does nothing again; so a list laid on a new base shows what still fits it, and the
/// edits that no longer apply are counted (`Replay.left`), not lost. An eraser's rub or a Line
/// Eraser's tap laid again with no line under it is carried onto the line nearest it, as close as
/// a base made again draws it (`TemplateEditor.reanchored`, in `move(to:)`; `add(_:)` lays the
/// painter's new edit as it comes, so a rub over bare paper stays nothing).
///
/// An edit brings its colors through the looks and repaints made before it
/// (`TemplateEditor.recolored`), so a line drawn under a look takes the look.
///
/// Taking back, putting back and changing the list cost little editing at any length (an audit of
/// Refine for painters tracing thousands of lines: every fourth Undo laid every edit again, two
/// minutes at 1,852 edits). The trail keeps templates it laid as stops along the way: the nearest
/// few as they are (`snapshotsKept`), more of them as pieces shared between them
/// (`SharedTemplate`: a stop a line from another costs about a fiftieth of a template at
/// 10,000 edits, and is taken back in under 10 milliseconds), each one near the template shown
/// and sparser further off, to the edge of Refine's Undo (`spacing(at:)`), within `keptBytes`; the templates the last
/// moves left (for Redo, or the Undo of a fill taken out of the middle) and the one Refine opened
/// on (`markOpening()`, for Cancel) are kept besides. A stop is the template of a prefix of a list,
/// known by that prefix's fingerprint (`Print`), so it serves any list that begins the same way,
/// whatever list it was laid for. A list is laid from the stop that shares the most of it; since
/// each template is a function of the base and the edits before it, a list is the same template,
/// byte for byte, however much of it came from a stop (`EditTrailTests`).
public struct EditTrail: Sendable {
    /// The template as the generator made it: the ground of every edit.
    public let base: Template
    /// The editor version whose rules lay the edits: the one their list recorded (the app's
    /// `TemplateRefinements.editorVersion`), so a list begun with an earlier editor, and the
    /// edits added to it, lay as it was made (`TemplateEditor.Rules`).
    public let editor: Int
    /// The edits laid so far, in order, as the list that was asked for gives them.
    public private(set) var edits: [TemplateEditor.Edit] = []
    /// `base` with `edits` laid.
    public private(set) var template: Template
    /// Whether each of `edits` changed the template it was laid on.
    private var made: [Bool] = []
    /// For each of `edits` that was a fill taking one area alone, the paint (OKLab) the area had
    /// before it (`Outcome.paintBefore`); nil for every other edit, a fill that joined areas, and
    /// every edit of a trail taken up again (`init(base:resuming:editor:)`), where it isn't known
    /// (`clearsInPlace(_:)`, `paintBefore(fill:)`).
    private var before: [SIMD3<Float>?] = []
    /// How many of the first edits' `before` aren't known, nil whatever they were: a trail taken
    /// up again knows none of its edits' until it lays them anew.
    private var unknownBelow = 0
    /// The fingerprint of each prefix of `edits`, the empty one first: `edits.count + 1` of them.
    private var prints: [Print] = [Print()]
    /// The templates kept besides the base and the newest.
    private var stops: [Stop] = []
    /// How many templates moves have left behind (`Stop.departed`).
    private var departures = 0
    /// The bytes the shared stops' pieces may hold: `keptBytes` (a test's smaller one shows the thinning).
    var budget = Self.keptBytes
    /// How many kept templates stay decoded: `snapshotsKept`, fewer once memory ran short (`relieve`).
    private var decodedKept = Self.snapshotsKept
    /// The pieces the stops not decoded are made of (`SharedTemplate`), and the templates of the
    /// stops whose pieces it counts (as `settle` last left them).
    private var pieces = StopPieces()
    private var counted: [ObjectIdentifier: SharedTemplate] = [:]

    /// How many kept templates stay decoded: a full canvas's template is 10–20 MB, most of it the
    /// region map (Instruments, painting-company row 263: the create flow peaked at 1.3 GB). The
    /// rest are kept as shared pieces (`SharedTemplate`).
    public static let snapshotsKept = 3

    /// The most the shared stops' pieces hold, in bytes: 128 MB (where the decoded ones, the base
    /// and the newest come to about 70 MB more at the largest canvas). Over it, the stops thin
    /// evenly, by the least thinning that fits (`spacing(at:thinning:)`), so some stay near the
    /// end; the opening and the last moves' stay.
    public static let keptBytes = 128 << 20

    /// What the shared stops may hold once the system has warned that memory is short
    /// (`relieve(to:)`): a quarter of `keptBytes`.
    public static let relievedBytes = keptBytes / 4

    /// Whether it holds no more than `relieve()` leaves it.
    public var isRelieved: Bool { budget <= Self.relievedBytes && decodedKept <= 1 }

    /// Memory is short: the stops are held within `bytes` from now on and one stays decoded, thinned
    /// evenly as ever (`settle`), the opening and the last moves' kept. Nothing
    /// the trail shows changes; an Undo far back lays a longer stretch.
    public mutating func relieve(to bytes: Int = relievedBytes) {
        budget = min(budget, bytes)
        decodedKept = min(decodedKept, 1)
        settle()
    }

    /// How many of the templates the last moves left behind stay kept whatever their distance:
    /// the one an Undo or a change in the middle left (for Redo, or its Undo) and the one before.
    static let departuresKept = 2

    /// Every how many edits a stop is kept `distance` edits from the template shown (steps along
    /// the lists: back to where they part, then on): each one near it, sparser further off, none
    /// past Refine's 300 steps of Undo but those `markOpening()` and the last moves keep. An undo
    /// to a template not kept lays at most one less than this, and keeps the templates on the way.
    /// Dense, since a stop shares what it has the same with the stops beside it
    /// (`SharedTemplate`): its cost is what changed since the one before it, so stops every edit
    /// cost about what stops every sixteen did (at 10,000 edits a line adds about 0.3 MB), and
    /// within the budget Undo lays at most three edits back to 376.
    static func spacing(at distance: Int) -> Int? {
        switch distance {
        case ...16: 1
        case ...64: 2
        case ...376: 4
        default: nil
        }
    }

    /// `spacing(at:)` thinned (`settle`): every so many edits, the largest power of two no more
    /// than `thinning` times the square root of the distance, where that is sparser.
    static func spacing(at distance: Int, thinning: Double) -> Int? {
        guard let every = spacing(at: distance) else { return nil }
        let wanted = thinning * Double(distance).squareRoot()
        var thinned = 1
        while Double(2 * thinned) <= wanted { thinned *= 2 }
        return max(every, thinned)
    }

    /// The thinnings `settle` tries, the least first: none, then a half growing by a fourth root of
    /// two a step (a stop every 2 edits at 16 back is 1, every 16 at 300 back about 1.2).
    static let thinnings: [Double] = [0] + (0..<40).map { 0.5 * pow(2, Double($0) / 4) }

    /// The thinning the stops were last kept with: the templates a move lays on the way are kept
    /// as `settle` would keep them.
    private var thinning = 0.0

    /// A list's prefix told by its edits alone: two 64-bit hashes chained edit by edit, so equal
    /// prefixes have equal prints, and different ones (but by a chance of about 2^-128) different
    /// ones. Seeded anew in each process: prints are never stored.
    struct Print: Hashable, Sendable {
        var a = 0, b = 0

        func then(_ edit: TemplateEditor.Edit) -> Print {
            var h = Hasher(), g = Hasher()
            h.combine(UInt8(1)); h.combine(a); h.combine(b); h.combine(edit)
            g.combine(UInt8(2)); g.combine(a); g.combine(b); g.combine(edit)
            return Print(a: h.finalize(), b: g.finalize())
        }

        /// The first `from + 1` of `prints` carried on through the rest of `edits`.
        static func extended(_ prints: [Print], by edits: [TemplateEditor.Edit], from: Int) -> [Print] {
            var out = Array(prints.prefix(from + 1))
            out.reserveCapacity(edits.count + 1)
            for k in from..<edits.count { out.append(out[k].then(edits[k])) }
            return out
        }

        /// How many edits two lists share from the start, by their prints (`a` of `an` edits, `b`
        /// of `bn`): a prefix shared is shared in all its own prefixes, so it is found by halves.
        static func common(_ a: [Print], _ an: Int, _ b: [Print], _ bn: Int) -> Int {
            var low = 0, high = min(an, bn)
            if a[high] == b[high] { return high }
            while high - low > 1 {
                let middle = (low + high) / 2
                if a[middle] == b[middle] { low = middle } else { high = middle }
            }
            return low
        }
    }

    /// A kept template: the one the first `count` edits of a list make.
    private struct Stop: Sendable {
        let count: Int
        /// The prints of the list it was laid from (at least `count + 1`).
        var prints: [Print]
        /// Whether each edit of that list changed the template (at least `count`), and may have
        /// what a fill's area was painted before it (`EditTrail.before`).
        var made: [Bool]
        var before: [SIMD3<Float>?]
        /// How many of its first edits' `before` aren't known (a trail taken up again).
        var unknownBelow: Int
        /// The template, decoded, or kept as pieces shared with the other stops.
        var raw: Template?
        var shared: SharedTemplate?
        /// When a move left it behind as the newest (`departures`).
        var departed: Int?
        /// The template Refine opened on (`markOpening()`).
        var marked = false

        var key: Print { prints[count] }

        /// Its template, or nil if its encoding can't be read (it never fails to: then the list
        /// is laid from further back).
        func template() -> Template? {
            if let raw { return raw }
            return shared?.template()
        }
    }

    /// What the trail holds besides its base and newest template (a stop sharing their memory
    /// is not counted), for a bench to report.
    public struct Holding: Sendable, Equatable {
        /// Templates kept decoded, and as shared pieces, and the bytes the pieces (each once) and
    /// the shared templates hold (`StopPieces.held`).
        public var decoded = 0, encoded = 0, encodedBytes = 0
    }

    public var holding: Holding {
        var h = Holding()
        for stop in stops {
            if stop.raw != nil {
                // The opening marked where the trail stands is the newest's own memory.
                if stop.key != prints[edits.count] { h.decoded += 1 }
            } else if stop.shared != nil {
                h.encoded += 1
            }
        }
        h.encodedBytes = countsEachStopWhole
            ? stops.filter { $0.raw == nil }.reduce(0) { $0 + ($1.shared?.bytes ?? 0) } : pieces.held
        return h
    }

    /// The templates kept decoded besides the base and the newest (the tests' check of the bound).
    var snapshotCount: Int { holding.decoded }

    /// The edit counts of the templates kept, encoded or not (the tests' view of the stops).
    var stopCounts: [Int] { stops.map(\.count).sorted() }

    public init(base: Template, editor: Int = TemplateEditor.version) {
        self.base = base
        self.editor = editor
        template = base
    }

    /// A trail as it stands, to be taken up again without laying its edits (`init(base:edits:resuming:)`):
    /// a draft keeps one beside its edits, so Continue Refining lays nothing that was laid.
    public struct Kept: Sendable, Equatable {
        public let base: Template
        public let edits: [TemplateEditor.Edit]
        /// Whether each edit changed the template it was laid on.
        public let made: [Bool]
        public let template: Template
        /// The editor version whose rules laid it (`EditTrail.editor`).
        public let editor: Int

        public init(
            base: Template, edits: [TemplateEditor.Edit], made: [Bool], template: Template,
            editor: Int = TemplateEditor.version
        ) {
            self.base = base
            self.edits = edits
            self.made = made
            self.template = template
            self.editor = editor
        }
    }

    /// The trail as it stands.
    public var kept: Kept { Kept(base: base, edits: edits, made: made, template: template, editor: editor) }

    /// How many of the first edits could be folded into the base now (`kept(foldedAt:)`): the
    /// most, at most `edits.count - keeping`, whose template the trail has at hand (the base
    /// itself for none, a template it keeps for more); nil when that is none. A page drawn from
    /// scratch is saved so (the app's blank start): its painting and the last few hundred edits,
    /// not every line from the first.
    public func foldPoint(keeping: Int) -> Int? {
        let most = edits.count - max(keeping, 0)
        guard most > 0 else { return nil }
        if most == edits.count { return most }
        let best = stops.lazy.filter { $0.count <= most && $0.count > 0 && $0.key == self.prints[$0.count] }.map(\.count).max()
        return best
    }

    /// The trail as it stands with its first `count` edits folded into its base: the base the
    /// template they made, and the rest of the edits, as they were laid, on it. Taken up again
    /// (`init(base:resuming:editor:)`) it lays nothing; the template is the same. Nil when the
    /// trail keeps no template of those edits (`foldPoint(keeping:)` says which it does).
    ///
    /// The colors an edit brings are those the looks and repaints before it make them
    /// (`TemplateEditor.recolored`): the edits kept bring theirs through the ones folded already,
    /// so laid again on the folded base, by the recolors kept alone, each lays as it did.
    public func kept(foldedAt count: Int) -> Kept? {
        guard count >= 0, count <= edits.count else { return nil }
        let folded: Template?
        if count == 0 {
            folded = base
        } else if count == edits.count {
            folded = template
        } else {
            folded = stops.first { $0.count == count && $0.key == prints[count] }?.template()
        }
        guard let folded else { return nil }
        let recolors = recolors(before: count)
        return Kept(
            base: folded, edits: edits[count...].map { TemplateEditor.recolored($0, by: recolors) }, made: Array(made[count...]),
            template: template, editor: editor)
    }

    /// The trail `kept` was, taken up again with nothing laid: when it was laid on `base` (equal
    /// to it, as the same photo, settings and inputs make it) and its edits are `edits`. Nil
    /// otherwise (the base was made differently, the edits changed), when the edits are laid
    /// again (`move(to:)`). Its templates before the newest are not kept.
    public init?(base: Template, edits: [TemplateEditor.Edit], resuming kept: Kept, editor: Int = TemplateEditor.version) {
        guard kept.edits == edits, let resumed = EditTrail(base: base, resuming: kept, editor: editor) else { return nil }
        self = resumed
    }

    /// The trail `kept` was, whatever list is wanted now: from it another list is laid only from
    /// where the two part (`move(to:)`). Nil when it was laid on another base than `base`, or by
    /// other rules than `editor`'s (`TemplateEditor.Rules`: a version whose rules are the same
    /// takes it up, as `editor`).
    public init?(base: Template, resuming kept: Kept, editor: Int = TemplateEditor.version) {
        guard kept.made.count == kept.edits.count, TemplateEditor.sameRules(kept.editor, editor), kept.base == base else { return nil }
        self.base = base
        self.editor = editor
        edits = kept.edits
        made = kept.made
        before = Array(repeating: nil, count: kept.made.count)
        unknownBelow = kept.made.count
        template = kept.template
        prints = Print.extended([Print()], by: kept.edits, from: 0)
    }

    /// Keeps the template as it stands until the next mark, whatever comes after: what Refine's
    /// Cancel goes back to.
    public mutating func markOpening() {
        for k in stops.indices { stops[k].marked = false }
        stops.append(Stop(count: edits.count, prints: prints, made: made, before: before, unknownBelow: unknownBelow, raw: template, marked: true))
        settle()
    }

    /// What laying the edits reported, as far as the trail knows it: those made and those left
    /// out (`Replay.tooSmall` is not kept).
    public var replayed: Replay {
        var replay = Replay()
        replay.made = made.filter { $0 }.count
        replay.left = made.count - replay.made
        return replay
    }

    /// Whether the fills at `indices` of `edits` (`EditFills.cleared`) can be taken out where they
    /// lie, by an `Edit.clearFill` laid after the rest (editor 12): when each of them took one area
    /// alone, so its area comes back an ordinary area as it was. A fill that joined cells (or one
    /// of a trail taken up again, `init(base:resuming:editor:)`, where that isn't known) is taken
    /// out of the list instead, which brings the cells back. So is any fill of a trail whose
    /// editor's rules aren't editor 12's (`TemplateEditor.sameRules`): the list, recorded with
    /// editor 12 once it holds a clear, must lay its earlier edits as they were laid.
    /// The paint (OKLab) the area of the fill at `index` of `edits` had before it, where the fill
    /// took one area alone and the trail laid it (`clearsInPlace(_:)`), as the looks and
    /// repaints laid since make it: the paint it would have now, had the fill not been laid. A
    /// clear's color is the template's as it stands (`TemplateEditor.recolored` leaves it as
    /// sent), so the recolors before the fill, already in it, are not laid on it again.
    public func paintBefore(fill index: Int) -> SIMD3<Float>? {
        guard before.indices.contains(index), let paint = before[index] else { return nil }
        return edits.indices.dropFirst(index + 1).filter { made[$0] && TemplateEditor.isRecolor(edits[$0]) }
            .reduce(paint) { TemplateEditor.recolor($0, by: edits[$1]) }
    }

    public func clearsInPlace(_ indices: [Int]) -> Bool {
        TemplateEditor.sameRules(editor, TemplateEditor.clearFillVersion) && !indices.isEmpty && indices.allSatisfy { $0 >= 0 && $0 < edits.count && made[$0] && before[$0] != nil && edits[$0].kind == .fill }
    }

    /// What one edit did to the template it was laid on.
    public enum Verdict: Sendable, Equatable {
        /// It changed the template. `tooSmall` is set when the shapes it closed all had no room
        /// for a number, so none was cut off: the line is there, as a stroke
        /// (`TemplateEditor.Outcome.tooSmall`). A line that cut a shape off is not too small for
        /// the slivers it also closed where it crosses ink beside a junction: they are not shapes
        /// the painter meant; nor is a line laid `asDrawn` for the sliver it closed only where it
        /// grazed a corner, which the junction nudge (a draw laid without it) would have spared.
        case made(tooSmall: Bool)
        /// It had nothing to change (an eraser over bare paper).
        case nothing
        /// It could not be made, with the editor's reason: the template is as it was.
        case declined(TemplateEditor.Declined.Reason)

        public var isMade: Bool {
            if case .made = self { return true }
            return false
        }
    }

    /// What laying a list of edits did, edit by edit.
    public struct Replay: Sendable, Equatable {
        /// Edits that changed the template.
        public var made = 0
        /// Edits declined or with nothing to change: not in the template.
        public var left = 0
        /// Edits among those made whose closed shapes all had no room for a number.
        public var tooSmall = 0

        public init() {}
    }

    /// One edit laid: the trail's verdict on it, and what the editor reported of the laying that
    /// made (or left) the template, the edit's colors brought through the looks and repaints
    /// before it. The counts of an edit are read here, never from the edit laid a second time on
    /// its own, which lays other colors after a look (painting-company row 90).
    public struct Laid: Sendable, Equatable {
        public var verdict: Verdict
        /// The editor's outcome; of an edit that did nothing, one that says so (`changed` false).
        public var outcome: TemplateEditor.Outcome
        /// Set when the template cannot be edited at all (no line art): the verdict is declined.
        public var failure: TemplateEditor.Failure?
    }

    /// Lays one more edit. One that does nothing (`Verdict.nothing`, `.declined`) leaves the trail
    /// as it was, and is not added to `edits`. Without `tellingGrazes`, a line laid as drawn that
    /// only grazed a corner is too small (`Verdict.made`), as in `move(to:)`: the template is
    /// the same, and the line is laid once, not twice (Refine asks only when it would say so).
    @discardableResult
    public mutating func add(_ edit: TemplateEditor.Edit, tellingGrazes: Bool = true) -> Verdict {
        lay(edit, tellingGrazes: tellingGrazes).verdict
    }

    /// `add(_:)`, with what the editor reported of the edit (`Laid`).
    @discardableResult
    public mutating func lay(_ edit: TemplateEditor.Edit, tellingGrazes: Bool = true) -> Laid {
        let (next, laid) = Self.lay(
            edit, on: template, after: recolors(before: edits.count), editor: editor, tellingGrazes: tellingGrazes)
        guard laid.verdict.isMade else { return laid }
        if !edits.isEmpty { stops.append(Stop(count: edits.count, prints: prints, made: made, before: before, unknownBelow: unknownBelow, raw: template)) }
        prints.append(prints[edits.count].then(edit))
        edits.append(edit)
        made.append(true)
        before.append(laid.outcome.paintBefore)
        template = next
        settle()
        return laid
    }

    /// Makes the edits laid `target`. The template of the longest stretch it shares from the start
    /// with the edits laid now, or with a list a kept template was laid from, is taken as it is
    /// (from the base when none is shared), and the rest is laid on it. `edits` is `target`
    /// afterwards, whatever the editor made of each. A cancelled call leaves the trail as it was.
    /// Without `tellingGrazes` the counts of `Replay.tooSmall` include the lines laid as drawn
    /// that only grazed a corner (`Verdict.made`), which saves laying each of those twice.
    @discardableResult
    public mutating func move(
        to target: [TemplateEditor.Edit], cancel: CancellationCheck = .none, tellingGrazes: Bool = true
    ) throws -> Replay {
        var common = 0
        while common < edits.count, common < target.count, edits[common] == target[common] { common += 1 }
        if common == edits.count, common == target.count { return Replay() }
        let targetPrints = Print.extended(prints, by: target, from: common)

        // Where to lay from: the most edits of `target` a template at hand has laid.
        var stops = self.stops
        let current = Stop(count: edits.count, prints: prints, made: made, before: before, unknownBelow: unknownBelow, raw: template)
        var starts = stops.filter { $0.count <= target.count && $0.key == targetPrints[$0.count] }
        if common == edits.count { starts.append(current) }
        starts.sort { $0.count > $1.count }
        var position = 0, laidOn = base, made: [Bool] = [], before: [SIMD3<Float>?] = [], unknown = 0
        for start in starts {
            guard let kept = start.template() else { continue }
            position = start.count
            laidOn = kept
            made = Array(start.made.prefix(start.count))
            before = Array(start.before.prefix(start.count))
            unknown = min(start.unknownBelow, start.count)
            break
        }

        // The template laid now stays, as the newest the move left when the list goes elsewhere.
        var left = current
        if common < edits.count { left.departed = departures + 1 }
        stops.append(left)

        var recolors = target.indices.prefix(position).filter { made[$0] && TemplateEditor.isRecolor(target[$0]) }.map { target[$0] }
        var replay = Replay()
        let from = position
        while position < target.count {
            try cancel.throwIfCancelled()
            // The templates on the way are kept as the stops near the end are (`settle`).
            if position > from {
                let distance = target.count - position
                if distance <= Self.snapshotsKept {
                    stops.append(Stop(count: position, prints: targetPrints, made: made, before: before, unknownBelow: unknown, raw: laidOn))
                } else if let every = Self.spacing(at: distance, thinning: thinning), position % every == 0 {
                    stops.append(Stop(count: position, prints: targetPrints, made: made, before: before, unknownBelow: unknown, shared: SharedTemplate(laidOn, pieces: &pieces)))
                }
            }
            let edit = target[position]
            var (next, laid) = Self.lay(edit, on: laidOn, after: recolors, editor: editor, tellingGrazes: tellingGrazes)
            // An eraser's rub laid again finding no line under it, on a base made again, takes
            // the line it was made on, a little way off now (`TemplateEditor.reanchored`). The
            // list keeps the edit as made, so the base it was made on lays it as it was.
            if laid.verdict == .nothing, let moved = TemplateEditor.reanchored(edit, on: laidOn) {
                (next, laid) = Self.lay(moved, on: laidOn, after: recolors, editor: editor, tellingGrazes: tellingGrazes)
            }
            made.append(laid.verdict.isMade)
            before.append(laid.verdict.isMade ? laid.outcome.paintBefore : nil)
            switch laid.verdict {
            case .made(let tooSmall):
                replay.made += 1
                if tooSmall { replay.tooSmall += 1 }
                if TemplateEditor.isRecolor(edit) { recolors.append(edit) }
            case .nothing, .declined:
                replay.left += 1
            }
            laidOn = next
            position += 1
        }
        if common < edits.count { departures += 1 }
        edits = target
        self.made = made
        self.before = before
        unknownBelow = unknown
        prints = targetPrints
        template = laidOn
        self.stops = stops
        settle()
        return replay
    }

    /// Keeps the stops worth keeping (`spacing(at:)`, the opening, the last moves' templates), the
    /// nearest few decoded and the rest as shared pieces, within `budget`.
    ///
    /// A stop is kept by its distance from the template shown, or from a template the last moves
    /// left if it is nearer one: Redo, and the Undo of a Cancel or of a fill taken out of the
    /// middle, go back to those, and a fill taken back near the end then lays from the stops near
    /// it (at 3,362 edits of a tracing, a fill taken back 10 edits from the end after Cancel and
    /// its Undo laid 49 to 177). Over the budget (which held 20 stops of 6 MB there, each
    /// encoded whole, before they shared their pieces), the stops thin as a whole (`spacing(at:thinning:)`), with the least
    /// thinning that fits: every so many edits, a power of two growing with the square root of the
    /// distance, each one near the end and sparser further off. A stop the thinning keeps stays
    /// kept as the list grows until it is far enough for the next power of two, so the stops thin
    /// evenly and leave no stretch bare; thinned one by one where they were densest, they left
    /// 140 edits bare, which one Undo of a hold laid at once (5 s).
    private mutating func settle() {
        let n = edits.count
        let shown = prints[n]
        let recent = departures - Self.departuresKept
        var kept: [Stop] = []
        var index: [Print: Int] = [:]
        for stop in stops {
            if let k = index[stop.key] {
                // The same template twice: one stop, with what each was kept for.
                kept[k].marked = kept[k].marked || stop.marked
                if let departed = stop.departed { kept[k].departed = max(kept[k].departed ?? departed, departed) }
                if kept[k].raw == nil { kept[k].raw = stop.raw }
                if kept[k].shared == nil { kept[k].shared = stop.shared }
                if stop.unknownBelow < kept[k].unknownBelow { kept[k].before = stop.before; kept[k].unknownBelow = stop.unknownBelow }
                continue
            }
            // The newest is the trail's own.
            if stop.key == shown, !stop.marked { continue }
            index[stop.key] = kept.count
            kept.append(stop)
        }
        func departedLately(_ stop: Stop) -> Bool { (stop.departed ?? Int.min) > recent }
        let pinned = kept.map { $0.marked || departedLately($0) }
        func steps(_ stop: Stop, _ prints: [Print], _ count: Int) -> Int {
            stop.count + count - 2 * Print.common(stop.prints, stop.count, prints, count)
        }
        let fromShown = kept.map { steps($0, prints, n) }
        let anchors = kept.filter { departedLately($0) && $0.key != shown }
        let distance = kept.indices.map { k in anchors.reduce(fromShown[k]) { min($0, steps(kept[k], $1.prints, $1.count)) } }

        // The nearest few stay decoded; the rest are kept as shared pieces.
        let order = kept.indices.sorted { fromShown[$0] < fromShown[$1] }
        var decoded = Set<Int>()
        for k in order where kept[k].raw != nil && fromShown[k] != 0 && decoded.count < decodedKept { decoded.insert(k) }
        func chosen(_ thinning: Double) -> [Bool] {
            kept.indices.map { k in
                decoded.contains(k) || pinned[k]
                    || Self.spacing(at: distance[k], thinning: thinning).map { kept[k].count % $0 == 0 } == true
            }
        }
        var staying = chosen(0)
        // The opening marked where the trail stands is the newest itself, its memory shared,
        // until the trail moves on.
        for k in kept.indices where staying[k] && !decoded.contains(k) && kept[k].raw != nil && fromShown[k] != 0 {
            if kept[k].shared == nil, let raw = kept[k].raw { kept[k].shared = SharedTemplate(raw, pieces: &pieces) }
            kept[k].raw = nil
        }
        // Every shared template kept counts its pieces once all are in (`StopPieces.retain`);
        // a thinning's bytes are those less what the stops it leaves out alone hold.
        var keptShared: [ObjectIdentifier: SharedTemplate] = [:]
        for stop in kept { if let shared = stop.shared { keptShared[ObjectIdentifier(shared)] = shared } }
        for (id, shared) in keptShared where counted[id] == nil { pieces.retain(shared) }
        for (id, shared) in counted where keptShared[id] == nil { pieces.release(shared) }
        func bytes(_ choice: [Bool]) -> Int {
            if countsEachStopWhole {
                return kept.indices.filter { choice[$0] && kept[$0].raw == nil }.reduce(0) { $0 + (kept[$1].shared?.bytes ?? 0) }
            }
            return pieces.held - pieces.freed(by: kept.indices.filter { !choice[$0] }.compactMap { kept[$0].shared })
        }
        thinning = 0
        for t in Self.thinnings {
            let choice = chosen(t)
            staying = choice
            thinning = t
            if bytes(choice) <= budget { break }
        }
        for k in kept.indices where !staying[k] { if let shared = kept[k].shared { pieces.release(shared) } }
        stops = kept.indices.filter { staying[$0] }.map { kept[$0] }
        counted = [:]
        for stop in stops { if let shared = stop.shared { counted[ObjectIdentifier(shared)] = shared } }
        // A stop on the list shown shares its prints and what each edit made with the trail, one
        // copy for all of them, not one each (at 10,000 edits, half a megabyte a stop).
        // One laid anew since the trail was taken up again knows what its first edits' areas were
        // painted before them; the trail learns it, as the same edits laid on the same base.
        let onList = stops.indices.filter { stops[$0].count <= n && stops[$0].key == prints[stops[$0].count] }
        for k in onList.sorted(by: { stops[$0].unknownBelow < stops[$1].unknownBelow }) where stops[k].unknownBelow < unknownBelow {
            for i in stops[k].unknownBelow..<min(unknownBelow, stops[k].count) where before[i] == nil { before[i] = stops[k].before[i] }
            if unknownBelow <= stops[k].count { unknownBelow = stops[k].unknownBelow }
        }
        for k in onList where unknownBelow <= stops[k].unknownBelow {
            stops[k].prints = prints
            stops[k].made = made
            stops[k].before = before
            stops[k].unknownBelow = unknownBelow
        }
        pieces.sweep()
    }

    /// Whether the budget counts each stop as if it shared nothing: the tests' way to thin stops
    /// of templates alike (edits that change nothing) as stops of different ones thin.
    var countsEachStopWhole = false

    /// What a stop of `template` holds when it shares nothing (the tests' unit of `budget`).
    static func wholeBytes(of template: Template) -> Int {
        var pieces = StopPieces()
        return SharedTemplate(template, pieces: &pieces).bytes
    }

    /// The looks and repaints among the first `count` edits that changed the template.
    private func recolors(before count: Int) -> [TemplateEditor.Edit] {
        edits.indices.prefix(count).filter { made[$0] && TemplateEditor.isRecolor(edits[$0]) }.map { edits[$0] }
    }

    /// The one laying of an edit of a list: its colors brought through `recolors`, the looks and
    /// repaints made before it, and laid by the editor on `template`. `tellingGrazes`: a line
    /// laid as drawn whose closed shapes all had no room for a number is laid nudged too, to tell
    /// a graze of a corner from a shape too small (`Verdict.made`); without it, it is too small.
    private static func lay(
        _ edit: TemplateEditor.Edit, on template: Template, after recolors: [TemplateEditor.Edit], editor: Int, tellingGrazes: Bool
    ) -> (Template, Laid) {
        do {
            let watch = NudgeWatch()
            let (next, outcome) = try TemplateEditor.apply(
                TemplateEditor.recolored(edit, by: recolors), to: template, verify: true, reading: false, editor: editor, watch: watch)
            if let declined = outcome.declined { return (template, Laid(verdict: .declined(declined.reason), outcome: outcome)) }
            guard outcome.changed else { return (template, Laid(verdict: .nothing, outcome: outcome)) }
            var tooSmall = !outcome.tooSmall.isEmpty && outcome.regionsSplit == 0
            // A line laid as drawn that only grazed a corner closed a sliver there, which the
            // nudge it no longer takes would have spared: no shape the painter meant. A line the
            // nudge would not have moved is laid nudged just as it was (`NudgeWatch`), too small.
            if tooSmall, tellingGrazes, !watch.idle, case .draw(let points, let closed, let paints?, true) = edit,
               let (_, nudged) = try? TemplateEditor.apply(
                   TemplateEditor.recolored(.draw(points: points, closed: closed, paints: paints), by: recolors), to: template,
                   editor: editor),
               nudged.declined == nil, nudged.tooSmall.isEmpty {
                tooSmall = false
            }
            return (next, Laid(verdict: .made(tooSmall: tooSmall), outcome: outcome))
        } catch {
            // A template without line art has nothing to edit.
            // The editor throws only `TemplateEditor.Failure`, which `failure` carries.
            var outcome = TemplateEditor.unchanged(template)
            let reason = TemplateEditor.Declined.Reason.other("\(error)")
            outcome.declined = TemplateEditor.Declined(reason: reason)
            return (template, Laid(verdict: .declined(reason), outcome: outcome, failure: error as? TemplateEditor.Failure))
        }
    }
}
