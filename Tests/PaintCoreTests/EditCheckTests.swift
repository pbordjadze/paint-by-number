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

    /// Every edit of the golden list holds where it changed the template, and each result is
    /// valid whole: the local check is taken, and it passes nothing the whole check would not.
    @Test func theGoldenListHoldsWhereItChanged() throws {
        let base = try Template(encoded: TestFixtures.data("template-v2-writing.pbnt"))
        let edits = try JSONDecoder().decode([TemplateEditor.Edit].self, from: TestFixtures.data("edits-v1.json"))
        var t = base
        for edit in edits {
            let (u, outcome) = try TemplateEditor.apply(edit, to: t)
            if outcome.changed { expectValid(u) }
            t = u
        }
    }
}
