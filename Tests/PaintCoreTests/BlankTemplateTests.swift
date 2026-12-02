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
    /// line) closes a band whose number would be a detail area's, too small to see at the
    /// picture's size: it is not cut off, the line stays as ink and the edit says the shape was
    /// too small (editor version 9; before, a detail area). A band with room for a usual number
    /// is cut, and so is a closed figure as thin, drawn whole: a shape the painter drew.
    @Test func aBandAnOpenLineClosesWithRoomOnlyForADetailNumberStaysWithItsShape() throws {
        var t = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let box: [SIMD2<Float>] = [SIMD2(200, 200), SIMD2(1400, 200), SIMD2(1400, 1400), SIMD2(200, 1400)]
        t = try TemplateEditorTests.apply(.draw(points: box, closed: true), to: t).0
        try #require(t.regions.count == 2)
        // 3 units below the box's top: room 1.5, under a 1-digit number's 2.12, over a detail's.
        let (banded, band) = try TemplateEditorTests.apply(.draw(points: [SIMD2(150, 203), SIMD2(1450, 203)]), to: t)
        #expect(band.regionsSplit == 0 && band.detailAreas == 0 && !band.tooSmall.isEmpty)
        #expect(banded.regions.count == 2 && banded.detailRegions.isEmpty && band.strokes > 0)
        #expect(try TemplateEditorTests.region(banded, 800, 201.5) == TemplateEditorTests.region(banded, 800, 800))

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

    /// A list an earlier editor began lays by the rules it was made with
    /// (`TemplateEditor.openSliverVersion`), the edits added to it too: the band an open line closed
    /// is still a detail area and a fill 0.03 off a paint still adds one, so a painting refined
    /// before is made again as it was. A list begun with editor 9 gets the new rules.
    @Test func aListAnEarlierEditorBeganLaysByItsRules() throws {
        let earlier = TemplateEditor.openSliverVersion - 1
        let page = try TemplateEditor.blank(
            width: 1600, height: 1600, photo: RGBAImage(width: 160, height: 160, fill: SIMD4(255, 255, 255, 255)), colorSpace: .sRGB)
        let box = Edit.draw(points: [SIMD2(200, 200), SIMD2(1400, 200), SIMD2(1400, 1400), SIMD2(200, 1400)], closed: true)
        let band = Edit.draw(points: [SIMD2(150, 203), SIMD2(1450, 203)])
        let old = try TemplateEditor.apply([box, band], to: page, editor: earlier)
        #expect(old.outcomes[1].regionsSplit == 1 && old.template.regions.count == 3 && old.template.detailRegions.count == 1)
        let new = try TemplateEditor.apply([box, band], to: page)
        #expect(new.outcomes[1].regionsSplit == 0 && new.template.regions.count == 2 && new.template.detailRegions.isEmpty)
        // A trail of the earlier editor: what it lays (as a reopened painting's) and what is added.
        var trail = EditTrail(base: page, editor: earlier)
        try trail.move(to: [box])
        #expect(trail.add(band) == .made(tooSmall: false) && trail.template == old.template)

        let t = try Self.blank()
        let split = TemplateEditor.painted(.draw(points: [SIMD2(80, -6), SIMD2(80, 126)]), on: t, photo: Self.photo())
        let loop = Edit.draw(points: [SIMD2(10, 30), SIMD2(50, 30), SIMD2(50, 90), SIMD2(10, 90)], closed: true)
        let looped = try TemplateEditor.apply([split, loop], to: t).template
        let red = Self.paint(of: try TemplateEditorTests.region(looped, 30, 60), in: looped)
        let fill = Edit.fill(at: SIMD2(30, 60), color: red + SIMD3(0.03, 0, 0))
        let oldFill = try TemplateEditor.apply([split, loop, fill], to: t, editor: earlier)
        #expect(oldFill.outcomes[2].fills == 1 && oldFill.outcomes[2].paintsAdded == 1)
        let newFill = try TemplateEditor.apply([split, loop, fill], to: t)
        #expect(newFill.outcomes[2].fills == 1 && newFill.outcomes[2].paintsAdded == 0)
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
        let old = try TemplateEditor.apply([box, stripe, bend], to: page, editor: TemplateEditor.openSliverVersion - 1)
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
        let old = try TemplateEditor.apply(band, to: filled, editor: TemplateEditor.openSliverVersion - 1)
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
