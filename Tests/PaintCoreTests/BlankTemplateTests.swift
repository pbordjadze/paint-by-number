import Foundation
import Testing
@testable import PaintCore

/// Refine's Blank start (`TemplateEditor.blank`): the photo as one area, which the painter cuts
/// with the Pen. On a 160 × 120 canvas over a 320 × 240 photo whose left half is red and right
/// half blue.
@Suite("Blank start")
struct BlankTemplateTests {
    typealias Edit = TemplateEditor.Edit

    static let width = 160, height = 120
    static let red = SIMD4<UInt8>(200, 60, 40, 255), blue = SIMD4<UInt8>(40, 90, 200, 255)

    /// The photo: red left of x = 160, blue from there on, so red left of x = 80 on the canvas.
    static func photo() -> RGBAImage {
        var photo = RGBAImage(width: 320, height: 240, fill: red)
        for y in 0..<240 { for x in 160..<320 { photo[x, y] = blue } }
        return photo
    }

    static func lab(_ c: SIMD4<UInt8>) -> SIMD3<Float> {
        ColorScience.encodedToOKLab(SIMD3(Float(c.x), Float(c.y), Float(c.z)) / 255, space: .sRGB)
    }

    static func blank() throws -> Template {
        try TemplateEditor.blank(width: width, height: height, photo: photo(), colorSpace: .displayP3)
    }

    static func paint(of r: Int, in t: Template) -> SIMD3<Float> { t.palette[Int(t.regions[r].colorIndex)].oklab }

    /// One area, its ring the canvas frame, one paint of the photo's color, its number at the
    /// centre with all the room there is, and a coloring book with nothing drawn.
    @Test func aBlankIsOneAreaOverTheCanvas() throws {
        let t = try Self.blank()
        expectValid(t)
        #expect(t.width == Self.width && t.height == Self.height && t.colorSpace == .displayP3)
        #expect(t.regions.count == 1 && t.palette.count == 1 && t.rings.count == 1 && t.detailRegions.isEmpty)
        #expect(t.edges.count == 1 && t.edges[0].right == BoundaryEdge.outside)
        #expect(Array(t.points(of: t.edges[0])) == [SIMD2(0, 0), SIMD2(160, 0), SIMD2(160, 120), SIMD2(0, 120), SIMD2(0, 0)])
        #expect(t.regions[0].area == 160 * 120)
        #expect(t.regionMap.storage.allSatisfy { $0 == 0 })
        let labels = t.labels(ofRegion: 0)
        try #require(labels.count == 1)
        #expect(labels.first!.position == SIMD2(80, 60) && labels.first!.radius == 60 && t.regions[0].inscribedRadius == 60)
        let art = try #require(t.lineArt)
        #expect(art.style == .coloringBook && art.edgeLayers == [LineLayer.color.rawValue] && art.edgeWeights == [0])
        #expect(art.strokes.isEmpty && art.strokePoints.isEmpty && art.writingStrokes.isEmpty)
        #expect(t.pipelineVersion == TemplateGenerator.pipelineVersion)
        #expect(t.palette[0].oklab == LineEdit.photoColor(ofRegion: 0, in: t, image: Self.photo()))
        #expect(t.palette[0] == PaletteColor(oklab: t.palette[0].oklab, space: .displayP3))

        let plain = try TemplateEditor.blank(width: 90, height: 60, photo: RGBAImage(width: 30, height: 20, fill: Self.blue), colorSpace: .sRGB)
        expectValid(plain)
        #expect(ColorScience.distance(plain.palette[0].oklab, Self.lab(Self.blue)) < 1e-5)
        let none = try TemplateEditor.blank(width: 90, height: 60, photo: RGBAImage(width: 0, height: 0, pixels: []), colorSpace: .sRGB)
        #expect(none.palette[0].oklab == SIMD3(1, 0, 0), "no photo, the paper's white")
    }

    @Test func aBlankRoundTrips() throws {
        let t = try Self.blank()
        let decoded = try Template(encoded: t.encoded())
        #expect(decoded == t)
        #expect(decoded.encoded() == t.encoded())
    }

    @Test func theSameInputsGiveTheSameBytes() throws {
        #expect(try Self.blank().encoded() == Self.blank().encoded())
        let green = RGBAImage(width: 8, height: 8, fill: SIMD4(30, 160, 60, 255))
        let other = try TemplateEditor.blank(width: Self.width, height: Self.height, photo: green, colorSpace: .displayP3)
        #expect(other.encoded() != (try Self.blank().encoded()))
    }

    /// A Pen line from the frame to the frame along the color change, read as the app reads it
    /// (`painted`), cuts the area in two, each in its half's color.
    @Test func aLineAlongTheColorChangeCutsTwoAreasInTheTwoColors() throws {
        let t = try Self.blank()
        let edit = TemplateEditor.painted(.draw(points: [SIMD2(80, -6), SIMD2(80, 126)]), on: t, photo: Self.photo())
        guard case .draw(_, false, let paints?, false) = edit else { Issue.record("not a painted draw: \(edit)"); return }
        #expect(paints.count == 2)
        let (u, outcome) = try TemplateEditorTests.apply(edit, to: t)
        #expect(outcome.regionsSplit == 1 && outcome.joins == 2 && u.regions.count == 2)
        let left = try TemplateEditorTests.region(u, 40, 60), right = try TemplateEditorTests.region(u, 120, 60)
        #expect(left != right && u.regions[left].colorIndex != u.regions[right].colorIndex)
        #expect(ColorScience.distance(Self.paint(of: left, in: u), Self.lab(Self.red)) <= SegmentationParameters.jnd)
        #expect(ColorScience.distance(Self.paint(of: right, in: u), Self.lab(Self.blue)) <= SegmentationParameters.jnd)
        // The photo's one paint, which neither side kept, leaves the palette: every number paints.
        #expect(u.palette.count == 2 && Set(u.regions.map(\.colorIndex)) == [0, 1])
        for y in 0..<Self.height {
            for x in 0..<Self.width { #expect(Int(u.regionMap[x, y]) == (x < 80 ? left : right), "pixel \(x), \(y)") }
        }
        // The cut is drawn: an outline from the frame to the frame, where the line was drawn.
        let art = try #require(u.lineArt)
        let cut = try #require(u.edges.indices.first { u.edges[$0].right != BoundaryEdge.outside })
        #expect(art.edgeLayers[cut] == LineLayer.outline.rawValue && art.edgeWeights[cut] == 255)
        #expect(Set(u.points(of: u.edges[cut])) == [SIMD2(80, 0), SIMD2(80, 120)])
        #expect(try TemplateEditorTests.apply(edit, to: t).0 == u)
    }

    /// A loop drawn inside cuts out an area of its own, a hole in the one around it.
    @Test func aClosedLoopInsideCutsOutAnArea() throws {
        let t = try Self.blank()
        let loop: [SIMD2<Float>] = [SIMD2(105, 45), SIMD2(135, 45), SIMD2(135, 75), SIMD2(105, 75)]
        let edit = TemplateEditor.painted(.draw(points: loop, closed: true), on: t, photo: Self.photo())
        let (u, outcome) = try TemplateEditorTests.apply(edit, to: t)
        #expect(outcome.regionsSplit == 1 && u.regions.count == 2)
        let inside = try TemplateEditorTests.region(u, 120, 60), around = try TemplateEditorTests.region(u, 20, 20)
        #expect(inside != around && u.regions[around].ringCount == 2 && u.regions[inside].ringCount == 1)
        #expect(abs(u.regions[inside].area - 900) < 1e-3)
        #expect(ColorScience.distance(Self.paint(of: inside, in: u), Self.lab(Self.blue)) <= SegmentationParameters.jnd)
    }

    /// A shape drawn in pieces closes however they lie (editor version 3): a lip's zigzag of four
    /// strokes, its two middle ones wholly above the line drawn last from end to end, is cut off
    /// by that line, as it is drawn in one stroke. The line looked for strokes to meet only inside
    /// its own box (QA, November 3), so the lip stayed part of the face.
    @Test func aShapeDrawnInPiecesCloses() throws {
        let zigzag: [SIMD2<Float>] = [SIMD2(40, 60), SIMD2(60, 48), SIMD2(80, 54), SIMD2(100, 48), SIMD2(120, 60)]
        var t = try Self.blank()
        for (a, b) in zip(zigzag, zigzag.dropFirst()) {
            let (u, outcome) = try TemplateEditorTests.apply(.draw(points: [a, b], closed: false), to: t)
            #expect(outcome.regionsSplit == 0)
            t = u
        }
        let (u, outcome) = try TemplateEditorTests.apply(.draw(points: [SIMD2(40, 60), SIMD2(120, 60)], closed: false), to: t)
        #expect(outcome.regionsSplit == 1 && u.regions.count == 2)
        expectValid(u)
        let lip = try TemplateEditorTests.region(u, 80, 57), around = try TemplateEditorTests.region(u, 80, 90)
        #expect(lip != around)
        let (whole, _) = try TemplateEditorTests.apply(.draw(points: zigzag, closed: false), to: try Self.blank())
        let (closed, _) = try TemplateEditorTests.apply(.draw(points: [SIMD2(40, 60), SIMD2(120, 60)], closed: false), to: whole)
        #expect(abs(u.regions[lip].area - closed.regions[try TemplateEditorTests.region(closed, 80, 57)].area) < 1e-3)
    }

    /// Two lines from one shape to another close the strip between them (editor version 4), though
    /// neither meets the other: the second line closes it with the first and the shapes' outlines.
    /// A line met only the strokes it touched, so the strip stayed part of the paper and a stem
    /// drawn from a flower to its pot never became an area of its own (QA, November 5).
    @Test func twoLinesBetweenShapesCloseTheStripBetween() throws {
        var t = try Self.blank()
        for (a, b) in [(SIMD2<Float>(30, 20), SIMD2<Float>(70, 40)), (SIMD2(30, 90), SIMD2(70, 110))] {
            let box = [a, SIMD2(b.x, a.y), b, SIMD2(a.x, b.y)]
            t = try TemplateEditorTests.apply(.draw(points: box, closed: true), to: t).0
        }
        let (one, first) = try TemplateEditorTests.apply(.draw(points: [SIMD2(40, 40), SIMD2(40, 90)], closed: false), to: t)
        #expect(first.regionsSplit == 0)
        let (two, second) = try TemplateEditorTests.apply(.draw(points: [SIMD2(60, 40), SIMD2(60, 90)], closed: false), to: one)
        #expect(second.regionsSplit == 1 && two.regions.count == 4)
        expectValid(two)
        let strip = try TemplateEditorTests.region(two, 50, 65), around = try TemplateEditorTests.region(two, 120, 65)
        #expect(strip != around)
        #expect(abs(two.regions[strip].area - 20 * 50) < 1)
    }

    /// A sliver that ink there before bounds in part is not cut off (editor version 5), on a page
    /// the size of one from scratch: a wheel's circle poking 8 units into the car's body above it
    /// leaves the body and the wheel, the lens staying the body's, and it stays so when a later
    /// line, crossing the body clear of it, meets the ink round it. A thin stem drawn whole and a
    /// small round shape are areas of their own. The lens had room for a number and no one could
    /// see it (QA, November 5).
    @Test func aSliverBesideInkStaysWithIt() throws {
        func ellipse(_ c: SIMD2<Float>, _ r: Float) -> [SIMD2<Float>] {
            (0..<96).map { k in c + r * SIMD2(cos(Float(k) / 96 * 2 * .pi), sin(Float(k) / 96 * 2 * .pi)) }
        }
        var t = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let body: [SIMD2<Float>] = [SIMD2(200, 100), SIMD2(1400, 100), SIMD2(1400, 400), SIMD2(200, 400)]
        t = try TemplateEditorTests.apply(.draw(points: body, closed: true), to: t).0
        let (car, wheel) = try TemplateEditorTests.apply(.draw(points: ellipse(SIMD2(800, 792), 400), closed: true), to: t)
        #expect(wheel.regionsSplit == 1 && car.regions.count == 3)
        expectValid(car)
        let lens = SIMD2<Float>(800, 397)
        #expect(try TemplateEditorTests.region(car, lens.x, lens.y) == TemplateEditorTests.region(car, 800, 250))
        let (door, _) = try TemplateEditorTests.apply(.draw(points: [SIMD2(300, 100), SIMD2(300, 400)], closed: false), to: car)
        #expect(door.regions.count == 4)
        #expect(try TemplateEditorTests.region(door, lens.x, lens.y) == TemplateEditorTests.region(door, 800, 250))
        let stem: [SIMD2<Float>] = [SIMD2(1500, 600), SIMD2(1512, 600), SIMD2(1512, 900), SIMD2(1500, 900)]
        let (stemmed, drawn) = try TemplateEditorTests.apply(.draw(points: stem, closed: true), to: door)
        #expect(drawn.regionsSplit == 1 && stemmed.regions.count == 5)
        let (dot, small) = try TemplateEditorTests.apply(.draw(points: ellipse(SIMD2(100, 1500), 5), closed: true), to: stemmed)
        #expect(small.regionsSplit == 1 && dot.regions.count == 6)
    }

    /// An open line drawn a few units inside a shape's edge (a frame's moulding traced line by
    /// line) closes a band whose number would be a detail area's: it is cut as a detail area, so a
    /// fill of the band paints the band alone. Editor 9 alone declined it, the line staying as a
    /// stroke inside the shape, where a fill flooded the whole shape (`TemplateEditor.Rules`; a list
    /// recorded with 9 still lays so). A band with room for a usual number is cut as a usual area,
    /// and a closed figure as thin, drawn whole, is the painter's shape: a detail area.
    @Test func aBandAnOpenLineClosesWithRoomOnlyForADetailNumberIsADetailArea() throws {
        var t = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let box: [SIMD2<Float>] = [SIMD2(200, 200), SIMD2(1400, 200), SIMD2(1400, 1400), SIMD2(200, 1400)]
        t = try TemplateEditorTests.apply(.draw(points: box, closed: true), to: t).0
        try #require(t.regions.count == 2)
        // 3 units below the box's top: room 1.5, under a 1-digit number's 2.12, over a detail's.
        let line = Edit.draw(points: [SIMD2(150, 203), SIMD2(1450, 203)])
        let (banded, band) = try TemplateEditorTests.apply(line, to: t)
        #expect(band.regionsSplit == 1 && band.detailAreas == 1 && band.tooSmall.isEmpty)
        #expect(banded.regions.count == 3 && banded.detailRegions.count == 1)
        #expect(try TemplateEditorTests.region(banded, 800, 201.5) != TemplateEditorTests.region(banded, 800, 800))
        // A fill of the band paints the band, not the box's inside.
        let inside = try TemplateEditorTests.region(banded, 800, 800)
        let (filled, fill) = try TemplateEditorTests.apply(.fill(at: SIMD2(800, 201.5), color: SIMD3(0.5, 0.1, 0.05)), to: banded)
        #expect(fill.fills == 1)
        let filledInside = try TemplateEditorTests.region(filled, 800, 800)
        #expect(filledInside != (try TemplateEditorTests.region(filled, 800, 201.5)))
        #expect(filled.regions[filledInside].colorIndex == banded.regions[inside].colorIndex)

        // Editor 9's rule, for a list recorded with it: the band stays with its shape, and a fill
        // there floods the shape (the regression 10 retired).
        let (nine, ninth) = try TemplateEditor.apply(line, to: t, editor: 9)
        #expect(ninth.regionsSplit == 0 && ninth.detailAreas == 0 && !ninth.tooSmall.isEmpty && ninth.strokes > 0)
        #expect(nine.regions.count == 2 && nine.detailRegions.isEmpty)
        #expect(try TemplateEditorTests.region(nine, 800, 201.5) == TemplateEditorTests.region(nine, 800, 800))

        // 12 units: room for a usual number, so cut as ever.
        let (striped, stripe) = try TemplateEditorTests.apply(.draw(points: [SIMD2(150, 212), SIMD2(1450, 212)]), to: t)
        #expect(stripe.regionsSplit == 1 && stripe.tooSmall.isEmpty && striped.regions.count == 3 && striped.detailRegions.isEmpty)

        // A closed figure 3 units high drawn whole is the painter's shape: a detail area.
        let thin: [SIMD2<Float>] = [SIMD2(400, 800), SIMD2(1000, 800), SIMD2(1000, 803), SIMD2(400, 803)]
        let (drawn, figure) = try TemplateEditorTests.apply(.draw(points: thin, closed: true), to: t)
        #expect(figure.regionsSplit == 1 && figure.detailAreas == 1 && drawn.regions.count == 3)
    }

    /// A fill takes the photo's color there, so it matches a paint as a drawn line's pieces do,
    /// within `TemplateEditor.paintTolerance` (editor version 9; a just-noticeable difference
    /// before, which piled twins of the paints into the palette); a color the painter picked
    /// (Only This Area) keeps a just-noticeable difference.
    @Test func aFillMatchesAPaintWithinTheLinesTolerance() throws {
        let t = try Self.blank()
        let (split, _) = try TemplateEditorTests.apply(
            TemplateEditor.painted(.draw(points: [SIMD2(80, -6), SIMD2(80, 126)]), on: t, photo: Self.photo()), to: t)
        try #require(split.palette.count == 2)
        let tolerance = TemplateEditor.paintTolerance(split.palette)
        #expect(tolerance == TemplateEditor.paintToleranceLimit)
        let loop: [SIMD2<Float>] = [SIMD2(10, 30), SIMD2(50, 30), SIMD2(50, 90), SIMD2(10, 90)]
        let (looped, _) = try TemplateEditorTests.apply(.draw(points: loop, closed: true), to: split)
        let red = Self.paint(of: try TemplateEditorTests.region(looped, 30, 60), in: looped)
        let near = red + SIMD3(0.03, 0, 0), far = red + SIMD3(0.08, 0, 0)

        let (filled, fill) = try TemplateEditorTests.apply(.fill(at: SIMD2(30, 60), color: near), to: looped)
        #expect(fill.fills == 1 && fill.paintsAdded == 0 && filled.palette == looped.palette)
        #expect(Self.paint(of: try TemplateEditorTests.region(filled, 30, 60), in: filled) == red)
        let (_, apart) = try TemplateEditorTests.apply(.fill(at: SIMD2(30, 60), color: far), to: looped)
        #expect(apart.paintsAdded == 1)
        let (_, picked) = try TemplateEditorTests.apply(.paintArea(at: SIMD2(30, 60), color: near), to: looped)
        #expect(picked.paintsAdded == 1)
    }

    /// A list lays by the rules of the editor it records (`TemplateEditor.Rules`), the edits
    /// added to it too: before 9 the band an open line closes is a detail area and a fill 0.03 off
    /// a paint adds one; 9 declines the band and fills within the lines' tolerance; 10 cuts the
    /// band as before 9 and keeps 9's fill. So a painting refined with any editor is made again
    /// as it was.
    @Test func aListLaysByTheRulesOfItsEditor() throws {
        let earlier = 8
        let page = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let box = Edit.draw(points: [SIMD2(200, 200), SIMD2(1400, 200), SIMD2(1400, 1400), SIMD2(200, 1400)], closed: true)
        let band = Edit.draw(points: [SIMD2(150, 203), SIMD2(1450, 203)])
        let old = try TemplateEditor.apply([box, band], to: page, editor: earlier)
        #expect(old.outcomes[1].regionsSplit == 1 && old.template.regions.count == 3 && old.template.detailRegions.count == 1)
        let nine = try TemplateEditor.apply([box, band], to: page, editor: 9)
        #expect(nine.outcomes[1].regionsSplit == 0 && nine.template.regions.count == 2 && nine.template.detailRegions.isEmpty)
        let new = try TemplateEditor.apply([box, band], to: page)
        #expect(new.template == old.template)
        // A trail of editor 9: what it lays (as a reopened painting's) and what is added.
        var trail = EditTrail(base: page, editor: 9)
        try trail.move(to: [box])
        #expect(trail.add(band) == .made(tooSmall: true) && trail.template == nine.template)

        let t = try Self.blank()
        let split = TemplateEditor.painted(.draw(points: [SIMD2(80, -6), SIMD2(80, 126)]), on: t, photo: Self.photo())
        let loop = Edit.draw(points: [SIMD2(10, 30), SIMD2(50, 30), SIMD2(50, 90), SIMD2(10, 90)], closed: true)
        let looped = try TemplateEditor.apply([split, loop], to: t).template
        let red = Self.paint(of: try TemplateEditorTests.region(looped, 30, 60), in: looped)
        let fill = Edit.fill(at: SIMD2(30, 60), color: red + SIMD3(0.03, 0, 0))
        let oldFill = try TemplateEditor.apply([split, loop, fill], to: t, editor: earlier)
        #expect(oldFill.outcomes[2].fills == 1 && oldFill.outcomes[2].paintsAdded == 1)
        for editor in [9, TemplateEditor.version] {
            let newFill = try TemplateEditor.apply([split, loop, fill], to: t, editor: editor)
            #expect(newFill.outcomes[2].fills == 1 && newFill.outcomes[2].paintsAdded == 0)
        }
    }

    /// A line cutting an area is not held to a far shape of strokes there it doesn't bound
    /// (editor 11): a tiny loop with a tail, too small to be an area of its own when drawn, stays
    /// in the area a later line across the tail cuts in two, and is not said to be too small
    /// again. Editor 10 met the whole web of strokes the line touched, judged the loop again and
    /// said so, every line.
    @Test func aFarShapeIsNotJudgedAgainByALineAcrossItsWeb() throws {
        let box = Edit.draw(points: [SIMD2(20, 20), SIMD2(140, 20), SIMD2(140, 100), SIMD2(20, 100)], closed: true)
        let loop = Edit.draw(points: [SIMD2(110, 59), SIMD2(112, 59), SIMD2(112, 61), SIMD2(110, 61)], closed: true)
        let tail = Edit.draw(points: [SIMD2(110, 60), SIMD2(50, 60)])
        let across = Edit.draw(points: [SIMD2(80, 20), SIMD2(80, 100)])
        let t = try Self.blank()
        var laid: [Int: TemplateEditor.Outcome] = [:]
        for editor in [10, 11] {
            let made = try TemplateEditor.apply([box, loop, tail, across], to: t, editor: editor)
            #expect(!made.outcomes[1].tooSmall.isEmpty, "the loop is too small to be an area")
            #expect(made.outcomes[3].regionsSplit == 1)
            expectValid(made.template)
            laid[editor] = made.outcomes[3]
        }
        #expect(!laid[10]!.tooSmall.isEmpty && laid[11]!.tooSmall.isEmpty)
    }

    /// A shape a line closes through strokes it doesn't touch, which meet the outline partway
    /// along an edge and one another partway along a stroke (as a coloring book's traced strokes
    /// do, which no editor laid), is cut off by every editor: the faces editor 11 walks are cut
    /// wherever two of their lines meet (`Planar`). It walked such strokes from end to end alone,
    /// so the line's two sides walked one face, and the shape stayed part of the page (review,
    /// December 3).
    @Test func aShapeClosedThroughStrokesMeetingMidwayIsCut() throws {
        var t = try Self.blank()
        let lines = [
            [SIMD2<Float>(50, 0), SIMD2(50, 40)],  // meets the frame partway along its top edge
            [SIMD2<Float>(70, 40), SIMD2(30, 40)],  // crosses the first at its foot
            [SIMD2<Float>(90, 40), SIMD2(70, 40), SIMD2(70, 60)],  // meets the second at its end
        ]
        var art = t.lineArt!
        for points in lines {
            art.strokes.append(InteriorStroke(
                pointStart: UInt32(art.strokePoints.count), pointCount: UInt32(points.count),
                layer: LineLayer.outline.rawValue, weight: 255, region: 0))
            art.strokePoints.append(contentsOf: points)
        }
        t.lineArt = art
        expectValid(t)
        let line = Edit.draw(points: [SIMD2(90, 40), SIMD2(90, 0)])
        for editor in [10, 11] {
            let made = try TemplateEditor.apply([line], to: t, editor: editor)
            #expect(made.outcomes[0].regionsSplit == 1 && made.template.regions.count == 2, "editor \(editor)")
            expectValid(made.template)
            let shape = try TemplateEditorTests.region(made.template, 70, 20), page = try TemplateEditorTests.region(made.template, 120, 80)
            #expect(shape != page)
            #expect(abs(made.template.regions[shape].area - 40 * 40) < 1, "editor \(editor)")
        }
    }

    /// A chord across a ring of 5,000 strokes cuts both sides of it from the page: the larger
    /// side, a face of thousands of stroke pieces, is walked round whole (review, December 3:
    /// a walk cut short at 2,048 steps took it for the rest of the area, and it stayed with the
    /// page around the ring). Editor 10 cuts the same.
    @Test func aChordAcrossARingOfThousandsOfStrokesCutsBothSides() throws {
        var t = try Self.blank()
        var art = t.lineArt!
        let n = 5000
        func at(_ k: Int) -> SIMD2<Float> {
            let a = 2 * Double.pi * Double(k % n) / Double(n)
            return SIMD2(Float(80 + 50 * cos(a)), Float(60 + 50 * sin(a)))
        }
        for k in 0..<n {
            art.strokes.append(InteriorStroke(
                pointStart: UInt32(art.strokePoints.count), pointCount: 2, layer: LineLayer.outline.rawValue, weight: 255, region: 0))
            art.strokePoints.append(contentsOf: [at(k), at(k + 1)])
        }
        t.lineArt = art
        let line = Edit.draw(points: [SIMD2(40, 30), SIMD2(40, 90)])
        for editor in [11, 10] {
            let made = try TemplateEditor.apply([line], to: t, editor: editor)
            #expect(made.outcomes[0].regionsSplit == 2 && made.template.regions.count == 3, "editor \(editor)")
            let cap = try TemplateEditorTests.region(made.template, 35, 60), rest = try TemplateEditorTests.region(made.template, 100, 60)
            let page = try TemplateEditorTests.region(made.template, 5, 5)
            #expect(Set([cap, rest, page]).count == 3, "editor \(editor)")
        }
    }

    /// A line across a frame of strokes clear of the page's edge cuts both sides of it from the
    /// band outside (a frame drawn on a blank page): the larger side, though more than half the
    /// page, isn't the rest of it, which no face beside the line reaches (review, December 3:
    /// editor 11 took it for the rest, and the frame's right side stayed with the band).
    @Test func aLineAcrossAFrameOfStrokesCutsBothSides() throws {
        for perSide in [4, 40] {
            var t = try Self.blank()
            var art = t.lineArt!
            let corners: [SIMD2<Float>] = [SIMD2(5, 5), SIMD2(155, 5), SIMD2(155, 115), SIMD2(5, 115)]
            for c in 0..<4 {
                let a = corners[c], b = corners[(c + 1) % 4]
                for k in 0..<perSide {
                    art.strokes.append(InteriorStroke(
                        pointStart: UInt32(art.strokePoints.count), pointCount: 2, layer: LineLayer.outline.rawValue, weight: 255,
                        region: 0))
                    art.strokePoints.append(contentsOf: [
                        a + (b - a) * Float(k) / Float(perSide), a + (b - a) * Float(k + 1) / Float(perSide),
                    ])
                }
            }
            t.lineArt = art
            let line = Edit.draw(points: [SIMD2(30, 5), SIMD2(30, 115)])
            for editor in [11, 10] {
                let made = try TemplateEditor.apply([line], to: t, editor: editor)
                #expect(made.outcomes[0].regionsSplit == 2 && made.template.regions.count == 3, "\(perSide) a side, editor \(editor)")
                let left = try TemplateEditorTests.region(made.template, 15, 60), right = try TemplateEditorTests.region(made.template, 90, 60)
                let band = try TemplateEditorTests.region(made.template, 2, 2)
                #expect(Set([left, right, band]).count == 3, "\(perSide) a side, editor \(editor)")
            }
        }
    }

    /// Strokes laid straight into the line art, as traced strokes are, each in the area under its
    /// first segment's middle.
    static func traced(_ t: Template, _ lines: [[SIMD2<Float>]]) -> Template {
        var t = t
        var art = t.lineArt!
        for points in lines {
            let q = points.map(TemplateEditorTests.quantized)
            art.strokes.append(InteriorStroke(
                pointStart: UInt32(art.strokePoints.count), pointCount: UInt32(q.count), layer: LineLayer.outline.rawValue,
                weight: 255, region: UInt32(t.region(at: (q[0] + q[1]) / 2) ?? 0)))
            art.strokePoints.append(contentsOf: q)
        }
        t.lineArt = art
        return t
    }

    /// A shape drawn inside a U whose open side is the canvas edge, where the U's strokes don't
    /// cut the page (a tail and a loop the eraser broke): the shape's outside walk goes round the
    /// shape alone, clear of the outline, and the face it lies in, the U's inside, may be one
    /// the shape's strokes now divide. Editor 11 lays it as editor 10 does, the U's inside its
    /// own area (review, December 3: editor 11 skipped that walk, and the U's inside stayed with
    /// the page around it).
    @Test func aShapeInAWebTheLineDoesNotReachIsCutAsBefore() throws {
        let edits: [Edit] = [
            .draw(points: [SIMD2(0, 40), SIMD2(40, 40), SIMD2(40, 60), SIMD2(41.5, 61), SIMD2(38.5, 61), SIMD2(40, 59.5), SIMD2(40, 80), SIMD2(0, 80)]),
            .eraseLine(at: SIMD2(41.2, 60.85), reach: 0.3),
            .eraseLine(at: SIMD2(39, 61), reach: 0.3),
            .draw(points: [SIMD2(10, 50), SIMD2(30, 50), SIMD2(30, 70), SIMD2(10, 70)], closed: true),
        ]
        var areas: [[Float]] = []
        for editor in [10, 11] {
            let made = try TemplateEditor.apply(edits, to: try Self.blank(), editor: editor)
            areas.append(made.template.regions.map(\.area).sorted(by: >))
            #expect(made.template.validate(minLabelRadius: LabelSizing.minimumRadius).isValid)
        }
        #expect(areas[0] == [17600, 1200, 400] && areas[1] == areas[0])
    }

    /// Lines attached only to a web of strokes clear of the outline, or to one the outline
    /// closes, cut the page as editor 10 cuts it: a shape on an island, a shape inside a diamond
    /// standing on its point, a tail from a frame. A bump on a frame inside a frame is cut as
    /// before; the frames around it may be cut otherwise: inside a frame clear of the outline,
    /// editor 11 walks the face between the frames and cuts the outer frame too, and inside one
    /// the outline closes, it takes that face for the rest of the page and cuts neither frame,
    /// strokes it doesn't bound.
    @Test func linesOnWebsClearOfTheOutlineCutAsBefore() throws {
        let page = try Self.blank()
        func frame(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float) -> [[SIMD2<Float>]] {
            let c: [SIMD2<Float>] = [SIMD2(x0, y0), SIMD2(x1, y0), SIMD2(x1, y1), SIMD2(x0, y1)]
            return (0..<4).map { [c[$0], c[($0 + 1) % 4]] }
        }
        let bump: [SIMD2<Float>] = [SIMD2(50, 50), SIMD2(30, 50), SIMD2(30, 70), SIMD2(50, 70)]
        for outer: Float in [10, 0] {
            let t = Self.traced(page, frame(outer, 10, 150, 110) + frame(50, 40, 110, 80))
            for editor in [10, 11] {
                let made = try TemplateEditor.apply(.draw(points: bump), to: t, editor: editor).template
                let inBump = try TemplateEditorTests.region(made, 40, 60)
                #expect(made.regions[inBump].area == 400, "frame at \(outer), editor \(editor)")
                #expect(try TemplateEditorTests.region(made, 20, 60) != inBump && TemplateEditorTests.region(made, 80, 60) != inBump)
            }
        }
        let cases: [(String, Template, Edit)] = [
            ("shape on an island", Self.traced(page, frame(0, 10, 100, 110) + frame(40, 50, 60, 70)),
             .draw(points: [SIMD2(60, 60), SIMD2(80, 50), SIMD2(80, 70)], closed: true)),
            ("shape in a diamond on its point", Self.traced(page, [
                [SIMD2(80, 0), SIMD2(120, 40)], [SIMD2(120, 40), SIMD2(80, 80)], [SIMD2(80, 80), SIMD2(40, 40)], [SIMD2(40, 40), SIMD2(80, 0)],
            ]), .draw(points: [SIMD2(70, 30), SIMD2(90, 30), SIMD2(90, 50), SIMD2(70, 50)], closed: true)),
            ("tail from a frame", Self.traced(page, frame(16, 10, 150, 110)), .draw(points: [SIMD2(16, 60), SIMD2(5, 60)])),
            ("shape on a frame's outside", Self.traced(page, frame(16, 10, 150, 110)),
             .draw(points: [SIMD2(16, 60), SIMD2(2, 50), SIMD2(2, 70)], closed: true)),
        ]
        for (name, t, line) in cases {
            let ten = try TemplateEditor.apply(line, to: t, editor: 10), eleven = try TemplateEditor.apply(line, to: t, editor: 11)
            let sameMap = eleven.template.regionMap == ten.template.regionMap
            #expect(sameMap, "\(name)")
            #expect(eleven.template.regions.map(\.area) == ten.template.regions.map(\.area), "\(name)")
        }
    }

    /// A line closing a wedge of two strokes, where a frame below the wedge pokes a corner across
    /// its lower stroke: the corner is too small for a number, and cutting it away takes a piece
    /// of that stroke with it, opening the wedge onto the frame. Editor 10 closes the wedge again
    /// round the rest of the frame; editor 11 lays the line again on every stroke of the web, as
    /// 10 does, and cuts the wedge as 10 cuts it (review, December 8: editor 11 had met only the
    /// frame's corner, nothing closed, and the line cut nothing).
    @Test func aWedgeOpenedByACornerCutAwayIsCutAsBefore() throws {
        let t = Self.traced(try Self.blank(), [
            [SIMD2(40, 50), SIMD2(160, 50)], [SIMD2(40, 50), SIMD2(140, 100)],
            [SIMD2(50, 66), SIMD2(74, 66)], [SIMD2(74, 66), SIMD2(74, 90)], [SIMD2(74, 90), SIMD2(50, 90)], [SIMD2(50, 90), SIMD2(50, 66)],
        ])
        let line = Edit.draw(points: [SIMD2(120, 30), SIMD2(120, 95)])
        for editor in [10, 11] {
            let made = try TemplateEditor.apply(line, to: t, editor: editor)
            #expect(made.outcome.regionsSplit == 1, "editor \(editor)")
            #expect(made.template.regions.map(\.area).sorted(by: >) == [17025, 2175], "editor \(editor)")
        }
    }

    /// A line that leaves the canvas is laid as two runs, and each run as its own line (class B,
    /// `TemplateEditor.version`'s history): editor 10, laying the first run on every stroke,
    /// judges again shapes of strokes far from it and may cut them; editor 11 lays the first run
    /// where it reaches and leaves them. The second run then cuts as 10 would cut it on 11's
    /// page, and a line kept on the canvas cuts alike. Two cases the judge found (review, December
    /// 9): a line whose turn lies past the right edge (editor 10 also cuts away a 127 there) and
    /// one past the top (editor 10 cuts five areas there, of 25 to 393, where 11 cuts one of 770).
    @Test func aLineLeavingTheCanvasLaysItsSecondRunAsBefore() throws {
        let page = try Self.blank()
        func frame(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float) -> [SIMD2<Float>] {
            [SIMD2(x0, y0), SIMD2(x1, y0), SIMD2(x1, y1), SIMD2(x0, y1), SIMD2(x0, y0)]
        }
        let cases: [(String, Template, [SIMD2<Float>], [SIMD2<Float>], [Float])] = [
            ("turn past the right edge", Self.traced(page, [
                [SIMD2(87, 1), SIMD2(115, 94)], [SIMD2(115, 94), SIMD2(150, 64)], [SIMD2(97, 119), SIMD2(106, 48)],
                [SIMD2(110, 79), SIMD2(126, 79)], [SIMD2(126, 79), SIMD2(126, 95)],
            ]), [SIMD2(48, 114), SIMD2(165, 104), SIMD2(62, 50)], [SIMD2(48, 114), SIMD2(159, 104.5), SIMD2(159, 100.8), SIMD2(62, 50)], [19125, 40, 19, 14]),
            ("turn past the top", Self.traced(page, [
                [SIMD2(71, 0), SIMD2(69, 58)], [SIMD2(156, 69), SIMD2(112, 65)], frame(91, 24, 103, 37),
                [SIMD2(156, 69), SIMD2(32, 37)], frame(114, 47, 135, 73),
            ]), [SIMD2(23, 23), SIMD2(6, -4), SIMD2(154, 78)], [SIMD2(23, 23), SIMD2(8.6, 0.3), SIMD2(13.3, 0.3), SIMD2(154, 78)], [17485, 907, 770, 36]),
        ]
        for (name, t, line, onCanvas, areas) in cases {
            let first = Edit.draw(points: Array(line[0...1])), second = Edit.draw(points: Array(line[1...2]))
            let laid = try TemplateEditor.apply(first, to: t, editor: 11).template
            let ten = try TemplateEditor.apply(second, to: laid, editor: 10).template
            let eleven = try TemplateEditor.apply(second, to: laid, editor: 11).template
            #expect(eleven.regionMap == ten.regionMap && eleven.regions.map(\.area) == ten.regions.map(\.area), "\(name)")
            #expect(eleven.validate(minLabelRadius: LabelSizing.minimumRadius).isValid, "\(name)")
            let whole = try TemplateEditor.apply(.draw(points: line), to: t, editor: 11).template
            #expect(whole.regionMap == eleven.regionMap, "\(name)")
            #expect(whole.regions.map { $0.area.rounded(.down) }.sorted(by: >) == areas, "\(name)")
            let kept = try [10, 11].map { try TemplateEditor.apply(.draw(points: onCanvas), to: t, editor: $0).template.regionMap }
            #expect(kept[0] == kept[1], "\(name), on the canvas")
        }
    }

    /// Which versions share rules: a trail one laid serves the other (`EditTrail.init(base:resuming:editor:)`).
    @Test func editorsShareRulesOnlyWhereTheyLayAlike() throws {
        #expect(TemplateEditor.sameRules(0, 8) && TemplateEditor.sameRules(7, 8))
        #expect(!TemplateEditor.sameRules(8, 9) && !TemplateEditor.sameRules(9, 10) && !TemplateEditor.sameRules(8, 10))
        #expect(!TemplateEditor.sameRules(10, 11) && TemplateEditor.sameRules(11, TemplateEditor.version))
        let page = try TemplateEditor.blank(
            width: 400, height: 400, photo: RGBAImage(width: 40, height: 40, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        var seven = EditTrail(base: page, editor: 7)
        try seven.move(to: [Edit.draw(points: [SIMD2(0, 200), SIMD2(400, 200)])])
        #expect(EditTrail(base: page, resuming: seven.kept, editor: 8)?.template == seven.template)
        var nine = EditTrail(base: page, editor: 9)
        try nine.move(to: [Edit.draw(points: [SIMD2(0, 200), SIMD2(400, 200)])])
        #expect(EditTrail(base: page, resuming: nine.kept, editor: 10) == nil)
        #expect(EditTrail(base: page, resuming: seven.kept, editor: 9) == nil)
        #expect(EditTrail(base: page, resuming: nine.kept, editor: 8) == nil)
    }

    /// The open-line rule is the Pen's alone: Bend Line pulling a drawn line into a band with room
    /// only for a detail area's number lays as every editor before 9 laid it.
    @Test func aBendIntoAThinBandLaysAsBefore() throws {
        let page = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let box = Edit.draw(points: [SIMD2(200, 200), SIMD2(1400, 200), SIMD2(1400, 1400), SIMD2(200, 1400)], closed: true)
        // A stripe with room for a usual number (2.5), bent toward the box's top: what it cuts
        // has room only for a detail area's.
        let stripe = Edit.draw(points: [SIMD2(150, 205), SIMD2(1450, 205)])
        let bend = Edit.reshape(from: SIMD2(800, 205), to: SIMD2(800, 201), target: .ink)
        let old = try TemplateEditor.apply([box, stripe, bend], to: page, editor: 8)
        let new = try TemplateEditor.apply([box, stripe, bend], to: page)
        #expect(new.outcomes[1].regionsSplit == 1 && new.outcomes[2].declined == nil)
        #expect(new.outcomes[2].regionsSplit == 1 && new.outcomes[2].detailAreas == 1 && new.outcomes[2].tooSmall.isEmpty)
        #expect(new.template == old.template)
    }

    /// An area already a detail area (a shape the painter filled) is divided by an open line as it
    /// always was, even into a band with room only for a detail area's number.
    @Test func anOpenLineDividesADetailAreaAsBefore() throws {
        let page = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let box = Edit.draw(points: [SIMD2(200, 200), SIMD2(1400, 200), SIMD2(1400, 1400), SIMD2(200, 1400)], closed: true)
        let stripe = Edit.draw(points: [SIMD2(150, 230), SIMD2(1450, 230)])
        let striped = try TemplateEditor.apply([box, stripe], to: page).template
        let fill = Edit.fill(at: SIMD2(800, 215), color: Self.paint(of: try TemplateEditorTests.region(striped, 800, 215), in: striped))
        let (filled, filling) = try TemplateEditorTests.apply(fill, to: striped)
        try #require(filling.fills == 1 && filled.isDetailRegion(try TemplateEditorTests.region(filled, 800, 215)))
        let band = Edit.draw(points: [SIMD2(150, 203), SIMD2(1450, 203)])
        let (cut, outcome) = try TemplateEditorTests.apply(band, to: filled)
        #expect(outcome.regionsSplit == 1 && outcome.tooSmall.isEmpty && cut.regions.count == filled.regions.count + 1)
        let old = try TemplateEditor.apply(band, to: filled, editor: 8)
        #expect(old.template == cut)
    }

    /// A thin piece that isn't a figure's sliver is cut as ever: on a page from scratch, a stripe
    /// 10 units high that a second line closes off against the first is an area, and a Cell Edge
    /// across it divides it (the branch's review, November 5: the sliver rule once declined both).
    @Test func aThinStripeAndACellEdgeAcrossItAreCut() throws {
        var t = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        t = try TemplateEditorTests.apply(.draw(points: [SIMD2(0, 800), SIMD2(1600, 800)], closed: false), to: t).0
        let (striped, stripe) = try TemplateEditorTests.apply(.draw(points: [SIMD2(0, 810), SIMD2(1600, 810)], closed: false), to: t)
        #expect(stripe.regionsSplit == 1 && striped.regions.count == 3)
        let (divided, edge) = try TemplateEditorTests.apply(.cellEdge(points: [SIMD2(800, 795), SIMD2(800, 815)], closed: false), to: striped)
        #expect(edge.regionsSplit == 1 && divided.regions.count == 4)
        expectValid(divided)
    }

    /// No paint is left without an area (editor version 2): a fill of the loop's area, or an
    /// eraser or Line Eraser opening it into the area around, takes the last area of the loop's
    /// paint, which leaves the palette, so the painting's numbers skip none.
    @Test func aPaintLeftWithNoAreaLeavesThePalette() throws {
        let t = try Self.blank()
        let loop: [SIMD2<Float>] = [SIMD2(105, 45), SIMD2(135, 45), SIMD2(135, 75), SIMD2(105, 75)]
        let (cut, _) = try TemplateEditorTests.apply(TemplateEditor.painted(.draw(points: loop, closed: true), on: t, photo: Self.photo()), to: t)
        let inside = try TemplateEditorTests.region(cut, 120, 60), around = try TemplateEditorTests.region(cut, 20, 20)
        try #require(cut.palette.count == 2 && cut.regions[inside].colorIndex != cut.regions[around].colorIndex)
        let aroundPaint = Self.paint(of: around, in: cut)

        // Make Cell in the loop with the color around it: the loop's paint goes, both areas one paint.
        let (filled, fill) = try TemplateEditorTests.apply(.fill(at: SIMD2(120, 60), color: aroundPaint), to: cut)
        #expect(fill.fills == 1 && fill.paintsAdded == 0 && fill.paintsMerged == 1)
        #expect(filled.palette.map(\.oklab) == [aroundPaint] && filled.regions.allSatisfy { $0.colorIndex == 0 })
        expectValid(filled)

        // The eraser and the Line Eraser across the loop: the area around keeps its paint, the
        // loop's leaves.
        for edit in [Edit.erase(path: [SIMD2(100, 60), SIMD2(140, 60)], radius: 3), .eraseLine(at: SIMD2(120, 45))] {
            let (opened, outcome) = try TemplateEditorTests.apply(edit, to: cut)
            #expect(outcome.regionsMerged == 1 && outcome.paintsMerged == 1, "\(edit)")
            #expect(opened.regions.count == 1 && opened.palette.map(\.oklab) == [aroundPaint], "\(edit)")
            expectValid(opened)
        }
    }

    /// The other tools work on a blank too: a fill makes the area a detail area (the photo's
    /// paint, left with no area, leaving the palette), a look recolors its paint, and the erasers
    /// find no ink to take out.
    @Test func aFillAndALookApplyAndTheErasersFindNothing() throws {
        let t = try Self.blank()
        let green = SIMD3<Float>(0.6, -0.15, 0.1)
        let (filled, fill) = try TemplateEditorTests.apply(.fill(at: SIMD2(40, 60), color: green), to: t)
        #expect(fill.fills == 1 && fill.paintsAdded == 1 && fill.paintsMerged == 1)
        #expect(filled.detailRegions == [0] && filled.palette.count == 1 && filled.regions[0].colorIndex == 0)
        #expect(ColorScience.distance(Self.paint(of: 0, in: filled), green) < 1e-6)
        let (looked, look) = try TemplateEditorTests.apply(TemplateEditor.look(.moonlit, strength: 1, on: t), to: t)
        #expect(look.changed && look.paintsChanged == 1 && looked.palette != t.palette && looked.regions == t.regions)

        let rub = [SIMD2<Float>(0, 0), SIMD2(160, 120), SIMD2(0, 120), SIMD2(160, 0)]
        for edit in [Edit.erase(path: rub, radius: 20), .eraseLine(at: SIMD2(80, 0)), .eraseLine(at: SIMD2(80, 60))] {
            let (u, outcome) = try TemplateEditor.apply(edit, to: t)
            #expect(!outcome.changed && outcome.declined == nil && u == t, "\(edit)")
        }
    }

    /// A canvas too thin for the usual number is a detail area; one too thin for any number, or
    /// with no size, is no blank.
    @Test func aThinCanvasIsADetailAreaAndOneThinnerIsNone() throws {
        let photo = Self.photo()
        let thin = try TemplateEditor.blank(width: 40, height: 3, photo: photo, colorSpace: .sRGB)
        expectValid(thin)
        #expect(thin.detailRegions == [0])
        for (w, h) in [(40, 2), (0, 10), (10, -1), (Lattice.maximumCanvas + 1, 10)] {
            #expect(throws: TemplateEditor.Failure.self, "\(w) × \(h)") {
                try TemplateEditor.blank(width: w, height: h, photo: photo, colorSpace: .sRGB)
            }
        }
    }
}
