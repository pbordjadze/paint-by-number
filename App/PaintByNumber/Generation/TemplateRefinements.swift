import CoreGraphics
import Foundation
import PaintCore

/// What the painter refined in a new painting before painting it (the create flow's optional
/// Refine step, `RefineView`): lines drawn and erased, areas split and shapes filled by hand,
/// and corrections to the lines of text the app found. Areas
/// brushed for more or less detail come only from builds that had the brushes; they still shape
/// the base.
/// Two kinds, by what they act on:
/// - `edits` are made by hand to the finished template (PaintCore's `TemplateEditor`), one after
///   another, with no image processing: a line is the line drawn, and nothing the edit does not
///   reach changes. The template on screen is the one the generator makes from the photo, the
///   settings and the rest of the refinements, with the edits laid on it in order (`EditTrail`);
///   a painting's `refinements.json` lets regeneration make it again the same way;
/// - the rest change what the generator reads, never a template, so they hold through every
///   draft and slider:
///   - `start`, what the base starts from (Refine's Start From, offered until the first edit):
///     the generator's template of the photo, or for `.blank` the photo as one area on the canvas
///     the generator would make of it (`ArtworkFactory.blank`, PaintCore's `TemplateEditor.blank`),
///     which the painter's lines then cut into cells of its one paint (the Toolbox's Pen draws ink
///     alone; the Bucket, the Paint Brush and the Eyedropper over the photo paint them, and Color
///     from Photo gives a line's pieces the photo's colors). A file without
///     it, or with one this app doesn't know, starts from the generator's;
///   - `lines`, the lines drawn and erased and the shapes filled by builds that refined through
///     the generator, join the line art's input as the painter's edits (`LineArtInput.edits`, in
///     order), which PaintCore lays out with its own lines (`LineEdits`); so do the shapes filled,
///     each cell filled an area of its own in the photo's color there (a detail area,
///     `Template.detailRegions`). Paintings and drafts refined that way regenerate that way:
///     what they mean never changes, and nothing refines by it any more;
///   - more detail raises the importance map toward 1 and strengthens the edge maps
///     (`moreLines`): smaller regions, gentler smoothing, more lines, and so more cells in a
///     coloring book;
///   - less detail lowers it toward `lessImportance` and weakens the edge maps (`fewerLines`);
///   - the text corrections edit `LineArtInput.writing`: lines the app found and the painter
///     turned off go, lines the painter marked join.
/// A painting nobody refined has none, and its generation is untouched.
///
/// The strengths were measured with `pbn` on the corpus's parrots, lighthouse and barn, a box of
/// each brushed (24 colors, detail 0.5, as a book): more turned the barn's field from 35 regions
/// into 109 and the parrots' foliage from 13 into 19, less turned them into 2 and 3. In a book,
/// most of it is the edge maps', whose lines split cells.
nonisolated struct TemplateRefinements: Codable, Equatable, Sendable {
    /// One stroke of the brush.
    nonisolated struct Stroke: Codable, Equatable, Sendable {
        nonisolated enum Kind: String, Codable, Sendable {
            /// More detail and lines.
            case more
            /// Less detail, fewer lines.
            case less
            /// Back to the app's own.
            case erase
        }

        var kind: Kind
        /// The brush's radius, a fraction of the photo's long side.
        var radius: Float
        /// The brush's path, normalized to the photo (0...1, origin top-left); one point is a dab.
        var points: [SIMD2<Float>]
    }

    /// A line drawn with the pen, the eraser's pass, a line tapped away, or a shape filled
    /// (`LineEdit`).
    nonisolated struct Line: Codable, Equatable, Sendable {
        nonisolated enum Kind: String, Codable, Sendable {
            /// A line added to the drawing.
            case draw
            /// The lines under the path taken out.
            case erase
            /// The line along the path (its own) taken out from end to end.
            case eraseLine
            /// The cell under the point made an area of its own, in the photo's color there.
            case fill
        }

        var kind: Kind
        /// How far either side of its path the eraser reaches, a fraction of the photo's long
        /// side; 0 for a drawn line or a fill.
        var radius: Float
        /// The path, normalized to the photo (0...1, origin top-left); a fill's one point.
        var points: [SIMD2<Float>]
    }

    /// The base the `edits` are laid on, as far as a base made again needs it (painting-company
    /// row 278): its paints, the number of paints they were chosen for (the Colors slider), and
    /// its canvas, in whose units the edits are. Taken from the base the first edit was laid on
    /// (`CreateModel`), or, for a draft refined before there were pins, from the first base laid
    /// after; never for edits whose base is unknown (a painting refined before: no migration).
    /// A base made again for as many paints is made of these (`pinnedPalette(for:)`, PaintCore's
    /// `TemplateGenerator.generate(…palette:)`), so a repaint finds its paint and what the
    /// change didn't reach keeps its paint; and the edits are laid where they were made, on a
    /// canvas of another size too (`rebased(onto:colorCount:)`). Not a generator input: it
    /// shapes only a base made after the first edit, and a base made again for its own settings
    /// in the same flow is the base it was taken from.
    nonisolated struct Pin: Codable, Equatable, Sendable {
        var palette: [PaletteColor]
        var colorCount: Int
        var width: Int
        var height: Int
        /// Repaints sent on to another paint while the number of paints is another than
        /// `colorCount` (`rebased(onto:colorCount:)`), one for each in the order of the edits: its
        /// paint now, its color and the pinned paint it was made of, so the number put back puts
        /// it back (one whose color was picked again there too).
        var moved: [Moved] = []
        /// The paints of a base made for another number of paints, the first laid with edits for
        /// that number (the Colors slider moved after refining, a painting finished there): a base
        /// made again for that number is made of them, so what was done on it keeps its paints.
        var others: [Paints] = []

        /// The paints a base of `colorCount` paints keeps.
        nonisolated struct Paints: Codable, Equatable, Sendable {
            var colorCount: Int
            var palette: [PaletteColor]
        }

        /// The paints a base of `colorCount` paints is made of, nil when no base of that number
        /// was laid with edits.
        func palette(for count: Int) -> [PaletteColor]? {
            count == colorCount ? palette : others.first { $0.colorCount == count }?.palette
        }

        /// A repaint sent on to another paint: of `from`, a pinned paint, now of `to`'s paint `paint`.
        nonisolated struct Moved: Codable, Equatable, Sendable {
            var from: SIMD3<Float>
            var paint: SIMD3<Float>
            var to: SIMD3<Float>
        }

        /// At most as many paints as a template can number, and a canvas the generator makes.
        static let maximumPaints = 999
        static let sizeRange = 1...100_000

        init(palette: [PaletteColor], colorCount: Int, width: Int, height: Int) {
            self.palette = palette
            self.colorCount = colorCount
            self.width = width
            self.height = height
        }

        /// The pin of `base`, made for `colorCount` paints.
        init(base: Template, colorCount: Int) {
            self.init(palette: base.palette, colorCount: colorCount, width: base.width, height: base.height)
        }

        private enum CodingKeys: String, CodingKey { case palette, colorCount, width, height, moved, others }

        /// Hostile input: a pin that doesn't hold up (too many paints, a color that isn't finite,
        /// a canvas out of range) throws, and the refinements read on without it.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let paints = try c.decode([PaletteColor].self, forKey: .palette)
            colorCount = try c.decode(Int.self, forKey: .colorCount)
            width = try c.decode(Int.self, forKey: .width)
            height = try c.decode(Int.self, forKey: .height)
            func finite(_ v: SIMD3<Float>) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }
            guard !paints.isEmpty, paints.count <= Self.maximumPaints, paints.allSatisfy({ finite($0.oklab) && finite($0.rgb) }),
                  Self.sizeRange.contains(width), Self.sizeRange.contains(height), colorCount > 0
            else { throw DecodingError.dataCorruptedError(forKey: .palette, in: c, debugDescription: "an unusable pin") }
            palette = paints
            // Without the moves the pin still holds: a repaint just stays on its new paint.
            let moves = (try? c.decodeIfPresent([Moved].self, forKey: .moved)) ?? []
            moved = moves.count <= TemplateRefinements.maximumEdits && moves.allSatisfy({ finite($0.from) && finite($0.paint) && finite($0.to) })
                ? moves : []
            // A number's paints that don't hold up are left out: its base chooses them again.
            let more = (try? c.decodeIfPresent([Paints].self, forKey: .others)) ?? []
            others = Array(more.prefix(Self.maximumOthers)).filter { paints in
                paints.colorCount > 0 && !paints.palette.isEmpty && paints.palette.count <= Self.maximumPaints
                    && paints.palette.allSatisfy { finite($0.oklab) && finite($0.rgb) }
            }
        }

        /// How many other numbers' paints a pin keeps: far more than a painter moves the slider through.
        static let maximumOthers = 64

        /// `moved` only when there are some, so a pin without writes its first shape.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(palette, forKey: .palette)
            try c.encode(colorCount, forKey: .colorCount)
            try c.encode(width, forKey: .width)
            try c.encode(height, forKey: .height)
            if !moved.isEmpty { try c.encode(moved, forKey: .moved) }
            if !others.isEmpty { try c.encode(others, forKey: .others) }
        }
    }

    /// What the base starts from.
    nonisolated enum Start: String, Codable, Sendable {
        /// The template the generator makes of the photo (every painting before Start From).
        case generated
        /// The photo as one area.
        case blank
    }

    /// What the base starts from (see above): a generator input, so a change makes the base again.
    var start: Start = .generated
    /// How many of a blank or frozen start's edits are folded into its base (painting-company row
    /// 405): a page drawn from scratch, or a painting of a photo past `maximumEdits` edits
    /// (`isFrozen`), is saved as its painting and its last edits, not as every line from the
    /// first (`saving(trail:)`). Its base is then no longer the photo as one area, or as the generator makes it, but
    /// the template those edits made, kept beside the refinements (a draft's `base.pbnt`,
    /// `DraftStore`; a painting's `base.pbnt`, `ArtworkStore.File.base`), which nothing makes
    /// again from the photo: `edits` are the ones after them, laid on it. A generator input,
    /// since it says which base the edits are laid on; 0 (absent from the file) for every
    /// refinements before it and every generated start not frozen.
    var folded = 0
    /// The lines drawn and erased and the shapes filled by builds that refined through the
    /// generator, in the order they were (the generator's input; see above).
    var lines: [Line] = []
    /// The pen, eraser and fill, made to the template itself, in the order they were (canvas
    /// units, the template's). An edit that did nothing on a template, or no longer fits a
    /// regenerated one, stays here and does nothing again (`EditTrail`).
    var edits: [TemplateEditor.Edit] = [] {
        // A line laid as drawn joining edits an earlier editor began: an editor before it would
        // lay the line nudged, and its Done write it away so. Likewise a fill taken out in place.
        didSet {
            if editorVersion < TemplateEditor.asDrawnVersion, edits.contains(where: TemplateEditor.isAsDrawn) {
                editorVersion = TemplateEditor.asDrawnVersion
            }
            // A fill taken out where it lies, which an editor before it leaves out (and shows the fill).
            if editorVersion < TemplateEditor.clearFillVersion, edits.contains(where: TemplateEditor.isClearFill) {
                editorVersion = TemplateEditor.clearFillVersion
            }
        }
    }
    /// The editor (`TemplateEditor.version`, which changes whenever what a list of edits makes
    /// does) of the build that began these edits: new refinements carry this build's, and
    /// refinements read from a file keep the file's (a newer app's too), as a draft does while it
    /// goes on being refined here, raised to `TemplateEditor.asDrawnVersion` once a line laid as
    /// drawn joins them (and to `TemplateEditor.clearFillVersion` once a fill taken out in place does). A file with edits from before the editor kept a version reads 0. It is about the edits alone: written only with some, and no input of the generator.
    var editorVersion = TemplateEditor.version

    /// It has as many edits as are kept (`editLimit`): Refine lays no more, and says so.
    var isFull: Bool { edits.count >= editLimit }
    /// How many edits Refine lays: as many as a file is read with (`maximumBlankEdits`), far
    /// more than one sitting draws. A blank start folds its edits into its base as it is saved
    /// (`folded`); so does a generated start past `maximumEdits` (`isFrozen`).
    var editLimit: Int { Self.maximumBlankEdits }
    /// A generated start whose base is frozen (painting-company row 405): past `maximumEdits`
    /// edits, laid again on a base made again whenever a setting changed, minutes on a phone, it
    /// is saved as a blank start is, its edits but the last few folded into the template they
    /// made (`saving(trail:)`), and from then on it is the painting itself, never made again from
    /// the photo: no slider, suggestion, length or text correction changes its base. Undone back
    /// to `maximumEdits` in the sitting that went past them, before anything was folded, it is a
    /// recipe again.
    var isFrozen: Bool { start == .generated && (folded > 0 || edits.count > Self.maximumEdits) }
    /// Whether its saves fold its old edits into its base: a blank start's, and a frozen one's.
    var foldsEdits: Bool { start == .blank || isFrozen }
    var strokes: [Stroke] = []
    /// Lines of text the app found that the painter turned off, as they were found.
    var hiddenText: [[SIMD2<Float>]] = []
    /// Lines of text the painter marked: rectangles (top left, top right, bottom right, bottom
    /// left), normalized like `LineArtInput.writing`.
    var addedText: [[SIMD2<Float>]] = []
    /// The base the edits are laid on (`Pin`); nil until there are edits, and for edits from
    /// before there were pins.
    var pin: Pin?

    init() {}

    /// Nothing refined: a blank start is a refinement, kept like the others (a draft, the
    /// painting's `refinements.json`).
    var isEmpty: Bool {
        start == .generated && folded == 0 && lines.isEmpty && edits.isEmpty && strokes.isEmpty && hiddenText.isEmpty
            && addedText.isEmpty
    }

    /// How many things the painter changed: lines drawn and erased, shapes filled, strokes, and
    /// lines of text turned off or marked. The start is not counted: it is where they began; the
    /// edits folded into a blank start's base are (`folded`).
    var changeCount: Int { folded + lines.count + edits.count + strokes.count + hiddenText.count + addedText.count }

    /// What the generator reads: these refinements without the edits (nor their editor's
    /// version), which are laid on the template it makes. Two refinements with the same generator
    /// inputs make the same base. A blank start's base is the photo as one area, or the template
    /// its folded edits made: it reads the start and `folded` alone, so a text corrected on it
    /// makes nothing again.
    var generatorInputs: TemplateRefinements {
        var inputs = self
        inputs.edits = []
        inputs.editorVersion = TemplateEditor.version
        inputs.pin = nil
        if start == .blank {
            inputs.lines = []
            inputs.strokes = []
            inputs.hiddenText = []
            inputs.addedText = []
        }
        return inputs
    }

    // MARK: Pin

    /// The paints a base of `settings` is made of: the pin's for its number of paints
    /// (`Pin.palette(for:)`), while there are edits; nil otherwise (the paints are chosen, as for
    /// a painting nobody refined, or a number no base was laid with edits at).
    func pinnedPalette(for settings: GenerationSettings) -> [PaletteColor]? {
        guard let pin, !edits.isEmpty, start == .generated, settings.drawing == nil else { return nil }
        return pin.palette(for: settings.colorCount)
    }

    /// What carrying the edits onto another base did (`rebased(onto:colorCount:)`).
    struct Rebase {
        var refinements: TemplateRefinements
        /// Repaints newly sent on to the paint nearest theirs, the paints having been chosen anew.
        var repainted = 0
    }

    /// These refinements with their edits carried onto `base`, a base of `colorCount` paints made
    /// for them: scaled to its canvas where it is another size (the Detail slider), and, where
    /// its paints were chosen anew (another number of paints than the pin's), each repaint of a
    /// pinned paint made of the paint of `base` nearest it (`Pin.moved` remembers which). The
    /// pin's paints and number stay the first base's: with its number back, every repaint moved
    /// is of its own paint again, exactly. Without a pin, or on the base it pins, they are as
    /// they are; paints a base made of the pin left out come back on the next.
    func rebased(onto base: Template, colorCount: Int) -> Rebase {
        guard var pin, base.width > 0, base.height > 0 else { return Rebase(refinements: self) }
        var next = self
        if base.width != pin.width || base.height != pin.height {
            let x = Float(base.width) / Float(pin.width), y = Float(base.height) / Float(pin.height)
            next.edits = next.edits.map { $0.scaled(x: x, y: y) }
            pin.width = base.width
            pin.height = base.height
        }
        // Each repaint moved before, back on its pinned paint: the moves in the edits' order, each
        // taken once, one of the same color first (a color picked again there keeps its move).
        if !pin.moved.isEmpty {
            var unused = pin.moved
            next.edits = next.edits.map { edit in
                guard case .repaint(let from, let to, let family) = edit,
                      let k = unused.firstIndex(where: { $0.paint == from && $0.to == to }) ?? unused.firstIndex(where: { $0.paint == from })
                else { return edit }
                let move = unused.remove(at: k)
                return .repaint(from: move.from, to: to, family: family)
            }
            pin.moved = []
        }
        var moved = 0
        if colorCount != pin.colorCount {
            let nearest = TemplateEditor.nearestPaints(from: pin.palette, to: base.palette)
            next.edits = next.edits.map { edit in
                guard edit.isRepainted(by: nearest), case .repaint(let from, let to, _) = edit, let paint = nearest[from] else { return edit }
                moved += 1
                pin.moved.append(Pin.Moved(from: from, paint: paint, to: to))
                return edit.repainting(nearest)
            }
        }
        next.pin = pin
        // News is a repaint now of another paint than it was, on paints chosen anew (one put back
        // on its own paint is not, nor one moved to the same paint again).
        var repainted = 0
        if moved > 0 {
            for (was, now) in zip(edits, next.edits) {
                if case .repaint(let a, _, _) = was, case .repaint(let b, _, _) = now, a != b { repainted += 1 }
            }
        }
        return Rebase(refinements: next, repainted: repainted)
    }

    // MARK: Saving

    /// What is saved of these refinements, laid by `trail` (`saving(trail:)`).
    nonisolated struct Saved: Sendable {
        /// The refinements written: on a blank start, all but the last `editsKept` or so of
        /// their edits folded into the base (`folded`).
        var refinements: TemplateRefinements
        /// The trail that laid the edits written, on the base they are laid on: nil until every
        /// edit has been laid.
        var trail: EditTrail.Kept?
        /// The base a blank start's folded edits made (`folded` above 0), which is written beside
        /// the refinements and nothing makes again; nil when none is folded, or `trail` had none
        /// to give (the base on disk then stays the one written).
        var base: Template?
    }

    /// What to save of these refinements, `trail` the trail on screen: one on the base of their
    /// generator inputs (its edits theirs, once all are laid). A generated start's are saved as
    /// they are, with the trail that laid them; a blank or frozen start's (`foldsEdits`) edits but the last `editsKept`
    /// are folded into its base, as far back as the trail keeps a template
    /// (`EditTrail.foldPoint(keeping:)`, `kept(foldedAt:)`), so a page of thousands of lines is
    /// saved as its painting and a few hundred edits: none is laid again when it is opened, and
    /// its painting is made again from that base rather than from the photo. A trail taken up
    /// again from a save keeps no template among the edits it resumed, so sittings of fewer than
    /// `editsKept` edits each would fold nothing ever again: past twice that, the edits are
    /// folded up to the newest template kept, however few are left (Refine's Undo is not kept
    /// with them). Off the main actor: it may decode a template.
    func saving(trail: EditTrail?) -> Saved {
        guard let trail else { return Saved(refinements: self) }
        guard trail.edits == edits else { return Saved(refinements: self, base: folded > 0 ? trail.base : nil) }
        let point = trail.foldPoint(keeping: Self.editsKept) ?? (edits.count > 2 * Self.editsKept ? trail.foldPoint(keeping: 1) : nil)
        guard foldsEdits, let count = point, let kept = trail.kept(foldedAt: count) else {
            return Saved(refinements: self, trail: trail.kept, base: folded > 0 ? trail.base : nil)
        }
        var next = self
        next.edits = kept.edits
        next.folded = folded + count
        return Saved(refinements: next, trail: kept, base: kept.base)
    }

    /// Every edit folded into the base, the template they made (a blank or frozen start whose
    /// base is lost: its painting is the base from here on, and nothing is lost but the edits'
    /// steps).
    func foldingAll() -> TemplateRefinements {
        var next = self
        next.folded = folded + edits.count
        next.edits = []
        return next
    }

    // MARK: Strengths

    /// The edge maps' gain where more detail is brushed, and where less is.
    static let moreLines: Float = 1.3
    static let fewerLines: Float = 0.55
    /// Where less detail is brushed, importance falls toward this rather than to nothing, which
    /// left the barn's field one flat area.
    static let lessImportance: Float = 0.1
    /// The brush fades over this outer share of its radius, so a refined area blends in.
    static let softEdge: Float = 0.35
    /// The radii a stroke may have (of the photo's long side), and how much of a hostile file is
    /// read: the app writes far fewer.
    static let radiusRange: ClosedRange<Float> = 0.002...0.25
    static let maximumStrokes = 2000
    static let maximumPoints = 4000
    /// How many edits a generated start lays on a base the photo makes again: each is a pass
    /// over the template, tens of milliseconds, all laid again when a setting changes. Past it
    /// the base is frozen (`isFrozen`).
    static let maximumEdits = 3000
    /// How many edits a file is read with (`editLimit`): a blank or frozen start's saved edits
    /// are its last `editsKept` or so (`saving(trail:)`), a generated one's at most
    /// `maximumEdits`, and only ✎ Change's unsaved ones (`change.json`, one sitting's) are more.
    static let maximumBlankEdits = 100_000
    /// How many of a blank start's last edits are saved as edits, the ones before them folded
    /// into its base (`saving(trail:)`): Refine's Undo reaches as far (`RefineHistory.limit`).
    static let editsKept = RefineHistory.limit
    /// The most `folded` a file is read with: more than any painter draws.
    static let maximumFolded = Int(Int32.max)
    /// The neutral importance map's long side when Vision gave none, as `SubjectImportance`'s.
    static let neutralResolution = 256

    // MARK: Applying

    /// The generator's inputs refined. Importance moves toward 1 where more detail was brushed and
    /// toward `lessImportance` where less was, as far as the brush covers; without a map from
    /// Vision a neutral one (0.5, of `aspect`, the photo's width over height) stands in, brushed.
    /// The edge maps gain `moreLines` or `fewerLines` there, the text the app found is
    /// corrected, and the lines drawn and erased and the shapes filled become the line art's edits.
    func refining(
        importance: PaintCore.Grid<Float>?, lineArt: LineArtInput?, aspect: Float
    ) -> (importance: PaintCore.Grid<Float>?, lineArt: LineArtInput?) {
        guard !isEmpty else { return (importance, lineArt) }
        var importance = importance
        if !strokes.isEmpty {
            var map = importance ?? Self.neutralImportance(aspect: aspect)
            if let focus = focus(width: map.width, height: map.height) {
                for i in focus.indices where focus[i] != 0 {
                    let f = focus[i], v = map.storage[i]
                    let target = f > 0 ? 1 : min(v, Self.lessImportance)
                    map.storage[i] = v + abs(f) * (target - v)
                }
            }
            importance = map
        }
        guard var lineArt else { return (importance, nil) }
        if !strokes.isEmpty {
            lineArt.edges = refined(lineArt.edges)
            lineArt.contours = lineArt.contours.map(refined)
        }
        if !hiddenText.isEmpty || !addedText.isEmpty {
            let hidden = hiddenText.prefix(Self.maximumStrokes)
            lineArt.writing = lineArt.writing.filter { found in !hidden.contains { Self.sameLine(found, $0) } }
                + addedText.prefix(Self.maximumStrokes).filter(Self.isQuadrilateral)
        }
        if !lines.isEmpty { lineArt.edits = lineEdits }
        return (importance, lineArt)
    }

    /// The lines drawn and erased and the shapes filled as PaintCore reads them (it checks and
    /// bounds them itself).
    var lineEdits: [LineEdit] {
        lines.prefix(Self.maximumStrokes).map { line in
            let kind: LineEdit.Kind = switch line.kind {
            case .draw: .draw
            case .erase: .erase
            case .eraseLine: .eraseLine
            case .fill: .fill
            }
            return LineEdit(kind: kind, points: Array(line.points.prefix(Self.maximumPoints)), radius: line.radius)
        }
    }

    /// `map` with the edge gain of the brushed focus.
    private func refined(_ map: EdgeMap) -> EdgeMap {
        guard let focus = focus(width: map.width, height: map.height) else { return map }
        var values = map.values
        for i in values.indices where focus[i] != 0 {
            let f = focus[i]
            let gain = f > 0 ? 1 + (Self.moreLines - 1) * f : 1 - (1 - Self.fewerLines) * -f
            values[i] = UInt8(min(max((Float(values[i]) * gain).rounded(), 0), 255))
        }
        return EdgeMap(width: map.width, height: map.height, values: values)
    }

    /// The brushed focus over a `width` × `height` grid laid over the photo: +1 where more detail
    /// was brushed, −1 where less, 0 where nothing was or it was erased. Each stroke covers the
    /// ones before it, fully inside and fading over its outer `softEdge`; nil without strokes.
    /// Plain arithmetic in a fixed order: the same refinements give the same grid everywhere.
    func focus(width: Int, height: Int) -> [Float]? {
        guard !strokes.isEmpty, width > 0, height > 0 else { return nil }
        var focus = [Float](repeating: 0, count: width * height)
        let long = Float(max(width, height)), scale = SIMD2(Float(width), Float(height))
        for stroke in strokes.prefix(Self.maximumStrokes) {
            let points = stroke.points.prefix(Self.maximumPoints)
                .filter { $0.x.isFinite && $0.y.isFinite }
                .map { pointwiseMin(pointwiseMax($0, SIMD2(repeating: -0.5)), SIMD2(repeating: 1.5)) * scale }
            guard let first = points.first, stroke.radius.isFinite else { continue }
            let radius = min(max(stroke.radius, Self.radiusRange.lowerBound), Self.radiusRange.upperBound) * long
            let target: Float = switch stroke.kind {
            case .more: 1
            case .less: -1
            case .erase: 0
            }
            var low = first, high = first
            for p in points {
                low = pointwiseMin(low, p)
                high = pointwiseMax(high, p)
            }
            let x0 = max(0, Int((low.x - radius).rounded(.down))), x1 = min(width - 1, Int((high.x + radius).rounded(.up)))
            let y0 = max(0, Int((low.y - radius).rounded(.down))), y1 = min(height - 1, Int((high.y + radius).rounded(.up)))
            guard x0 <= x1, y0 <= y1 else { continue }
            // This stroke's own coverage first (the most any of its segments gives a pixel), so
            // its overlapping segments don't count twice.
            let boxWidth = x1 - x0 + 1
            var coverage = [Float](repeating: 0, count: boxWidth * (y1 - y0 + 1))
            let segments = points.count == 1 ? [(first, first)] : Array(zip(points, points.dropFirst()))
            for (a, b) in segments {
                let sx0 = max(x0, Int((min(a.x, b.x) - radius).rounded(.down)))
                let sx1 = min(x1, Int((max(a.x, b.x) + radius).rounded(.up)))
                let sy0 = max(y0, Int((min(a.y, b.y) - radius).rounded(.down)))
                let sy1 = min(y1, Int((max(a.y, b.y) + radius).rounded(.up)))
                guard sx0 <= sx1, sy0 <= sy1 else { continue }
                for y in sy0...sy1 {
                    for x in sx0...sx1 {
                        let c = Self.coverage(distance: Self.distance(SIMD2(Float(x) + 0.5, Float(y) + 0.5), a, b), radius: radius)
                        let k = (y - y0) * boxWidth + (x - x0)
                        if c > coverage[k] { coverage[k] = c }
                    }
                }
            }
            for y in y0...y1 {
                for x in x0...x1 {
                    let c = coverage[(y - y0) * boxWidth + (x - x0)]
                    guard c > 0 else { continue }
                    let i = y * width + x
                    focus[i] += (target - focus[i]) * c
                }
            }
        }
        return focus
    }

    /// Full inside, fading to nothing over the outer `softEdge` of the radius (at least a pixel).
    static func coverage(distance d: Float, radius r: Float) -> Float {
        let soft = max(r * softEdge, 1)
        if d <= r - soft { return 1 }
        if d >= r { return 0 }
        let t = (r - d) / soft
        return t * t * (3 - 2 * t)
    }

    /// The distance from `p` to the segment `a`–`b`.
    static func distance(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a, length = (ab * ab).sum()
        let t = length > 0 ? min(max(((p - a) * ab).sum() / length, 0), 1) : 0
        let d = p - (a + ab * t)
        return (d * d).sum().squareRoot()
    }

    /// A neutral importance map (0.5 everywhere) of the photo's shape.
    static func neutralImportance(aspect: Float) -> PaintCore.Grid<Float> {
        let side = Float(neutralResolution)
        let ratio = aspect.isFinite && aspect > 0 ? aspect : 1
        let width = ratio >= 1 ? neutralResolution : max(1, Int((side * ratio).rounded()))
        let height = ratio >= 1 ? max(1, Int((side / ratio).rounded())) : neutralResolution
        return PaintCore.Grid(width: width, height: height, repeating: 0.5)
    }

    // MARK: Text

    /// Whether two lines of text are the same line: their bounds overlap by at least half of
    /// their union, so a line Vision finds a little differently when the painting is regenerated
    /// is still the one the painter turned off.
    static func sameLine(_ a: [SIMD2<Float>], _ b: [SIMD2<Float>]) -> Bool {
        guard let ba = bounds(a), let bb = bounds(b) else { return false }
        let overlap = ba.intersection(bb)
        guard !overlap.isNull, !overlap.isEmpty else { return false }
        let union = ba.width * ba.height + bb.width * bb.height - overlap.width * overlap.height
        return union > 0 && overlap.width * overlap.height >= 0.5 * union
    }

    /// The bounds of a line's polygon, nil for one with no finite points.
    static func bounds(_ polygon: [SIMD2<Float>]) -> CGRect? {
        let finite = polygon.filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = finite.first else { return nil }
        var low = first, high = first
        for p in finite {
            low = pointwiseMin(low, p)
            high = pointwiseMax(high, p)
        }
        return CGRect(x: CGFloat(low.x), y: CGFloat(low.y), width: CGFloat(high.x - low.x), height: CGFloat(high.y - low.y))
    }

    private static func isQuadrilateral(_ polygon: [SIMD2<Float>]) -> Bool {
        polygon.count == 4 && polygon.allSatisfy { $0.x.isFinite && $0.y.isFinite }
    }

    /// A rectangle marked as a line of text, `a` and `b` its opposite corners (normalized), in
    /// `TextFinder`'s order and quantum, so marked lines read like found ones.
    static func textLine(from a: SIMD2<Float>, to b: SIMD2<Float>) -> [SIMD2<Float>] {
        func q(_ v: Float) -> Float { (min(max(v, 0), 1) * Float(TextFinder.quantum)).rounded() / Float(TextFinder.quantum) }
        let left = q(min(a.x, b.x)), right = q(max(a.x, b.x)), top = q(min(a.y, b.y)), bottom = q(max(a.y, b.y))
        return [SIMD2(left, top), SIMD2(right, top), SIMD2(right, bottom), SIMD2(left, bottom)]
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey { case start, folded, lines, edits, editorVersion, strokes, hiddenText, addedText, pin }

    /// Tolerant: a field, line, edit or stroke it can't read (a kind from a newer app) is left out
    /// rather than costing the rest, a file without `edits` (a painting refined before they
    /// were made by hand) is the refinements it was, and one without `start`, or with a start it
    /// doesn't know, starts from the generator's template. Edits with no `editorVersion` it can
    /// read were laid before the editor kept one (0); without edits it is this build's, as new
    /// refinements have it.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = (try? c.decodeIfPresent(Start.self, forKey: .start)) ?? .generated
        // A blank start folds, and a generated one frozen (`isFrozen`); a count past any a
        // painter could draw is a damaged file's.
        let folded = (try? c.decodeIfPresent(Int.self, forKey: .folded)) ?? 0
        self.folded = (0...Self.maximumFolded).contains(folded) ? folded : 0
        lines = ((try? c.decodeIfPresent([Lossy<Line>].self, forKey: .lines)) ?? []).compactMap(\.value)
        edits = Array(
            ((try? c.decodeIfPresent([Lossy<TemplateEditor.Edit>].self, forKey: .edits)) ?? []).compactMap(\.value)
                .prefix(Self.maximumBlankEdits))
        editorVersion = (try? c.decodeIfPresent(Int.self, forKey: .editorVersion)) ?? (edits.isEmpty ? TemplateEditor.version : 0)
        strokes = ((try? c.decodeIfPresent([Lossy<Stroke>].self, forKey: .strokes)) ?? []).compactMap(\.value)
        hiddenText = (try? c.decodeIfPresent([[SIMD2<Float>]].self, forKey: .hiddenText)) ?? []
        addedText = (try? c.decodeIfPresent([[SIMD2<Float>]].self, forKey: .addedText)) ?? []
        pin = try? c.decodeIfPresent(Pin.self, forKey: .pin)
    }

    /// The fields in their order; `start` only for a blank start, so a file that starts from the
    /// generator's template is byte for byte what it was before there were starts, `folded` only
    /// when some are, so one that folds none is too,
    /// `editorVersion` only with edits, so one without any is too, and `pin` only with one, so
    /// refinements from before pins write as they did.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if start == .blank { try c.encode(start, forKey: .start) }
        if folded > 0 { try c.encode(folded, forKey: .folded) }
        try c.encode(lines, forKey: .lines)
        try c.encode(edits, forKey: .edits)
        if !edits.isEmpty { try c.encode(editorVersion, forKey: .editorVersion) }
        try c.encode(strokes, forKey: .strokes)
        try c.encode(hiddenText, forKey: .hiddenText)
        try c.encode(addedText, forKey: .addedText)
        if let pin { try c.encode(pin, forKey: .pin) }
    }

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
}
