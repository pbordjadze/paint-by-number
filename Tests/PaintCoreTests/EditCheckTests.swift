import Foundation
import Testing
@testable import PaintCore

/// Editor 11's check of an edit where it changed the template (`EditWork.changesHold`): it finds
/// what the whole check (`Template.validate`) finds in what the edit made, and passes what holds,
/// so an edit falls back to the whole check only where something is wrong.
@Suite("Edit check")
struct EditCheckTests {
    /// The blank page with a loop cut out of it: two areas, a stroke round the inner one.
    static func looped() throws -> Template {
        let t = try BlankTemplateTests.blank()
        let loop = TemplateEditor.Edit.draw(points: [SIMD2(20, 30), SIMD2(60, 30), SIMD2(60, 90), SIMD2(20, 90)], closed: true)
        return try TemplateEditor.apply([loop], to: t).template
    }

    static func holds(_ change: (inout EditWork) -> Void, on t: Template) throws -> (holds: Bool, valid: Bool) {
        var work = try EditWork(t)
        change(&work)
        let (result, mapping) = try work.finish()
        let holds = work.changesHold(in: result, laidOn: t, mapping: mapping, minLabelRadius: LabelSizing.minimumRadius)
        return (holds, result.validate(minLabelRadius: LabelSizing.minimumRadius).isValid)
    }

    @Test func whatHoldsPassesAndWhatDoesntIsFound() throws {
        let t = try Self.looped()
        let inside = try TemplateEditorTests.region(t, 40, 60)
        let label = t.labels(ofRegion: inside).first!

        // Nothing changed, and a number moved a little within its area: both hold.
        #expect(try Self.holds({ _ in }, on: t) == (true, true))
        var nudged = label
        nudged.position += SIMD2(1, 0)
        nudged.radius = min(label.radius, 10)
        #expect(try Self.holds({ $0.labels[inside] = [nudged] }, on: t) == (true, true))

        // A number moved out of its area, and one claiming more room than there is.
        var out = label
        out.position = SIMD2(120, 60)
        #expect(try Self.holds({ $0.labels[inside] = [out] }, on: t) == (false, false))
        var roomy = label
        roomy.radius = 40
        #expect(try Self.holds({ $0.labels[inside] = [roomy] }, on: t) == (false, false))
    }

    /// Lays `edits` on `base` edit by edit, as Refine does, watching the check: the edits it
    /// passed, and those it sent to the whole check.
    static func watched(_ edits: [TemplateEditor.Edit], on base: Template) throws -> CheckWatch {
        let watch = CheckWatch()
        try CheckWatch.$current.withValue(watch) {
            var trail = EditTrail(base: base)
            for edit in edits { trail.add(edit) }
        }
        return watch
    }

    /// The golden list (every kind of edit, on a coloring book with writing): the check is taken
    /// for every edit that changed the template, and never passes one `validate` finds a fault in.
    @Test func theGoldenListHoldsWhereItChanged() throws {
        let base = try Template(encoded: TestFixtures.data("template-v2-writing.pbnt"))
        let edits = try JSONDecoder().decode([TemplateEditor.Edit].self, from: TestFixtures.data("edits-v1.json"))
        let watch = try Self.watched(edits, on: base)
        #expect(watch.heldInvalid == 0)
        #expect(watch.held >= 12 && watch.sent == 0, "held \(watch.held), sent \(watch.sent)")
    }

    /// A long seeded list on a blank page, as a page traced from scratch grows: lines from ink to
    /// ink and free ones, closed shapes, fills and rubs. The check passes nearly all of them, and
    /// never one `validate` finds a fault in. With `EDIT_CHECK_BASE` and `EDIT_CHECK_LIST` set (a
    /// `template.pbnt` and a list's `edits.json`, an `editor-bench run`'s base.pbnt and
    /// edits.json), that list instead: `PBN_MOUNT=<folder> PBN_ENV="EDIT_CHECK_BASE EDIT_CHECK_LIST"`.
    @Test func aLongListHoldsWhereItChanged() throws {
        let env = ProcessInfo.processInfo.environment
        let base: Template, edits: [TemplateEditor.Edit]
        if let b = env["EDIT_CHECK_BASE"], let l = env["EDIT_CHECK_LIST"] {
            base = try Template(encoded: Data(contentsOf: URL(fileURLWithPath: b)))
            edits = try JSONDecoder().decode([TemplateEditor.Edit].self, from: Data(contentsOf: URL(fileURLWithPath: l)))
        } else {
            base = try BlankTemplateTests.blank()
            var rng = SplitMix64(seed: 11)
            func point() -> SIMD2<Float> { SIMD2(rng.nextFloat() * 170 - 5, rng.nextFloat() * 130 - 5) }
            var list: [TemplateEditor.Edit] = []
            for k in 0..<240 {
                switch k % 8 {
                case 6:
                    list.append(.fill(at: point(), color: BlankTemplateTests.lab(BlankTemplateTests.blue)))
                case 7:
                    let p = point()
                    list.append(.erase(path: [p, p + SIMD2(4, 2)], radius: 2))
                case 5:
                    let c = point(), r = 3 + rng.nextFloat() * 12
                    list.append(.draw(points: (0..<8).map { i in
                        let a = Float(i) * .pi / 4
                        return c + r * SIMD2(cos(a), sin(a))
                    }, closed: true))
                default:
                    let a = point()
                    let b = a + SIMD2(rng.nextFloat() * 60 - 30, rng.nextFloat() * 60 - 30)
                    list.append(.draw(points: [a, (a + b) / 2 + SIMD2(rng.nextFloat() * 6 - 3, 0), b]))
                }
            }
            edits = list
        }
        let watch = try Self.watched(edits, on: base)
        print("held \(watch.held) (invalid \(watch.heldInvalid)), sent \(watch.sent) (valid \(watch.sentValid)) of \(edits.count)")
        #expect(watch.heldInvalid == 0)
        #expect(watch.held >= 100 && watch.held >= 9 * (watch.held + watch.sent) / 10, "held \(watch.held), sent \(watch.sent)")
    }
}
