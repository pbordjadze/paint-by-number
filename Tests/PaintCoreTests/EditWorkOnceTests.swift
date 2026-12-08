import Foundation
import Testing
@testable import PaintCore

/// Work the editor does once where it did it again: a line `painted` read laid from what the
/// reading drew (`ReadLines`), a released line's area found by rows of the outline
/// (`Lattice.RingIndex`), and a line too small not laid again nudged when its nudge would not move
/// it (`NudgeWatch`). Each makes what the work done again made.
@Suite("Edit work done once")
struct EditWorkOnceTests {
    /// Rows of an outline say what a walk of it says, on it, inside, outside and level with its
    /// vertices, for rings that cross and touch themselves too.
    @Test func ringRowsAgreeWithTheWalk() {
        var rng = SplitMix64(seed: 7)
        func coordinate(_ span: Int64) -> Int64 { Int64(rng.next() % UInt64(span)) }
        for _ in 0..<200 {
            let span = Int64(4 + rng.next() % 60)
            let rings: [[LatticePoint]] = (0..<Int(1 + rng.next() % 3)).map { _ in
                (0..<Int(1 + rng.next() % 12)).map { _ in LatticePoint(coordinate(span), coordinate(span)) }
            }
            let index = Lattice.RingIndex(rings)
            for _ in 0..<200 {
                let p = LatticePoint(coordinate(span + 4) - 2, coordinate(span + 4) - 2)
                #expect(index.contains(p) == Lattice.contains(rings, p), "rings \(rings), point \(p)")
            }
            for ring in rings { for p in ring { #expect(index.contains(p) == Lattice.contains(rings, p)) } }
        }
        #expect(Lattice.RingIndex([]).contains(LatticePoint(1, 1)) == .outside)
    }

    /// Lines read for their colors and added (Refine's way) make the trail lines laid without the
    /// reading make, verdict for verdict and byte for byte: a page from scratch, its lines crossing
    /// and meeting one another and leaving slivers too small for a number.
    @Test func linesReadAndAddedAreTheLinesLaidAfresh() throws {
        let base = try BlankTemplateTests.blank()
        let photo = BlankTemplateTests.photo()
        var lines: [TemplateEditor.Edit] = []
        for k in 0..<6 {
            let x = Float(12 + 23 * k)
            lines.append(.draw(points: [SIMD2(x, -4), SIMD2(x + 3, 60), SIMD2(x - 2, 124)], asDrawn: true))
            let y = Float(10 + 19 * k)
            lines.append(.draw(points: [SIMD2(-4, y), SIMD2(80, y + 2.5), SIMD2(164, y)], asDrawn: true))
        }
        // A short line beside a crossing, and one grazing a corner.
        lines.append(.draw(points: [SIMD2(36, 30), SIMD2(36.4, 31.5)], asDrawn: true))
        lines.append(.draw(points: [SIMD2(33, 27.5), SIMD2(37, 31.5)], asDrawn: true))

        var read = EditTrail(base: base)
        var verdicts: [EditTrail.Verdict] = []
        var painted: [TemplateEditor.Edit] = []
        var made: [Data] = []
        for line in lines {
            let edit = TemplateEditor.painted(line, on: read.template, photo: photo)
            painted.append(edit)
            verdicts.append(read.add(edit))
            made.append(read.template.encoded())
        }
        #expect(verdicts.contains { $0 == .made(tooSmall: false) })
        expectValid(read.template)

        var fresh = EditTrail(base: base)
        for (k, edit) in painted.enumerated() {
            ReadLines.shared.drop()
            let before = fresh.template
            #expect(fresh.add(edit) == verdicts[k], "line \(k)")
            #expect(fresh.template.encoded() == made[k], "line \(k)")
            // The verdict a line too small always had: laid nudged to tell a graze.
            let (_, outcome) = try TemplateEditor.apply(edit, to: before)
            guard outcome.declined == nil, outcome.changed else { continue }
            var tooSmall = !outcome.tooSmall.isEmpty && outcome.regionsSplit == 0
            if tooSmall, case .draw(let points, let closed, let paints?, true) = edit {
                let (_, nudged) = try TemplateEditor.apply(.draw(points: points, closed: closed, paints: paints), to: before)
                if nudged.declined == nil, nudged.tooSmall.isEmpty { tooSmall = false }
            }
            #expect(verdicts[k] == .made(tooSmall: tooSmall), "line \(k)")
        }
    }
}
