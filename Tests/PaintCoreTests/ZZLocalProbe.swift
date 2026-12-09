import Foundation
import Testing
@testable import PaintCore

/// Review probes of editor 11's local lines (December 3, 2026): editor 10 and 11 lay the same
/// line, and the pieces beside it are compared. Off unless `LOCAL_PROBE` is set:
/// `PBN_ENV="LOCAL_PROBE FUZZ_RUNS" LOCAL_PROBE=1 FUZZ_RUNS=1500 tools/swift.sh test --filter ZZLocalProbe`
/// prints what differs ("SERIOUS", "TOLERATED") and the fuzzers' totals; `ZZDebug` holds the
/// cases a round of review looked at closely. `book` (with `BOOK`, a template) and `sequence`
/// take their inputs from the environment too.
enum LP {
    typealias Edit = TemplateEditor.Edit

    static func blank(_ w: Int = 160, _ h: Int = 120) throws -> Template {
        var photo = RGBAImage(width: 2 * w, height: 2 * h, fill: SIMD4(200, 60, 40, 255))
        for y in 0..<(2 * h) { for x in w..<(2 * w) { photo[x, y] = SIMD4(40, 90, 200, 255) } }
        return try TemplateEditor.blank(width: w, height: h, photo: photo, colorSpace: .displayP3)
    }

    /// Strokes laid straight into the line art (as traced strokes are), in the region under their first segment's middle.
    static func traced(_ t: Template, _ lines: [[SIMD2<Float>]]) -> Template {
        var t = t
        var art = t.lineArt!
        for points in lines {
            let q = points.map { Lattice.position(Lattice.point($0)) }
            let mid = (q[0] + q[1]) / 2
            let r = t.region(at: mid) ?? 0
            art.strokes.append(InteriorStroke(
                pointStart: UInt32(art.strokePoints.count), pointCount: UInt32(q.count),
                layer: LineLayer.outline.rawValue, weight: 255, region: UInt32(r)))
            art.strokePoints.append(contentsOf: q)
        }
        t.lineArt = art
        return t
    }

    struct Result { var problems: [String]; var serious: Int; var restOnly: Int }

    /// Lays `edit` on `t` with both editors and compares the regions beside the line.
    @discardableResult
    static func compare(_ t: Template, _ edit: Edit, _ name: String, quiet: Bool = false) -> Result {
        var problems: [String] = []
        var serious = 0, restOnly = 0
        let a: (template: Template, outcome: TemplateEditor.Outcome)
        let b: (template: Template, outcome: TemplateEditor.Outcome)
        do { a = try TemplateEditor.apply(edit, to: t, editor: 10) } catch {
            do { _ = try TemplateEditor.apply(edit, to: t, editor: 11) } catch { return Result(problems: [], serious: 0, restOnly: 0) }
            return Result(problems: ["\(name): editor 10 threw \(error), 11 did not"], serious: 0, restOnly: 0)
        }
        do { b = try TemplateEditor.apply(edit, to: t, editor: 11) } catch {
            let p = "\(name): editor 11 threw \(error), 10 did not"
            if !quiet { print("PROBLEM " + p) }
            return Result(problems: [p], serious: 1, restOnly: 0)
        }
        if (a.outcome.declined == nil) != (b.outcome.declined == nil) {
            problems.append("\(name): declined 10 \(String(describing: a.outcome.declined)) 11 \(String(describing: b.outcome.declined))")
            serious += 1
        }
        let rep = b.template.validate(minLabelRadius: LabelSizing.minimumRadius)
        if !rep.isValid { problems.append("\(name): 11 invalid \(rep)"); serious += 1 }
        let rep10 = a.template.validate(minLabelRadius: LabelSizing.minimumRadius)
        if !rep10.isValid { problems.append("\(name): 10 invalid too \(rep10)") }

        guard case .draw(let pts, let closed, _, _) = edit else { return Result(problems: problems, serious: serious, restOnly: 0) }
        let line = closed ? pts + [pts[0]] : pts
        let m10 = a.template.regionMap, m11 = b.template.regionMap
        // Sample points beside the line.
        var samples: [SIMD2<Float>] = []
        let total = zip(line, line.dropFirst()).reduce(Float(0)) { $0 + len2($1.1 - $1.0) }
        var run: Float = 0
        for (u, v) in zip(line, line.dropFirst()) {
            let d = v - u, len = len2(d)
            guard len > 0 else { continue }
            let dir = d / len, n = SIMD2(-dir.y, dir.x)
            var s: Float = 0
            while s < len {
                let along = run + s
                if closed || (along > 3 && along < total - 3) {
                    let p = u + dir * s
                    samples.append(p + n * 0.8); samples.append(p - n * 0.8)
                }
                s += 1
            }
            run += len
        }
        var adjacent10 = Set<UInt32>(), adjacent11 = Set<UInt32>()
        var pairs = Set<[UInt32]>()
        for p in samples {
            let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
            guard m10.contains(x: x, y: y) else { continue }
            adjacent10.insert(m10[x, y]); adjacent11.insert(m11[x, y])
            pairs.insert([m10[x, y], m11[x, y]])
        }
        var pix10 = [UInt32: Int](), pix11 = [UInt32: Int]()
        for v in m10.storage { pix10[v, default: 0] += 1 }
        for v in m11.storage { pix11[v, default: 0] += 1 }
        let largest11 = adjacent11.max { pix11[$0]! < pix11[$1]! }
        for pair in pairs.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let r10 = pair[0], r11 = pair[1]
            var both = 0, only10 = 0, only11 = 0
            var extra10 = Set<UInt32>()
            for i in m10.storage.indices {
                let i10 = m10.storage[i] == r10, i11 = m11.storage[i] == r11
                if i10 && i11 { both += 1 } else if i10 { only10 += 1 } else if i11 { only11 += 1; extra10.insert(m10.storage[i]) }
            }
            if only10 == 0 && only11 == 0 { continue }
            let adjExtra = extra10.intersection(adjacent10)
            let isRest = r11 == largest11
            let msg = "\(name): 10's region \(r10) (\(pix10[r10]!) px) vs 11's \(r11) (\(pix11[r11]!) px): shared \(both), only10 \(only10), only11 \(only11), extra 10-regions \(extra10.sorted()) line-adjacent \(adjExtra.sorted()), 11's is largest adjacent: \(isRest)"
            if only10 == 0 && adjExtra.isEmpty && isRest { restOnly += 1; problems.append("restonly " + msg) } else { serious += 1; problems.append(msg) }
        }
        if !quiet { for p in problems { print("PROBLEM " + p) } }
        return Result(problems: problems, serious: serious, restOnly: restOnly)
    }

    static func frame(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, per: Int = 1) -> [[SIMD2<Float>]] {
        let c: [SIMD2<Float>] = [SIMD2(x0, y0), SIMD2(x1, y0), SIMD2(x1, y1), SIMD2(x0, y1)]
        var out: [[SIMD2<Float>]] = []
        for k in 0..<4 {
            let a = c[k], b = c[(k + 1) % 4]
            for j in 0..<per { out.append([a + (b - a) * Float(j) / Float(per), a + (b - a) * Float(j + 1) / Float(per)]) }
        }
        return out
    }
}

@Suite("ZZ local probe", .serialized, .enabled(if: ProcessInfo.processInfo.environment["LOCAL_PROBE"] != nil))
struct ZZLocalProbe {
    typealias Edit = TemplateEditor.Edit
    static func d(_ p: [SIMD2<Float>], closed: Bool = false) -> Edit { .draw(points: p, closed: closed) }

    @Test func nestedFrames() throws {
        let b = try LP.blank()
        for per in [1, 4] {
            let t = LP.traced(b, LP.frame(20, 15, 140, 105, per: per) + LP.frame(50, 35, 110, 85, per: per))
            LP2.compare(t, Self.d([SIMD2(80, 0), SIMD2(80, 120)]), "nested/through all \(per)")
            LP2.compare(t, Self.d([SIMD2(30, 15), SIMD2(30, 105)]), "nested/band only \(per)")
            LP2.compare(t, Self.d([SIMD2(70, 35), SIMD2(70, 85)]), "nested/inner chord \(per)")
            LP2.compare(t, Self.d([SIMD2(20, 60), SIMD2(50, 60)]), "nested/band chord \(per)")
            LP2.compare(t, Self.d([SIMD2(80, 35), SIMD2(80, 0)]), "nested/inner to outline \(per)")
            LP2.compare(t, Self.d([SIMD2(60, 50), SIMD2(90, 50), SIMD2(90, 70), SIMD2(60, 70)], closed: true), "nested/shape in inner \(per)")
            LP2.compare(t, Self.d([SIMD2(30, 30), SIMD2(130, 30), SIMD2(130, 95), SIMD2(30, 95)], closed: true), "nested/shape in band \(per)")
            // A frame touching the outline, nested inside.
            let t2 = LP.traced(b, LP.frame(0, 10, 150, 110, per: per) + LP.frame(50, 35, 110, 85, per: per))
            LP2.compare(t2, Self.d([SIMD2(60, 50), SIMD2(90, 50), SIMD2(90, 70), SIMD2(60, 70)], closed: true), "nested2/shape in inner \(per)")
            LP2.compare(t2, Self.d([SIMD2(20, 30), SIMD2(40, 30), SIMD2(40, 50), SIMD2(20, 50)], closed: true), "nested2/shape in band \(per)")
            LP2.compare(t2, Self.d([SIMD2(70, 35), SIMD2(70, 85)]), "nested2/inner chord \(per)")
            LP2.compare(t2, Self.d([SIMD2(20, 50), SIMD2(30, 50)]), "nested2/free in band \(per)")
        }
    }

    @Test func holesAndDrawnShapes() throws {
        // Holes made by the editor (closed lines cut regions), then traced strokes in the page.
        let b = try LP.blank()
        let squares = [
            Self.d([SIMD2(30, 30), SIMD2(50, 30), SIMD2(50, 50), SIMD2(30, 50)], closed: true),
            Self.d([SIMD2(100, 30), SIMD2(120, 30), SIMD2(120, 50), SIMD2(100, 50)], closed: true),
            Self.d([SIMD2(65, 75), SIMD2(85, 75), SIMD2(85, 95), SIMD2(65, 95)], closed: true),
        ]
        let holed = try TemplateEditor.apply(squares, to: b, editor: 10).template
        #expect(holed.regions.count == 4)
        let t = LP.traced(holed, [
            [SIMD2(50, 40), SIMD2(100, 40)],  // hole to hole
            [SIMD2(75, 40), SIMD2(75, 75)],  // to the third hole
            [SIMD2(40, 50), SIMD2(40, 120)],  // hole to outline
        ])
        LP2.compare(t, Self.d([SIMD2(110, 50), SIMD2(110, 120)]), "holes/hole to outline")
        LP2.compare(t, Self.d([SIMD2(110, 50), SIMD2(85, 85)]), "holes/hole to hole")
        LP2.compare(t, Self.d([SIMD2(60, 40), SIMD2(60, 120)]), "holes/stroke to outline")
        LP2.compare(t, Self.d([SIMD2(110, 30), SIMD2(110, 0)]), "holes/hole top to outline")
        LP2.compare(t, Self.d([SIMD2(30, 40), SIMD2(0, 40)]), "holes/hole left to outline")
        LP2.compare(t, Self.d([SIMD2(60, 40), SIMD2(60, 20)]), "holes/stroke free")
        LP2.compare(t, Self.d([SIMD2(110, 50), SIMD2(85, 85), SIMD2(140, 100), SIMD2(120, 40)]), "holes/zigzag holes")
        LP2.compare(t, Self.d([SIMD2(55, 60), SIMD2(95, 60), SIMD2(95, 70), SIMD2(55, 70)], closed: true), "holes/shape across stroke")
        // A ring of traced strokes round a hole, and a line from it.
        let t2 = LP.traced(holed, LP.frame(20, 20, 60, 60, per: 3))
        LP2.compare(t2, Self.d([SIMD2(40, 50), SIMD2(40, 60)]), "holes/ring round hole, hole to ring")
        LP2.compare(t2, Self.d([SIMD2(40, 60), SIMD2(40, 120)]), "holes/ring to outline")
        LP2.compare(t2, Self.d([SIMD2(50, 40), SIMD2(100, 40)]), "holes/hole to hole across ring")
        LP2.compare(t2, Self.d([SIMD2(55, 25), SIMD2(70, 10), SIMD2(55, 10)]), "holes/ring bump")
    }

    @Test func webs() throws {
        let b = try LP.blank()
        var grid: [[SIMD2<Float>]] = []
        for k in stride(from: Float(20), through: 140, by: 20) { grid.append([SIMD2(k, 10), SIMD2(k, 110)]) }
        for k in stride(from: Float(10), through: 110, by: 20) { grid.append([SIMD2(20, k), SIMD2(140, k)]) }
        let t = LP.traced(b, grid)
        LP2.compare(t, Self.d([SIMD2(30, 30), SIMD2(50, 45)]), "web/line ends free both")
        LP2.compare(t, Self.d([SIMD2(40, 25), SIMD2(55, 35)]), "web/from stroke ends free")
        LP2.compare(t, Self.d([SIMD2(40, 25), SIMD2(70, 35)]), "web/across one ends free")
        LP2.compare(t, Self.d([SIMD2(40, 30), SIMD2(100, 30)]), "web/along a stroke")
        LP2.compare(t, Self.d([SIMD2(45, 30), SIMD2(95, 30)]), "web/along a stroke partly")
        LP2.compare(t, Self.d([SIMD2(40, 10), SIMD2(80, 50), SIMD2(120, 90)]), "web/through junctions")
        LP2.compare(t, Self.d([SIMD2(0, 0), SIMD2(160, 120)]), "web/diagonal outline to outline")
        LP2.compare(t, Self.d([SIMD2(25, 15), SIMD2(35, 15), SIMD2(35, 25), SIMD2(25, 25)], closed: true), "web/shape in a cell")
        LP2.compare(t, Self.d([SIMD2(30, 20), SIMD2(70, 20), SIMD2(70, 60), SIMD2(30, 60)], closed: true), "web/shape over junctions")
        LP2.compare(t, Self.d([SIMD2(40, 10), SIMD2(40, 50)]), "web/along a column")
        LP2.compare(t, Self.d([SIMD2(140, 60), SIMD2(160, 60)]), "web/web to outline")
        LP2.compare(t, Self.d([SIMD2(10, 5), SIMD2(150, 5), SIMD2(150, 115), SIMD2(10, 115)], closed: true), "web/shape round web")
        LP2.compare(t, Self.d([SIMD2(10, 5), SIMD2(150, 5), SIMD2(150, 115), SIMD2(10, 115), SIMD2(10, 6)]), "web/open round web")
    }

    @Test func spirals() throws {
        let b = try LP.blank()
        for (turns, pieces) in [(3, 1), (3, 30), (5, 1)] {
            var pts: [SIMD2<Float>] = []
            let n = 400
            for k in 0...n {
                let a = Double(k) / Double(n) * Double(turns) * 2 * .pi
                let r = 4 + 48 * Double(k) / Double(n)
                pts.append(SIMD2(Float(80 + r * cos(a)), Float(60 + r * sin(a))))
            }
            var strokes: [[SIMD2<Float>]] = []
            let per = n / pieces
            for s in 0..<pieces { strokes.append(Array(pts[(s * per)...min(n, (s + 1) * per)])) }
            let t = LP.traced(b, strokes)
            LP2.compare(t, Self.d([SIMD2(80, 60), SIMD2(140, 60)]), "spiral \(turns)/\(pieces) radial")
            LP2.compare(t, Self.d([SIMD2(80, 0), SIMD2(80, 120)]), "spiral \(turns)/\(pieces) through")
            LP2.compare(t, Self.d([SIMD2(pts.last!.x, pts.last!.y), SIMD2(160, pts.last!.y)]), "spiral \(turns)/\(pieces) end to outline")
            LP2.compare(t, Self.d([SIMD2(pts.last!.x, pts.last!.y), SIMD2(80, 60)]), "spiral \(turns)/\(pieces) end to center")
            // Its end tied to the outline too.
            let t2 = LP.traced(t, [[pts.last!, SIMD2(160, pts.last!.y)]])
            LP2.compare(t2, Self.d([SIMD2(80, 60), SIMD2(80, 0)]), "spiral tied \(turns)/\(pieces) up")
            LP2.compare(t2, Self.d([SIMD2(80, 60), SIMD2(20, 60)]), "spiral tied \(turns)/\(pieces) left")
            LP2.compare(t2, Self.d([SIMD2(pts[n / 2].x, pts[n / 2].y), SIMD2(pts.last!.x, pts.last!.y)]), "spiral tied \(turns)/\(pieces) mid to end")
        }
    }

    @Test func sameFaceBothSidesAndOnePointFrames() throws {
        let b = try LP.blank()
        // A diamond frame touching the top outline at one point.
        let diamond: [[SIMD2<Float>]] = [[SIMD2(80, 0), SIMD2(120, 40)], [SIMD2(120, 40), SIMD2(80, 80)], [SIMD2(80, 80), SIMD2(40, 40)], [SIMD2(40, 40), SIMD2(80, 0)]]
        let t = LP.traced(b, diamond)
        LP2.compare(t, Self.d([SIMD2(80, 20), SIMD2(80, 70)]), "diamond/inner free")
        LP2.compare(t, Self.d([SIMD2(60, 20), SIMD2(100, 60)]), "diamond/chord")
        LP2.compare(t, Self.d([SIMD2(80, 80), SIMD2(80, 120)]), "diamond/to outline below")
        LP2.compare(t, Self.d([SIMD2(70, 30), SIMD2(90, 30), SIMD2(90, 50), SIMD2(70, 50)], closed: true), "diamond/shape inside")
        LP2.compare(t, Self.d([SIMD2(10, 90), SIMD2(30, 90), SIMD2(30, 110), SIMD2(10, 110)], closed: true), "diamond/shape outside")
        LP2.compare(t, Self.d([SIMD2(120, 40), SIMD2(150, 40)]), "diamond/tail free")
        LP2.compare(t, Self.d([SIMD2(100, 20), SIMD2(130, 20)]), "diamond/across side free")
        // Diamond touching the corner? and one touching the left edge at a point.
        let t2 = LP.traced(b, [[SIMD2(0, 60), SIMD2(40, 20)], [SIMD2(40, 20), SIMD2(80, 60)], [SIMD2(80, 60), SIMD2(40, 100)], [SIMD2(40, 100), SIMD2(0, 60)]])
        LP2.compare(t2, Self.d([SIMD2(40, 30), SIMD2(40, 90)]), "diamond-left/chord")
        LP2.compare(t2, Self.d([SIMD2(30, 50), SIMD2(50, 50), SIMD2(50, 70), SIMD2(30, 70)], closed: true), "diamond-left/shape inside")
        // Line whose two sides are the same face: hanging from a stroke into a face.
        let t3 = LP.traced(b, LP.frame(20, 20, 140, 100))
        LP2.compare(t3, Self.d([SIMD2(20, 60), SIMD2(60, 60)]), "same face/hanging from frame")
        LP2.compare(t3, Self.d([SIMD2(20, 60), SIMD2(0, 60)]), "same face/frame to outline")
        LP2.compare(t3, Self.d([SIMD2(60, 60), SIMD2(100, 60)]), "same face/floating")
        // Closed line touching the frame at one point.
        LP2.compare(t3, Self.d([SIMD2(20, 60), SIMD2(40, 50), SIMD2(40, 70)], closed: true), "same face/shape touching frame")
        LP2.compare(t3, Self.d([SIMD2(20, 60), SIMD2(5, 50), SIMD2(5, 70)], closed: true), "same face/shape touching frame outside")
    }

    /// Webs closed by strokes hanging on tails inside a face the line bounds.
    @Test func loopsOnTails() throws {
        let b = try LP.blank()
        for side in [Float(4), 20] {
            let t = LP.traced(b, LP.frame(20, 20, 140, 100) + [[SIMD2(20, 60), SIMD2(60, 60)]] + LP.frame(60, 60 - side / 2, 60 + side, 60 + side / 2))
            LP2.compare(t, Self.d([SIMD2(100, 20), SIMD2(100, 100)]), "tail \(side)/frame chord")
            LP2.compare(t, Self.d([SIMD2(100, 20), SIMD2(100, 0)]), "tail \(side)/frame to outline")
            LP2.compare(t, Self.d([SIMD2(110, 30), SIMD2(130, 30), SIMD2(130, 50), SIMD2(110, 50)], closed: true), "tail \(side)/shape in frame")
            // Frame touching the outline.
            let t2 = LP.traced(b, LP.frame(0, 20, 140, 100) + [[SIMD2(0, 60), SIMD2(60, 60)]] + LP.frame(60, 60 - side / 2, 60 + side, 60 + side / 2))
            LP2.compare(t2, Self.d([SIMD2(100, 20), SIMD2(100, 100)]), "tail2 \(side)/frame chord")
            LP2.compare(t2, Self.d([SIMD2(110, 30), SIMD2(130, 30), SIMD2(130, 50), SIMD2(110, 50)], closed: true), "tail2 \(side)/shape in frame")
            LP2.compare(t2, Self.d([SIMD2(110, 30), SIMD2(130, 30)]), "tail2 \(side)/free in frame")
            LP2.compare(t2, Self.d([SIMD2(140, 60), SIMD2(150, 60)]), "tail2 \(side)/free from frame")
        }
    }

    @Test func fuzz() throws {
        let b = try LP.blank()
        var rng = SplitMix64(seed: 0xC0FFEE)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        func pt() -> SIMD2<Float> { SIMD2(r(-5, 165).rounded(), r(-5, 125).rounded()) }
        let runs = Int(ProcessInfo.processInfo.environment["FUZZ_RUNS"] ?? "300")!
        var serious = 0, restOnly = 0, examples: [String] = []
        for k in 0..<runs {
            // Strokes: straight lines, some snapped end to end, some frames.
            var strokes: [[SIMD2<Float>]] = []
            let n = Int(rng.next() % 10) + 2
            var ends: [SIMD2<Float>] = []
            for _ in 0..<n {
                let kind = rng.next() % 4
                var a = pt(), c = pt()
                if kind == 0, let e = ends.randomElement(using: &rng) { a = e }
                if kind == 1 { a.x = max(0, min(160, a.x)); a.y = max(0, min(120, a.y)) }
                if kind == 3 {
                    let x0 = r(5, 120).rounded(), y0 = r(5, 90).rounded()
                    strokes.append(contentsOf: LP.frame(x0, y0, x0 + r(10, 40).rounded(), y0 + r(10, 30).rounded()))
                    continue
                }
                a.x = max(0, min(160, a.x)); a.y = max(0, min(120, a.y)); c.x = max(0, min(160, c.x)); c.y = max(0, min(120, c.y))
                guard len2(a - c) > 3 else { continue }
                strokes.append([a, c]); ends.append(a); ends.append(c)
            }
            let t = LP.traced(b, strokes)
            guard t.validate(minLabelRadius: LabelSizing.minimumRadius).isValid else { continue }
            var line = [pt(), pt()]
            if rng.next() % 3 == 0 { line.append(pt()) }
            if rng.next() % 3 == 0, let e = ends.randomElement(using: &rng) { line[0] = e }
            let closed = rng.next() % 5 == 0
            let res = LP2.compare(t, .draw(points: line, closed: closed), "fuzz \(k)", quiet: true)
            serious += res.serious.isEmpty ? 0 : 1
            restOnly += res.tolerated.isEmpty ? 0 : 1
            if !res.serious.isEmpty {
                examples.append("fuzz \(k): strokes \(strokes) line \(line) closed \(closed)\n   " + res.serious.joined(separator: "\n   "))
            }
        }
        print("FUZZ \(runs) runs: serious \(serious), rest-only \(restOnly)")
        for e in examples.prefix(40) { print("FUZZEX " + e) }
    }

    /// Fuzz with an editor-made base: random lines drawn with editor 10 first.
    @Test func fuzzDrawn() throws {
        let b = try LP.blank()
        var rng = SplitMix64(seed: 0xBEEF)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        func pt() -> SIMD2<Float> { SIMD2(r(-5, 165).rounded(), r(-5, 125).rounded()) }
        let runs = Int(ProcessInfo.processInfo.environment["FUZZ_RUNS"] ?? "300")! / 3
        var serious = 0, examples: [String] = []
        for k in 0..<runs {
            var edits: [Edit] = []
            for _ in 0..<(Int(rng.next() % 6) + 2) {
                var line = [pt(), pt()]
                if rng.next() % 2 == 0 { line.append(pt()) }
                edits.append(.draw(points: line, closed: rng.next() % 6 == 0))
            }
            guard let t = try? TemplateEditor.apply(edits, to: b, editor: 10).template else { continue }
            var line = [pt(), pt()]
            if rng.next() % 3 == 0 { line.append(pt()) }
            let res = LP2.compare(t, .draw(points: line, closed: rng.next() % 5 == 0), "fuzzDrawn \(k)", quiet: true)
            if !res.serious.isEmpty {
                serious += 1
                examples.append("fuzzDrawn \(k): edits \(edits) line \(line)\n   " + res.serious.joined(separator: "\n   "))
            }
        }
        print("FUZZDRAWN \(runs) runs: differing \(serious)")
        for e in examples.prefix(20) { print("FUZZEX " + e) }
    }
}

func len2(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }

@Suite("ZZ debug", .serialized, .enabled(if: ProcessInfo.processInfo.environment["LOCAL_PROBE"] != nil))
struct ZZDebug {
    static func show(_ t: Template, _ e: TemplateEditor.Edit) throws {
        for ed in [10, 11] {
            let m = try TemplateEditor.apply(e, to: t, editor: ed)
            let o = m.outcome
            print("DBG editor \(ed): split \(o.regionsSplit) pieces \(o.pieces) areas \(m.template.regions.map(\.area)) strokes \(o.strokes) tooSmall \(o.tooSmall) lines \(o.lines) declined \(String(describing: o.declined)) stroke count \(m.template.lineArt!.strokes.count)")
        }
    }
    @Test func shapeTouchingFrameOutside() throws {
        let t3 = LP.traced(try LP.blank(), LP.frame(20, 20, 140, 100))
        try Self.show(t3, .draw(points: [SIMD2(20, 60), SIMD2(5, 50), SIMD2(5, 70)], closed: true))
        try Self.show(t3, .draw(points: [SIMD2(20, 60), SIMD2(5, 50), SIMD2(5, 70), SIMD2(20, 60)]))
        try Self.show(t3, .draw(points: [SIMD2(20, 60), SIMD2(5, 50), SIMD2(5, 70), SIMD2(19.5, 60)]))
        try Self.show(t3, .draw(points: [SIMD2(20, 60), SIMD2(40, 50), SIMD2(40, 70)], closed: true))
        try Self.show(t3, .draw(points: [SIMD2(20, 50), SIMD2(5, 50), SIMD2(5, 70), SIMD2(20, 70)]))
    }
}

extension ZZDebug {
    static func E(_ p: [(Float, Float)], closed: Bool = false) -> TemplateEditor.Edit { .draw(points: p.map { SIMD2($0.0, $0.1) }, closed: closed) }
    @Test func drawn158() throws {
        let b = try LP.blank()
        let edits = [Self.E([(134.0, 86.0), (87.0, 63.0), (46.0, 103.0)]), Self.E([(10.0, 118.0), (34.0, 10.0)]), Self.E([(97.0, 113.0), (82.0, 79.0)]), Self.E([(150.0, 6.0), (120.0, 35.0)]), Self.E([(81.0, 88.0), (142.0, 95.0), (12.0, 58.0)]), Self.E([(20.0, 66.0), (76.0, -4.0), (107.0, 39.0)])]
        let made = try TemplateEditor.apply(edits, to: b, editor: 10)
        print("DBG base outcomes \(made.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes) }) regions \(made.template.regions.count)")
        for c in [false, true] { try Self.show(made.template, Self.E([(50.0, 19.0), (142.0, 69.0)], closed: c)) }
        let edits113 = [Self.E([(127.0, 81.0), (5.0, 7.0)]), Self.E([(108.0, 9.0), (149.0, 81.0), (4.0, 31.0)]), Self.E([(40.0, 58.0), (79.0, 101.0)]), Self.E([(129.0, 103.0), (38.0, 3.0)])]
        let m2 = try TemplateEditor.apply(edits113, to: b, editor: 10)
        print("DBG base outcomes \(m2.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes) }) regions \(m2.template.regions.count)")
        for c in [false, true] { try Self.show(m2.template, Self.E([(0.0, 80.0), (23.0, 10.0)], closed: c)) }
    }
}

extension ZZDebug {
    static func S(_ s: [[(Float, Float)]]) -> [[SIMD2<Float>]] { s.map { $0.map { SIMD2($0.0, $0.1) } } }
    @Test func fuzz6667() throws {
        let b = try LP.blank()
        let t66 = LP.traced(b, Self.S([[(71.0, 109.0), (54.0, 110.0)], [(144.0, 12.0), (36.0, 80.0)], [(55.0, 54.0), (79.0, 54.0)], [(79.0, 54.0), (79.0, 82.0)], [(79.0, 82.0), (55.0, 82.0)], [(55.0, 82.0), (55.0, 54.0)], [(17.0, 21.0), (51.0, 69.0)], [(51.0, 69.0), (114.0, 67.0)]]))
        try Self.show(t66, Self.E([(51.0, 69.0), (154.0, 51.0), (133.0, 3.0)]))
        for r in try TemplateEditor.apply(Self.E([(51.0, 69.0), (154.0, 51.0), (133.0, 3.0)]), to: t66, editor: 10).template.regions { print("DBG66 region bounds \(r.bounds) area \(r.area)") }
        let t67 = LP.traced(b, Self.S([[(21.0, 79.0), (36.0, 79.0)], [(36.0, 79.0), (36.0, 100.0)], [(36.0, 100.0), (21.0, 100.0)], [(21.0, 100.0), (21.0, 79.0)], [(146.0, 97.0), (0.0, 16.0)], [(115.0, 15.0), (126.0, 15.0)], [(126.0, 15.0), (126.0, 45.0)], [(126.0, 45.0), (115.0, 45.0)], [(115.0, 45.0), (115.0, 15.0)], [(137.0, 39.0), (154.0, 117.0)], [(137.0, 39.0), (33.0, 28.0)], [(137.0, 39.0), (44.0, 99.0)], [(72.0, 26.0), (1.0, 76.0)], [(33.0, 28.0), (0.0, 57.0)], [(0.0, 16.0), (88.0, 11.0)]]))
        try Self.show(t67, Self.E([(137.0, 39.0), (153.0, 37.0), (86.0, 17.0)], closed: true))
        for r in try TemplateEditor.apply(Self.E([(137.0, 39.0), (153.0, 37.0), (86.0, 17.0)], closed: true), to: t67, editor: 10).template.regions { print("DBG67 region bounds \(r.bounds) area \(r.area)") }
    }
}

extension ZZDebug {
    static func ascii(_ t: Template, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, step: Int = 1) {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        for y in stride(from: y0, to: y1, by: step) {
            var s = ""
            for x in stride(from: x0, to: x1, by: step) { s.append(chars[Int(t.regionMap[x, y]) % chars.count]) }
            print("ASC " + s)
        }
    }
    @Test func fuzz66ascii() throws {
        let b = try LP.blank()
        let t66 = LP.traced(b, Self.S([[(71.0, 109.0), (54.0, 110.0)], [(144.0, 12.0), (36.0, 80.0)], [(55.0, 54.0), (79.0, 54.0)], [(79.0, 54.0), (79.0, 82.0)], [(79.0, 82.0), (55.0, 82.0)], [(55.0, 82.0), (55.0, 54.0)], [(17.0, 21.0), (51.0, 69.0)], [(51.0, 69.0), (114.0, 67.0)]]))
        for ed in [10, 11] {
            let m = try TemplateEditor.apply(Self.E([(51.0, 69.0), (154.0, 51.0), (133.0, 3.0)]), to: t66, editor: ed)
            print("ASC editor \(ed)")
            Self.ascii(m.template, 40, 45, 120, 90)
            let art = m.template.lineArt!
            for st in art.strokes { print("ASC stroke region \(st.region): \(Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]))") }
        }
    }
}

enum LP2 {
    static func distToPolyline(_ p: SIMD2<Float>, _ line: [SIMD2<Float>]) -> Float {
        var best = Float.infinity
        for (u, v) in zip(line, line.dropFirst()) {
            let d = v - u, dd = (d * d).sum()
            let t = dd > 0 ? max(0, min(1, ((p - u) * d).sum() / dd)) : 0
            best = min(best, len2(p - (u + t * d)))
        }
        return best
    }
    /// Regions whose outline runs along the line for more than a unit.
    static func bounded(_ t: Template, by line: [SIMD2<Float>]) -> Set<Int> {
        var out = Set<Int>()
        for r in t.regions.indices {
            var along: Float = 0
            for ring in t.polygons(ofRegion: r) {
                for (u, v) in zip(ring, ring.dropFirst() + ring.prefix(1)) where distToPolyline((u + v) / 2, line) < 0.05 && distToPolyline(u, line) < 0.05 && distToPolyline(v, line) < 0.05 {
                    along += len2(v - u)
                }
            }
            if along > 1 { out.insert(r) }
        }
        return out
    }
    static func reachesOutline(_ t: Template, _ r: Int, outline: [[SIMD2<Float>]]) -> Bool {
        for ring in t.polygons(ofRegion: r) {
            var along: Float = 0
            for (u, v) in zip(ring, ring.dropFirst() + ring.prefix(1)) {
                if outline.contains(where: { distToPolyline(u, $0) < 0.05 && distToPolyline(v, $0) < 0.05 && distToPolyline((u + v) / 2, $0) < 0.05 }) { along += len2(v - u) }
            }
            if along > 0.5 { return true }
        }
        return false
    }

    struct R { var serious: [String] = []; var tolerated: [String] = []; var more: [String] = [] }

    @discardableResult
    static func compare(_ t: Template, _ edit: TemplateEditor.Edit, _ name: String, quiet: Bool = false) -> R {
        var res = R()
        guard let a = try? TemplateEditor.apply(edit, to: t, editor: 10) else { return res }
        let b: (template: Template, outcome: TemplateEditor.Outcome)
        do { b = try TemplateEditor.apply(edit, to: t, editor: 11) } catch { res.serious.append("\(name): 11 threw \(error)"); return res }
        if (a.outcome.declined == nil) != (b.outcome.declined == nil) { res.serious.append("\(name): declined differs 10 \(String(describing: a.outcome.declined)) 11 \(String(describing: b.outcome.declined))") }
        let rep = b.template.validate(minLabelRadius: LabelSizing.minimumRadius)
        if !rep.isValid { res.serious.append("\(name): 11 INVALID \(rep)") }
        guard case .draw(let pts, let closed, _, _) = edit else { return res }
        let line = closed ? pts + [pts[0]] : pts
        let b10 = bounded(a.template, by: line)
        // Outer outlines of the regions of t.
        var outline: [[SIMD2<Float>]] = []
        for r in t.regions.indices { if let p = t.polygons(ofRegion: r).first { outline.append(p + [p[0]]) } }
        let largest = b10.max { a.template.regions[$0].area < a.template.regions[$1].area }
        let m10 = a.template.regionMap.storage, m11 = b.template.regionMap.storage
        for r in b10.sorted() {
            guard let i = m10.firstIndex(of: UInt32(r)) else { continue }
            let r11 = m11[i]
            var only10 = 0, only11 = 0
            var extra = Set<UInt32>()
            for k in m10.indices {
                let x = m10[k] == UInt32(r), y = m11[k] == r11
                if x && !y { only10 += 1 } else if y && !x { only11 += 1; extra.insert(m10[k]) }
            }
            if only10 == 0 && only11 == 0 { continue }
            let whole = t.regions[Int(t.regionMap.storage[i])].area
            let rest = r == largest && reachesOutline(a.template, r, outline: outline) && 2 * a.template.regions[r].area > whole
            let msg = "\(name): 10's piece \(r) (area \(a.template.regions[r].area), bounds \(a.template.regions[r].bounds)) vs 11's \(r11) (area \(b.template.regions[Int(r11)].area)): only10 \(only10) only11 \(only11), 10-regions merged in \(extra.sorted()) [line-bounded: \(extra.filter { b10.contains(Int($0)) }.sorted())], largest beside line: \(r == largest), reaches outline: \(rest)"
            if only10 > 0 && only11 == 0 { res.more.append(msg) }
            else if only10 == 0 && rest && extra.allSatisfy({ !b10.contains(Int($0)) }) { res.tolerated.append(msg) }
            else { res.serious.append(msg) }
        }
        if !quiet { for s in res.serious { print("SERIOUS " + s) }; for s in res.tolerated { print("TOLERATED " + s) } }
        return res
    }
}

extension ZZLocalProbe {
    /// A line attached only to a web clear of the outline: the walk round its outside.
    @Test func outsideWalks() throws {
        let b = try LP.blank()
        let frame = LP.traced(b, LP.frame(16, 10, 150, 110))
        LP2.compare(frame, Self.d([SIMD2(16, 50), SIMD2(2, 50), SIMD2(2, 70), SIMD2(16, 70)]), "outside/bump on frame")
        LP2.compare(frame, Self.d([SIMD2(16, 60), SIMD2(2, 50), SIMD2(2, 70)], closed: true), "outside/shape touching frame outside")
        LP2.compare(frame, Self.d([SIMD2(16, 60), SIMD2(5, 60)]), "outside/tail from frame")
        // A floating island inside a frame touching the outline; a shape touching the island.
        let t = LP.traced(b, LP.frame(0, 10, 100, 110) + LP.frame(40, 50, 60, 70))
        LP2.compare(t, Self.d([SIMD2(60, 60), SIMD2(80, 50), SIMD2(80, 70)], closed: true), "outside/shape on island in outline frame")
        LP2.compare(t, Self.d([SIMD2(60, 55), SIMD2(80, 55), SIMD2(80, 65), SIMD2(60, 65)]), "outside/bump on island in outline frame")
        LP2.compare(t, Self.d([SIMD2(20, 30), SIMD2(30, 30), SIMD2(30, 40), SIMD2(20, 40)], closed: true), "outside/free shape in outline frame")
        // Small frames touching the outline, with a shape inside.
        let diamond = LP.traced(b, [[SIMD2(80, 0), SIMD2(120, 40)], [SIMD2(120, 40), SIMD2(80, 80)], [SIMD2(80, 80), SIMD2(40, 40)], [SIMD2(40, 40), SIMD2(80, 0)]])
        LP2.compare(diamond, Self.d([SIMD2(70, 30), SIMD2(90, 30), SIMD2(90, 50), SIMD2(70, 50)], closed: true), "outside/shape in diamond on a point")
        let u = LP.traced(b, [[SIMD2(0, 40), SIMD2(40, 40)], [SIMD2(40, 40), SIMD2(40, 80)], [SIMD2(40, 80), SIMD2(0, 80)]])
        LP2.compare(u, Self.d([SIMD2(10, 50), SIMD2(30, 50), SIMD2(30, 70), SIMD2(10, 70)], closed: true), "outside/shape in U on the edge")
        LP2.compare(u, Self.d([SIMD2(40, 50), SIMD2(25, 50), SIMD2(25, 70), SIMD2(40, 70)]), "outside/bump inside U")
        LP2.compare(u, Self.d([SIMD2(40, 50), SIMD2(55, 50), SIMD2(55, 70), SIMD2(40, 70)]), "outside/bump outside U")
        LP2.compare(u, Self.d([SIMD2(10, 60), SIMD2(30, 60)]), "outside/free line in U")
        // Nested frames: shape touching the inner frame from outside, inner frame inside outer clear frame.
        let n = LP.traced(b, LP.frame(10, 10, 150, 110) + LP.frame(50, 40, 110, 80))
        LP2.compare(n, Self.d([SIMD2(50, 50), SIMD2(30, 50), SIMD2(30, 70), SIMD2(50, 70)]), "outside/bump on inner frame")
        let n2 = LP.traced(b, LP.frame(0, 10, 150, 110) + LP.frame(50, 40, 110, 80))
        LP2.compare(n2, Self.d([SIMD2(50, 50), SIMD2(30, 50), SIMD2(30, 70), SIMD2(50, 70)]), "outside/bump on inner frame, outer on outline")
    }
}

extension ZZDebug {
    @Test func drawn283and648() throws {
        let b = try LP.blank()
        let base283 = try TemplateEditor.apply([Self.E([(144.0, 27.0), (152.0, 26.0), (40.0, 119.0)]), Self.E([(12.0, 61.0), (97.0, 110.0), (149.0, 75.0)]), Self.E([(128.0, 2.0), (46.0, 46.0), (49.0, 102.0)]), Self.E([(78.0, 93.0), (23.0, 48.0), (104.0, 120.0)], closed: true)], to: b, editor: 10)
        print("DBG283 base \(base283.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes) }) regions \(base283.template.regions.map(\.area))")
        for c in [false, true] {
            let e = Self.E([(129.0, 125.0), (138.0, 57.0)], closed: c)
            print("DBG283 closed \(c)"); try Self.show(base283.template, e)
            LP2.compare(base283.template, e, "drawn283 closed \(c)")
        }
        let base648 = try TemplateEditor.apply([Self.E([(92.0, 13.0), (57.0, 24.0), (161.0, 34.0)]), Self.E([(125.0, 76.0), (138.0, 54.0), (114.0, 12.0)], closed: true), Self.E([(79.0, 32.0), (34.0, 101.0)], closed: true), Self.E([(148.0, 18.0), (18.0, 62.0), (111.0, 39.0)]), Self.E([(161.0, 1.0), (73.0, 82.0), (9.0, 26.0)]), Self.E([(106.0, 21.0), (87.0, 57.0), (9.0, 16.0)]), Self.E([(48.0, 92.0), (159.0, 72.0), (4.0, 97.0)], closed: true)], to: b, editor: 10)
        print("DBG648 base \(base648.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes) }) regions \(base648.template.regions.count)")
        for c in [false, true] {
            let e = Self.E([(127.0, 56.0), (160.0, 23.0), (119.0, 42.0)], closed: c)
            print("DBG648 closed \(c)"); try Self.show(base648.template, e)
            LP2.compare(base648.template, e, "drawn648 closed \(c)")
        }
        // The same bases laid by editor 11 throughout.
        let b11 = try TemplateEditor.apply([Self.E([(144.0, 27.0), (152.0, 26.0), (40.0, 119.0)]), Self.E([(12.0, 61.0), (97.0, 110.0), (149.0, 75.0)]), Self.E([(128.0, 2.0), (46.0, 46.0), (49.0, 102.0)]), Self.E([(78.0, 93.0), (23.0, 48.0), (104.0, 120.0)], closed: true)], to: b, editor: 11)
        print("DBG283 base11 equal to base10: \(b11.template == base283.template)")
    }
}

extension ZZDebug {
    @Test func drawn283ascii() throws {
        let b = try LP.blank()
        let base = try TemplateEditor.apply([Self.E([(144.0, 27.0), (152.0, 26.0), (40.0, 119.0)]), Self.E([(12.0, 61.0), (97.0, 110.0), (149.0, 75.0)]), Self.E([(128.0, 2.0), (46.0, 46.0), (49.0, 102.0)]), Self.E([(78.0, 93.0), (23.0, 48.0), (104.0, 120.0)], closed: true)], to: b, editor: 10).template
        print("ASC base")
        Self.ascii(base, 0, 0, 160, 120, step: 2)
        let art = base.lineArt!
        for st in art.strokes { print("ASC base stroke region \(st.region): \(Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]))") }
        for ed in [10, 11] {
            let m = try TemplateEditor.apply(Self.E([(129.0, 125.0), (138.0, 57.0)]), to: base, editor: ed)
            print("ASC editor \(ed)")
            Self.ascii(m.template, 0, 0, 160, 120, step: 2)
            let art = m.template.lineArt!
            for st in art.strokes { print("ASC \(ed) stroke region \(st.region): \(Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]))") }
        }
    }
}

extension ZZDebug {
    @Test func drawn648ascii() throws {
        let b = try LP.blank()
        let base = try TemplateEditor.apply([Self.E([(92.0, 13.0), (57.0, 24.0), (161.0, 34.0)]), Self.E([(125.0, 76.0), (138.0, 54.0), (114.0, 12.0)], closed: true), Self.E([(79.0, 32.0), (34.0, 101.0)], closed: true), Self.E([(148.0, 18.0), (18.0, 62.0), (111.0, 39.0)]), Self.E([(161.0, 1.0), (73.0, 82.0), (9.0, 26.0)]), Self.E([(106.0, 21.0), (87.0, 57.0), (9.0, 16.0)]), Self.E([(48.0, 92.0), (159.0, 72.0), (4.0, 97.0)], closed: true)], to: b, editor: 10).template
        print("ASC base")
        Self.ascii(base, 105, 10, 160, 60)
        let art = base.lineArt!
        for st in art.strokes { let p = Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]); if p.contains(where: { $0.x > 105 && $0.y < 60 }) { print("ASC base stroke region \(st.region): \(p)") } }
        for ed in [10, 11] {
            let m = try TemplateEditor.apply(Self.E([(127.0, 56.0), (160.0, 23.0), (119.0, 42.0)]), to: base, editor: ed)
            print("ASC editor \(ed) tooSmall \(m.outcome.tooSmall)")
            Self.ascii(m.template, 105, 10, 160, 60)
        }
    }
}

extension ZZLocalProbe {
    @Test func fuzzDrawnShapes() throws {
        let b = try LP.blank()
        var rng = SplitMix64(seed: 0xABCD)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        func pt() -> SIMD2<Float> { SIMD2(r(-5, 165).rounded(), r(-5, 125).rounded()) }
        let runs = Int(ProcessInfo.processInfo.environment["FUZZ_RUNS"] ?? "300")!
        var serious = 0, tolerated = 0, more = 0, examples: [String] = []
        for k in 0..<runs {
            var edits: [Edit] = []
            for _ in 0..<(Int(rng.next() % 8) + 3) {
                var line = [pt(), pt()]
                if rng.next() % 2 == 0 { line.append(pt()) }
                edits.append(.draw(points: line, closed: rng.next() % 5 == 0))
            }
            guard let t = try? TemplateEditor.apply(edits, to: b, editor: 11).template else { continue }
            let c = SIMD2(r(10, 150).rounded(), r(10, 110).rounded()), s = r(4, 16).rounded()
            let e: Edit
            switch rng.next() % 3 {
            case 0: e = .draw(points: [c, c + SIMD2(s, 0), c + SIMD2(s, s), c + SIMD2(0, s)], closed: true)
            case 1: e = .draw(points: [c, c + SIMD2(s, 0), c + SIMD2(s, s), c + SIMD2(0, s)], closed: false)
            default: e = .draw(points: [c, c + SIMD2(r(-30, 30).rounded(), r(-30, 30).rounded())], closed: false)
            }
            let res = LP2.compare(t, e, "fuzzDrawnShapes \(k)", quiet: true)
            if !res.serious.isEmpty { serious += 1; examples.append("fuzzDrawnShapes \(k): edits \(edits) final \(e)\n   " + res.serious.joined(separator: "\n   ")) }
            if !res.tolerated.isEmpty { tolerated += 1 }
            if !res.more.isEmpty { more += 1 }
        }
        print("FUZZSHAPES \(runs): serious \(serious) tolerated \(tolerated) more \(more)")
        for e in examples.prefix(15) { print("FUZZEX " + e) }
    }
}

extension ZZDebug {
    @Test func shapes1026() throws {
        let b = try LP.blank()
        let edits = [Self.E([(106.0, 20.0), (95.0, 88.0), (28.0, 54.0)]), Self.E([(132.0, 6.0), (156.0, 83.0)]), Self.E([(-4.0, 25.0), (98.0, 111.0)]), Self.E([(121.0, 5.0), (41.0, 62.0)], closed: true), Self.E([(53.0, 93.0), (36.0, 59.0)]), Self.E([(8.0, 89.0), (159.0, 85.0)], closed: true), Self.E([(3.0, 109.0), (86.0, 41.0)], closed: true), Self.E([(72.0, 5.0), (139.0, 75.0)]), Self.E([(73.0, 36.0), (8.0, 17.0), (151.0, 26.0)])]
        let base = try TemplateEditor.apply(edits, to: b, editor: 11)
        print("DBG1026 base \(base.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes) }) regions \(base.template.regions.map(\.area))")
        let e = Self.E([(105.0, 84.0), (113.0, 84.0), (113.0, 92.0), (105.0, 92.0)], closed: true)
        try Self.show(base.template, e)
        print("ASC base")
        Self.ascii(base.template, 0, 60, 160, 120, step: 2)
        let art = base.template.lineArt!
        for st in art.strokes { print("ASC base stroke region \(st.region): \(Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]))") }
        for ed in [10, 11] {
            let m = try TemplateEditor.apply(e, to: base.template, editor: ed)
            print("ASC editor \(ed)")
            Self.ascii(m.template, 0, 60, 160, 120, step: 2)
        }
    }
}

extension ZZDebug {
    @Test func uncutUByEditor11() throws {
        let b = try LP.blank()
        let designs: [[TemplateEditor.Edit]] = [
            [Self.E([(0, 40), (40, 40), (40, 60), (41.5, 61), (38.5, 61), (40, 59.5), (40, 80), (0, 80)])],
            [Self.E([(0, 40), (40, 40), (40, 80), (0, 80)]), Self.E([(40, 60), (41, 61), (39, 61), (40, 60.2)])],
            [Self.E([(0, 40), (40, 40), (40, 80), (0, 80)])],
            [Self.E([(0, 40), (40, 40), (40, 80)]), Self.E([(40.6, 80.4), (0, 80)])],
            [Self.E([(0, 40), (40, 40), (40, 80), (1, 80), (1, 79.4), (0.4, 79.4)])],
            [Self.E([(-5, 40), (40, 40), (40, 80), (39.4, 80.6), (0, 80)])],
        ]
        for (k, d) in designs.enumerated() {
            let m = try TemplateEditor.apply(d, to: b, editor: 11)
            print("DBGU design \(k): outcomes \(m.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes) }) regions \(m.template.regions.map(\.area))")
            if m.template.regions.count == 1 {
                let e = Self.E([(10, 50), (30, 50), (30, 70), (10, 70)], closed: true)
                try Self.show(m.template, e)
                LP2.compare(m.template, e, "uncutU design \(k)")
            }
        }
    }
}

extension ZZDebug {
    @Test func uncutUThenErase() throws {
        let b = try LP.blank()
        var edits: [TemplateEditor.Edit] = [Self.E([(0, 40), (40, 40), (40, 60), (41.5, 61), (38.5, 61), (40, 59.5), (40, 80), (0, 80)])]
        for p in [SIMD2<Float>(41.2, 60.85), SIMD2(39, 61), SIMD2(40.9, 60.6), SIMD2(39.2, 60.3), SIMD2(41, 61)] {
            edits.append(.eraseLine(at: p, reach: 0.3))
        }
        let m = try TemplateEditor.apply(edits, to: b, editor: 11)
        print("DBGE outcomes \(m.outcomes.map { ($0.regionsSplit, $0.tooSmall.count, $0.strokes, $0.erased) }) regions \(m.template.regions.map(\.area))")
        let art = m.template.lineArt!
        for st in art.strokes { print("DBGE stroke: \(Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]))") }
        let e = Self.E([(10, 50), (30, 50), (30, 70), (10, 70)], closed: true)
        try Self.show(m.template, e)
        LP2.compare(m.template, e, "uncutU erased")
        let f = Self.E([(10, 60), (30, 60)])
        try Self.show(m.template, f)
    }
}

extension ZZLocalProbe {
    @Test func book() throws {
        guard let path = ProcessInfo.processInfo.environment["BOOK"] else { return }
        let t = try Template(encoded: Data(contentsOf: URL(fileURLWithPath: path)))
        let art = t.lineArt!
        print("BOOK regions \(t.regions.count) strokes \(art.strokes.count) size \(t.width)x\(t.height)")
        var rng = SplitMix64(seed: UInt64(ProcessInfo.processInfo.environment["SEED"] ?? "7")!)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        let runs = Int(ProcessInfo.processInfo.environment["FUZZ_RUNS"] ?? "60")!
        var serious = 0, tolerated = 0, more = 0, n = 0
        let clock = ContinuousClock()
        var t10 = Duration.zero, t11 = Duration.zero
        for k in 0..<runs {
            // Start on a stroke point or anywhere.
            var a = SIMD2(r(0, Float(t.width)), r(0, Float(t.height)))
            if rng.next() % 2 == 0, !art.strokes.isEmpty {
                let s = art.strokes[Int(rng.next() % UInt64(art.strokes.count))]
                a = art.strokePoints[Int(s.pointStart) + Int(rng.next() % UInt64(s.pointCount))]
            }
            let len = r(5, 120), ang = r(0, 6.283)
            var pts = [a, a + SIMD2(cos(ang), sin(ang)) * len]
            let kind = rng.next() % 3
            if kind == 1 { pts.append(pts[1] + SIMD2(cos(ang + 1.7), sin(ang + 1.7)) * len * 0.7) }
            let e = TemplateEditor.Edit.draw(points: pts, closed: kind == 2 && false ? true : (kind == 1 && rng.next() % 2 == 0))
            let s0 = clock.now
            _ = try? TemplateEditor.apply(e, to: t, editor: 10)
            let s1 = clock.now
            _ = try? TemplateEditor.apply(e, to: t, editor: 11)
            t10 += s1 - s0; t11 += clock.now - s1
            let res = LP2.compare(t, e, "book \(k) \(e)", quiet: true)
            n += 1
            if !res.serious.isEmpty { serious += 1; for s in res.serious { print("BOOKSERIOUS " + s) } }
            if !res.tolerated.isEmpty { tolerated += 1; for s in res.tolerated { print("BOOKTOL " + s.prefix(300)) } }
            if !res.more.isEmpty { more += 1 }
        }
        print("BOOK \(n) lines: serious \(serious) tolerated \(tolerated) more \(more); time 10 \(t10) 11 \(t11)")
    }
}

extension ZZLocalProbe {
    @Test func sequence() throws {
        let env = ProcessInfo.processInfo.environment
        guard let steps = env["SEQ"].flatMap(Int.init) else { return }
        var t = try env["BOOK"].map { try Template(encoded: Data(contentsOf: URL(fileURLWithPath: $0))) } ?? LP.blank()
        let laidBy = Int(env["LAIDBY"] ?? "11")!
        var rng = SplitMix64(seed: UInt64(env["SEED"] ?? "3")!)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        var serious = 0, tolerated = 0, more = 0
        var ends: [SIMD2<Float>] = []
        let scale = Float(t.width) / 160
        for k in 0..<steps {
            var a = SIMD2(r(0, Float(t.width)), r(0, Float(t.height)))
            if rng.next() % 3 != 0, let e = ends.randomElement(using: &rng) { a = e }
            let len = r(3, 50) * scale, ang = r(0, 6.283)
            var pts = [a, a + SIMD2(cos(ang), sin(ang)) * len]
            if rng.next() % 2 == 0 { pts.append(pts[1] + SIMD2(cos(ang + r(1, 3)), sin(ang + r(1, 3))) * len * r(0.3, 1)) }
            let closed = rng.next() % 6 == 0
            let e = TemplateEditor.Edit.draw(points: pts, closed: closed)
            if let stop = env["STOP"].flatMap(Int.init), stop == k {
                try ZZDebug.show(t, e)
                for ed in [10, 11] {
                    let m = try TemplateEditor.apply(e, to: t, editor: ed)
                    print("ASC editor \(ed) tooSmall \(m.outcome.tooSmall) pieces \(m.outcome.pieces) strokes \(m.outcome.strokes) lines \(m.outcome.lines) joins \(m.outcome.joins)")
                    let wf = env["WIN"]!.split(separator: ",").map { Float($0)! }
                    for (i, ed2) in m.template.edges.enumerated() { let p = Array(m.template.points(of: ed2)); if p.contains(where: { $0.x > wf[0] && $0.x < wf[2] && $0.y > wf[1] && $0.y < wf[3] }) && (ed2.left == 182 || ed2.right == 182 || ed2.left == 303 || ed2.right == 303) { print("ASC \(ed) edge \(i) \(ed2.left)|\(ed2.right): \(p)") } }
                    print("ASC editor \(ed) regions \(m.template.regions.enumerated().filter { $0.element.area < 400 }.map { ($0.offset, $0.element.area, $0.element.bounds) })")
                    let w = env["WIN"]!.split(separator: ",").map { Int($0)! }
                    ZZDebug.ascii(m.template, w[0], w[1], w[2], w[3])
                }
                let art = t.lineArt!
                for st in art.strokes { let p = Array(art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]); let w = env["WIN"]!.split(separator: ",").map { Float($0)! }; if p.contains(where: { $0.x > w[0] && $0.x < w[2] && $0.y > w[1] && $0.y < w[3] }) { print("ASC stroke region \(st.region): \(p)") } }
                return
            }
            let res = LP2.compare(t, e, "seq \(k) \(e)", quiet: true)
            if !res.serious.isEmpty { serious += 1; for s in res.serious { print("SEQSERIOUS " + s) } }
            if !res.tolerated.isEmpty { tolerated += 1 }
            if !res.more.isEmpty { more += 1 }
            if let next = try? TemplateEditor.apply(e, to: t, editor: laidBy) { t = next.template }
            ends.append(contentsOf: pts)
        }
        print("SEQ \(steps) steps laid by \(laidBy): serious \(serious) tolerated \(tolerated) more \(more); final regions \(t.regions.count) strokes \(t.lineArt!.strokes.count)")
    }
}
