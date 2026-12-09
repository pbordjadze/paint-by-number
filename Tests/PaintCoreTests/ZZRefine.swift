import Foundation
import Testing
@testable import PaintCore

/// Partition comparison near the line: pixel pairs that are a boundary in one editor's map but not the other's,
/// within the pixels of 10's line-bounded pieces and of the 11 regions holding them.
enum LP3 {
    struct Diff { var lost = 0; var gained = 0; var tooSmall10 = 0; var tooSmall11 = 0; var split10 = 0; var split11 = 0 }
    static func diff(_ t: Template, _ e: TemplateEditor.Edit) -> Diff? {
        guard let a = try? TemplateEditor.apply(e, to: t, editor: 10), let b = try? TemplateEditor.apply(e, to: t, editor: 11) else { return nil }
        guard case .draw(let pts, let closed, _, _) = e else { return nil }
        let line = closed ? pts + [pts[0]] : pts
        let bounded = LP2.bounded(a.template, by: line)
        let m10 = a.template.regionMap, m11 = b.template.regionMap
        var r11 = Set<UInt32>()
        for i in m10.storage.indices where bounded.contains(Int(m10.storage[i])) { r11.insert(m11.storage[i]) }
        func inside(_ i: Int) -> Bool { bounded.contains(Int(m10.storage[i])) || r11.contains(m11.storage[i]) }
        var d = Diff()
        let w = m10.width, h = m10.height
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            for j in [x + 1 < w ? i + 1 : -1, y + 1 < h ? i + w : -1] where j >= 0 {
                guard inside(i) || inside(j) else { continue }
                let b10 = m10.storage[i] != m10.storage[j], b11 = m11.storage[i] != m11.storage[j]
                if b10 && !b11 { d.lost += 1 } else if b11 && !b10 { d.gained += 1 }
            }
        } }
        d.tooSmall10 = a.outcome.tooSmall.count; d.tooSmall11 = b.outcome.tooSmall.count
        d.split10 = a.outcome.regionsSplit; d.split11 = b.outcome.regionsSplit
        return d
    }
    static func report(_ t: Template, _ e: TemplateEditor.Edit, _ name: String, _ res: LP2.R) {
        guard !res.serious.isEmpty, let d = diff(t, e) else { return }
        let kind = d.lost > 0 && d.gained == 0 ? (d.tooSmall10 > 0 ? "PURELOSS-10declined" : "PURELOSS") : (d.lost == 0 ? "NOLOSS" : "MIXED")
        print("CLASS \(kind) \(name): lost \(d.lost) gained \(d.gained) tooSmall 10/11 \(d.tooSmall10)/\(d.tooSmall11) split 10/11 \(d.split10)/\(d.split11)")
    }
}

/// Boundaries editor 10 drew and 11 did not, by what they separated in 10's map:
/// two pieces beside the line (merged), a piece beside the line that isn't its area's rest and a far piece
/// (the piece lost part of its outline), or the rest and a far piece / two far pieces (allowed).
enum LP4 {
    struct Verdict { var merged = 0; var lostOutline = 0; var allowed = 0; var gained = 0; var invalid = false; var pairs: Set<[Int]> = [] }
    static func judge(_ t: Template, _ e: TemplateEditor.Edit) -> Verdict? {
        guard let a = try? TemplateEditor.apply(e, to: t, editor: 10) else { return nil }
        var v = Verdict()
        guard let b = try? TemplateEditor.apply(e, to: t, editor: 11) else { v.invalid = true; return v }
        if !b.template.validate(minLabelRadius: LabelSizing.minimumRadius).isValid { v.invalid = true }
        guard case .draw(let pts, let closed, _, _) = e else { return v }
        let line = closed ? pts + [pts[0]] : pts
        let bounded = LP2.bounded(a.template, by: line)
        let m0 = t.regionMap.storage, m10 = a.template.regionMap.storage, m11 = b.template.regionMap.storage
        var px = [Int: Int](), origin = [Int: Int]()
        for i in m10.indices { px[Int(m10[i]), default: 0] += 1; origin[Int(m10[i])] = Int(m0[i]) }
        var rest = Set<Int>()
        var best = [Int: Int]()
        for (r, n) in px { let o = origin[r]!; if best[o].map({ px[$0]! < n }) ?? true { best[o] = r } }
        rest = Set(best.values)
        let w = a.template.regionMap.width, h = a.template.regionMap.height
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            for j in [x + 1 < w ? i + 1 : -1, y + 1 < h ? i + w : -1] where j >= 0 {
                let b10 = m10[i] != m10[j], b11 = m11[i] != m11[j]
                if b11 && !b10 { v.gained += 1; continue }
                guard b10 && !b11 else { continue }
                let p = Int(m10[i]), q = Int(m10[j])
                let bp = bounded.contains(p), bq = bounded.contains(q)
                if bp && bq { v.merged += 1; v.pairs.insert([min(p, q), max(p, q)]) }
                else if (bp && !rest.contains(p)) || (bq && !rest.contains(q)) { v.lostOutline += 1; v.pairs.insert([min(p, q), max(p, q)]) }
                else { v.allowed += 1 }
            }
        } }
        return v
    }
}

extension ZZCases {
    @Test func judgeAll() throws {
        let b = try LP.blank()
        for (name, strokes, line, closed) in Cases.all {
            let t = LP.traced(b, strokes)
            guard let v = LP4.judge(t, .draw(points: line, closed: closed)) else { continue }
            print("JUDGE \(name): merged \(v.merged) lostOutline \(v.lostOutline) allowed \(v.allowed) gained \(v.gained) invalid \(v.invalid) pairs \(v.pairs.sorted { $0.lexicographicallyPrecedes($1) })")
        }
    }

    /// `ZZLocalProbe.fuzz`'s runs, each judged (`LP4.judge`): a real loss is a boundary 10 drew
    /// between two pieces the line bounds, or round a piece it bounds that isn't its area's rest.
    @Test func judgeFuzz() throws {
        let b = try LP.blank()
        var rng = SplitMix64(seed: 0xC0FFEE)
        func r(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(Double(rng.next() % 1_000_000) / 1_000_000) }
        func pt() -> SIMD2<Float> { SIMD2(r(-5, 165).rounded(), r(-5, 125).rounded()) }
        let runs = Int(ProcessInfo.processInfo.environment["FUZZ_RUNS"] ?? "300")!
        var losses: [String] = [], invalid = 0
        for k in 0..<runs {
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
            guard let v = LP4.judge(t, .draw(points: line, closed: closed)) else { continue }
            if v.invalid { invalid += 1 }
            if v.merged > 0 || v.lostOutline > 0 { losses.append("\(k) merged \(v.merged) lostOutline \(v.lostOutline)") }
        }
        print("JUDGEFUZZ \(runs) runs: losses \(losses.count) invalid \(invalid)")
        for l in losses { print("JUDGELOSS " + l) }
    }
}
