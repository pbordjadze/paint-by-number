import Foundation
import PaintCore

// `editor-bench trail <template.pbnt> <edits.json> <N> [--check] [--steps <out.csv>] [--adds-only]
// [--save <template.pbnt>] [--photo <working.ppm>] [--no-take-back]`: Refine's history on a list's first N edits, timed as the app asks
// for it (`EditTrail`): the edits added one by one (Refine opened 300 edits before the end,
// `markOpening`), Undo 300 times in a row and Redo as many,
// Cancel, a fill taken out of the middle at three depths and its Undo, the same fill taken out
// where it lies (editor 12's `.clearFill`) and its Undo, and the trail taken up
// again (`EditTrail(base:resuming:)`, ✎ Change reopened); with what the trail holds after each.
// Every template a step shows is checked byte for byte against the template the same list makes
// laid edit by edit from the base (the hashes of the adds for prefixes; with --check, a fresh
// trail laying each fill's list whole, minutes at thousands of edits). --steps writes each add's
// kind, verdict, milliseconds, pen lines so far, template hash and a hash of the editor's whole
// outcome (its counts, the too-small pieces, the regions touched) in `run`'s steps.csv columns,
// so compare.py compares two builds' adds edit for edit; --adds-only stops after the adds, and
// --save writes the template they made; --no-take-back skips taking fills out of the list (tens
// of minutes at 10,000 edits), timing only the clears in place.

/// The process's resident memory now and at its peak, from /proc (Linux), in MB.
func residentMB() -> String {
    guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) else { return "?" }
    func field(_ name: String) -> String {
        guard let line = status.split(separator: "\n").first(where: { $0.hasPrefix(name) }),
              let kb = line.split(separator: " ").dropFirst().compactMap({ Int($0) }).first else { return "?" }
        return String(kb / 1024)
    }
    return "resident \(field("VmRSS:")) MB, peak \(field("VmHWM:")) MB"
}

func trailBench(_ args: [String]) throws {
    guard args.count >= 5, let n = Int(args[4]) else { fail("editor-bench trail <template.pbnt> <edits.json> <N> [--check]") }
    let base = try Template(encoded: try Data(contentsOf: URL(fileURLWithPath: args[2])))
    let all = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
    let wanted = Array(all.prefix(n))
    let checksWhole = args.contains("--check")
    let stepsPath = args.firstIndex(of: "--steps").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    var csv = "i,kind,verdict,addMs,drawn,hash,outcome\n", drawn = 0
    // The opening as near 300 edits back as the edits made allow (`opening` is its count).
    let openingAt = max(0, wanted.count - 300)
    var opening = 0

    func mb(_ bytes: Int) -> String { format(Double(bytes) / 1e6) }
    func held(_ t: EditTrail) -> String {
        let h = t.holding
        return "held \(h.decoded) decoded + \(h.encoded) encoded (\(mb(h.encodedBytes)) MB)"
    }
    func stats(_ name: String, _ times: [Double]) {
        guard !times.isEmpty else { return }
        let sorted = times.sorted()
        let p50 = sorted[sorted.count / 2], p95 = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
        print("\(name): \(times.count) steps, median \(format(p50)) ms, p95 \(format(p95)) ms, max \(format(sorted.last!)) ms, total \(format(times.reduce(0, +) / 1000)) s")
    }

    // The adds, each prefix's hash kept as the truth the rest is checked against.
    var trail = EditTrail(base: base)
    var hashes = [fnv(base.encoded())]
    var adds: [Double] = []
    var mismatches = 0
    // An edit this build doesn't make (a list a build with another editor made) is left out,
    // and the list is the edits made.
    var list: [TemplateEditor.Edit] = [], notMade = 0
    if openingAt == 0 { trail.markOpening() }
    for (k, edit) in wanted.enumerated() {
        let (laid, ms) = timed { trail.lay(edit) }
        let verdict = laid.verdict
        if verdict.isMade {
            list.append(edit)
            adds.append(ms)
            hashes.append(fnv(trail.template.encoded()))
            if edit.kind == .draw { drawn += 1 }
        } else {
            notMade += 1
        }
        if stepsPath != nil {
            let said = "\(verdict)".replacingOccurrences(of: ",", with: ";")
            let outcome = fnv(Data(String(describing: laid.outcome).utf8))
            csv += "\(k),\(edit.kind.rawValue),\(said),\(format(ms)),\(drawn),\(verdict.isMade ? hashes[hashes.count - 1] : "-"),\(outcome)\n"
        }
        if k + 1 == openingAt { trail.markOpening(); opening = list.count }
    }
    if notMade > 0 { print("\(notMade) of the \(wanted.count) edits not made by this build, left out") }
    print("base \(base.width)×\(base.height), \(list.count) edits, template \(mb(trail.template.encoded().count)) MB encoded, an edit \(MemoryLayout<TemplateEditor.Edit>.stride) B in a list")
    stats("add (with the stops' keeping)", adds)
    print("after the adds: \(held(trail)), \(residentMB())")
    if let stepsPath { try csv.write(toFile: stepsPath, atomically: true, encoding: .utf8) }
    if let i = args.firstIndex(of: "--save"), i + 1 < args.count {
        try trail.template.encoded().write(to: URL(fileURLWithPath: args[i + 1]))
    }
    if args.contains("--adds-only") { return }
    func check(_ t: EditTrail, _ count: Int, _ what: String) {
        if fnv(t.template.encoded()) != hashes[count] { mismatches += 1; print("MISMATCH: \(what) at \(count)") }
    }

    let steps = min(300, list.count)
    var undos: [Double] = []
    for k in 1...steps {
        let (_, ms) = try timed { try trail.move(to: Array(list.prefix(list.count - k)), tellingGrazes: false) }
        undos.append(ms)
        check(trail, list.count - k, "undo \(k)")
    }
    stats("undo ×\(steps) in a row", undos)
    print("  first 10: \(undos.prefix(10).map(format).joined(separator: " "))")
    print("  after: \(held(trail))")
    var redos: [Double] = []
    for k in stride(from: steps - 1, through: 0, by: -1) {
        let (_, ms) = try timed { try trail.move(to: Array(list.prefix(list.count - k)), tellingGrazes: false) }
        redos.append(ms)
        check(trail, list.count - k, "redo to \(list.count - k)")
    }
    stats("redo ×\(steps) in a row", redos)
    print("  after: \(held(trail))")

    // Cancel: back to the opening, then the edits again as Undo after Cancel would bring them.
    let (_, cancelMs) = try timed { try trail.move(to: Array(list.prefix(opening)), tellingGrazes: false) }
    check(trail, opening, "cancel")
    print("cancel (back \(list.count - opening) edits to the opening): \(format(cancelMs)) ms, \(held(trail))")
    let (_, backMs) = try timed { try trail.move(to: list, tellingGrazes: false) }
    check(trail, list.count, "undo of cancel")
    print("its undo (forward \(list.count - opening) edits): \(format(backMs)) ms")

    // A fill taken back from the middle, at three depths, and its Undo.
    for depth in [10, 100, 1000] where depth < list.count && !args.contains("--no-take-back") {
        guard let at = list.indices.reversed().first(where: { list.count - $0 >= depth && isFill(list[$0]) })
        else { continue }
        var target = list
        target.remove(at: at)
        let (replay, takeMs) = try timed { try trail.move(to: target, tellingGrazes: false) }
        var line = "fill taken back \(list.count - at) edits from the end: \(format(takeMs)) ms (\(replay.made + replay.left) laid)"
        if checksWhole {
            var fresh = EditTrail(base: base)
            let (_, wholeMs) = try timed { try fresh.move(to: target, tellingGrazes: false) }
            let same = fresh.template.encoded() == trail.template.encoded()
            if !same { mismatches += 1 }
            line += ", laid whole \(format(wholeMs)) ms, same bytes \(same)"
        }
        let (undoReplay, undoMs) = try timed { try trail.move(to: list, tellingGrazes: false) }
        check(trail, list.count, "undo of take-back")
        print(line + "; its undo \(format(undoMs)) ms (\(undoReplay.made + undoReplay.left) laid), \(held(trail))")
    }

    // The same fills taken out where they lie (editor 12: `.clearFill` laid after the rest, as
    // Refine's tap does when the fill took one area alone), and that clear's Undo. The clear takes
    // the photo's color there (`EditFills.clearing`) with --photo, else the fill's own, which
    // leaves a fill of an area that was a detail area already as it is.
    var clearPhoto: RGBAImage?
    if let i = args.firstIndex(of: "--photo"), i + 1 < args.count {
        clearPhoto = try Netpbm.read(try Data(contentsOf: URL(fileURLWithPath: args[i + 1])))
    }
    for depth in [10, 100, 1000] where depth < list.count {
        guard let at = list.indices.reversed().first(where: { list.count - $0 >= depth && isFill(list[$0]) }),
              case .fill(let point, let color) = list[at] else { continue }
        let fills = EditFills.cleared(by: point, edits: list, on: trail.template)
        guard fills.contains(at) else { print("fill \(list.count - at) from the end: no longer shows"); continue }
        guard trail.clearsInPlace(fills) else {
            print("fill \(list.count - at) from the end: joined cells, taken out of the list only"); continue
        }
        let clear = clearPhoto.flatMap { EditFills.clearing(by: point, on: trail, photo: $0) } ?? .clearFill(at: point, color: color)
        let (laid, clearMs) = timed { trail.lay(clear) }
        let detail = trail.template.region(at: point).map(trail.template.isDetailRegion) ?? true
        let (_, undoMs) = try timed { try trail.move(to: list, tellingGrazes: false) }
        check(trail, list.count, "undo of a clear")
        print("fill \(list.count - at) from the end taken out where it lies: \(format(clearMs)) ms (\(laid.verdict), area \(detail ? "STILL FILLED" : "cleared")); its undo \(format(undoMs)) ms, \(held(trail))")
    }

    // ✎ Change reopened on the trail kept at Done.
    let kept = trail.kept
    let (resumed, resumeMs) = timed { EditTrail(base: base, resuming: kept) }
    print("reopened from the kept trail: \(format(resumeMs)) ms, \(resumed.map { fnv($0.template.encoded()) == hashes[list.count] } == true ? "same bytes" : "MISMATCH")")
    print(residentMB())
    print(mismatches == 0 ? "every template the same bytes as laid edit by edit" : "\(mismatches) MISMATCHES")
}
