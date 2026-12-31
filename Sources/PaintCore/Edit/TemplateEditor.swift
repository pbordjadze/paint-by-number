import Foundation

/// Manual editing of a coloring-book template, for the app's Refine screen: the `Edit`s below, made
/// by Refine's tools (the Pen and Shapes a draw, Cell Edge a cell edge, Merge a merge, the Paint
/// Brush a brush, Bend Line and Move Edge a reshape, Move Number a moved label, the Eraser an
/// erase, the Line Eraser an erased line, Fill a fill, the Bucket and an area card's Only This Area
/// a painted area, Looks a look, Edit Paint and the area card's paints a repaint; a split is the
/// retired Color Splitter's, which no tool in the app makes now, kept so paintings made with it lay
/// as they did), applied to a finished `Template`, and nothing else. No photo, no edge map, no
/// segmentation, no smoothing or fitting is involved: a line is the polyline the painter drew
/// (quantized to `Template.coordinateQuantum`), an erasure cuts the ink at the edge of the eraser's
/// reach, a fill joins cells and picks a paint. Whatever an edit does not touch stays as it was,
/// byte for byte: regions, outlines, fills, numbers, paints. Edits are exact on the quantum grid
/// (`Lattice`), so the same edits give the same template on every device, and a template that
/// validates before an edit validates after it (`Template.validate(minLabelRadius:)`).
/// `docs/coloring-book.md` › The painter's edits says how an edit lands.
///
/// All coordinates are canvas units (origin top-left, +y down), as the template's.
///
/// - **Draw.** The polyline lies on the template as drawn. Each end within `inkWidth` of ink (an
///   edge, a stroke, the canvas frame) is moved onto it, to the nearest vertex within
///   `vertexSnap`, else to the nearest point, which becomes a vertex of that ink; a line whose
///   ends meet closes into a loop. The line is cut wherever it meets the drawing. Where a stretch
///   closes off part of a region with the region's outline (and the strokes it touches, and those
///   of the region that touch its outline), the
///   region is cut exactly along it: each piece keeps the region's paint, has a number of its
///   own, and the new boundary is inked (`LineLayer.outline`, weight 255) with the line's points
///   verbatim. A piece with room for a number only at a detail area's floor becomes a detail
///   area; a piece with less is not cut off, nor is a sliver (thin for the picture and long) of
///   a closed draw that ink there before bounds in part, nor one that ink there before bounds
///   wholly (a stroke the line met closing it). A stretch that closes nothing is an interior stroke,
///   verbatim. Traced writing (`TemplateLineArt.writingStrokes`) is not the drawing: no end joins
///   it and no stretch closes a shape with it, so a letter never becomes an outline; where the line
///   cuts the region the letters it crosses are cut with it, each piece still writing. A draw
///   with `paints` (every draw the app makes now; one without is a draw from before, laid
///   exactly as it was) also nudges the line, and only the line, where it crosses an
///   edge within `inkWidth` of a junction (an end of an edge): it passes through the junction, so
///   the corner it would have clipped is no sliver too thin for a number, and the shape beside it
///   is cut cleanly. A draw laid `asDrawn` (every line Refine draws from editor 8) is not nudged:
///   a straight line stays straight, and a sliver it leaves beside a junction stays uncut, the
///   line a stroke there. Then each piece it cut takes the photo's color there (`Paint`, read by
///   `painted(_:on:photo:)`): the paint nearest it within the book's own tolerance for one color
///   (`paintTolerance`), else a new paint of that color added last. Where that leaves one paint
///   on both sides of the line and the photo tells the sides apart, the side farther from it
///   takes its photo's color, or a shade of the paint toward it (`EditWork.paint`).
/// - **Split.** The retired Color Splitter's line (no tool in the app makes one now; a split
///   saved before is laid as ever), laid as a draw with paints is, but as an undrawn boundary
///   (`LineLayer.color`): it divides the paint and draws nothing. Its ends meet any edge, the
///   drawing's strokes are no part of it, and a stretch that closes nothing leaves nothing.
///   Each piece takes the photo's color there as a drawn line's pieces do (`paintTolerance`),
///   else a new paint; a split that divides no area, or leaves the same paint on both sides of its boundary,
///   is declined.
/// - **Cell edge.** Refine's Cell Edge: a split that takes no paints, so one cell becomes two of
///   the paint it had, for the painter to paint one of them. A cell edge that divides no area is
///   declined; one that leaves the same paint on both sides is what it is for.
/// - **Merge.** Refine's Merge: a drag across cells joins them into one. The regions under the
///   path, in the order it first enters them, from the one under its first point: each next one
///   joins if it shares an edge with those joined so far, else it is passed over. Every edge
///   between them goes, ink and all, leaving no stroke (the strokes inside them stay); the joined
///   area has the first region's paint and number, and is a detail area only if the first was.
///   A paint left with no area leaves the palette as Only This Area's does. A merge that joins
///   fewer than two areas is declined, one whose drag never leaves the area it began in for
///   `Declined.Reason.mergeStaysInOneArea` (Refine says it is one area already).
/// - **Paint brush.** Refine's Paint Brush: everything within `radius` of the stroke (a disc for a
///   dab) becomes the paint a fill would take. The footprint's outline is laid as a closed cell
///   edge is, undrawn and clipped to the canvas, a piece with no room for a number not cut off;
///   every area inside it then takes the paint, ink untouched, so the areas either side of a
///   drawn line stay two cells. Areas of that paint meeting across an undrawn boundary, one of
///   them inside or the boundary the outline itself, become one, so a stroke along a cell's edge
///   grows the cell. A paint left with no area leaves the palette. A stroke whose areas all
///   have its paint already changes nothing; one with no area inside it is declined. Its color is one of the
///   template on screen, as Only This Area's is.
/// - **Reshape.** Refine's Bend Line and Move Edge: the line nearest a point (an edge, drawn or
///   undrawn but not the canvas's frame, from junction to junction as the line eraser finds it;
///   or a drawn stroke) is dragged, of the lines its target grabs (`ReshapeTarget`: Bend Line's
///   drawn lines alone, Move Edge's boundaries between cells alone, or any), its point nearest the touch going where the finger lifts and
///   the rest following less the farther along the line, none past three times the drag (at
///   least 24 units) or at its ends, which stay on their junctions (a stroke's free end within
///   that follows part of the way, a bow, its side bending as far as the held side). Points are added along the stretch that moves, so a big bend is smooth, and
///   strokes ending on the line are carried with it. The line keeps its ink or its lack of it;
///   the regions on its sides keep their paints, their outlines follow it, and their numbers stay
///   while they have room. Declined when the line would cross itself or another, leave the
///   canvas, carry an island or a stroke across, or leave an area too little room for its number.
///   Bend Line's (`ReshapeTarget.ink`) takes the drawn line as the line eraser does, through
///   points where only undrawn boundaries meet it, and lays it again where it goes, cutting the
///   areas it crosses, the strip it swept taking the paint of the side it came from
///   (`EditWork.bendInk`): only ink, the frame and itself stop it, and one that can't go all the
///   way goes as far as it can (`apply`), declined only on no line or a held point.
/// - **Move number.** Refine's Move Number: the number nearest a point, within its radius and the
///   edit's reach (`labelNear`), goes to another inside its own region, where a number of its
///   digits fits (a detail area's by its own floor), off the strokes in the region and clear of
///   its other numbers; its size is the room there (which no spot of the region exceeds).
///   Nothing else changes. An edit that plans the region's numbers again later keeps
///   it there while it keeps most of the room, and may move it otherwise.
/// - **Erase.** Ink within the radius of the path is cut out exactly at the edge of the reach.
///   Ink between two regions that this breaks lets their paint through: the regions merge (the
///   larger keeps its index and its paint) and the ink left of that boundary stays as strokes.
///   A paint left with no area leaves the palette. Undrawn (paint) edges are never touched.
/// - **Erase line.** The line under a point is taken out from junction to junction, the regions
///   it kept apart merging as above.
/// - **Fill.** The closed shape under the point, bounded by ink (the tapped region alone if it
///   reaches the canvas frame), becomes one detail area painted with the paint within
///   `paintTolerance` of the color (the photo's, as a drawn line's pieces take theirs), else a
///   new paint added last. A paint left with no area leaves the palette as Only This Area's does.
/// - **Paint one area.** Refine's Only This Area: the region under the point alone, flooding
///   nothing, takes the paint a fill would; no other region's paint changes. It stays a detail
///   area or not as it was, its numbers sized for the new paint's digits (an area without room
///   for them is declined). A paint it leaves with no area goes, the numbers after it closing up
///   as a repaint's merge closes them, and where the area then meets one of its new paint across
///   an undrawn boundary the two become one area. Its color is one of the template on screen
///   (Refine's picker and palette chips read it with every look in it), so looks and repaints
///   laid before it leave it as sent: a paint's own color lands on that paint.
/// - **Look, repaint.** Paints alone change color (Refine's Looks and Edit Paint): a look over all of them, or
///   one paint with or without its family (`recolor(_:by:)`). Paints that land within a
///   just-noticeable difference of each other become one, and areas that then share a paint
///   across an undrawn boundary one area. Edits laid after one bring their colors through it
///   (`apply(_:to:)` for a list, `EditTrail`), so a line drawn under a look takes the look.
public enum TemplateEditor {
    /// What a list of edits makes of a given template, as a number kept with the edits a
    /// painting saves (the app's `TemplateRefinements.editorVersion`). Bump in the same commit as
    /// any change to what a list of edits makes on a given template (`EditGoldenTests` pins it),
    /// so saved edits record the editor the painter began them with, whose templates they were
    /// judged on (a draft refined on in a later build keeps its first; regeneration lays them
    /// with the editor of its own build, but by the rules of the one they record where those
    /// differ: `Rules`). 1 is the editor from October 26, 2026, which
    /// keeps writing out of drawn lines and measures a piece short of its number finely; edits
    /// saved before it record none. 2 (October 28, 2026): a fill or an erasure that leaves a
    /// paint with no area drops it from the palette, as Merge and Only This Area do. 3 (November
    /// 3, 2026): a line meets every stroke a chain of strokes it touches runs to, not only those
    /// inside its own box, so a shape drawn in pieces closes however they lie. 4 (November 5,
    /// 2026): it also meets the strokes of the regions it runs through that touch their outlines,
    /// so two lines drawn from one shape to another close the strip between them. 5 (November 5,
    /// 2026): a sliver beside ink there before (a circle poking a point into a box) is not cut
    /// off (`isSliver`). 6 (November 9, 2026): Bend Line's reshape takes the drawn line from ink
    /// junction to ink junction and lays it again across undrawn boundaries, the swept strip taking
    /// the paint it was pulled from, going as far as it can rather than declining, first tried
    /// with a pinned rod's bow where it ends on a junction, rounder under the finger; for a
    /// reshape of any target a stroke's free end bends as far as the held side, a bow, rather
    /// than moving whole (painting-company row 277). Move Edge's reshapes make what they made. 7
    /// (November 13, 2026): an eraser's rub or a Line Eraser's tap laid again with no line under
    /// it takes the line nearest it, a little way off on a base made again (`reanchored`,
    /// `EditTrail.move(to:)`; painting-company row 322). A painting saved with an earlier
    /// editor whose rub was left out has it made when made again; a draft's kept trail keeps
    /// what it laid until its list is laid again. 8 (November 27, 2026): a draw may be laid
    /// `asDrawn`, not nudged through the junctions it crosses beside, which every line Refine
    /// draws now is, so a straight line has no jog where it passes a corner; a list saved before
    /// has no such draw and lays as it did. 9 (December 2, 2026): an open drawn line declines a
    /// sliver with room only for a detail area's number, as a closed figure's sliver beside ink
    /// is declined (`EditWork.isSliver`), and a fill takes the paint within `paintTolerance` of
    /// the photo's color, as a drawn line's pieces do, rather than a just-noticeable difference,
    /// so a list of fills no longer piles up twins of the paints. 10 (December 2, 2026): the open
    /// line's sliver rule is retired (the line it declined stayed as a stroke inside the bigger
    /// area, and a fill there flooded that whole area), so such a band is cut as a detail area
    /// again, as before 9; the fill's tolerance stays. A list keeps the rules of the editor it
    /// records (`Rules`), its new edits too, so a painting made before keeps its areas and paints
    /// when it is made again. 11 (December 3, 2026): a line's work stays nearer the line, so a
    /// template drawn from scratch lays its thousandth line several times faster.
    /// A drawn line meets the strokes it touches and those bounding the faces it lies on but the
    /// rest of the area, where it met every stroke of every web it touched, so a far shape of
    /// strokes alone, judged when its last stroke was drawn, is not judged again by every line,
    /// and a piece it doesn't bound is not said to be too small; and an edit is checked where it
    /// changed the template (`EditWork.changesHold`), the whole template only where that finds
    /// a fault (`Rules.localLines`, `Rules.checksChanges`). A web the line closes clear of the
    /// area's outline (a shape drawn in the open) has the face holding it walked too, so the
    /// strokes round that face are met, though they reach neither the line nor the outline; and
    /// where cutting away a piece too small for a number would take a stroke from a piece the
    /// line drew, opening it onto strokes not met, the line is laid again on every stroke, as 10
    /// lays it. Where 11 lays a line otherwise than 10, beyond the strokes it no longer meets: a far
    /// sliver 10 met and judged no longer changes the piece beside the line, and in a dense web
    /// of tiny shapes a line declined may let other pieces go than 10 let go; each a valid
    /// template. 12 (December 31, 2026): a fill is taken out where it lies (`Edit.clearFill`),
    /// the edits after it left as they are, where Refine took it out of the list and laid every
    /// edit after it again (minutes, thousands of edits on; painting-company row 405). Nothing
    /// else changes: 12's rules are 11's (`Rules`), and a list without the new edit lays as 11
    /// lays it.
    public static let version = 12

    /// The rules of laying that differ between editor versions, the one place a version gates
    /// what an edit makes: a list laid with an `editor` (`apply(_:to:verify:editor:)`,
    /// `EditTrail.editor`) lays by `Rules(editor:)`. Two versions with equal rules lay any list
    /// alike, so a trail one laid serves the other (`EditTrail.init(base:resuming:editor:)`, the
    /// app's kept trails and drafts); a version whose rules differ lays it again.
    public struct Rules: Sendable, Hashable {
        /// An open drawn line declines a piece with room only for a detail area's number, leaving
        /// it with the area it came from (editor 9 alone).
        public let declinesOpenSlivers: Bool
        /// A fill takes a paint within `paintTolerance` of its color, not a just-noticeable
        /// difference (editor 9 on).
        public let fillsWithinPaintTolerance: Bool
        /// An edit is checked where it changed the template (`EditWork.changesHold`), and the
        /// whole template only where that finds a fault (editor 11 on).
        public let checksChanges: Bool
        /// A drawn line meets, beyond the strokes it touches, only those on the outlines of the
        /// faces it lies on but the rest of the area (`EditWork.strokesBounding`), and says
        /// nothing of a piece it doesn't bound (`EditWork.splitRegion`): a shape closed by strokes
        /// alone, judged when its last stroke was drawn, is not judged again by every line that
        /// meets the web it belongs to (editor 11 on).
        public let localLines: Bool

        public init(editor: Int) {
            declinesOpenSlivers = editor == 9
            fillsWithinPaintTolerance = editor >= 9
            checksChanges = editor >= 11
            localLines = editor >= 11
        }
    }

    /// Whether lists laid with editors `a` and `b` make the same templates (`Rules`).
    public static func sameRules(_ a: Int, _ b: Int) -> Bool { Rules(editor: a) == Rules(editor: b) }

    /// The first editor that lays a draw `asDrawn`: a list holding one is recorded with it at
    /// least, so an older build says it needs an update rather than lay the line nudged.
    public static let asDrawnVersion = 8

    /// The first editor that knows `Edit.clearFill`: a list holding one is recorded with it at
    /// least, so an older build says it needs an update rather than leave the edit out and show
    /// the fill.
    public static let clearFillVersion = 12

    /// Whether `edit` takes a fill out where it lies.
    public static func isClearFill(_ edit: Edit) -> Bool {
        if case .clearFill = edit { return true }
        return false
    }

    public enum Edit: Sendable, Hashable {
        /// A polyline; `closed` joins the last point back to the first. `paints`, the photo's
        /// colors of the pieces it cuts, nil for a draw made before lines took them (no nudge, no
        /// recoloring: such a draw is laid as it always was). `asDrawn`: a draw with paints is
        /// not nudged through the junctions it crosses beside either (`EditWork.throughJunctions`),
        /// so a straight line stays straight; every line Refine draws from editor 8 on. A draw
        /// without it, saved before, is nudged as it always was.
        case draw(points: [SIMD2<Float>], closed: Bool = false, paints: [Paint]? = nil, asDrawn: Bool = false)
        /// The Color Splitter's line: `points` divide the paint along an undrawn boundary, and the
        /// pieces take `paints`.
        case split(points: [SIMD2<Float>], closed: Bool = false, paints: [Paint] = [])
        /// Refine's Cell Edge: `points` divide a cell along an undrawn boundary, both pieces keeping
        /// its paint.
        case cellEdge(points: [SIMD2<Float>], closed: Bool = false)
        /// Refine's Merge: the regions `points` cross, joined into the first.
        case merge(points: [SIMD2<Float>])
        /// Refine's Paint Brush: what lies within `radius` of `path` painted `color` (OKLab, a color
        /// of the template on screen, as `paintArea`'s).
        case brush(path: [SIMD2<Float>], radius: Float, color: SIMD3<Float>)
        /// Refine's Bend Line and Move Edge: the line nearest `from` within `reach` of the kind
        /// `target` grabs, its chain from junction to junction, bent so that its point nearest
        /// `from` goes to `to`.
        case reshape(from: SIMD2<Float>, to: SIMD2<Float>, reach: Float = TemplateEditor.tapReach, target: ReshapeTarget = .any)
        /// Refine's Move Number: the number nearest `from` within its radius and `reach`
        /// (`labelNear`) moved to `to`, inside its region.
        case moveLabel(from: SIMD2<Float>, to: SIMD2<Float>, reach: Float = TemplateEditor.tapReach)
        /// The eraser dragged along a path, reaching `radius` either side.
        case erase(path: [SIMD2<Float>], radius: Float)
        /// The drawn line nearest `point` within `reach`, from junction to junction.
        case eraseLine(at: SIMD2<Float>, reach: Float = TemplateEditor.tapReach)
        /// The shape under `point`, painted `color` (OKLab, as `LineEdit.photoColor` reads it).
        case fill(at: SIMD2<Float>, color: SIMD3<Float>)
        /// The region under `point` alone painted `color` (OKLab, a color of the template on
        /// screen, which looks laid before it don't move).
        case paintArea(at: SIMD2<Float>, color: SIMD3<Float>)
        /// The fill under `point` taken out where it lies (Refine's tap in a filled area, editor
        /// 12): the detail area there an ordinary area again, painted `color` (OKLab, the photo's
        /// color of the area, as a drawn line's piece takes its paint; `EditWork.clearFill`).
        case clearFill(at: SIMD2<Float>, color: SIMD3<Float>)
        /// Every paint in `look` at `strength` (0 to 1); `lightness`, the painting's lightness
        /// quantiles when the look was chosen (`TemplateEditor.look(_:strength:on:)`).
        case look(Look, strength: Float, lightness: [Float] = [])
        /// The paint of color `from` made `to` (OKLab); with `family`, the paints of about its
        /// hue (or near it, for a gray) move along with it.
        case repaint(from: SIMD3<Float>, to: SIMD3<Float>, family: Bool)
    }

    /// Whether `edit` is a draw laid `asDrawn`.
    public static func isAsDrawn(_ edit: Edit) -> Bool {
        if case .draw(_, _, _, true) = edit { return true }
        return false
    }

    /// The lines a reshape (`Edit.reshape`) may grab: Bend Line (an Ink tool) grabs only what is
    /// drawn, Move Edge (a Cells tool) only the boundaries between cells, drawn or not.
    public enum ReshapeTarget: String, Sendable {
        /// Any line: an edge, drawn or undrawn, or a drawn stroke (every reshape before targets).
        case any
        /// Drawn lines only: edges of a drawn layer (`LineLayer.isDrawn`) and drawn strokes.
        case ink
        /// Boundary edges between two regions only, of any layer; never a stroke.
        case edge
    }

    /// The photo's color of a piece a drawn line cuts: `at`, a point inside the piece (its number's
    /// spot when it was read), and `color`, OKLab. A paint whose point is in no piece the line cut
    /// (the line laid on another base) changes nothing.
    public struct Paint: Sendable, Hashable {
        public var at: SIMD2<Float>
        public var color: SIMD3<Float>

        public init(at: SIMD2<Float>, color: SIMD3<Float>) {
            self.at = at
            self.color = color
        }
    }

    /// Why an edit was declined: the template is returned as it was.
    public struct Declined: Sendable, Equatable, CustomStringConvertible {
        /// The reasons told apart by whoever reads them (Refine has a note for each, the editor
        /// a second try for some), and every other, in the editor's words. A caller switches
        /// on the case; the words are for a log or a report (`description`).
        public enum Reason: Sendable, Equatable, CustomStringConvertible {
            /// A Merge whose drag never left the area it began in.
            case mergeStaysInOneArea
            /// A Move Number drag that began on no number, and a Bend Line's or Move Edge's on
            /// no line (Refine says to start the drag on one).
            case noNumberNear, noLineNear
            /// A Bend Line's or Move Edge's drag that began on a junction, or the held end of a
            /// line.
            case lineHeldThere
            /// A drawn line that turns back along itself (Refine says so).
            case lineDoublesBack
            /// Any other reason, as the editor words it.
            case other(String)

            /// The reason in English, as `pbn edit`'s stats.json and `pbn refine`'s refine.json
            /// give it: these words stay as they are.
            public var description: String {
                switch self {
                case .mergeStaysInOneArea: "the merge stays in one area"
                case .noNumberNear: "no number is near enough to move"
                case .noLineNear: "no line is near enough to move"
                case .lineHeldThere: "the line is held where it was grabbed"
                case .lineDoublesBack: "the line doubles back on itself"
                case .other(let why): why
                }
            }
        }

        public var reason: Reason
        public var description: String { reason.description }
    }

    /// What an edit did.
    public struct Outcome: Sendable, Equatable {
        /// An edit that did nothing.
        public init() {}


        /// Whether the template changed.
        public var changed = false
        /// Set when the edit could not be made; the template is then unchanged.
        public var declined: Declined?
        /// Lines laid (a drawn line cut off the canvas lays one per piece on it).
        public var lines = 0
        /// Ends of drawn lines moved onto ink.
        public var joins = 0
        /// Regions made by cutting regions, regions removed by merging.
        public var regionsSplit = 0
        public var regionsMerged = 0
        /// Detail areas made: cut pieces with room only for a detail number, fills.
        public var detailAreas = 0
        /// Strokes made (a line that closes nothing; the ink of a merged boundary).
        public var strokes = 0
        /// Lines (edges, strokes) the eraser reached, or a tapped line took out.
        public var erased = 0
        public var fills = 0
        public var paintsAdded = 0
        /// Pieces a line's paints gave another paint, and an area painted alone (`paintArea`).
        public var recolored = 0
        /// Paints a look or a repaint gave another color, and paints that left the palette: made
        /// one with another, or left with no area by an area painted alone.
        public var paintsChanged = 0
        public var paintsMerged = 0
        /// Lines a reshape moved: its chain, and the strokes whose ends it carried.
        public var reshaped = 0
        /// Numbers Move Number moved.
        public var labelsMoved = 0
        /// Where a cut was not made because the piece had no room for a number: the piece's
        /// centre.
        public var tooSmall: [SIMD2<Float>] = []
        /// A fill that took one area alone: the paint (OKLab) the area had before it, which a
        /// clear in place gives it back (`EditFills.clearing`); nil for any other edit.
        public var paintBefore: SIMD3<Float>?
        /// Regions of the new template a drawn line cut a region into (each piece, the one that
        /// kept the region's index too).
        public var pieces: [Int] = []
        /// Regions of the new template whose outline, paint, numbers or strokes changed.
        public var touchedRegions: [Int] = []
        /// For each region of the old template, the region it is in the new one (a merged
        /// region: the merged one; a cut region: the piece that kept its index).
        public var continued: [Int] = []
    }

    /// What the template cannot be edited for (no line art, a canvas out of range).
    public enum Failure: Error, Equatable {
        case unsupported(String)
    }

    /// The width of ink, canvas units: an end of a drawn line this near ink is on it.
    public static let inkWidth: Float = 3
    /// How near a tap must be to a line to take it out, canvas units.
    public static let tapReach: Float = 8
    /// Points of one edit beyond this are ignored (the app's help has already thinned them), and so
    /// are paints of one drawn line or split beyond as many (a hand-made `refinements.json` alone
    /// could carry more).
    public static let maximumPoints = 4000

    static var reach: Int64 { Int64((inkWidth * Float(Lattice.unit)).rounded()) }
    /// An end joining a line moves to a vertex of it within this, lattice steps (half a unit),
    /// rather than make a vertex beside it.
    static var vertexSnap: Int64 { Lattice.unit / 2 }

    /// Applies one edit. A declined edit (`Outcome.declined`) returns the template as given.
    /// With `verify` the result is checked with `Template.validate(minLabelRadius:)` before it is
    /// returned, and an edit that would break it is declined; the checks cost about a pass over
    /// the template.
    /// `editor`: the editor version whose rules lay it, the one a list of edits recorded
    /// (`Rules`); this build's by default.
    public static func apply(
        _ edit: Edit, to template: Template, verify: Bool = true, editor: Int = version
    ) throws -> (template: Template, outcome: Outcome) {
        try apply(edit, to: template, verify: verify, reading: false, editor: editor)
    }

    /// `reading`: the edit is laid only to read its pieces (`painted`), so a split is not yet held
    /// to having different paints on its two sides.
    static func apply(
        _ edit: Edit, to template: Template, verify: Bool, reading: Bool, editor: Int = version, watch: NudgeWatch? = nil
    ) throws -> (template: Template, outcome: Outcome) {
        let ink: Bool
        if case .reshape(_, _, _, .ink) = edit { ink = true } else { ink = false }
        let laid = try lay(edit, on: template, verify: verify, reading: reading, rounded: ink, editor: editor, watch: watch)
        guard ink, case .reshape(let from, let to, let reach, _) = edit, let declined = laid.outcome.declined,
              declined.reason != .noLineNear, declined.reason != .lineHeldThere
        else { return laid }
        // Bend Line's bow leaves a junction at a slant (`EditWork.falloff`'s pinned shape), which
        // a line meeting it there at a shallow angle may not allow: then the bow that leaves it
        // along the line, as every reshape before editor 6 did.
        let along = try lay(edit, on: template, verify: verify, reading: reading, rounded: false, editor: editor)
        guard along.outcome.declined != nil else { return along }
        // Bend Line never refuses a pull: a bend that can't go all the way (into ink, off the
        // canvas, leaving an area no room for its number) goes as far toward it as it can, found
        // in halves of the drag (to a 32nd of it), the same on every device (painting-company
        // row 277).
        var best: (template: Template, outcome: Outcome)?
        var near: Float = 0, far: Float = 1
        for _ in 0..<5 {
            let f = (near + far) / 2
            let tried = try lay(
                .reshape(from: from, to: from + (to - from) * f, reach: reach, target: .ink), on: template, verify: verify,
                reading: reading, rounded: false, editor: editor)
            if tried.outcome.changed, tried.outcome.declined == nil {
                best = tried
                near = f
            } else {
                far = f
            }
        }
        return best ?? laid
    }

    private static func lay(
        _ edit: Edit, on template: Template, verify: Bool, reading: Bool, rounded: Bool = false, editor: Int,
        watch: NudgeWatch? = nil
    ) throws -> (template: Template, outcome: Outcome) {
        // A line that meets others closer than the lattice can tell apart is made again with ends
        // and crossings snapped to vertices farther off, up to a few hundredths of a unit.
        let radii: [Int64] = [1, 3, 9, 27]
        for (k, radius) in radii.enumerated() {
            do {
                return try apply(
                    edit, to: template, verify: verify, snapRadius: radius, reading: reading, rounded: rounded, editor: editor,
                    watch: watch)
            } catch EditFailure.collision(let why) {
                if k == radii.count - 1 {
                    var outcome = unchanged(template)
                    outcome.declined = Declined(reason: .other(why))
                    return (template, outcome)
                }
            } catch let failure as EditFailure {
                var outcome = unchanged(template)
                switch failure {
                case .unsupported(let why): throw Failure.unsupported(why)
                case .degenerate(let why), .invalid(let why), .collision(let why): outcome.declined = Declined(reason: .other(why))
                case .declined(let reason): outcome.declined = Declined(reason: reason)
                }
                return (template, outcome)
            }
        }
        return (template, unchanged(template))
    }

    private static func apply(
        _ edit: Edit, to template: Template, verify: Bool, snapRadius: Int64, reading: Bool, rounded: Bool, editor: Int,
        watch: NudgeWatch? = nil
    ) throws -> (template: Template, outcome: Outcome) {
        guard case .draw(let points, let closed, let paints, let asDrawn) = edit else {
            watch?.idle = false
            return try applyOther(edit, to: template, verify: verify, snapRadius: snapRadius, reading: reading, rounded: rounded, editor: editor)
        }
        // The line as drawn, before its paints: what `painted` laid to read the pieces, when it is
        // this line on this template (`ReadLines`).
        let key = ReadLines.Key(
            points: points, closed: closed, nudging: paints != nil && !asDrawn, snapRadius: snapRadius, rounded: rounded,
            editor: editor)
        var work: EditWork
        if !reading, let kept = ReadLines.shared.take(key, on: template) {
            do {
                work = try kept.get()
            } catch {
                // Whether its nudge would have moved the line is not kept with a failure.
                watch?.idle = false
                throw error
            }
        } else {
            work = try EditWork(template, snapRadius: snapRadius)
            work.roundedBows = rounded
            work.editor = editor
            work.closedDraw = closed
            work.openDraw = !closed
            do {
                try work.draw(points, closed: closed, nudging: key.nudging)
                if reading { ReadLines.shared.keep(.success(work), for: key, on: template) }
            } catch let failure as EditFailure {
                if let watch { watch.idle = watch.idle && work.nudgeIdle && !key.nudging }
                if reading { ReadLines.shared.keep(.failure(failure), for: key, on: template) }
                throw failure
            }
        }
        if let watch { watch.idle = watch.idle && work.nudgeIdle && !key.nudging }
        if let paints { try work.paint(Array(paints.prefix(maximumPoints))) }
        return try finished(work, template: template, verify: verify)
    }

    private static func applyOther(
        _ edit: Edit, to template: Template, verify: Bool, snapRadius: Int64, reading: Bool, rounded: Bool, editor: Int
    ) throws -> (template: Template, outcome: Outcome) {
        var work = try EditWork(template, snapRadius: snapRadius)
        work.roundedBows = rounded
        work.editor = editor
        switch edit {
        case .draw:
            break  // laid in `apply`
        case .split(let points, let closed, let paints):
            work.splitting = true
            try work.draw(points, closed: closed, nudging: true)
            guard work.summary.regionsSplit > 0 else { throw EditFailure.invalid("the split divides no area") }
            try work.paint(Array(paints.prefix(maximumPoints)))
            if !reading { try work.checkSplitPaints() }
        case .cellEdge(let points, let closed):
            work.splitting = true
            try work.draw(points, closed: closed, nudging: true)
            guard work.summary.regionsSplit > 0 else { throw EditFailure.invalid("the cell edge divides no area") }
            try work.paint([])
        case .merge(let points):
            let lattice = points.prefix(maximumPoints).filter { $0.x.isFinite && $0.y.isFinite }.map(Lattice.clampedPoint)
            try work.merge(along: lattice)
        case .brush(let path, let radius, let color):
            guard color.x.isFinite, color.y.isFinite, color.z.isFinite else { break }
            let lattice = path.prefix(maximumPoints).filter { $0.x.isFinite && $0.y.isFinite }.map(Lattice.clampedPoint)
            // No brush is wider than the canvas.
            let widest = Float(max(template.width, template.height))
            let reach = min(max(radius.isFinite ? radius : 0, 0), widest)
            try work.brush(path: lattice, radius: Int64((reach * Float(Lattice.unit)).rounded()), color: clampedLab(color))
        case .reshape(let from, let to, let reach, let target):
            guard from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { break }
            try work.reshape(from: Lattice.clampedPoint(from), to: Lattice.clampedPoint(to), reach: latticeReach(reach), target: target)
        case .moveLabel(let from, let to, let reach):
            guard from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { break }
            try work.moveLabel(from: Lattice.position(Lattice.clampedPoint(from)), to: Lattice.clampedPoint(to), reach: labelReach(reach))
        case .erase(let path, let radius):
            let lattice = path.prefix(maximumPoints).filter { $0.x.isFinite && $0.y.isFinite }.map(Lattice.clampedPoint)
            try work.erase(path: lattice, radius: Double(radius.isFinite ? min(max(radius, 0), Lattice.inputLimit) : 0))
        case .eraseLine(let point, let reach):
            guard point.x.isFinite, point.y.isFinite else { break }
            try work.eraseLine(near: Lattice.clampedPoint(point), reach: latticeReach(reach))
        case .fill(let point, let color), .paintArea(let point, let color), .clearFill(let point, let color):
            guard point.x.isFinite, point.y.isFinite, color.x.isFinite, color.y.isFinite, color.z.isFinite else { break }
            // A color OKLab can hold: lightness 0 to 1, chroma axes within the gamuts' reach.
            let lab = pointwiseMin(pointwiseMax(color, SIMD3(0, -0.5, -0.5)), SIMD3(1, 0.5, 0.5))
            switch edit {
            case .fill: try work.fill(at: Lattice.clampedPoint(point), color: lab)
            case .clearFill: try work.clearFill(at: Lattice.clampedPoint(point), color: lab)
            default: try work.paintArea(at: Lattice.clampedPoint(point), color: lab)
            }
        case .look, .repaint:
            try work.recolor(edit)
        }
        return try finished(work, template: template, verify: verify)
    }

    /// The template an edit's work makes, checked with `verify`, and its outcome.
    private static func finished(_ work: EditWork, template: Template, verify: Bool) throws -> (template: Template, outcome: Outcome) {
        var work = work
        let s = work.summary
        guard s.changed else { return (template, unchanged(template)) }
        let (result, mapping) = try work.finish()
        let checked = verify && Rules(editor: work.editor).checksChanges
            && work.changesHold(in: result, laidOn: template, mapping: mapping, minLabelRadius: LabelSizing.minimumRadius)
        if verify, Rules(editor: work.editor).checksChanges, let watch = CheckWatch.current {
            watch.record(held: checked, valid: result.validate(minLabelRadius: LabelSizing.minimumRadius).isValid)
        }
        if verify, !checked {
            let report = result.validate(minLabelRadius: LabelSizing.minimumRadius)
            guard report.isValid else {
                let why = "the result is not valid: \(report)"
                throw report.invalidEdges.isEmpty ? EditFailure.invalid(why) : EditFailure.collision(why)
            }
        }
        var outcome = Outcome()
        outcome.changed = true
        outcome.lines = s.lines
        outcome.joins = s.joins
        outcome.regionsSplit = s.regionsSplit
        outcome.regionsMerged = s.regionsMerged
        outcome.detailAreas = s.detailAreas
        outcome.strokes = s.strokes
        outcome.erased = s.erased
        outcome.fills = s.fills
        outcome.paintsAdded = s.paintsAdded
        outcome.recolored = s.recolored
        outcome.paintsChanged = s.paintsChanged
        outcome.paintsMerged = s.paintsMerged
        outcome.reshaped = s.reshaped
        outcome.labelsMoved = s.labelsMoved
        outcome.pieces = mapping.pieces
        outcome.tooSmall = s.declined
        outcome.paintBefore = s.paintBefore
        outcome.touchedRegions = mapping.touched
        outcome.continued = mapping.continued
        return (result, outcome)
    }

    /// `edit` with the photo's colors of the pieces it cuts, when it is a draw without them: the
    /// line laid on `template` as a draw with paints lays it (nudged unless `asDrawn`), and each piece's color read
    /// over its pixels (`LineEdit.photoColor(ofRegion:in:image:)`) at its number. Another edit, or
    /// one that changes nothing, comes back as a draw that lays the same way with no paints.
    public static func painted(_ edit: Edit, on template: Template, photo: RGBAImage, editor: Int = version) -> Edit {
        let bare: Edit, wrap: ([Paint]) -> Edit
        switch edit {
        case .draw(let points, let closed, nil, let asDrawn):
            bare = .draw(points: points, closed: closed, paints: [], asDrawn: asDrawn)
            wrap = { .draw(points: points, closed: closed, paints: $0, asDrawn: asDrawn) }
        case .split(let points, let closed, let given) where given.isEmpty:
            bare = edit
            wrap = { .split(points: points, closed: closed, paints: $0) }
        default:
            return edit
        }
        guard let (result, outcome) = try? apply(bare, to: template, verify: true, reading: true, editor: editor), outcome.changed,
              outcome.declined == nil
        else { return bare }
        let paints = outcome.pieces.compactMap { piece -> Paint? in
            guard let label = result.labels(ofRegion: piece).first,
                  let color = LineEdit.photoColor(ofRegion: piece, in: result, image: photo) else { return nil }
            return Paint(at: label.position, color: color)
        }
        return wrap(paints)
    }

    /// The outcome of an edit that left `template` as it was.
    static func unchanged(_ template: Template) -> Outcome {
        var outcome = Outcome()
        outcome.continued = Array(0..<template.regions.count)
        return outcome
    }

    /// Applies edits in order; one that is declined leaves the template as it was for the next.
    /// Each brings its colors through the looks and repaints made before it (`recolored`): the
    /// laying is `EditTrail`'s, edit by edit, with each one's outcome.
    public static func apply(
        _ edits: [Edit], to template: Template, editor: Int = version
    ) throws -> (template: Template, outcomes: [Outcome]) {
        var trail = EditTrail(base: template, editor: editor)
        var outcomes: [Outcome] = []
        for edit in edits {
            let laid = trail.lay(edit)
            if let failure = laid.failure { throw failure }
            outcomes.append(laid.outcome)
        }
        return (trail.template, outcomes)
    }
}

/// What editor 11's check where an edit changed the template (`EditWork.changesHold`) said of
/// each edit laid while one is `current`, beside what the whole check said: its tests' view, so
/// they can tell the check is taken and never passes what `validate` would not.
final class CheckWatch: @unchecked Sendable {
    @TaskLocal static var current: CheckWatch?

    private let lock = NSLock()
    /// Edits the check passed, and of those the ones `validate` found faults in (none, ever).
    private(set) var held = 0, heldInvalid = 0
    /// Edits the check sent to the whole check, and of those the ones that were valid.
    private(set) var sent = 0, sentValid = 0

    func record(held: Bool, valid: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if held {
            self.held += 1
            if !valid { heldInvalid += 1 }
        } else {
            sent += 1
            if valid { sentValid += 1 }
        }
    }
}

/// Whether a draw laid as drawn would have been laid the same way nudged
/// (`EditWork.nudgeIdle`, in every laying of it tried): then the nudged draw makes what it made.
final class NudgeWatch {
    var idle = true
}

/// The lines `TemplateEditor.painted` laid to read their pieces, as drawn and before their paints,
/// kept for the laying of the same line on the same template that follows it (Refine's line read
/// for its colors and then added to the trail, `EditTrail.add`): the work a line's drawing takes is
/// the same in both, so it is done once. A line is taken once, by the first laying that is not a
/// reading; one kept for another template or another line is dropped as the next is read. The same
/// template is the same bytes (`Template.isIdentical(to:)`), so the result is the one laying it
/// again makes, byte for byte.
final class ReadLines: @unchecked Sendable {
    static let shared = ReadLines()

    /// What the drawing of a line depends on besides the template.
    struct Key: Equatable {
        var points: [SIMD2<Float>]
        var closed: Bool
        var nudging: Bool
        var snapRadius: Int64
        var rounded: Bool
        var editor: Int
    }

    private let lock = NSLock()
    private var template: Template?
    private var kept: [(key: Key, work: Result<EditWork, EditFailure>)] = []

    func keep(_ work: Result<EditWork, EditFailure>, for key: Key, on template: Template) {
        lock.lock()
        defer { lock.unlock() }
        if let held = self.template, held.isIdentical(to: template), kept.allSatisfy({ $0.key.points == key.points }) {
            kept.removeAll { $0.key == key }
        } else {
            kept = []
            self.template = template
        }
        kept.append((key, work))
    }

    /// Forgets the line kept (a test's laying without it).
    func drop() {
        lock.lock()
        defer { lock.unlock() }
        kept = []
        template = nil
    }

    func take(_ key: Key, on template: Template) -> Result<EditWork, EditFailure>? {
        lock.lock()
        defer { lock.unlock() }
        guard let held = self.template, let k = kept.firstIndex(where: { $0.key == key }), held.isIdentical(to: template)
        else { return nil }
        let work = kept.remove(at: k).work
        if kept.isEmpty { self.template = nil }
        return work
    }
}

extension Template {
    /// Equal, and equal bit for bit where floats could be equal without (a zero's sign): the same
    /// bytes. Cheap for a template sharing its arrays with this one.
    func isIdentical(to other: Template) -> Bool {
        func same<T>(_ a: [T], _ b: [T]) -> Bool {
            a.count == b.count && a.withUnsafeBytes { x in b.withUnsafeBytes { y in
                x.baseAddress == y.baseAddress || x.count == 0 || memcmp(x.baseAddress!, y.baseAddress!, x.count) == 0
            } }
        }
        return self == other && same(palette, other.palette) && same(regions, other.regions) && same(points, other.points)
            && same(labels, other.labels) && same(mesh.vertices, other.mesh.vertices)
            && same(lineArt?.strokePoints ?? [], other.lineArt?.strokePoints ?? [])
    }
}

