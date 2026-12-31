// The editor's bench: Refine's edits laid one at a time as the app lays them, timed, with a hash
// of the template after each, so two builds of PaintCore can be compared edit for edit (the
// hashes say whether their output is byte for byte the same, the times what it costs).
//
// Build (in Docker, from the repository root; PAINTCORE_ROOT picks another checkout of the
// repository, e.g. `git worktree add /tmp/before <commit>`, to build the bench against it):
//   tools/swift.sh build -c release --static-swift-stdlib --package-path tools/editor-bench
//   PBN_MOUNT=/tmp/before PBN_ENV=PAINTCORE_ROOT PAINTCORE_ROOT=/tmp/before \
//     tools/swift.sh build -c release --static-swift-stdlib --package-path tools/editor-bench \
//     --scratch-path /tmp/before/.bench-build
// Inputs: a coloring book's `template.pbnt` and `working.ppm`, as `pbn generate <photo.ppm> <dir>
// --line-style coloringBook --edges <contours.pgm> --lines <drawing.pgm>` writes them (the
// corpus's maps are in tools/baseline/lines; a photo scaled up makes a bigger canvas).
//
//   editor-bench run <template.pbnt> <working.ppm> <N> <seed> <outdir> [draw|all|merge|trace] [--undo] [--resume] [--blank] [--editor V]
//       lays N edits made up by a seeded generator on the template before each (pen lines from
//       ink to ink and free ones, shapes, fills, merges, rubs, brushes, reshapes, cell edges,
//       repaints and looks; `draw` pen lines only, `merge` merges only, `trace`
//       mostly pen lines, some fills and rubs, as a painter tracing a painting refines), each painted from the
//       photo and added to an `EditTrail`. Writes steps.csv (per edit: its kind, verdict, the
//       milliseconds of `painted` and of `add`, the template's counts, the pen lines made so far
//       and an FNV-1a hash of the encoded template), edits.json (the list made), base.pbnt and
//       final.pbnt, then checks the list laid again from the base (`move(to:)`) makes the same
//       template, and with --undo times taking edits back past the kept snapshots.
//       --blank lays them on a blank page over the photo instead of the template (From Scratch);
//       --editor lays them by an earlier editor's rules (`TemplateEditor.Rules`), as a list it
//       recorded lays, so a build's run at an old editor compares with an older build's.
//   editor-bench replay <template.pbnt> <edits.json> <out.csv>
//       lays a list edit by edit with `TemplateEditor.apply`, timing it with and without its
//       check, and `validate` alone (the fixed cost of an edit), with the hash of each result.
//   editor-bench history <template.pbnt> <edits.json> <N>
//       each step of Refine's history timed on its own, with `add` and `move(to:)` alone, so
//       it builds against older commits too (History.swift's header).
//   editor-bench trail <template.pbnt> <edits.json> <N> [--check]
//       Refine's Undo, Redo, Cancel, a fill taken back and ✎ Change's reopening on the list's
//       first N edits, timed, each template checked byte for byte (Trail.swift's header).
//   editor-bench probe <template.pbnt> <edits.json> [every]
//       what a kept template costs: decoded, encoded, the time to encode and decode it.
//   editor-bench sizes <template.pbnt>
//       what a template holds, array by array, in memory (what a trail's kept templates cost).
//   editor-bench state <template.pbnt> <edits.json> <N> <out.pbnt>
//       the template the list's first N edits make (laid as `EditTrail` lays them), written out:
//       a run's state partway, to start another run on (a profile of one edit at N lines).
//   editor-bench profile <base.pbnt> <working.ppm> <edits.json> <from> <K> [<state.pbnt>] [--untold]
//       lays the list's first `from` edits (or takes <state.pbnt>, their template as `state` wrote
//       it, which must be that), then times the next K one by one as `run` lays them: a draw's
//       paints read again from the photo (`painted`), then `EditTrail.add`. For a profiler
//       (`valgrind --tool=callgrind`) to see one edit at `from` lines without the run before it.
//   tools/editor-bench/compare.py <before-dir> <after-dir> compares two runs' steps.csv.
import Foundation
import PaintCore

func milliseconds(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
}

func timed<T>(_ f: () throws -> T) rethrows -> (T, Double) {
    let start = ContinuousClock.now
    let r = try f()
    return (r, milliseconds(ContinuousClock.now - start))
}

func fnv(_ d: Data) -> String {
    var h: UInt64 = 0xcbf29ce484222325
    for b in d { h ^= UInt64(b); h &*= 0x100000001b3 }
    return String(h, radix: 16)
}

func format(_ v: Double) -> String { String(format: "%.2f", v) }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: see the header of tools/editor-bench/Sources/editor-bench/main.swift") }
let base = try Template(encoded: try Data(contentsOf: URL(fileURLWithPath: args[2])))

if args[1] == "replay" {
    guard args.count == 5 else { fail("editor-bench replay <template.pbnt> <edits.json> <out.csv>") }
    let list = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
    var t = base
    var recolors: [TemplateEditor.Edit] = []
    var sums = (apply: 0.0, unchecked: 0.0, validate: 0.0)
    var csv = "i,kind,applyMs,noVerifyMs,validateMs,strokes,edges,hash,changed,declined\n"
    for (i, made) in list.enumerated() {
        let e = TemplateEditor.recolored(made, by: recolors)
        let (_, unchecked) = try timed { try TemplateEditor.apply(e, to: t, verify: false) }
        let ((next, outcome), apply) = try timed { try TemplateEditor.apply(e, to: t) }
        let (_, validate) = timed { next.validate(minLabelRadius: LabelSizing.minimumRadius) }
        sums.apply += apply; sums.unchecked += unchecked; sums.validate += validate
        let declined = outcome.declined.map { "\($0.reason)".replacingOccurrences(of: ",", with: ";") } ?? ""
        csv += "\(i),\(e.kind.rawValue),\(format(apply)),\(format(unchecked)),\(format(validate)),"
        csv += "\(t.lineArt?.strokes.count ?? 0),\(t.edges.count),\(fnv(next.encoded())),\(outcome.changed),\(declined)\n"
        if outcome.changed && outcome.declined == nil {
            if TemplateEditor.isRecolor(made) { recolors.append(made) }
            t = next
        }
    }
    try csv.write(toFile: args[4], atomically: true, encoding: .utf8)
    print("apply \(Int(sums.apply)) ms, apply(verify: false) \(Int(sums.unchecked)) ms, validate alone \(Int(sums.validate)) ms over \(list.count) edits")
    exit(0)
}

if args[1] == "probe" {
    // What a kept template costs: its bytes in memory, encoded, the time to encode and decode
    // it, and how much of its encoding the template before it shares (content-defined chunks).
    guard args.count >= 4 else { fail("editor-bench probe <template.pbnt> <edits.json> [every]") }
    let list = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
    let every = args.count > 4 ? Int(args[4]) ?? 100 : 100
    func raw(_ t: Template) -> Int {
        func b<T>(_ a: [T]) -> Int { a.count * MemoryLayout<T>.stride }
        var n = b(t.palette) + b(t.regions) + b(t.points) + b(t.edges) + b(t.ringEdges) + b(t.rings) + b(t.labels)
        n += b(t.mesh.vertices) + b(t.mesh.vertexRegion) + b(t.mesh.indices) + b(t.regionMap.storage) + b(t.detailRegions)
        if let a = t.lineArt { n += b(a.edgeLayers) + b(a.edgeWeights) + b(a.strokePoints) + b(a.strokes) + b(a.writingStrokes) }
        return n
    }
    func chunks(_ d: Data) -> [Data] {
        var out: [Data] = [], start = 0, h: UInt32 = 0
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            for i in 0..<p.count {
                h = (h << 1) &+ UInt32(truncatingIfNeeded: (Int(p[i]) &* 2654435761) >> 7)
                if (h & 0x7FF == 0 && i - start >= 256) || i - start >= 16384 { out.append(d[start...i]); start = i + 1 }
            }
        }
        if start < d.count { out.append(d[start...]) }
        return out
    }
    do {
        var runs = 0, last = UInt32.max
        for v in base.regionMap.storage { if v != last { runs += 1; last = v } }
        let mesh = base.mesh.vertices.count * 8 + base.mesh.vertexRegion.count * 4 + base.mesh.indices.count * 4
        print("base \(base.width)×\(base.height): map runs \(runs * 8 / 1000) KB, mesh \(mesh / 1000) KB, points \(base.points.count * 8 / 1000) KB")
    }
    var trail = EditTrail(base: base)
    var seen = Set<Data>()
    print("i,regionsMapMB,rawMB,encodedKB,encodeMs,decodeMs,roundTrip,newChunkKB")
    for (i, e) in list.enumerated() {
        trail.add(e)
        guard (i + 1) % every == 0 || i + 1 == list.count || i < 3 else {
            if (i + 1) % every >= every - 2 { for c in chunks(trail.template.encoded()) { seen.insert(c) } }
            continue
        }
        let t = trail.template
        let (enc, encMs) = timed { t.encoded() }
        let (dec, decMs) = try timed { try Template(encoded: enc) }
        var fresh = 0
        for c in chunks(enc) where !seen.contains(c) { fresh += c.count; seen.insert(c) }
        let mapMB = Double(t.regionMap.storage.count * 4) / 1e6
        print("\(i + 1),\(format(mapMB)),\(format(Double(raw(t)) / 1e6)),\(enc.count / 1000),\(format(encMs)),\(format(decMs)),\(dec == t),\(fresh / 1000)")
    }
    exit(0)
}

if args[1] == "sizes" {
    // `editor-bench sizes <template.pbnt>`: what a template holds, array by array, in bytes as
    // laid in memory (what a trail's kept templates cost), beside its encoding.
    guard args.count == 3 else { fail("editor-bench sizes <template.pbnt>") }
    let t = try Template(encoded: try Data(contentsOf: URL(fileURLWithPath: args[2])))
    func mb<T>(_ a: [T]) -> String { String(format: "%.2f MB (%d)", Double(a.count * MemoryLayout<T>.stride) / 1e6, a.count) }
    print("palette \(mb(t.palette)), regions \(mb(t.regions)), points \(mb(t.points)), edges \(mb(t.edges))")
    print("ringEdges \(mb(t.ringEdges)), rings \(mb(t.rings)), labels \(mb(t.labels))")
    print("mesh vertices \(mb(t.mesh.vertices)), vertexRegion \(mb(t.mesh.vertexRegion)), indices \(mb(t.mesh.indices))")
    print("regionMap \(mb(t.regionMap.storage)), detail \(mb(t.detailRegions))")
    if let l = t.lineArt {
        print("lineArt edgeLayers \(mb(l.edgeLayers)), strokePoints \(mb(l.strokePoints)), strokes \(mb(l.strokes))")
    }
    print("encoded \(String(format: "%.2f", Double(t.encoded().count) / 1e6)) MB")
    exit(0)
}

if args[1] == "state" {
    guard args.count == 6, let n = Int(args[4]) else { fail("editor-bench state <template.pbnt> <edits.json> <N> <out.pbnt>") }
    let list = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
    let (laid, ms) = try timed { try TemplateEditor.apply(Array(list.prefix(n)), to: base) }
    try laid.template.encoded().write(to: URL(fileURLWithPath: args[5]))
    print("\(min(n, list.count)) edits laid in \(Int(ms)) ms: \(laid.template.regions.count) regions, \(laid.template.edges.count) edges, \(laid.template.lineArt?.strokes.count ?? 0) strokes")
    exit(0)
}

if args[1] == "profile" {
    // `--untold`: lay each line as Refine does in a quiet spell, a graze not told (laid once).
    let untold = args.contains("--untold")
    let args = args.filter { $0 != "--untold" }
    guard args.count >= 7, let from = Int(args[5]), let k = Int(args[6]) else {
        fail("editor-bench profile <base.pbnt> <working.ppm> <edits.json> <from> <K> [<state.pbnt>] [--untold]")
    }
    let photo = try Netpbm.read(try Data(contentsOf: URL(fileURLWithPath: args[3])))
    let list = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: args[4])))
    var trail: EditTrail
    if args.count >= 8 {
        let state = try Template(encoded: try Data(contentsOf: URL(fileURLWithPath: args[7])))
        trail = EditTrail(base: state)
    } else {
        trail = EditTrail(base: base)
        try trail.move(to: Array(list.prefix(from)))
    }
    var paintMs = 0.0, addMs = 0.0, small = 0
    for edit in list.dropFirst(from).prefix(k) {
        var bare = edit
        if case .draw(let points, let closed, _, let asDrawn) = edit { bare = .draw(points: points, closed: closed, paints: nil, asDrawn: asDrawn) }
        let t = trail.template
        let (painted, p) = timed { TemplateEditor.painted(bare, on: t, photo: photo) }
        let (laid, a) = timed { trail.lay(painted, tellingGrazes: !untold) }
        if case .made(true) = laid.verdict { small += 1 }
        paintMs += p; addMs += a
    }
    print("\(k) edits from \(from): painted \(format(paintMs / Double(max(k, 1)))) ms, add \(format(addMs / Double(max(k, 1)))) ms a line, \(small) too small, template \(fnv(trail.template.encoded()))")
    exit(0)
}

if args[1] == "history" {
    try historyBench(args)
    exit(0)
}

if args[1] == "trail" {
    try trailBench(args)
    exit(0)
}

guard args[1] == "run", args.count >= 7 else {
    fail("editor-bench run <template.pbnt> <working.ppm> <N> <seed> <outdir> [draw|all|merge|trace] [--undo] [--resume] [--blank] [--editor V]")
}
let photo = try Netpbm.read(try Data(contentsOf: URL(fileURLWithPath: args[3])))
guard let count = Int(args[4]), let seed = UInt64(args[5]) else { fail("N and seed are whole numbers") }
let out = args[6]
let editorFlag = args.firstIndex(of: "--editor")
let editor = editorFlag.flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? TemplateEditor.version
let mix = args.indices.dropFirst(7).first { !args[$0].hasPrefix("--") && $0 != editorFlag.map { $0 + 1 } }.map { args[$0] } ?? "all"
let timesUndo = args.contains("--undo")
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

nonisolated(unsafe) var rng = SplitMix64(seed: seed)
func unit() -> Float { rng.nextFloat() }
func below(_ n: Int) -> Int { Int(rng.next() % UInt64(max(n, 1))) }

func edgePoint(_ t: Template, inkOnly: Bool) -> SIMD2<Float>? {
    for _ in 0..<20 {
        let e = below(t.edges.count)
        if inkOnly, let art = t.lineArt, !LineLayer.isDrawn(art.edgeLayers[e]) { continue }
        let edge = t.edges[e]
        return t.points[Int(edge.pointStart) + below(Int(edge.pointCount))]
    }
    return nil
}

func clamped(_ p: SIMD2<Float>, _ t: Template) -> SIMD2<Float> {
    SIMD2(min(max(p.x, 0), Float(t.width)), min(max(p.y, 0), Float(t.height)))
}

/// A hand-drawn line from `p` to `q`: a few points, wavering across it.
func wiggly(from p: SIMD2<Float>, to q: SIMD2<Float>, _ t: Template) -> [SIMD2<Float>] {
    let n = 4 + below(10)
    let d = q - p, normal = SIMD2(-d.y, d.x) / max(1, (d.x * d.x + d.y * d.y).squareRoot())
    return (0...n).map { i in
        let f = Float(i) / Float(n)
        let off: Float = (i == 0 || i == n) ? 0 : (unit() - 0.5) * 3
        return clamped(p + d * f + normal * off, t)
    }
}

func randomColor() -> SIMD3<Float> { SIMD3(0.3 + 0.6 * unit(), (unit() - 0.5) * 0.3, (unit() - 0.5) * 0.3) }

func makeEdit(_ t: Template) -> TemplateEditor.Edit {
    let anywhere = SIMD2(unit() * Float(t.width), unit() * Float(t.height))
    let label = t.labels.isEmpty ? anywhere : t.labels[below(t.labels.count)].position
    var roll = unit()
    if mix == "draw" { roll = 0 }
    if mix == "merge" { roll = 0.55 }
    // A painter tracing a painting: pen lines mostly, then fills, a rub now and then.
    if mix == "trace" { roll = roll < 0.88 ? unit() * 0.43 : roll < 0.97 ? 0.45 : 0.70 }
    switch roll {
    case ..<0.30:
        // A pen line from ink across an area, as drawn.
        let p = edgePoint(t, inkOnly: true) ?? anywhere
        let angle = unit() * 2 * .pi, length = 15 + unit() * 80
        let q = clamped(p + SIMD2(cos(angle), sin(angle)) * length, t)
        return .draw(points: wiggly(from: p, to: q, t), closed: false, paints: nil, asDrawn: true)
    case ..<0.40:
        let angle = unit() * 2 * .pi, length = 10 + unit() * 60
        let q = clamped(anywhere + SIMD2(cos(angle), sin(angle)) * length, t)
        return .draw(points: wiggly(from: anywhere, to: q, t), paints: nil, asDrawn: true)
    case ..<0.43:
        let r = 6 + unit() * 20
        let points = (0..<24).map { i in
            clamped(anywhere + SIMD2(cos(Float(i) / 24 * 2 * .pi), sin(Float(i) / 24 * 2 * .pi)) * r, t)
        }
        return .draw(points: points, closed: true, paints: nil, asDrawn: true)
    case ..<0.52:
        let paint = t.palette.isEmpty ? randomColor() : t.palette[below(t.palette.count)].oklab
        return .fill(at: label, color: unit() < 0.7 ? paint : randomColor())
    case ..<0.55:
        return .paintArea(at: label, color: t.palette[below(t.palette.count)].oklab)
    case ..<0.62:
        // A merge across a boundary between two areas.
        for _ in 0..<20 {
            let e = t.edges[below(t.edges.count)]
            guard e.right != BoundaryEdge.outside, e.pointCount >= 2 else { continue }
            let k = Int(e.pointStart) + below(Int(e.pointCount) - 1)
            let p0 = t.points[k], p1 = t.points[k + 1], m = (p0 + p1) / 2, d = p1 - p0
            let n = SIMD2(-d.y, d.x) / max(1e-3, (d.x * d.x + d.y * d.y).squareRoot())
            return .merge(points: [clamped(m - n * 2, t), clamped(m + n * 2, t)])
        }
        return .merge(points: [anywhere, anywhere + 4])
    case ..<0.74:
        let p = edgePoint(t, inkOnly: true) ?? anywhere
        let path = (0..<(3 + below(6))).map { _ in clamped(p + SIMD2(unit() - 0.5, unit() - 0.5) * 20, t) }
        return .erase(path: path, radius: 3 + unit() * 6)
    case ..<0.80:
        let p = edgePoint(t, inkOnly: true) ?? anywhere
        return .eraseLine(at: clamped(p + SIMD2(unit() - 0.5, unit() - 0.5) * 4, t), reach: 8)
    case ..<0.84:
        let path = (0..<6).map { i in clamped(anywhere + SIMD2(Float(i) * 4, (unit() - 0.5) * 6), t) }
        return .brush(path: path, radius: 4 + unit() * 6, color: t.palette[below(t.palette.count)].oklab)
    case ..<0.89:
        let p = edgePoint(t, inkOnly: unit() < 0.5) ?? anywhere
        let to = clamped(p + SIMD2(unit() - 0.5, unit() - 0.5) * 12, t)
        return .reshape(from: p, to: to, reach: 8, target: unit() < 0.5 ? .ink : .edge)
    case ..<0.92:
        return .moveLabel(from: label, to: label + SIMD2(unit() - 0.5, unit() - 0.5) * 6, reach: 8)
    case ..<0.95:
        let p = edgePoint(t, inkOnly: true) ?? anywhere
        let angle = unit() * 2 * .pi
        return .cellEdge(points: wiggly(from: p, to: clamped(p + SIMD2(cos(angle), sin(angle)) * 40, t), t), closed: false)
    case ..<0.99:
        let from = t.palette[below(t.palette.count)].oklab
        let to = from + SIMD3((unit() - 0.5) * 0.1, (unit() - 0.5) * 0.06, (unit() - 0.5) * 0.06)
        return .repaint(from: from, to: to, family: unit() < 0.3)
    default:
        return TemplateEditor.look(TemplateEditor.Look.allCases[below(4)], strength: 0.2 + 0.3 * unit(), on: t)
    }
}

// Written as it goes, so a run stopped early still says how far it got; with --resume, a run
// stopped early goes on from its last save (edits.json and resume.json, every 100 edits).
struct Resume: Codable { var next: Int; var state: UInt64; var drawn: Int }
let resumeURL = URL(fileURLWithPath: out + "/resume.json"), editsURL = URL(fileURLWithPath: out + "/edits.json")
let resumed = args.contains("--resume") ? (try? JSONDecoder().decode(Resume.self, from: Data(contentsOf: resumeURL))) : nil
// --blank starts from a blank page on the photo (Refine's Start From › Blank, From Scratch).
let start = args.contains("--blank")
    ? try TemplateEditor.blank(width: base.width, height: base.height, photo: photo, colorSpace: base.colorSpace) : base
var trail = EditTrail(base: start, editor: editor)
try start.encoded().write(to: URL(fileURLWithPath: out + "/base.pbnt"))
var drawn = 0
var first = 0
if let resumed {
    for edit in try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: editsURL)) { trail.add(edit) }
    rng.state = resumed.state
    drawn = resumed.drawn
    first = resumed.next
    print("resumed at step \(first) with \(trail.edits.count) edits")
} else {
    guard FileManager.default.createFile(atPath: out + "/steps.csv", contents: nil) else { fail("cannot write \(out)/steps.csv") }
}
let steps = try FileHandle(forWritingTo: URL(fileURLWithPath: out + "/steps.csv"))
if resumed == nil {
    steps.write(Data("i,kind,verdict,paintMs,addMs,regions,edges,points,palette,labels,strokes,drawn,triangles,minLabelRadius,hash\n".utf8))
} else {
    // The steps after the last save are made again.
    let lines = try String(contentsOfFile: out + "/steps.csv", encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
    let keep = lines.prefix(first + 1).joined(separator: "\n") + "\n"
    try steps.truncate(atOffset: 0)
    steps.write(Data(keep.utf8))
}
var tally: [String: (made: Int, nothing: Int, declined: Int)] = [:]
var totals = (add: 0.0, paint: 0.0)
print("base: \(start.width)×\(start.height), \(start.regions.count) regions, \(start.edges.count) edges, \(start.points.count) points")
for i in first..<count {
    let t = trail.template
    let (edit, paint) = timed { TemplateEditor.painted(makeEdit(t), on: t, photo: photo, editor: editor) }
    let (verdict, add) = timed { trail.add(edit) }
    totals.add += add; totals.paint += paint
    let kind = edit.kind.rawValue
    var c = tally[kind] ?? (0, 0, 0)
    let said: String
    switch verdict {
    case .made: c.made += 1; said = "made"; if case .draw = edit { drawn += 1 }
    case .nothing: c.nothing += 1; said = "nothing"
    case .declined: c.declined += 1; said = "declined"
    }
    tally[kind] = c
    let n = trail.template
    var csv = "\(i),\(kind),\(said),\(format(paint)),\(format(add)),\(n.regions.count),\(n.edges.count),\(n.points.count),"
    csv += "\(n.palette.count),\(n.labels.count),\(n.lineArt?.strokes.count ?? 0),\(drawn),\(n.mesh.indices.count / 3),"
    csv += "\(n.labels.map(\.radius).min() ?? 0),\(fnv(n.encoded()))\n"
    steps.write(Data(csv.utf8))
    if (i + 1) % 100 == 0 || i + 1 == count {
        try JSONEncoder().encode(trail.edits).write(to: editsURL, options: .atomic)
        try JSONEncoder().encode(Resume(next: i + 1, state: rng.state, drawn: drawn)).write(to: resumeURL, options: .atomic)
        print("after \(i + 1): \(trail.edits.count) made, \(drawn) pen lines, \(n.edges.count) edges, add \(Int(totals.add)) ms in all")
    }
}
try steps.close()
for (kind, c) in tally.sorted(by: { $0.key < $1.key }) { print("  \(kind): made \(c.made), nothing \(c.nothing), declined \(c.declined)") }

let final = trail.template
let report = final.validate(minLabelRadius: LabelSizing.minimumRadius)
print("final: valid \(report.isValid), hash \(fnv(final.encoded()))")
try final.encoded().write(to: URL(fileURLWithPath: out + "/final.pbnt"))
let list = trail.edits
try JSONEncoder().encode(list).write(to: URL(fileURLWithPath: out + "/edits.json"))

var again = EditTrail(base: start, editor: editor)
let (replayed, replayMs) = try timed { try again.move(to: list) }
print("laid again from the base: \(Int(replayMs)) ms, made \(replayed.made), left \(replayed.left), same \(again.template == final)")
if timesUndo {
    for k in [1, 5, 10, 50] where k < list.count {
        var undone = trail
        let (_, ms) = try timed { try undone.move(to: Array(list.dropLast(k))) }
        print("undo \(k): \(format(ms)) ms")
    }
}
