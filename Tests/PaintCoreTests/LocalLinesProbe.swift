import Foundation
import Testing
@testable import PaintCore

/// A measurement, not a check: one list of edits laid by editor 10 and by editor 11, edit by
/// edit, as `EditTrail` lays a painting's, and the areas each edit cut off compared: whether a
/// shape editor 10 closed is lost to editor 11's local lines (`TemplateEditor.Rules.localLines`).
/// Runs only with `LOCAL_LINES_BASE` and `LOCAL_LINES_LIST` set (an `editor-bench run`'s base.pbnt
/// and edits.json): `PBN_MOUNT=<folder> PBN_ENV="LOCAL_LINES_BASE LOCAL_LINES_LIST"
/// LOCAL_LINES_BASE=… LOCAL_LINES_LIST=… tools/swift.sh test --filter LocalLinesProbe`.
/// Prints the edits whose splits differ, and the totals.
@Suite("Local lines probe")
struct LocalLinesProbe {
    @Test func splitsByEditor() throws {
        let env = ProcessInfo.processInfo.environment
        guard let b = env["LOCAL_LINES_BASE"], let l = env["LOCAL_LINES_LIST"] else { return }
        let base = try Template(encoded: Data(contentsOf: URL(fileURLWithPath: b)))
        let edits = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: l)))
        var ten = base, eleven = base
        var split = (ten: 0, eleven: 0), lost = 0, gained = 0, apart = 0
        for (k, edit) in edits.enumerated() {
            // Each laid on the template the other editor's list made so far would differ from; so
            // both on editor 10's, the same template, to compare what one edit cuts.
            let a = try TemplateEditor.apply(edit, to: ten, editor: 10)
            let c = try TemplateEditor.apply(edit, to: ten, editor: 11)
            split.ten += a.outcome.regionsSplit
            split.eleven += c.outcome.regionsSplit
            if a.outcome.regionsSplit > c.outcome.regionsSplit {
                lost += 1
                print("edit \(k): editor 10 split \(a.outcome.regionsSplit), 11 split \(c.outcome.regionsSplit), too small \(a.outcome.tooSmall.count)/\(c.outcome.tooSmall.count)")
                // Each piece editor 10 made: its area, and how far its outline comes to the line
                // (a piece the line doesn't bound is editor 11's to leave).
                if case .draw(let points, let closed, _, _) = edit {
                    let line = closed ? points + points.prefix(1) : points
                    for r in a.outcome.pieces where r < a.template.regions.count {
                        let region = a.template.regions[r]
                        var near = Float.infinity
                        for k in 0..<Int(region.ringCount) {
                            for q in a.template.polygon(of: a.template.rings[Int(region.ringStart) + k]) {
                                for (u, v) in zip(line, line.dropFirst()) {
                                    let d = v - u, t = max(0, min(1, ((q - u) * d).sum() / max((d * d).sum(), 1e-9)))
                                    near = min(near, ((q - (u + t * d)) * (q - (u + t * d))).sum().squareRoot())
                                }
                            }
                        }
                        let kept = c.template.regions.contains { abs($0.area - region.area) < 1e-3 && $0.bounds == region.bounds }
                        print("  piece \(r): area \(region.area), outline to the line \(near), in 11's too \(kept)")
                    }
                    print("  11's pieces: \(c.outcome.pieces.map { c.template.regions[$0].area })")
                    if env["LOCAL_LINES_DUMP"] != nil {
                        print("  line \(line)")
                        let art = c.template.lineArt!
                        for piece in c.outcome.pieces where c.template.regions[piece].area > 400 && c.template.regions[piece].area < 600 {
                            for (i, st) in art.strokes.enumerated() where Int(st.region) == piece {
                                let pts = art.strokePoints[Int(st.pointStart)..<Int(st.pointStart + st.pointCount)]
                                print("  stroke \(i) layer \(st.layer): \(Array(pts))")
                            }
                            print("  outline: \(c.template.polygon(of: c.template.rings[Int(c.template.regions[piece].ringStart)]))")
                        }
                        try ten.encoded().write(to: URL(fileURLWithPath: b + ".before\(k).pbnt"))
                        try JSONEncoder().encode([edit]).write(to: URL(fileURLWithPath: b + ".edit\(k).json"))
                    }
                }
            } else if a.outcome.regionsSplit < c.outcome.regionsSplit {
                gained += 1
            }
            if a.template.regions.count != c.template.regions.count { apart += 1 }
            ten = a.template
            eleven = try TemplateEditor.apply(edit, to: eleven, editor: 11).template
        }
        print("""
            \(edits.count) edits: split editor 10 \(split.ten), editor 11 \(split.eleven); edits splitting less with 11 \(lost), \
            more \(gained), area counts apart \(apart); laid whole: \(ten.regions.count) and \(eleven.regions.count) areas
            """)
    }
}
