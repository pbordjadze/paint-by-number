import Foundation
import Testing
@testable import PaintCore

/// What Refine makes of a gesture (`RefineGestures`), as the app's screen and `pbn refine` both
/// make it: on the editor's scene (`TemplateEditorTests`, 192 × 144 canvas units) shown 960 points
/// wide, 5 points to a unit.
struct RefineGesturesTests {
    static let scene = TemplateEditorTests.scene
    static let screen = RefineScreen(
        canvas: CGSize(width: 192, height: 144), picture: CGSize(width: 960, height: 720), view: CGSize(width: 1000, height: 800),
        lineWidth: 1.5)
    static var lines: SnapLines {
        RefineGestures.snapLines(drawing: RefineGestures.drawingLines(of: scene), canvas: screen.canvas, pending: [])
    }

    /// Picture points of canvas units.
    static func p(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2(x / 192, y / 144) }

    @Test func theDrawingIsItsDrawnEdgesAndStrokes() {
        let t = Self.scene, art = t.lineArt!
        let drawn = t.edges.indices.filter { t.edges[$0].right != BoundaryEdge.outside && art.edgeLayers[$0] < LineLayer.color.rawValue }
        let strokes = art.strokes.filter { $0.layer < LineLayer.color.rawValue }
        #expect(RefineGestures.drawingLines(of: t).count == drawn.count + strokes.count)
    }

    /// Every layer before `color` is drawn; `color` and any layer past it (a newer app's) are not.
    @Test func theDrawnLayersAreThoseBeforeColor() {
        #expect([LineLayer.outline, .detail, .texture].allSatisfy { LineLayer.isDrawn($0.rawValue) })
        #expect(!LineLayer.isDrawn(LineLayer.color.rawValue) && !LineLayer.isDrawn(4) && !LineLayer.isDrawn(255))
    }

    /// Samples closer than a point on screen to the last kept add nothing, the lift's too.
    @Test func aTraceKeepsSamplesAPointApart() {
        let samples = (0...10).map { SIMD2(Float($0) * 0.0005, 0.5) }  // 0.48 points apart
        let kept = RefineGestures.trace(samples, on: Self.screen)
        #expect(kept == [0, 3, 6, 9].map { samples[$0] }, "every third is a point on; the lift, half a point on, adds nothing")
        let lifted = RefineGestures.trace(samples + [SIMD2(0.0065, 0.5)], on: Self.screen)
        #expect(lifted.last == SIMD2(0.0065, 0.5), "a lift a point on is kept")
    }

    /// A line whose lift slips back under a point makes no hook at its end: the line laid ends
    /// where its last sample a point on was, and the editor takes it.
    @Test func aLiftThatSlipsBackMakesNoHook() throws {
        var samples = (0...20).map { Self.p(30 + Float($0) * 2, 40) }
        samples.append(Self.p(30 + 40 - 0.15, 40.05))  // under a point back from the end
        let kept = RefineGestures.trace(samples, on: Self.screen)
        #expect(kept.last == samples[20])
        let edit = try #require(RefineGestures.pen(kept, on: Self.screen, snapping: nil))
        let laid = try TemplateEditor.apply(edit, to: Self.scene)
        #expect(laid.outcome.declined == nil)
    }

    /// A pen line whose end comes within a fingertip of a line ends on it; one shorter than a
    /// fingertip's slip is no line.
    @Test func thePenEndsOnTheLineItTouches() throws {
        // The horizon runs at y ≈ 72 left of the disc; a line from the sky down to 0.2 above it.
        let samples = (0...20).map { Self.p(20 + Float($0) * 0.1, 50 + Float($0) * 1.09) }
        let edit = try #require(RefineGestures.pen(RefineGestures.trace(samples, on: Self.screen), on: Self.screen, snapping: Self.lines))
        guard case .draw(let points, false, nil, true) = edit else { Issue.record("\(edit)"); return }
        let end = try #require(points.last)
        #expect(abs(end.y - 72) < 1 && abs(points[0].y - 50) < 1e-3, "\(points)")
        #expect(RefineGestures.pen([Self.p(20, 50), Self.p(21, 51)], on: Self.screen, snapping: Self.lines) == nil)
        let laid = try TemplateEditor.apply(edit, to: Self.scene)
        #expect(laid.outcome.joins >= 1 && laid.outcome.declined == nil)
    }

    /// An end within a fingertip's slip of a line, 8 points short of it, ends on it
    /// (`snapReach`); one 14 points short stays where it was drawn.
    @Test func thePenJoinsALineWithinAFingertip() throws {
        let frame = RefineGestures.snapLines(
            drawing: [], canvas: Self.screen.canvas, pending: [(.draw(points: [SIMD2(10, 100), SIMD2(180, 100)]), nil)])
        func end(short points: Float) throws -> SIMD2<Float>? {
            let samples = (0...20).map { Self.p(50, 60 + Float($0) * (40 - points / 5) / 20) }
            let edit = try #require(RefineGestures.pen(RefineGestures.trace(samples, on: Self.screen), on: Self.screen, snapping: frame))
            guard case .draw(let line, false, nil, true) = edit else { return nil }
            return line.last
        }
        #expect(try end(short: 8).map { abs($0.y - 100) < 1e-3 } == true)
        #expect(try end(short: 14).map { abs($0.y - 97.2) < 0.1 } == true)
    }

    /// The Pen's smoothing at 0 leaves its line as it was. At 1 a wobble of 1 to 4 points across a
    /// long stroke hardly reaches the line (`steadyString`): it strays under a point from the
    /// stroke's line where at 0 it strays over two, on a tenth of the points, from the same start
    /// to the same end. The line shown while the finger moves (`steadied`) is steadied alike.
    @Test func thePensSmoothingSteadiesItsLine() throws {
        let joining = RefineGestures.trace((0...20).map { Self.p(20 + Float($0) * 0.1, 50 + Float($0) * 1.09) }, on: Self.screen)
        #expect(RefineGestures.pen(joining, on: Self.screen, snapping: Self.lines, smoothing: 0)
            == RefineGestures.pen(joining, on: Self.screen, snapping: Self.lines))

        var rng = SplitMix64(seed: 143)
        let samples = RefineGestures.trace((0...375).map { k -> SIMD2<Float> in
            let wobble = 0.2 + 0.6 * rng.nextFloat()  // canvas units, 5 points each
            return Self.p(20 + 0.4 * Float(k), k == 0 ? 30 : 30 + (k % 2 == 0 ? wobble : -wobble))
        }, on: Self.screen)
        #expect(RefineGestures.pen(samples, on: Self.screen, snapping: nil, smoothing: 0)
            == RefineGestures.pen(samples, on: Self.screen, snapping: nil))
        func line(_ smoothing: CGFloat) throws -> [SIMD2<Float>] {
            let edit = try #require(RefineGestures.pen(samples, on: Self.screen, snapping: nil, smoothing: smoothing))
            guard case .draw(let points, false, nil, true) = edit else { Issue.record("\(edit)"); return [] }
            return points
        }
        /// How far a line strays from y = 30 between its ends (the last string's catch-up left out).
        func strays(_ points: [SIMD2<Float>]) -> Float { points.filter { $0.x > 25 && $0.x < 160 }.map { abs($0.y - 30) }.max() ?? 0 }
        let shaky = try line(0), steady = try line(1)
        #expect(strays(steady) < 0.2 && strays(shaky) > 0.4, "\(strays(steady)) and \(strays(shaky)) units")
        #expect(steady.count * 10 < shaky.count)
        let start = SIMD2<Float>(20, 30), end = SIMD2(samples[samples.count - 1].x * 192, samples[samples.count - 1].y * 144)
        #expect(simdLength(steady[0] - start) < 1e-3 && simdLength(steady[steady.count - 1] - end) < 1e-3)
        #expect(try line(3) == steady, "smoothing tops out at 1")

        #expect(RefineGestures.steadied(samples, smoothing: 0, on: Self.screen) == samples)
        let live = RefineGestures.steadied(samples, smoothing: 1, on: Self.screen)
        #expect(live.first == samples.first && live.last == samples.last && live.count < samples.count)
        #expect(live.dropFirst().dropLast().allSatisfy { abs($0.y * 144 - 30) < 0.2 })
    }

    /// The Color Splitter's stroke is the Pen's line, as a split.
    @Test func theSplitterIsThePensLineAsASplit() throws {
        let samples = RefineGestures.trace((0...20).map { Self.p(20 + Float($0) * 0.1, 50 + Float($0) * 1.09) }, on: Self.screen)
        let pen = try #require(RefineGestures.pen(samples, on: Self.screen, snapping: Self.lines))
        let split = try #require(RefineGestures.splitter(samples, on: Self.screen, snapping: Self.lines))
        guard case .draw(let line, false, nil, true) = pen else { Issue.record("\(pen)"); return }
        #expect(split == .split(points: line))
        #expect(RefineGestures.splitter([Self.p(20, 50), Self.p(21, 51)], on: Self.screen, snapping: Self.lines) == nil)
    }

    /// The Cell Edge's stroke is the Pen's line, as a cell edge.
    @Test func theCellEdgeIsThePensLineAsACellEdge() throws {
        let samples = RefineGestures.trace((0...20).map { Self.p(20 + Float($0) * 0.1, 50 + Float($0) * 1.09) }, on: Self.screen)
        let pen = try #require(RefineGestures.pen(samples, on: Self.screen, snapping: Self.lines))
        let edge = try #require(RefineGestures.cellEdge(samples, on: Self.screen, snapping: Self.lines))
        guard case .draw(let line, false, nil, true) = pen else { Issue.record("\(pen)"); return }
        #expect(edge == .cellEdge(points: line))
        #expect(RefineGestures.cellEdge([Self.p(20, 50), Self.p(21, 51)], on: Self.screen, snapping: Self.lines) == nil)
    }

    /// Shapes: a rectangle is a closed line through its corners, an oval closed too, a curve takes
    /// its ends from one drag and its bend from the next; one too small to draw is none.
    @Test func shapesMakeTheirLines() throws {
        let rect = try #require(RefineGestures.shape(.rectangle, from: Self.p(90, 12), to: Self.p(112, 28), on: Self.screen, snapping: Self.lines))
        guard case .draw(let corners, true, nil, true) = rect else { Issue.record("\(rect)"); return }
        // Its four corners, with points along its longer sides (`longestSegment`).
        #expect(corners.count >= 4 && corners.contains { abs($0.x - 112) < 1e-3 && abs($0.y - 28) < 1e-3 })
        #expect(corners.allSatisfy { abs($0.x - 90) < 1e-3 || abs($0.x - 112) < 1e-3 || abs($0.y - 12) < 1e-3 || abs($0.y - 28) < 1e-3 })
        let oval = try #require(RefineGestures.shape(.oval, from: Self.p(90, 12), to: Self.p(112, 28), on: Self.screen, snapping: nil))
        guard case .draw(let ring, true, nil, true) = oval else { Issue.record("\(oval)"); return }
        #expect(ring.count >= 16 && ring.first != ring.last)
        #expect(RefineGestures.shape(.rectangle, from: Self.p(90, 12), to: Self.p(91, 30), on: Self.screen, snapping: nil) == nil)

        let ends = try #require(RefineGestures.curveEnds(from: Self.p(80, 20), to: Self.p(120, 20), on: Self.screen, snapping: Self.lines))
        let bent = try #require(RefineGestures.shape(.curve, from: Self.p(100, 10), to: Self.p(100, 10), curve: ends, on: Self.screen, snapping: nil))
        guard case .draw(let curve, false, nil, true) = bent else { Issue.record("\(bent)"); return }
        #expect(curve.contains { simdLength($0 - SIMD2(100, 10)) < 0.5 })
        guard case .draw(let straight, false, nil, true)? = RefineGestures.straightCurve(from: ends.from, to: ends.to, on: Self.screen) else {
            Issue.record("no straight curve"); return
        }
        #expect(straight.first == SIMD2(80, 20) && straight.last == SIMD2(120, 20) && straight.allSatisfy { $0.y == 20 })
    }

    /// A closed shape may be far smaller than a line may be short (`smallestShape`): an oval two
    /// canvas units across, the dot of an i, is drawn and laid, its ink staying though no number
    /// fits inside; a line as short is none.
    @Test func anOvalCanBeADot() throws {
        let dot = try #require(RefineGestures.shape(.oval, from: Self.p(100, 20), to: Self.p(102, 22), on: Self.screen, snapping: nil))
        guard case .draw(let ring, true, nil, true) = dot else { Issue.record("\(dot)"); return }
        #expect(ring.count >= 16 && ring.allSatisfy { simdLength($0 - SIMD2(101, 21)) < 1.01 })
        let laid = try TemplateEditor.apply(dot, to: Self.scene)
        #expect(laid.outcome.declined == nil, "\(laid.outcome)")
        #expect(RefineGestures.shape(.line, from: Self.p(100, 20), to: Self.p(102, 22), on: Self.screen, snapping: nil) == nil)
    }

    /// A polygon and a star are drawn as closed lines across the drag's box; too small, none.
    @Test func polygonsAndStarsAreClosedLines() throws {
        for shape in [RefineShape.polygon, .star] {
            let edit = try #require(RefineGestures.shape(shape, from: Self.p(90, 12), to: Self.p(112, 28), on: Self.screen, snapping: nil))
            guard case .draw(let ring, true, nil, true) = edit else { Issue.record("\(edit)"); return }
            #expect(ring.count == (shape == .polygon ? 6 : 10) && ring.first != ring.last)
            #expect(abs(ring.map(\.x).min()! - 90) < 1e-3 && abs(ring.map(\.y).max()! - 28) < 1e-3)
            let laid = try TemplateEditor.apply(edit, to: Self.scene)
            #expect(laid.outcome.declined == nil && laid.outcome.regionsSplit == 1)
            #expect(RefineGestures.shape(shape, from: Self.p(90, 12), to: Self.p(91, 30), on: Self.screen, snapping: nil) == nil)
        }
    }

    /// The eraser reaches a thirtieth of the view's short side, between 10 and 20 points.
    @Test func theEraserReachesItsSizeOnScreen() throws {
        #expect(abs(Self.screen.eraserRadius - 20 / 960) < 1e-6)
        let edit = try #require(RefineGestures.eraser([Self.p(50, 72)], on: Self.screen))
        guard case .erase(let path, let radius) = edit else { Issue.record("\(edit)"); return }
        #expect(path == [SIMD2(50, 72)] && abs(radius - 4) < 1e-4, "20 points at 5 to a unit")
    }

    /// An eraser given its Size reaches that many points on screen: size / the picture's long
    /// side × the canvas's, half as far on the canvas zoomed in twice. Without one it reaches as
    /// it always has.
    @Test func theEraserReachesTheSizeItIsGiven() throws {
        let dab = [Self.p(50, 72)]
        #expect(RefineGestures.eraser(dab, on: Self.screen, size: nil) == RefineGestures.eraser(dab, on: Self.screen))
        #expect(abs(Self.screen.eraserRadius(size: 30) - 30 / 960) < 1e-7)
        let edit = try #require(RefineGestures.eraser(dab, on: Self.screen, size: 30))
        guard case .erase(let path, let radius) = edit else { Issue.record("\(edit)"); return }
        #expect(path == [SIMD2(50, 72)] && abs(radius - 30 / 960 * 192) < 1e-4, "30 points at 5 to a unit")
        var zoomed = Self.screen
        zoomed.picture = CGSize(width: 1920, height: 1440)
        guard case .erase(_, let finer)? = RefineGestures.eraser(dab, on: zoomed, size: 30) else { Issue.record("no erase"); return }
        #expect(abs(finer - 3) < 1e-4, "30 points at 10 to a unit")
    }

    /// A tap of the Line Eraser beside a line takes it out from junction to junction, within a
    /// finger's reach (16 points, 3.2 units); farther off it takes nothing.
    @Test func theSmartEraserTakesTheLineUnderATap() throws {
        let chains = LineChains(lines: RefineGestures.drawingLines(of: Self.scene))
        let erased = try #require(RefineGestures.lineEraser(at: Self.p(60, 101), on: Self.screen, chains: chains))
        guard case .eraseLine(let at, let reach) = erased.edit else { Issue.record("\(erased.edit)"); return }
        #expect(at == SIMD2(60, 101) && abs(reach - 3.2) < 1e-4 && erased.chain.count >= 2)
        #expect(RefineGestures.lineEraser(at: Self.p(100, 30), on: Self.screen, chains: chains) == nil)
    }

    /// A drag of Bend Line or Move Edge moves the line within a finger's reach (16 points, 3.2
    /// units) of where it started to where it ended; a drag under a point on screen is none.
    @Test func aReshapeDragMovesTheLineUnderIt() throws {
        let edit = try #require(RefineGestures.reshape(from: Self.p(104, 74), to: Self.p(104, 62), on: Self.screen))
        guard case .reshape(let from, let to, let reach, let target) = edit else { Issue.record("\(edit)"); return }
        #expect(abs(from.y - 74) < 1e-3 && abs(to.y - 62) < 1e-3 && abs(reach - 3.2) < 1e-4 && target == .any)
        let laid = try TemplateEditor.apply(edit, to: Self.scene)
        #expect(laid.outcome.reshaped == 1 && laid.outcome.declined == nil)
        #expect(RefineGestures.reshape(from: Self.p(104, 74), to: Self.p(104.1, 74), on: Self.screen) == nil)
    }

    /// Bend Line's drag grabs ink alone and Move Edge's boundaries alone: the target goes into the
    /// edit as given, and the ground's detail stroke under the drag is nothing to Move Edge.
    @Test func aReshapeDragCarriesItsTarget() throws {
        for target in [TemplateEditor.ReshapeTarget.ink, .edge] {
            let edit = try #require(RefineGestures.reshape(from: Self.p(104, 74), to: Self.p(104, 62), on: Self.screen, target: target))
            guard case .reshape(_, _, let reach, let sent) = edit else { Issue.record("\(edit)"); return }
            #expect(sent == target && abs(reach - 3.2) < 1e-4)
            #expect(try TemplateEditor.apply(edit, to: Self.scene).outcome.reshaped == 1, "the horizon is inked and a boundary")
        }
        let onStroke = try #require(RefineGestures.reshape(from: Self.p(96, 120.3), to: Self.p(96, 126), on: Self.screen, target: .edge))
        #expect(try TemplateEditor.apply(onStroke, to: Self.scene).outcome.declined != nil)
        let inked = try #require(RefineGestures.reshape(from: Self.p(96, 120.3), to: Self.p(96, 126), on: Self.screen, target: .ink))
        #expect(try TemplateEditor.apply(inked, to: Self.scene).outcome.reshaped == 1)
    }

    /// A drag of Move Number moves the number under its start to where it ended, in canvas units,
    /// grabbing it within a finger's reach on screen.
    @Test func aMoveNumberDragMovesTheNumber() throws {
        let sky = try #require(Self.scene.region(at: SIMD2(104, 30)))
        let label = try #require(Self.scene.labels(ofRegion: sky).first)
        let start = SIMD2(label.position.x / 192, label.position.y / 144)
        let edit = try #require(RefineGestures.moveLabel(from: start, to: Self.p(30, 30), on: Self.screen))
        guard case .moveLabel(let from, let to, let reach) = edit else { Issue.record("\(edit)"); return }
        #expect(simdLength(from - label.position) < 1e-3 && simdLength(to - SIMD2(30, 30)) < 1e-3)
        #expect(abs(reach - 3.2) < 1e-4, "a finger's reach, 16 points at 5 to a unit")
        let laid = try TemplateEditor.apply(edit, to: Self.scene)
        #expect(laid.outcome.labelsMoved == 1 && laid.outcome.declined == nil)
        #expect(RefineGestures.moveLabel(from: start, to: start + SIMD2(0.0001, 0), on: Self.screen) == nil)
    }

    /// The lines a pen may meet follow the edits sent: a line drawn is one, an erased stretch is
    /// none.
    @Test func snapLinesFollowThePendingEdits() {
        let drawn = TemplateEditor.Edit.draw(points: [SIMD2(100, 10), SIMD2(100, 40)])
        let withLine = RefineGestures.snapLines(drawing: [], canvas: Self.screen.canvas, pending: [(drawn, nil)])
        #expect(withLine.nearestPoint(to: CGPoint(x: 101, y: 20), within: 2) != nil)
        let erased = RefineGestures.snapLines(
            drawing: [], canvas: Self.screen.canvas, pending: [(drawn, nil), (.erase(path: [SIMD2(100, 20)], radius: 5), nil)])
        #expect(erased.nearestPoint(to: CGPoint(x: 101, y: 20), within: 2) == nil)
    }

    /// The picture's edge is a line a pen's end may meet, as the editor's frame is ink: a horizon
    /// drawn from 7.5 points inside one edge to as far inside the other, on a Blank, cuts it in
    /// two (QA, November 3: one stopped a point short of an edge and cut nothing off). An eraser
    /// never takes the edge.
    @Test func thePictureEdgeIsALineToMeet() throws {
        let blank = try TemplateEditor.blank(
            width: 192, height: 144, photo: RGBAImage(width: 192, height: 144, fill: SIMD4(200, 190, 170, 255)), colorSpace: .sRGB)
        let edges = RefineGestures.snapLines(
            drawing: RefineGestures.drawingLines(of: blank), canvas: Self.screen.canvas, pending: [(.erase(path: [SIMD2(0, 72)], radius: 5), nil)])
        let samples = (0...40).map { Self.p(1.5 + Float($0) * 189 / 40, 72) }
        let edit = try #require(RefineGestures.pen(RefineGestures.trace(samples, on: Self.screen), on: Self.screen, snapping: edges))
        guard case .draw(let points, false, nil, true) = edit else { Issue.record("\(edit)"); return }
        #expect(points.first.map { abs($0.x) < 1e-3 } == true && points.last.map { abs($0.x - 192) < 1e-3 } == true, "\(points)")
        let laid = try TemplateEditor.apply(edit, to: blank)
        #expect(laid.outcome.regionsSplit == 1 && laid.template.regions.count == 2)
        // Beside the edge, a stroke along it and a loop near it stay as drawn: nothing pulls them
        // onto it sideways.
        let along = (0...40).map { CGPoint(x: 20 + CGFloat($0) * 4, y: 0.8) }
        #expect(PenAssist.joined(along, to: edges, reach: 2, straight: false) == along)
        let loop = (0...60).map { k -> CGPoint in
            let a = -CGFloat.pi / 2 + CGFloat(k) / 60 * 1.99 * .pi
            return CGPoint(x: 96 + 30 * cos(a), y: 30.8 + 30 * sin(a))
        }
        let closed = PenAssist.joined(loop, to: edges, reach: 2, straight: false)
        #expect(closed.first == loop[0] && Self.nearlyEqual(closed.last, loop[0]))
    }

    /// Heading straight at the picture's edge, an end meets it from twice as far as any other
    /// line: a horizon drawn edge to edge that stopped a fingertip short left sky and sea one area
    /// (QA, November 5). Heading at a line inside the picture from as far, it stays as drawn, and
    /// so does an end twice as far again from the edge.
    @Test func anEndHeadingAtThePictureEdgeMeetsItFromFarther() throws {
        let canvas = CGSize(width: 192, height: 144)
        let wall = [CGPoint(x: 150, y: 0), CGPoint(x: 150, y: 144)]
        let frameOnly = SnapLines([], frame: CGRect(origin: .zero, size: canvas))
        let withWall = SnapLines([wall], frame: CGRect(origin: .zero, size: canvas))
        func line(to x: CGFloat) -> [CGPoint] { [CGPoint(x: 0, y: 72), CGPoint(x: x, y: 72)] }
        let reach: CGFloat = 10
        #expect(PenAssist.joined(line(to: 177), to: frameOnly, reach: reach, straight: true).last == CGPoint(x: 192, y: 72))
        #expect(PenAssist.joined(line(to: 155), to: frameOnly, reach: reach, straight: true) == line(to: 155))
        #expect(PenAssist.joined(line(to: 135), to: withWall, reach: reach, straight: true) == line(to: 135))
    }

    static func nearlyEqual(_ p: CGPoint?, _ q: CGPoint) -> Bool { p.map { PenPath.distance($0, q) < 1e-6 } ?? false }

    /// Long straight lines on a large Blank are laid, however many: a line's long segments are
    /// sent as points a few units apart, so checking the template doesn't run out of work. As one
    /// segment, a long diagonal charged the check for every grid cell its box covers, and on a
    /// Blank, whose budget its few points set, the third such line (a sailboat's second sail)
    /// was declined, "That line couldn't be drawn there" (QA, November 3).
    @Test func longStraightLinesOnABigBlankAreLaid() throws {
        var t = try TemplateEditor.blank(
            width: 2100, height: 1430, photo: RGBAImage(width: 210, height: 143, fill: SIMD4(135, 135, 120, 255)), colorSpace: .sRGB)
        let screen = RefineScreen(
            canvas: CGSize(width: 2100, height: 1430), picture: CGSize(width: 378, height: 257.4), view: CGSize(width: 378, height: 257.4),
            lineWidth: 1.5)
        let lines: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 2, y: 184), CGPoint(x: 376, y: 184)), (CGPoint(x: 108, y: 154), CGPoint(x: 288, y: 154)),
            (CGPoint(x: 198, y: 154), CGPoint(x: 198, y: 32)), (CGPoint(x: 198, y: 46), CGPoint(x: 273, y: 154)),
            (CGPoint(x: 198, y: 59), CGPoint(x: 138, y: 154)), (CGPoint(x: 10, y: 10), CGPoint(x: 370, y: 250)),
        ]
        for (a, b) in lines {
            let edit = try #require(RefineGestures.drawEdit([a, b], on: screen))
            guard case .draw(let points, false, nil, true) = edit else { Issue.record("\(edit)"); return }
            #expect(zip(points, points.dropFirst()).allSatisfy { (($1 - $0) * ($1 - $0)).sum().squareRoot() <= 16.001 })
            let laid = try TemplateEditor.apply(edit, to: t)
            #expect(laid.outcome.declined == nil, "\(String(describing: laid.outcome.declined))")
            t = laid.template
        }
    }

    /// A drawn line's ends may join the drawing's lines but never its writing, which the editor
    /// never joins a line to (an end snapped onto a letter would hang there and close nothing);
    /// the drawing itself still has the letters.
    @Test func aLinesEndsMayJoinTheDrawingButNotItsWriting() throws {
        let t = try WritingTests.book().template
        let art = try #require(t.lineArt)
        let letters = art.writingStrokes.map { k in
            let s = art.strokes[Int(k)]
            return art.strokePoints[Int(s.pointStart)..<Int(s.pointStart + s.pointCount)].map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        }
        try #require(!letters.isEmpty)
        let all = RefineGestures.drawingLines(of: t), joinable = RefineGestures.drawingLines(of: t, writing: false)
        #expect(letters.allSatisfy { all.contains($0) })
        #expect(!letters.contains { joinable.contains($0) })
        #expect(joinable.count + letters.count == all.count)
    }

}
