import Testing
@testable import PaintCore

/// The lookups that keep editing and validation fast on a busy drawing find exactly what the
/// walks they replaced found.
@Suite("Edit lookups")
struct EditLookupTests {
    /// The grid of edges gives every contact a walk of all the edges gives, in the same order.
    @Test func theEdgeGridFindsTheContactsOfAWalk() throws {
        var work = try EditWork(TemplateEditorTests.scene)
        let grid = work.edgeGrid()
        var rng = SplitMix64(seed: 162)
        let w = Float(work.t.width), h = Float(work.t.height)
        for _ in 0..<300 {
            // Lines of every length, some along the frame and the cells' corners.
            let n = 2 + Int(rng.next() % 4)
            let points = (0..<n).map { _ in
                SIMD2<Float>((rng.nextFloat() * 1.2 - 0.1) * w, (rng.nextFloat() * 1.2 - 0.1) * h)
            }
            let lattice = points.map(Lattice.clampedPoint)
            let walked = work.contacts(of: lattice), gridded = work.contacts(of: lattice, near: grid)
            #expect(walked.map(\.edge) == gridded.map(\.edge))
            #expect(walked.map(\.segment) == gridded.map(\.segment) && walked.map(\.mine) == gridded.map(\.mine))
            #expect(zip(walked, gridded).allSatisfy { $0.contact == $1.contact })
        }
        // An edge's own box, and a box that only touches the canvas's corner, find it.
        for e in work.t.edges.indices {
            let b = work.box(of: e)
            #expect(grid.edges(meeting: b.lo, b.hi).contains(e))
            #expect(grid.edges(meeting: b.hi, b.hi).contains(e))
        }
        let found = grid.edges(meeting: LatticePoint(0, 0), LatticePoint(0, 0))
        #expect(found == found.sorted() && Set(found).count == found.count && !found.isEmpty)
    }

    /// The watertight check's keys match points as `==` does: the two zeros alike, a NaN nowhere.
    @Test func vertexKeysMatchAsPointsCompare() {
        let points: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(2.5, -0.0), SIMD2(-3, 4), SIMD2(.infinity, 1)]
        let keys = points.compactMap(Template.vertexKey).sorted()
        #expect(Template.sortedKeys(keys, contain: SIMD2(-0.0, 1)))
        #expect(Template.sortedKeys(keys, contain: SIMD2(2.5, 0)))
        #expect(Template.sortedKeys(keys, contain: SIMD2(.infinity, 1)))
        #expect(!Template.sortedKeys(keys, contain: SIMD2(3, 4)))
        #expect(!Template.sortedKeys(keys, contain: SIMD2(.nan, 1)))
        #expect(Template.vertexKey(SIMD2(1, .nan)) == nil)
        #expect(!Template.sortedKeys([], contain: SIMD2(0, 0)))
    }
}
