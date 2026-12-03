import Foundation

extension EditWork {
    /// The strokes beyond those a line touches (`touched`) that can bound a piece of it, from
    /// editor 11 (`TemplateEditor.Rules.localLines`): those on the outlines of the faces the line
    /// lies on, every face but the largest, which is what remains of the area it is drawn in.
    /// Before, a line met every stroke of the web the ones it touches belong to, and every
    /// stroke touching the outline of an area it crossed, and judged every face of them again: on
    /// a page traced from scratch, thousands of shapes too small for a number, judged again by
    /// every line (painting-company row 378).
    ///
    /// The faces are walked on the drawing as it lies: the line cut where it meets the strokes it
    /// touches and the edges (`node`, which cuts the edges there for good, as laying it does), the
    /// outline of each area it lies in, and the other strokes there, each from end to end (a
    /// line's chains, cut where they met, are strokes from end to end once laid). Each side of each
    /// of the line's chains starts a walk round its face (the turn `trace` takes); walks that meet
    /// are one face; all go a step at a time, so the faces close smallest first, and the walking
    /// stops when one face is left open: the rest of the area, which needs none of its strokes.
    /// What is chosen is only what the laying then meets: it lays the line on them exactly.
    mutating func strokesBounding(
        _ run: [LatticePoint], touched given: [(index: Int, points: [LatticePoint])], shaped: [Bool]
    ) throws -> [Int] {
        let touched = given.map(\.index)
        var lines = [NodedLine(points: run)] + given.map { NodedLine(points: $0.points) }
        try node(&lines)
        // The line's chains and those of the strokes it touches, each in its area.
        struct Piece {
            var points: [LatticePoint]
            var region: Int
            var stroke: Int
        }
        var pieces: [Piece] = []
        for chain in Self.chains(of: lines[0].points, nodes: lines[0].nodes) where Set(chain).count >= 2 {
            guard let r = locate(chain[0] &+ chain[1], scale: 2) else { continue }
            pieces.append(Piece(points: chain, region: r, stroke: -1))
        }
        let regions = Set(pieces.map(\.region))
        for (k, s) in touched.enumerated() where regions.contains(strokes[s].region) {
            for chain in Self.chains(of: lines[k + 1].points, nodes: lines[k + 1].nodes) where Set(chain).count >= 2 {
                pieces.append(Piece(points: chain, region: strokes[s].region, stroke: s))
            }
        }
        let isTouched = Set(touched)
        var chosen = Set<Int>()
        for r in regions.sorted() {
            var walker = FaceWalker(grid: emptyGrid)
            for ring in ringsOf(r) {
                for h in halves(ring) { walker.add(start: start(h), end: end(h), heading: heading(h), back: arrival(h), stroke: -1) }
            }
            var starts: [Int] = []
            for piece in pieces where piece.region == r {
                if piece.stroke < 0 { starts.append(walker.halves.count) }
                walker.addBothWays(piece.points, stroke: piece.stroke)
                if piece.stroke < 0 { starts.append(walker.halves.count - 1) }
            }
            for s in strokes.indices where strokes[s].region == r && shaped[s] && !isTouched.contains(s) {
                // From end to end: its first and last steps alone.
                let p = strokes[s].points
                let first = Lattice.point(p[0]), last = Lattice.point(p[p.count - 1])
                var i = 1
                while Lattice.point(p[i]) == first { i += 1 }
                var j = p.count - 2
                while Lattice.point(p[j]) == last { j -= 1 }
                walker.add(start: first, end: last, heading: Lattice.point(p[i]) &- first, back: Lattice.point(p[j]) &- last, stroke: s)
                walker.add(start: last, end: first, heading: Lattice.point(p[j]) &- last, back: Lattice.point(p[i]) &- first, stroke: s)
            }
            chosen.formUnion(walker.strokesOfClosedFaces(from: starts))
        }
        return chosen.subtracting(isTouched).sorted()
    }
}

/// The half edges of a planar drawing, walked round their faces (`EditWork.strokesBounding`).
struct FaceWalker {
    struct Half {
        var start: LatticePoint
        var end: LatticePoint
        /// Its first step, and the way back along its last.
        var heading: LatticePoint
        var back: LatticePoint
        /// The stroke it lies along, -1 for an edge or the line.
        var stroke: Int
    }

    var halves: [Half] = []
    /// The half edges by their starts, filed by cell.
    private var grid: EditWork.EdgeGrid

    init(grid: EditWork.EdgeGrid) { self.grid = grid }

    mutating func add(start: LatticePoint, end: LatticePoint, heading: LatticePoint, back: LatticePoint, stroke: Int) {
        grid.file(halves.count, start, start)
        halves.append(Half(start: start, end: end, heading: heading, back: back, stroke: stroke))
    }

    /// A polyline (no repeated neighbours, at least two points) forwards, then backwards.
    mutating func addBothWays(_ p: [LatticePoint], stroke: Int) {
        let n = p.count
        guard n >= 2 else { return }
        add(start: p[0], end: p[n - 1], heading: p[1] &- p[0], back: p[n - 2] &- p[n - 1], stroke: stroke)
        add(start: p[n - 1], end: p[0], heading: p[n - 2] &- p[n - 1], back: p[1] &- p[0], stroke: stroke)
    }

    /// The half edge a walk takes on from `h`: of those leaving its end, the first clockwise from
    /// the way it came (`EditWork.trace`'s turn); nil where none leaves.
    func next(_ h: Int) -> Int? {
        let at = halves[h].end, back = halves[h].back
        var best: Int?
        for c in grid.edges(meeting: at, at) where halves[c].start == at {
            if let b = best, !Lattice.clockwiseBefore(from: back, halves[c].heading, halves[b].heading) { continue }
            best = c
        }
        return best
    }

    /// The strokes on the faces walked from `starts` that close before the last one open.
    func strokesOfClosedFaces(from starts: [Int]) -> Set<Int> {
        guard !starts.isEmpty else { return [] }
        // Each half edge's walk, and each walk's face: walks that meet are joined.
        var owner = [Int](repeating: -1, count: halves.count)
        var face = Array(starts.indices)
        func find(_ w: Int) -> Int {
            var w = w
            while face[w] != w { face[w] = face[face[w]]; w = face[w] }
            return w
        }
        var current = starts
        var running = [Bool](repeating: true, count: starts.count)
        var closed = [Bool](repeating: false, count: starts.count)
        for (w, h) in starts.enumerated() {
            if owner[h] >= 0 { running[w] = false; face[w] = find(owner[h]) } else { owner[h] = w }
        }
        // Faces still open: those of the walks still running.
        func openFaces() -> Int { Set(starts.indices.filter { running[$0] }.map(find)).count }
        var budget = 4 * halves.count + 16
        while openFaces() > 1, budget > 0 {
            for w in starts.indices where running[w] {
                budget -= 1
                guard let n = next(current[w]) else { running[w] = false; continue }
                if n == starts[w] {
                    running[w] = false
                    closed[find(w)] = true
                    continue
                }
                if owner[n] >= 0, find(owner[n]) != find(w) {
                    // Another walk's face: this one stops, the other goes on round it.
                    face[find(w)] = find(owner[n])
                    running[w] = false
                    continue
                }
                if owner[n] == w { running[w] = false; continue }
                if owner[n] < 0 { owner[n] = w }
                current[w] = n
            }
        }
        var out = Set<Int>()
        for h in halves.indices where owner[h] >= 0 && halves[h].stroke >= 0 && closed[find(owner[h])] {
            out.insert(halves[h].stroke)
        }
        return out
    }
}
