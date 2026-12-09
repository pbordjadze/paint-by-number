import Foundation
import Testing
@testable import PaintCore

@Suite("ZZ final", .serialized, .enabled(if: ProcessInfo.processInfo.environment["LOCAL_PROBE"] != nil))
struct ZZFinal {
    /// Dense traced webs with many small frames and slivers; lines judged by LP4.
    @Test func denseFuzz() throws {
        let env = ProcessInfo.processInfo.environment
        let b = try LP.blank()
        var rng = SplitMix64(seed: UInt64(env["SEED"] ?? "11")!)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        func pt() -> SIMD2<Float> { SIMD2(r(0, 160).rounded(), r(0, 120).rounded()) }
        let runs = Int(env["FUZZ_RUNS"] ?? "300")!
        let dense = Int(env["DENSE"] ?? "16")!
        var losses = 0, invalid = 0, judged = 0
        for k in 0..<runs {
            var strokes: [[SIMD2<Float>]] = []
            var ends: [SIMD2<Float>] = []
            for _ in 0..<(Int(rng.next() % UInt64(dense)) + 3) {
                switch rng.next() % 5 {
                case 0, 1:
                    let x0 = r(2, 140).rounded(), y0 = r(2, 100).rounded()
                    let w = r(4, 30).rounded(), h = r(4, 25).rounded()
                    strokes.append(contentsOf: LP.frame(x0, y0, min(158, x0 + w), min(118, y0 + h), per: Int(rng.next() % 2) + 1))
                case 2:
                    var a = pt(); if let e = ends.randomElement(using: &rng) { a = e }
                    let c = pt(); guard len2(a - c) > 3 else { continue }
                    strokes.append([a, c]); ends += [a, c]
                default:
                    let a = pt(), c = pt(); guard len2(a - c) > 3 else { continue }
                    strokes.append([a, c]); ends += [a, c]
                }
            }
            let t = LP.traced(b, strokes)
            guard t.validate(minLabelRadius: LabelSizing.minimumRadius).isValid else { continue }
            for _ in 0..<3 {
                var line = [pt(), pt()]
                if rng.next() % 3 == 0 { line.append(pt()) }
                if rng.next() % 2 == 0, let e = ends.randomElement(using: &rng) { line[0] = e }
                let closed = rng.next() % 5 == 0
                guard let v = LP4.judge(t, .draw(points: line, closed: closed)) else { continue }
                judged += 1
                if v.invalid { invalid += 1; print("DENSEINVALID \(k) strokes \(strokes) line \(line) closed \(closed)") }
                if v.merged > 0 || v.lostOutline > 0 {
                    losses += 1
                    print("DENSELOSS \(k) merged \(v.merged) lostOutline \(v.lostOutline) pairs \(v.pairs.sorted { $0.lexicographicallyPrecedes($1) }) strokes \(strokes) line \(line) closed \(closed)")
                }
            }
        }
        print("DENSE \(judged) lines: losses \(losses) invalid \(invalid)")
    }

    /// Lines laid one after another by editor 11 on a blank page; each judged against 10 on the same template.
    @Test func sequenceJudge() throws {
        let env = ProcessInfo.processInfo.environment
        var t = try LP.blank()
        var rng = SplitMix64(seed: UInt64(env["SEED"] ?? "3")!)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        let steps = Int(env["SEQ"] ?? "200")!
        var ends: [SIMD2<Float>] = []
        var losses = 0, invalid = 0
        for k in 0..<steps {
            var a = SIMD2(r(0, 160), r(0, 120))
            if rng.next() % 3 != 0, let e = ends.randomElement(using: &rng) { a = e }
            let len = r(3, 50), ang = r(0, 6.283)
            var pts = [a, a + SIMD2(cos(ang), sin(ang)) * len]
            if rng.next() % 2 == 0 { pts.append(pts[1] + SIMD2(cos(ang + r(1, 3)), sin(ang + r(1, 3))) * len * r(0.3, 1)) }
            let e = TemplateEditor.Edit.draw(points: pts, closed: rng.next() % 6 == 0)
            if let v = LP4.judge(t, e) {
                if v.invalid { invalid += 1; print("SEQINVALID \(k)") }
                if v.merged > 0 || v.lostOutline > 0 { losses += 1; print("SEQLOSS \(k) merged \(v.merged) lostOutline \(v.lostOutline) pairs \(v.pairs.sorted { $0.lexicographicallyPrecedes($1) }) \(e)") }
            }
            if let next = try? TemplateEditor.apply(e, to: t, editor: 11) { t = next.template }
            ends.append(contentsOf: pts)
        }
        print("SEQJ \(steps): losses \(losses) invalid \(invalid) regions \(t.regions.count)")
    }
}

extension ZZFinal {
    @Test func look879() throws {
        let b = try LP.blank()
        let strokes: [[SIMD2<Float>]] = [[SIMD2(87, 1), SIMD2(115, 94)], [SIMD2(115, 94), SIMD2(150, 64)], [SIMD2(97, 119), SIMD2(106, 48)], [SIMD2(110, 79), SIMD2(126, 79)], [SIMD2(126, 79), SIMD2(126, 95)]]
        let t = LP.traced(b, strokes)
        let e = TemplateEditor.Edit.draw(points: [SIMD2(48, 114), SIMD2(165, 104), SIMD2(62, 50)])
        for ed in [10, 11] {
            let m = try TemplateEditor.apply(e, to: t, editor: ed)
            print("L879 editor \(ed) split \(m.outcome.regionsSplit) tooSmall \(m.outcome.tooSmall) regions \(m.template.regions.map { (Int($0.area), $0.bounds) })")
            for y in 70..<112 { var s = ""; for x in 90..<165 { s.append(Array("abcdefghij")[Int(m.template.regionMap[min(x,159), y]) % 10]) }; print("L879 \(s)") }
        }
    }
}

extension ZZFinal {
    @Test func variants879() throws {
        let b = try LP.blank()
        let strokes: [[SIMD2<Float>]] = [[SIMD2(87, 1), SIMD2(115, 94)], [SIMD2(115, 94), SIMD2(150, 64)], [SIMD2(97, 119), SIMD2(106, 48)], [SIMD2(110, 79), SIMD2(126, 79)], [SIMD2(126, 79), SIMD2(126, 95)]]
        let t = LP.traced(b, strokes)
        let lines: [(String, [SIMD2<Float>])] = [
            ("as found", [SIMD2(48, 114), SIMD2(165, 104), SIMD2(62, 50)]),
            ("second leg only", [SIMD2(165, 104), SIMD2(62, 50)]),
            ("on canvas", [SIMD2(48, 114), SIMD2(159, 104.5), SIMD2(159, 100.8), SIMD2(62, 50)]),
            ("first leg then second as two edits", []),
        ]
        for (name, l) in lines {
            var edits: [TemplateEditor.Edit] = [.draw(points: l)]
            if l.isEmpty { edits = [.draw(points: [SIMD2(48, 114), SIMD2(165, 104)]), .draw(points: [SIMD2(165, 104), SIMD2(62, 50)])] }
            for ed in [10, 11] {
                let m = try TemplateEditor.apply(edits, to: t, editor: ed)
                print("V879 \(name) editor \(ed): areas \(m.template.regions.map { Int($0.area) }) valid \(m.template.validate(minLabelRadius: LabelSizing.minimumRadius).isValid)")
            }
            if edits.count == 1 { let v = LP4.judge(t, edits[0])!; print("V879 \(name) judge merged \(v.merged) lostOutline \(v.lostOutline)") }
        }
    }

    @Test func look349() throws {
        let b = try LP.blank()
        func frame(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float) -> [SIMD2<Float>] { [SIMD2(x0, y0), SIMD2(x1, y0), SIMD2(x1, y1), SIMD2(x0, y1), SIMD2(x0, y0)] }
        let strokes: [[SIMD2<Float>]] = [[SIMD2(71, 0), SIMD2(69, 58)], [SIMD2(156, 69), SIMD2(112, 65)], frame(91, 24, 103, 37), [SIMD2(156, 69), SIMD2(32, 37)], frame(114, 47, 135, 73)]
        let t = LP.traced(b, strokes)
        let e = TemplateEditor.Edit.draw(points: [SIMD2(23, 23), SIMD2(6, -4), SIMD2(154, 78)])
        for ed in [10, 11] {
            let m = try TemplateEditor.apply([e], to: t, editor: ed)
            print("V349 editor \(ed): areas \(m.template.regions.map { Int($0.area) }.sorted()) valid \(m.template.validate(minLabelRadius: LabelSizing.minimumRadius).isValid)")
        }
        let v = LP4.judge(t, e)!; print("V349 judge merged \(v.merged) lostOutline \(v.lostOutline)")
    }
}
