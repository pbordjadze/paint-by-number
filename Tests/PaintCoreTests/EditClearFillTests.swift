import Foundation
import Testing
@testable import PaintCore

/// A fill taken out where it lies (editor 12, `TemplateEditor.Edit.clearFill`), on the blank start
/// of `BlankTemplateTests` (a 160 × 120 canvas, red left of x = 80 and blue right of it).
@Suite("Clear a fill in place")
struct EditClearFillTests {
    typealias Edit = TemplateEditor.Edit

    static let square: [SIMD2<Float>] = [SIMD2(105, 45), SIMD2(135, 45), SIMD2(135, 75), SIMD2(105, 75)]
    static let inside = SIMD2<Float>(120, 60)
    static let pink = SIMD3<Float>(0.8, 0.15, 0.02)

    /// A blank page with a square drawn in its blue half, filled pink, then more lines away from it.
    static func trail(editor: Int = TemplateEditor.version) throws -> (EditTrail, RGBAImage) {
        let photo = BlankTemplateTests.photo()
        var trail = EditTrail(base: try BlankTemplateTests.blank(), editor: editor)
        let square = TemplateEditor.painted(.draw(points: square, closed: true, asDrawn: true), on: trail.template, photo: photo)
        #expect(trail.add(square).isMade)
        #expect(trail.add(.fill(at: inside, color: pink)).isMade)
        for k in 0..<4 {
            let x = Float(10 + 12 * k)
            let line = TemplateEditor.painted(
                .draw(points: [SIMD2(x, 10), SIMD2(x + 6, 30)], asDrawn: true), on: trail.template, photo: photo)
            #expect(trail.add(line).isMade)
        }
        return (trail, photo)
    }

    /// The square goes back to an ordinary area in the paint it had before the fill, the paint the
    /// fill brought leaves, and everything drawn after the fill stays as it is: the same template
    /// as the fill taken out of the list, but for the area's number.
    @Test func aFillTakenOutWhereItLiesIsTheListWithoutIt() throws {
        var (trail, _) = try Self.trail()
        let filled = trail.template
        let area = try #require(filled.region(at: Self.inside))
        #expect(filled.isDetailRegion(area) && filled.palette.count == 2)
        let fills = EditFills.cleared(by: Self.inside, edits: trail.edits, on: filled)
        #expect(fills == [1])
        #expect(trail.clearsInPlace(fills))
        let clearing = try #require(EditFills.clearing(by: Self.inside, on: trail))
        guard case .clearFill(let at, _) = clearing else { Issue.record("not a clear: \(clearing)"); return }
        #expect(at == Self.inside)
        #expect(clearing == .clearFill(at: Self.inside, color: try #require(trail.paintBefore(fill: 1))))
        #expect(trail.paintBefore(fill: 0) == nil, "a draw is no fill")
        #expect(trail.add(clearing).isMade)
        let cleared = trail.template
        expectValid(cleared)

        var without = EditTrail(base: trail.base)
        try without.move(to: trail.edits.enumerated().filter { $0.offset != 1 && $0.offset != trail.edits.count - 1 }.map(\.element))
        let removed = without.template
        #expect(cleared.regions.count == removed.regions.count && cleared.edges == removed.edges && cleared.points == removed.points)
        #expect(cleared.detailRegions == removed.detailRegions && Set(cleared.palette) == Set(removed.palette))
        // The square takes back the paint it had: the same colors in the same places.
        #expect(cleared.regions.indices.map { cleared.palette[Int(cleared.regions[$0].colorIndex)] }
            == removed.regions.indices.map { removed.palette[Int(removed.regions[$0].colorIndex)] })
        #expect(cleared.lineArt == removed.lineArt && cleared.regionMap == removed.regionMap)

        // Its Undo is the last edit taken back.
        try trail.move(to: Array(trail.edits.dropLast()))
        #expect(trail.template.encoded() == filled.encoded())
    }

    /// A fill that joined cells (the square divided by a cell edge first) is taken out of the list,
    /// which brings the cells back: in place, they would stay one.
    @Test func aFillThatJoinedCellsIsNotTakenOutInPlace() throws {
        let photo = BlankTemplateTests.photo()
        var trail = EditTrail(base: try BlankTemplateTests.blank())
        #expect(trail.add(TemplateEditor.painted(.draw(points: Self.square, closed: true, asDrawn: true), on: trail.template, photo: photo)).isMade)
        #expect(trail.add(.cellEdge(points: [SIMD2(120, 40), SIMD2(120, 80)])).isMade)
        #expect(trail.add(.fill(at: Self.inside + SIMD2(4, 0), color: Self.pink)).isMade)
        let fills = EditFills.cleared(by: Self.inside + SIMD2(4, 0), edits: trail.edits, on: trail.template)
        #expect(fills == [2])
        #expect(!trail.clearsInPlace(fills))
        #expect(EditFills.clearing(by: Self.inside + SIMD2(4, 0), on: trail) == nil)
    }

    /// A trail taken up again doesn't know which fills joined cells: they are taken out of the list.
    @Test func aTrailTakenUpAgainTakesFillsOutOfTheList() throws {
        let (trail, _) = try Self.trail()
        let resumed = try #require(EditTrail(base: trail.base, resuming: trail.kept))
        #expect(trail.clearsInPlace([1]) && !resumed.clearsInPlace([1]))
        #expect(resumed.paintBefore(fill: 1) == nil && EditFills.clearing(by: Self.inside, on: resumed) == nil)
        #expect(!trail.clearsInPlace([0]), "a draw is no fill")
        #expect(!trail.clearsInPlace([]) && !trail.clearsInPlace([99]))
    }

    /// A list begun by an editor whose rules aren't 12's (9's, 10's) would lay its earlier edits
    /// otherwise once recorded with 12: its fills are taken out of the list.
    @Test func aTrailOfOtherRulesTakesFillsOutOfTheList() throws {
        for editor in [9, 10] {
            let (trail, _) = try Self.trail(editor: editor)
            #expect(!trail.clearsInPlace([1]))
            #expect(EditFills.clearing(by: Self.inside, on: trail) == nil)
        }
        #expect(try Self.trail(editor: 11).0.clearsInPlace([1]), "11's rules are 12's")
    }

    /// A narrow strip between two lines across the blue half, a detail area as drawn (room only
    /// for a detail area's number), filled; and a point in it.
    static func detailShape(fill color: (SIMD3<Float>) -> SIMD3<Float>) throws -> (EditTrail, SIMD2<Float>) {
        let photo = BlankTemplateTests.photo()
        for gap in stride(from: Float(3), through: 24, by: 1) {
            var trail = EditTrail(base: try BlankTemplateTests.blank())
            for y in [Float(50), 50 + gap] {
                let line = TemplateEditor.painted(.draw(points: [SIMD2(90, y), SIMD2(160, y)], asDrawn: true), on: trail.template, photo: photo)
                guard trail.add(line).isMade else { break }
            }
            guard trail.edits.count == 2 else { continue }
            let centre = SIMD2<Float>(125, 50 + gap / 2)
            guard let r = trail.template.region(at: centre), trail.template.isDetailRegion(r) else { continue }
            let paint = trail.template.palette[Int(trail.template.regions[r].colorIndex)].oklab
            guard trail.add(.fill(at: centre, color: color(paint))).isMade else { continue }
            return (trail, centre)
        }
        throw TemplateEditor.Failure.unsupported("no gap makes a detail area")
    }

    /// A fill of a detail area in the paint it had: its clear in place changes nothing (the app
    /// and pbn take the fill out of the list instead).
    @Test func aClearThatWouldChangeNothingIsNothing() throws {
        var (trail, centre) = try Self.detailShape { $0 }
        let fills = EditFills.cleared(by: centre, edits: trail.edits, on: trail.template)
        #expect(fills == [2] && trail.clearsInPlace(fills))
        let clearing = try #require(EditFills.clearing(by: centre, on: trail))
        #expect(trail.add(clearing) == .nothing)
    }

    /// A detail area filled another paint and cleared takes back its paint and stays a detail
    /// area, as it was drawn: no fill is found there any more, so a tap fills it again.
    @Test func aClearedDetailAreaHasNoFillLeft() throws {
        var (trail, centre) = try Self.detailShape { _ in Self.pink }
        var shown = EditTrail(base: trail.base)
        try shown.move(to: Array(trail.edits.prefix(2)))
        let clearing = try #require(EditFills.clearing(by: centre, on: trail))
        #expect(trail.add(clearing).isMade)
        let area = try #require(trail.template.region(at: centre))
        #expect(trail.template.isDetailRegion(area))
        #expect(trail.template.palette[Int(trail.template.regions[area].colorIndex)].oklab
            == shown.template.palette[Int(shown.template.regions[area].colorIndex)].oklab)
        #expect(EditFills.cleared(by: centre, edits: trail.edits, on: trail.template).isEmpty)
    }

    /// The paint of the area under `point`.
    static func paint(at point: SIMD2<Float>, on t: Template) throws -> SIMD3<Float> {
        t.palette[Int(t.regions[try #require(t.region(at: point))].colorIndex)].oklab
    }

    /// A look and a repaint laid before the fill are in the paint the area had: the clear gives
    /// that paint back as it was, not recolored by them again.
    @Test func aClearAfterALookAndARepaintGivesThePaintBack() throws {
        let photo = BlankTemplateTests.photo()
        var trail = EditTrail(base: try BlankTemplateTests.blank())
        #expect(trail.add(.look(.moonlit, strength: 1)).isMade)
        let blue = try Self.paint(at: SIMD2(140, 20), on: trail.template)
        #expect(trail.add(.repaint(from: blue, to: SIMD3(0.55, -0.08, -0.12), family: false)).isMade)
        #expect(trail.add(TemplateEditor.painted(.draw(points: Self.square, closed: true, asDrawn: true), on: trail.template, photo: photo)).isMade)
        let before = try Self.paint(at: Self.inside, on: trail.template)
        #expect(trail.add(.fill(at: Self.inside, color: Self.pink)).isMade)
        #expect(ColorScience.distance(try Self.paint(at: Self.inside, on: trail.template), before) > 0.05)
        let clearing = try #require(EditFills.clearing(by: Self.inside, on: trail))
        #expect(trail.add(clearing).isMade)
        #expect(ColorScience.distance(try Self.paint(at: Self.inside, on: trail.template), before) < 1e-4)
    }

    /// A repaint laid between the fill and the clear repaints the paint the area had before the
    /// fill: the clear gives the area that paint as the repaint made it.
    @Test func aRepaintAfterTheFillRepaintsThePaintTheClearGivesBack() throws {
        // Ink alone: the square keeps the blue half's paint, which the half keeps past the fill.
        var trail = EditTrail(base: try BlankTemplateTests.blank())
        #expect(trail.add(.draw(points: Self.square, closed: true, asDrawn: true)).isMade)
        let before = try Self.paint(at: Self.inside, on: trail.template)
        #expect(try Self.paint(at: SIMD2(140, 20), on: trail.template) == before)
        #expect(trail.add(.fill(at: Self.inside, color: Self.pink)).isMade)
        let repaint = Edit.repaint(from: before, to: SIMD3(0.5, -0.05, -0.1), family: false)
        #expect(trail.add(repaint).isMade)
        let clearing = try #require(EditFills.clearing(by: Self.inside, on: trail))
        #expect(trail.add(clearing).isMade)
        let now = try Self.paint(at: Self.inside, on: trail.template)
        #expect(ColorScience.distance(now, TemplateEditor.recolor(before, by: repaint)) < 1e-4)
        #expect(ColorScience.distance(now, before) > 0.05)
    }

    /// A trail taken up again learns a fill's paint before it once it lays the fill anew, and
    /// keeps it as it goes back to the list it was taken up on.
    @Test func aTrailTakenUpAgainLearnsAFillItLaysAnew() throws {
        let (trail, _) = try Self.trail()
        var resumed = try #require(EditTrail(base: trail.base, resuming: trail.kept))
        #expect(resumed.paintBefore(fill: 1) == nil)
        let list = trail.edits
        try resumed.move(to: Array(list.prefix(3)))
        #expect(resumed.paintBefore(fill: 1) == trail.paintBefore(fill: 1))
        try resumed.move(to: list)
        #expect(resumed.template.encoded() == trail.template.encoded())
        #expect(resumed.paintBefore(fill: 1) == trail.paintBefore(fill: 1) && resumed.clearsInPlace([1]))
    }

    /// On an area no fill made, or off every detail area, the clear does nothing; and it decodes as
    /// it was written.
    @Test func aClearWithNoFillThereDoesNothing() throws {
        let (trail, _) = try Self.trail()
        var t = trail
        #expect(t.add(.clearFill(at: SIMD2(20, 100), color: Self.pink)) == .nothing)
        let edit = Edit.clearFill(at: Self.inside, color: Self.pink)
        let data = try JSONEncoder().encode(edit)
        #expect(String(decoding: data, as: UTF8.self).contains("\"clearFill\""))
        #expect(try JSONDecoder().decode(Edit.self, from: data) == edit)
        #expect(edit.scaled(x: 2, y: 2) == .clearFill(at: Self.inside * 2, color: Self.pink))
        #expect(TemplateEditor.isClearFill(edit) && !TemplateEditor.isClearFill(.fill(at: Self.inside, color: Self.pink)))
    }
}
