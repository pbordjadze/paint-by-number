import Foundation
import Testing
@testable import PaintCore

/// The trail's kept templates as pieces shared between them (`SharedTemplate`): a template
/// taken back is the one kept, byte for byte, templates an edit apart share most of their bytes,
/// and a trail of such templates keeps every stop `spacing(at:)` asks for within a budget a few
/// templates long.
@Suite("Shared stops")
struct SharedStopsTests {
    typealias Edit = TemplateEditor.Edit

    static func expectKept(_ t: Template, pieces: inout StopPieces) {
        let back = SharedTemplate(t, pieces: &pieces).template()
        #expect(back == t)
        #expect(back.encoded() == t.encoded())
    }

    @Test func aTemplateTakenBackIsTheOneKept() throws {
        var pieces = StopPieces()
        let scene = TemplateEditorTests.scene
        Self.expectKept(scene, pieces: &pieces)
        for name in ["template-v1.pbnt", "template-v2-lines.pbnt", "template-v2-book.pbnt", "template-v2-detail.pbnt", "template-v2-writing.pbnt"] {
            Self.expectKept(try Template(encoded: TestFixtures.data(name)), pieces: &pieces)
        }
        // Every kind of edit, each template on the way kept with the ones before it.
        let base = try Template(encoded: TestFixtures.data("template-v2-writing.pbnt"))
        let edits = try JSONDecoder().decode([Edit].self, from: TestFixtures.data("edits-v1.json"))
        var trail = EditTrail(base: base)
        for edit in edits {
            _ = trail.add(edit)
            Self.expectKept(trail.template, pieces: &pieces)
        }
        #expect(!trail.template.detailRegions.isEmpty || trail.template.lineArt != nil)
    }

    @Test func differencesUndoExactly() {
        let kept: [UInt32] = (0..<103).map { UInt32($0) &* 2_654_435_761 }
        var words = [UInt32](repeating: 0, count: kept.count)
        kept.withUnsafeBytes { source in words.withUnsafeMutableBytes { StopPieces.difference(from: source, into: $0, words: 3) } }
        #expect(words != kept && words.prefix(3) == kept.prefix(3))
        words.withUnsafeMutableBytes { StopPieces.undifference($0, words: 3) }
        #expect(words == kept)
    }

    /// A line drawn inserts into the middle of the arrays and shifts every span after it; the
    /// template after it still shares most of its bytes with the one before.
    @Test func templatesAnEditApartShareMostOfTheirBytes() throws {
        let base = try Template(encoded: TestFixtures.data("template-v2-writing.pbnt"))
        var trail = EditTrail(base: base)
        var pieces = StopPieces()
        let before = SharedTemplate(trail.template, pieces: &pieces)
        _ = trail.add(.draw(points: [SIMD2(20, 30), SIMD2(60, 34), SIMD2(100, 31)]))
        #expect(trail.template != base)
        var all = 0, fresh = 0
        var held = Set<ObjectIdentifier>()
        before.forEachPiece { held.insert(ObjectIdentifier($0)) }
        SharedTemplate(trail.template, pieces: &pieces).forEachPiece {
            all += $0.bytes.count
            if !held.contains(ObjectIdentifier($0)) { fresh += $0.bytes.count }
        }
        #expect(fresh * 2 < all, "\(fresh) of \(all) bytes new")
    }

    /// Stops of templates alike cost one template: within a budget of two, every stop
    /// `spacing(at:)` asks for stays, and an Undo in a row lays fewer than its widest spacing.
    @Test func sharedStopsStayDenseWithinTheBudget() throws {
        let list: [Edit] = (0..<400).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        var trail = EditTrail(base: TemplateEditorTests.scene)
        trail.budget = 2 * EditTrail.wholeBytes(of: TemplateEditorTests.scene)
        for k in 1...list.count { try trail.move(to: Array(list.prefix(k))) }
        #expect(trail.holding.encodedBytes <= trail.budget)
        var stepped = trail
        var most = 0
        for back in 1...300 {
            let replay = try stepped.move(to: Array(list.dropLast(back)))
            most = max(most, replay.made + replay.left)
        }
        #expect(most < 16, "an Undo in a row laid \(most): \(trail.stopCounts)")
        #expect(stepped.template == TemplateEditorTests.scene)
    }
}
