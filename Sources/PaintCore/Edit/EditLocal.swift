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
    /// outline of each area it lies in, and the other strokes there, all of them cut wherever
    /// one meets another (`Planar`): a stroke ending partway along an outline or along another
    /// stroke, as a coloring book's traced strokes do, or crossing one, is a junction of the
    /// faces, as `node` makes it when the laying meets them. Each side of each
    /// of the line's chains starts a walk round its face (the turn `trace` takes); walks that meet
    /// are one face, and every face is walked round. Its strokes are met but for one face that
    /// is surely the rest of the area: it reaches the area's outline, and is more than half of
    /// it by area whatever else is cut (`FaceWalker.strokesOfClosedFaces`). A piece the line
    /// bounds is met whole however large. Where a walk goes round the outside of a web the line
    /// is joined to clear of the outline (a shape drawn in the open, a line on an island of
    /// strokes), the face the web lies in was walked by none, and the web may divide it with
    /// strokes no walk met: nil, and the line meets every stroke editor 10 met.
    /// What is chosen is only what the laying then meets: it lays the line on them exactly.
    mutating func strokesBounding(
        _ run: [LatticePoint], touched given: [(index: Int, points: [LatticePoint])], shaped: [Bool]
    ) throws -> [Int]? {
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
            var planar = Planar()
            for ring in ringsOf(r) {
                for h in halves(ring) { planar.add(walk(h), stroke: -1, line: false, oneWay: true, outer: !ring.isHole) }
            }
            for piece in pieces where piece.region == r {
                planar.add(piece.points, stroke: piece.stroke, line: piece.stroke < 0, oneWay: false)
            }
            for s in strokes.indices where strokes[s].region == r && shaped[s] && !isTouched.contains(s) {
                planar.add(strokes[s].points.map(Lattice.point), stroke: s, line: false, oneWay: false)
            }
            var walker = FaceWalker(grid: emptyGrid)
            let starts = planar.cut(into: &walker)
            // The area's area (twice), and the way round its outline walks.
            var outer: Int64 = 0, holes: Int64 = 0, sign: Int64 = 0
            for ring in ringsOf(r) {
                let a = Lattice.area2(polygon(ring))
                if ring.isHole { holes += abs(a) } else { outer += abs(a); if sign == 0 { sign = a.signum() } }
            }
            guard let more = walker.strokesOfClosedFaces(from: starts, area2: outer - holes, holes2: holes, sign: sign) else {
                return nil
            }
            chosen.formUnion(more)
        }
        return chosen.subtracting(isTouched).sorted()
    }
}

/// The polylines of an area's drawing cut wherever one meets another or itself, so that their
/// pieces meet only at their ends: the planar drawing `FaceWalker` walks. Meetings are found
/// segment by segment (`Lattice.contact`) among the segments filed in the same cell of a grid.
struct Planar {
    private struct Element {
        var points: [LatticePoint]
        var stroke: Int
        var line: Bool
        var oneWay: Bool
        var outer: Bool
    }

    private var elements: [Element] = []

    /// A polyline: an outline's half edge (`oneWay`, walked as given), a chain of the line laid
    /// (`line`: each of its sides starts a walk) or a stroke's.
    mutating func add(_ points: [LatticePoint], stroke: Int, line: Bool, oneWay: Bool, outer: Bool = false) {
        var p: [LatticePoint] = []
        p.reserveCapacity(points.count)
        for q in points where q != p.last { p.append(q) }
        guard p.count >= 2 else { return }
        elements.append(Element(points: p, stroke: stroke, line: line, oneWay: oneWay, outer: outer))
    }

    /// Files the pieces into `walker`, and returns the half edges of the line's pieces, each side.
    func cut(into walker: inout FaceWalker) -> [Int] {
        // Every segment, by element and index, filed by the cells (4 canvas units) its box covers.
        var segElement: [Int32] = [], segIndex: [Int32] = []
        var lo: LatticePoint = LatticePoint(repeating: .max), hi = LatticePoint(repeating: .min)
        for (e, el) in elements.enumerated() {
            for i in 0..<(el.points.count - 1) {
                segElement.append(Int32(e))
                segIndex.append(Int32(i))
            }
            for q in el.points { lo = pointwiseMin(lo, q); hi = pointwiseMax(hi, q) }
        }
        var cuts = [[(segment: Int, point: LatticePoint)]](repeating: [], count: elements.count)
        if !segElement.isEmpty {
            let side = 4 * Lattice.unit
            let columns = Int((hi.x - lo.x) / side) + 1
            var filed: [(cell: Int, segment: Int32)] = []
            filed.reserveCapacity(segElement.count * 2)
            for k in segElement.indices {
                let pts = elements[Int(segElement[k])].points, i = Int(segIndex[k])
                let a = pts[i], b = pts[i + 1]
                let x0 = Int((min(a.x, b.x) - lo.x) / side), x1 = Int((max(a.x, b.x) - lo.x) / side)
                let y0 = Int((min(a.y, b.y) - lo.y) / side), y1 = Int((max(a.y, b.y) - lo.y) / side)
                for y in y0...y1 { for x in x0...x1 { filed.append((y * columns + x, Int32(k))) } }
            }
            filed.sort { $0.cell != $1.cell ? $0.cell < $1.cell : $0.segment < $1.segment }
            var g = 0
            while g < filed.count {
                var h = g + 1
                while h < filed.count, filed[h].cell == filed[g].cell { h += 1 }
                if h - g >= 2 {
                    for u in g..<(h - 1) {
                        let ku = Int(filed[u].segment)
                        let eu = Int(segElement[ku]), iu = Int(segIndex[ku])
                        let pu = elements[eu].points
                        let a0 = pu[iu], a1 = pu[iu + 1]
                        for v in (u + 1)..<h {
                            let kv = Int(filed[v].segment)
                            let ev = Int(segElement[kv]), iv = Int(segIndex[kv])
                            // A segment and its neighbours along the same polyline meet at their shared point.
                            if ev == eu, abs(iv - iu) <= 1 { continue }
                            let pv = elements[ev].points
                            switch Lattice.contact(a0, a1, pv[iv], pv[iv + 1]) {
                            case .none: break
                            case .cross(let q), .touch(let q):
                                cuts[eu].append((iu, q))
                                cuts[ev].append((iv, q))
                            case .overlap(let q0, let q1):
                                cuts[eu].append((iu, q0)); cuts[eu].append((iu, q1))
                                cuts[ev].append((iv, q0)); cuts[ev].append((iv, q1))
                            }
                        }
                    }
                }
                g = h
            }
        }
        var starts: [Int] = []
        for (e, el) in elements.enumerated() {
            // The points with the cuts put in, in order along each segment.
            var at = cuts[e]
            at.sort { x, y in
                if x.segment != y.segment { return x.segment < y.segment }
                let a = el.points[x.segment]
                return Lattice.distanceSquared(a, x.point) < Lattice.distanceSquared(a, y.point)
            }
            var pieces: [[LatticePoint]] = []
            var current: [LatticePoint] = [el.points[0]]
            var c = 0
            func put(_ q: LatticePoint, cut: Bool) {
                if q != current.last { current.append(q) }
                if cut, current.count >= 2 {
                    pieces.append(current)
                    current = [q]
                }
            }
            for i in 0..<(el.points.count - 1) {
                while c < at.count, at[c].segment == i {
                    put(at[c].point, cut: true)
                    c += 1
                }
                put(el.points[i + 1], cut: false)
            }
            if current.count >= 2 { pieces.append(current) }
            for piece in pieces {
                if el.oneWay {
                    walker.addOneWay(piece, stroke: el.stroke, outer: el.outer)
                    continue
                }
                if el.line { starts.append(walker.halves.count) }
                walker.addBothWays(piece, stroke: el.stroke)
                if el.line { starts.append(walker.halves.count - 1) }
            }
        }
        return starts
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
        /// The same piece the other way, -1 for an outline's.
        var twin = -1
        /// Its part of twice the area of a face it bounds (`Lattice.area2`).
        var area2: Int64 = 0
        /// Part of the area's outer outline (not a hole's).
        var outer = false
    }

    var halves: [Half] = []
    /// The half edges by their starts, filed by cell.
    private var grid: EditWork.EdgeGrid

    init(grid: EditWork.EdgeGrid) { self.grid = grid }

    mutating func add(start: LatticePoint, end: LatticePoint, heading: LatticePoint, back: LatticePoint, stroke: Int) {
        grid.file(halves.count, start, start)
        halves.append(Half(start: start, end: end, heading: heading, back: back, stroke: stroke))
    }

    /// A polyline (no repeated neighbours, at least two points) forwards alone.
    mutating func addOneWay(_ p: [LatticePoint], stroke: Int, outer: Bool = false) {
        let n = p.count
        guard n >= 2 else { return }
        add(start: p[0], end: p[n - 1], heading: p[1] &- p[0], back: p[n - 2] &- p[n - 1], stroke: stroke)
        halves[halves.count - 1].area2 = Self.area2(p)
        halves[halves.count - 1].outer = outer
    }

    /// A polyline's part of twice the area of a ring it is part of.
    static func area2(_ p: [LatticePoint]) -> Int64 {
        var sum: Int64 = 0
        for i in 0..<(p.count - 1) { sum = sum &+ (p[i].x &* p[i + 1].y) &- (p[i + 1].x &* p[i].y) }
        return sum
    }

    /// A polyline (no repeated neighbours, at least two points) forwards, then backwards.
    mutating func addBothWays(_ p: [LatticePoint], stroke: Int) {
        let n = p.count
        guard n >= 2 else { return }
        add(start: p[0], end: p[n - 1], heading: p[1] &- p[0], back: p[n - 2] &- p[n - 1], stroke: stroke)
        add(start: p[n - 1], end: p[0], heading: p[n - 2] &- p[n - 1], back: p[1] &- p[0], stroke: stroke)
        halves[halves.count - 2].twin = halves.count - 1
        halves[halves.count - 1].twin = halves.count - 2
        let a = Self.area2(p)
        halves[halves.count - 2].area2 = a
        halves[halves.count - 1].area2 = 0 &- a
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

    /// The strokes on the faces walked from `starts`, in an area of twice `area2` (its holes
    /// `holes2`), whose outline walks the way of `sign` (`Lattice.area2`'s). All but those of a
    /// face with no area (a line's two sides, where it divides nothing) and of a face that is
    /// surely the rest of the area: it reaches the outline, and is more than half of the area
    /// though every other face walked and every hole were cut from it. Nil where a face was
    /// walked the other way, round the outside of a web clear of the outline, or not to its end.
    func strokesOfClosedFaces(from starts: [Int], area2: Int64, holes2: Int64, sign: Int64) -> Set<Int>? {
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
        // Every walk ends within a turn round the drawing: each half edge is taken once.
        var budget = 4 * halves.count + 16
        while budget > 0, openFaces() > 0 {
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
        // Each face's area, twice, the way the outline walks: a face walked round the outside of
        // what it was walked from has none or less.
        var size = [Int64](repeating: 0, count: starts.count)
        for h in halves.indices where owner[h] >= 0 { size[find(owner[h])] = size[find(owner[h])] &+ halves[h].area2 &* sign }
        let faces = starts.indices.filter { find($0) == $0 }
        // A face walked round the outside of a web the line closes, clear of the outline, lies in
        // a face no walk reached, which may be a shape of strokes the web now divides: the walks
        // can't tell, and the line meets what it met before (nil). One unfinished, likewise.
        if faces.contains(where: { !closed[$0] || size[$0] < 0 }) { return nil }
        // A face of no area is a web that encloses nothing (a line ending in the open, or on a
        // tail): it divides nothing.
        var skip = Set(faces.filter { size[$0] == 0 })
        let inner = faces.filter { size[$0] > 0 }.reduce(Int64(0)) { $0 + size[$1] }
        // Only a face that reaches the area's outer outline can be its rest: a line inside a
        // closed web of strokes clear of the outline leaves the rest outside the web, where no
        // walk goes, and every face beside the line is cut from it (a frame on a blank page).
        var reaches = Set<Int>()
        for h in halves.indices where owner[h] >= 0 && halves[h].outer { reaches.insert(find(owner[h])) }
        if let largest = faces.filter({ closed[$0] && size[$0] > 0 && reaches.contains($0) }).max(by: { size[$0] < size[$1] }) {
            // At least its own area less every other face and every hole.
            let least = size[largest] - (inner - size[largest]) - holes2
            if least > 0, 2 * least > area2 { skip.insert(largest) }
        }
        var out = Set<Int>()
        for h in halves.indices where owner[h] >= 0 && halves[h].stroke >= 0 && !skip.contains(find(owner[h])) {
            // A piece of a stroke with the same face on both sides only hangs in it: it divides
            // nothing.
            let twin = halves[h].twin
            if twin >= 0, owner[twin] >= 0, find(owner[twin]) == find(owner[h]) { continue }
            out.insert(halves[h].stroke)
        }
        return out
    }
}
