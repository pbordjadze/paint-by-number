import Foundation
import PaintCore

// `editor-bench history <template.pbnt> <edits.json> <N>`: what Refine's history costs on a list's
// first N edits, each step timed on its own from the trail as the adds left it: Undo of 1 to 300
// edits in one move, Redo after an Undo, Cancel to 300 edits back, a fill taken back at three
// depths, and the list laid whole from the base (✎ Change reopened without a kept trail). It uses
// only `EditTrail`'s `add` and `move(to:)`, so it builds against any commit (with Trail.swift and
// its line in main.swift left out), and two builds' numbers compare step for step.

func isFill(_ edit: TemplateEditor.Edit) -> Bool {
    if case .fill = edit { return true }
    return false
}

func historyBench(_ args: [String]) throws {
    guard args.count >= 5, let n = Int(args[4]) else { fail("editor-bench history <template.pbnt> <edits.json> <N>") }
    let base = try Template(encoded: try Data(contentsOf: URL(fileURLWithPath: args[2])))
    let all = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
    let list = Array(all.prefix(n))
    var trail = EditTrail(base: base)
    var adds = 0.0
    for edit in list { adds += timed { trail.add(edit) }.1 }
    print("\(list.count) edits added: \(format(adds / Double(max(list.count, 1)))) ms each")
    func step(_ name: String, from start: EditTrail, to target: [TemplateEditor.Edit]) throws -> EditTrail {
        var moved = start
        let (replay, ms) = try timed { try moved.move(to: target) }
        print("\(name): \(format(ms)) ms (\(replay.made + replay.left) laid)")
        return moved
    }
    for k in [1, 2, 3, 4, 5, 10, 50, 300] where k <= list.count {
        let undone = try step("undo \(k)", from: trail, to: Array(list.dropLast(k)))
        if k == 1 || k == 4 { _ = try step("  its redo", from: undone, to: list) }
    }
    for depth in [10, 100, 1000] where depth < list.count {
        guard let at = list.indices.reversed().first(where: { list.count - $0 >= depth && isFill(list[$0]) }) else { continue }
        var target = list
        target.remove(at: at)
        let taken = try step("fill taken back \(list.count - at) from the end", from: trail, to: target)
        _ = try step("  its undo", from: taken, to: list)
    }
    _ = try step("laid whole from the base", from: EditTrail(base: base), to: list)
}
