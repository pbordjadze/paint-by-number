import Foundation
import PaintCore

/// A change Refine makes to the generator's inputs (a correction to the text the app found). It
/// is described rather than computed, so it lands on the refinements as they are when its turn
/// comes (`CreateModel.change`), whatever the edits sent before it have done meanwhile.
nonisolated enum RefineChange: Sendable, Equatable {
    /// A line of text the painter marked (rectangle corners, normalized).
    case markText([SIMD2<Float>])
    /// A line the painter marked, taken off again.
    case unmarkText([SIMD2<Float>])
    /// A line the app found, turned off, or on again if it was off.
    case toggleFound([SIMD2<Float>])

    func apply(to refinements: inout TemplateRefinements) {
        switch self {
        case .markText(let line):
            refinements.addedText.append(line)
        case .unmarkText(let line):
            if let index = refinements.addedText.lastIndex(of: line) { refinements.addedText.remove(at: index) }
        case .toggleFound(let line):
            if let hidden = refinements.hiddenText.firstIndex(where: { TemplateRefinements.sameLine(line, $0) }) {
                refinements.hiddenText.remove(at: hidden)
            } else {
                refinements.hiddenText.append(line)
            }
        }
    }
}

/// A change Refine's Edit Paint makes to the edits (`CreateModel.recolor(_:)`), described so it
/// lands on the edits as they are when its turn comes. The photo's colors start the colors over:
/// they take every look (laid before Looks left Refine, November 17, 2026) and repaint out.
nonisolated enum RefineColors: Sendable, Equatable {
    /// The photo's own colors: no look, no repaint.
    case photo
    /// The paint of color `from` (OKLab) made `to`, with the paints of about its hue when `family`.
    case repaint(from: SIMD3<Float>, to: SIMD3<Float>, family: Bool)

    /// `edits` without Colors' own: what the photo's colors start from.
    static func withoutColors(_ edits: [TemplateEditor.Edit]) -> [TemplateEditor.Edit] {
        edits.filter { !TemplateEditor.isRecolor($0) }
    }

    /// Whether this change takes the place of the last of `edits` rather than joining them: a
    /// repaint of the color the last one repainted, the color picker still moving.
    func replacesLast(of edits: [TemplateEditor.Edit]) -> Bool {
        guard case .repaint(let from, _, _) = self, case .repaint(let last, _, _)? = edits.last else { return false }
        return from == last
    }
}

/// What Undo and Redo step through on the Refine screen: the refinements as they were before each
/// change, newest last. It lives in the model (`CreateModel.history`), whose queue makes the
/// changes one after another, so a step is always taken back from the state it was made in, even
/// when an edit is still being laid.
nonisolated struct RefineHistory: Equatable, Sendable {
    /// What Refine opened with: Cancel puts it back.
    var opening: TemplateRefinements
    var undo = Steps()
    var redo = Steps()
    /// How many changes it has taken (`push`, `take`): one that grew it changed the refinements.
    private(set) var changes = 0

    /// How many steps back are kept; each state shares its edits with its neighbours (`Steps`).
    static let limit = 300

    init(opening: TemplateRefinements = TemplateRefinements()) {
        self.opening = opening
    }

    /// `state` is about to change: Undo goes back to it, and what was undone is gone.
    mutating func push(_ state: TemplateRefinements) {
        changes += 1
        undo.append(state)
        if undo.count > Self.limit { undo.removeFirst(undo.count - Self.limit) }
        redo.removeAll()
    }

    /// `state` is about to change, as a step of its own (`push`) or as part of the last step (the
    /// color picker still moving): either way what was undone is gone, or Redo would bring back an
    /// older color over the newer.
    mutating func take(_ state: TemplateRefinements, step: Bool) {
        if step { push(state) } else {
            changes += 1
            redo.removeAll()
        }
    }

    /// A stack of refinements, newest last, each kept with its edits in runs of `run` that it
    /// shares with the state under it wherever they are the same: a step's list is its
    /// neighbour's but for an edit or two, and a list copied whole for each of 300 steps came to
    /// 27–55 MB at 2,000 edits (an audit of Refine for painters tracing thousands of lines).
    nonisolated struct Steps: Equatable, Sendable, ExpressibleByArrayLiteral {
        nonisolated private struct Entry: Equatable, Sendable {
            /// The state with no edits: they are `runs`, in order.
            var rest: TemplateRefinements
            var runs: [[TemplateEditor.Edit]]

            var state: TemplateRefinements {
                var state = rest
                state.edits = runs.count == 1 ? runs[0] : Array(runs.joined())
                // Laid back as they were, the edits keep the editor the state had.
                state.editorVersion = rest.editorVersion
                return state
            }
        }

        /// How many edits a run holds.
        static let run = 64

        private var entries: [Entry] = []

        init(arrayLiteral states: TemplateRefinements...) {
            for state in states { append(state) }
        }

        var count: Int { entries.count }
        var isEmpty: Bool { entries.isEmpty }
        var first: TemplateRefinements? { entries.first?.state }
        var last: TemplateRefinements? { entries.last?.state }

        mutating func append(_ state: TemplateRefinements) {
            var rest = state
            let version = state.editorVersion
            rest.edits = []
            rest.editorVersion = version
            let edits = state.edits, run = Self.run
            let below = entries.last?.runs ?? []
            var runs: [[TemplateEditor.Edit]] = []
            runs.reserveCapacity((edits.count + run - 1) / run)
            var start = 0
            while start < edits.count {
                let end = min(start + run, edits.count)
                let k = start / run
                // The run under it when it is the same edits (shared, not copied).
                if k < below.count, below[k].count == end - start, below[k].elementsEqual(edits[start..<end]) {
                    runs.append(below[k])
                } else {
                    runs.append(Array(edits[start..<end]))
                }
                start = end
            }
            entries.append(Entry(rest: rest, runs: runs))
        }

        mutating func popLast() -> TemplateRefinements? { entries.popLast()?.state }
        mutating func removeAll() { entries.removeAll() }
        mutating func removeFirst(_ k: Int) { entries.removeFirst(k) }
    }
}

/// When Refine says "too small for a number" (`RefineNote.Kind.tooSmall`): the first time, and
/// again only after a quiet spell, `quietTime` and more than `quietEdits` edits since the last
/// shape too small. Every time read as nagging to a painter inking detail, who closes slivers line
/// after line (a tester's first long refine, November 27); once a session left 196 of 197 such
/// lines unexplained in a replayed tracing of a whole painting (December 2). Time
/// alone would say it again to a painter who paused to look and drew one more; edits alone, to
/// one inking fast.
nonisolated struct TooSmallNotes: Sendable {
    static let quietTime: Duration = .seconds(30)
    static let quietEdits = 3

    /// Edits made so far.
    private var count = 0
    /// The last edit that left a shape too small: when, and how many edits were made by then.
    private var last: (at: ContinuousClock.Instant, count: Int)?

    /// Whether an edit made at `now` that left a shape too small would be said so: only then is
    /// a line laid as drawn told from one that grazed a corner, which takes laying it twice
    /// (`EditTrail.add(_:tellingGrazes:)`). In a quiet spell a graze counts as too small, and
    /// keeps the spell quiet as one would.
    func wouldSay(at now: ContinuousClock.Instant) -> Bool {
        guard let last else { return true }
        return now - last.at >= Self.quietTime && count + 1 - last.count > Self.quietEdits
    }

    /// An edit was made at `now`; `tooSmall`, whether it left a shape too small for a number.
    /// Whether to say so. `told`: what `wouldSay` answered as it was sent; a line laid without
    /// telling a graze from a shape too small says nothing as it lands, whenever that is, though
    /// it keeps the spell quiet as a shape too small would.
    mutating func made(tooSmall: Bool, at now: ContinuousClock.Instant, told: Bool = true) -> Bool {
        count += 1
        guard tooSmall else { return false }
        defer { last = (now, count) }
        guard told else { return false }
        guard let last else { return true }
        return now - last.at >= Self.quietTime && count - last.count > Self.quietEdits
    }
}

/// What Refine tells the painter, in a toast (`RefineNoteToast`) that VoiceOver announces
/// (`CreateModel.say`): an edit that could not be made, a shape too small for a number, edits that
/// no longer fit a template made again.
nonisolated struct RefineNote: Equatable, Sendable, Identifiable {
    nonisolated enum Kind: Equatable, Sendable {
        /// A line the template could not take (it lay too close to others; one that doubled back
        /// on itself has its own note): nothing changed.
        case notDrawn
        /// An erasure that could not be made.
        case notErased
        /// A shape that could not be filled (no room for the number of its paint).
        case notFilled
        /// A tap in a filled area whose fill could not be taken out again.
        case notCleared
        /// A Color Splitter stroke that could not split an area (it closed none off, or its sides
        /// would keep one paint).
        case notSplit
        /// A Cell Edge stroke that could not divide an area (it closed none off).
        case notDivided
        /// A Merge drag that joined no areas.
        case notMerged
        /// A Merge drag that never left the area it began in: it is one area already.
        case oneArea
        /// A Paint Brush stroke with no room for a number where it went.
        case notPainted
        /// A Bend Line or Move Edge drag that would have crossed a line or squeezed a number.
        case notReshaped
        /// A number dragged where it has no room, or out of its cell.
        case notMoved
        /// A Move Number, Bend Line or Move Edge drag that began on no number, line or edge.
        case grabNumber, grabLine, grabEdge
        /// A drawn line that turned back along itself.
        case doublesBack
        /// A Line Eraser tap on no line.
        case tapLine
        /// A Bucket tap or a Paint Brush stroke with no paint in hand: nothing to pour.
        case pickPaint
        /// Colors that could not be changed (a look or a repaint the template couldn't take).
        case notRecolored
        /// Paints Colors made alike became one, sharing a number.
        case alike
        /// A shape a line closed has no room for a number, so it was not cut off: the line stays.
        case tooSmall
        /// Edits that no longer fit the drawing, left out of it (the sliders or a text correction
        /// made the template anew).
        case left(Int)
        /// Color changes sent on to the nearest of the paints chosen anew (the Colors slider moved
        /// after refining): changed, so not passed off as made as they were.
        case repainted(Int)
        /// The painting has as many edits as Refine keeps (`TemplateRefinements.isFull`): this one
        /// was not made, whatever the tool.
        case full
        /// ✎ Change opened on edits an earlier one left unsaved (iOS ended the app): they are back.
        case restored

        /// What to say of an edit that was declined, and why the editor declined it.
        init(declined edit: TemplateEditor.Edit, because reason: TemplateEditor.Declined.Reason = .other("")) {
            switch edit {
            case .draw: self = reason == .lineDoublesBack ? .doublesBack : .notDrawn
            case .split: self = .notSplit
            case .cellEdge: self = .notDivided
            case .merge: self = reason == .mergeStaysInOneArea ? .oneArea : .notMerged
            case .brush: self = .notPainted
            case .reshape(_, _, _, let target):
                // A grab where lines meet is held there, as a grab off any line is: start elsewhere.
                let grabbedNothing = reason == .noLineNear || reason == .lineHeldThere
                self = grabbedNothing ? (target == .edge ? .grabEdge : .grabLine) : .notReshaped
            case .moveLabel: self = reason == .noNumberNear ? .grabNumber : .notMoved
            case .erase, .eraseLine: self = .notErased
            case .fill: self = .notFilled
            case .clearFill: self = .notCleared
            case .look, .repaint, .paintArea: self = .notRecolored
            }
        }
    }

    let id = UUID()
    let kind: Kind

    var text: String {
        switch kind {
        case .notDrawn:
            String(localized: "refine.note.notDrawn", defaultValue: "That line couldn’t be drawn there.",
                   comment: "Refine screen toast: a line the painter drew could not be added to the drawing (it doubled back on itself, or lay too close to other lines); nothing changed")
        case .notErased:
            String(localized: "refine.note.notErased", defaultValue: "That couldn’t be erased.",
                   comment: "Refine screen toast: an erasure the painter made could not be carried out; nothing changed")
        case .notFilled:
            String(localized: "refine.note.notFilled", defaultValue: "That shape couldn’t be filled.",
                   comment: "Refine screen toast: a Fill tap could not make its shape an area (no room for the number of its paint); nothing changed")
        case .notCleared:
            String(localized: "refine.note.notCleared", defaultValue: "That fill couldn’t be taken out.",
                   comment: "Refine screen toast: a tap in an area Make Cell filled could not take that fill out again; nothing changed")
        case .notSplit:
            String(localized: "refine.note.notSplit", defaultValue: "That area couldn’t be split there.",
                   comment: "Refine screen toast: a Color Splitter stroke could not divide an area's color (it closed off no area, or both sides would have kept the same paint); nothing changed")
        case .notDivided:
            String(localized: "refine.note.notDivided", defaultValue: "That area couldn’t be divided there.",
                   comment: "Refine screen toast: a Cell Edge stroke could not divide an area (it closed off no part of one); nothing changed")
        case .notMerged:
            String(localized: "refine.note.notMerged", defaultValue: "Those areas couldn’t be joined.",
                   comment: "Refine screen toast: a Merge drag joined no areas (it crossed only one, or none that touch); nothing changed")
        case .oneArea:
            String(localized: "refine.note.oneArea", defaultValue: "That’s already one area.",
                   comment: "Refine screen toast: a Merge drag stayed inside one area, which is already a single area, so there was nothing to join; nothing changed")
        case .notPainted:
            String(localized: "refine.note.notPainted", defaultValue: "That couldn’t be painted there.",
                   comment: "Refine screen toast: a Paint Brush stroke left no room for a number where it went; nothing changed")
        case .notReshaped:
            String(localized: "refine.note.notReshaped", defaultValue: "That line couldn’t be moved there.",
                   comment: "Refine screen toast: a Bend Line or Move Edge drag would have made the line cross another or left a number without room; nothing changed")
        case .notMoved:
            String(localized: "refine.note.notMoved", defaultValue: "There’s no room for that number there.",
                   comment: "Refine screen toast: a number dragged with Move Number had no room where it was dropped, or was dropped outside its area; nothing changed")
        case .grabNumber:
            String(localized: "refine.note.grabNumber", defaultValue: "Start the drag on a number.",
                   comment: "Refine screen toast: a Move Number drag began where no number was, so nothing moved")
        case .grabLine:
            String(localized: "refine.note.grabLine", defaultValue: "Start the drag on a line.",
                   comment: "Refine screen toast: a Bend Line drag began where no drawn line was (or where lines meet), so nothing moved")
        case .grabEdge:
            String(localized: "refine.note.grabEdge", defaultValue: "Start the drag on the border between two cells.",
                   comment: "Refine screen toast: a Move Edge drag began where no border between cells was (or where borders meet), so nothing moved")
        case .doublesBack:
            String(localized: "refine.note.doublesBack", defaultValue: "That line doubles back on itself.",
                   comment: "Refine screen toast: a line drawn with the Pen turned back along its own path, which can't be drawn; nothing changed")
        case .tapLine:
            String(localized: "refine.note.tapLine", defaultValue: "Tap a line to erase it.",
                   comment: "Refine screen toast: a Line Eraser tap landed on no line, so nothing was erased")
        case .pickPaint:
            String(localized: "refine.note.pickPaint", defaultValue: "Pick a paint first: tap a swatch, or touch and hold the picture.",
                   comment: "Refine screen toast: the Bucket or the Paint Brush was used before any paint was picked, so nothing was painted; a swatch is a paint's circle in the palette, and touching and holding the picture picks up the color there")
        case .notRecolored:
            String(localized: "refine.note.notRecolored", defaultValue: "Those colors couldn’t be changed.",
                   comment: "Refine screen toast: a look or a new color the painter chose in Colors could not be laid on the painting; nothing changed")
        case .alike:
            String(localized: "refine.note.alike", defaultValue: "Colors that came out alike share a number now.",
                   comment: "Refine screen toast after a look or a new color in Colors made some paints too alike to tell apart: they became one paint, with one number")
        case .tooSmall:
            String(localized: "refine.note.tooSmall", defaultValue: "That shape is too small for a number.",
                   comment: "Refine screen toast: a shape the painter closed with a line has no room for a number, so it did not become an area of its own; the line stays")
        case .full:
            RefineGuidePage.named(
                String(localized: "refine.note.full", defaultValue: "This painting has as many changes as Refine can keep. Undo a change to make room.",
                       comment: "Refine screen toast: the painting already has the most edits Refine keeps (3,000), so the painter's latest line, fill or color change was not made; nothing changed"),
                String(localized: "refine.note.full.edit", defaultValue: "This painting has as many changes as Edit can keep. Undo a change to make room.",
                       comment: "Edit screen toast (SideStore builds' name for Refine): the painting already has the most edits Edit keeps (3,000), so the painter's latest line, fill or color change was not made; nothing changed"))
        case .left(let count):
            String(localized: "refine.note.left", defaultValue: "\(count) edits no longer fit the new drawing and were left out.",
                   comment: "Refine screen toast after the sliders or a text correction made the template again: how many of the painter's edits no longer apply to it; the argument is the count")
        case .restored:
            String(localized: "refine.note.restored", defaultValue: "Your unsaved changes are back.",
                   comment: "Edit screen toast, opening the drawing tools on a painting: the changes made there last time, never saved because the app was closed, have been brought back")
        case .repainted(let count):
            String(localized: "refine.note.repainted", defaultValue: "\(count) color changes moved to the nearest of the new colors.",
                   comment: "Refine and preview toast after the Colors slider changed how many paints the painting has, so its paints were chosen again: how many of the painter's color changes now apply to the new paint nearest the one they changed; the argument is the count")
        }
    }

    var systemImage: String {
        switch kind {
        case .tooSmall: "circle.dotted"
        case .grabNumber, .grabLine, .grabEdge, .tapLine, .pickPaint: "hand.point.up.left"
        case .alike, .repainted: "swatchpalette"
        case .restored: "clock.arrow.circlepath"
        case .notDrawn, .doublesBack, .notErased, .notFilled, .notCleared, .notSplit, .notDivided, .notMerged, .oneArea, .notPainted, .notReshaped,
             .notMoved, .notRecolored, .left, .full:
            "exclamationmark.circle"
        }
    }
}
