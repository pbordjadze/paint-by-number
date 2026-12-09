import Foundation

extension EditWork {
    /// A line the painter drew, as the polyline it is (`TemplateEditor.Edit.draw`). Parts off the
    /// canvas are cut away; the rest is laid on the template as drawn, in `drawRun`, `nudging` it
    /// through the junctions it passes close by (`throughJunctions`).
    mutating func draw(_ input: [SIMD2<Float>], closed: Bool, nudging: Bool = false) throws {
        var points: [LatticePoint] = []
        for p in input.prefix(TemplateEditor.maximumPoints) where p.x.isFinite && p.y.isFinite {
            let q = Lattice.clampedPoint(p)
            if q != points.last { points.append(q) }
        }
        if closed, points.count >= 3, points.first != points.last { points.append(points[0]) }
        guard points.count >= 2 else { return }
        for run in clip(points) { try drawRun(run, nudging: nudging) }
    }

    // MARK: - The canvas

    /// The parts of `points` inside the canvas, each a polyline; ends cut at the frame lie on it.
    func clip(_ points: [LatticePoint]) -> [[LatticePoint]] {
        let lo = LatticePoint(0, 0), hi = LatticePoint(Int64(t.width) * Lattice.unit, Int64(t.height) * Lattice.unit)
        var runs: [[LatticePoint]] = []
        var current: [LatticePoint] = []
        func flush() {
            if current.count >= 2 { runs.append(current) }
            current = []
        }
        for (a, b) in zip(points, points.dropFirst()) {
            guard let (c0, c1) = Self.clip(a, b, lo, hi) else { flush(); continue }
            if current.last != c0 {
                flush()
                current = [c0]
            }
            if c1 != current.last { current.append(c1) }
            if c1 != b { flush() }
        }
        flush()
        return runs
    }

    /// Segment ab cut to the rectangle: where it enters and leaves, on the frame exactly.
    static func clip(_ a: LatticePoint, _ b: LatticePoint, _ lo: LatticePoint, _ hi: LatticePoint) -> (LatticePoint, LatticePoint)? {
        let d = b &- a
        let dx = Double(d.x), dy = Double(d.y)
        var t0 = 0.0, t1 = 1.0
        var enter = -1, leave = -1
        let sides: [(p: Double, q: Double)] = [
            (-dx, Double(a.x - lo.x)), (dx, Double(hi.x - a.x)), (-dy, Double(a.y - lo.y)), (dy, Double(hi.y - a.y)),
        ]
        for (side, c) in sides.enumerated() {
            if c.p == 0 {
                if c.q < 0 { return nil }
                continue
            }
            let r = c.q / c.p
            if c.p < 0 {
                if r > t1 { return nil }
                if r > t0 { t0 = r; enter = side }
            } else {
                if r < t0 { return nil }
                if r < t1 { t1 = r; leave = side }
            }
        }
        guard t0 <= t1 else { return nil }
        func at(_ side: Int) -> LatticePoint {
            var p: LatticePoint
            switch side {
            case 0: p = LatticePoint(lo.x, a.y + Lattice.mulDiv(d.y, lo.x - a.x, d.x))
            case 1: p = LatticePoint(hi.x, a.y + Lattice.mulDiv(d.y, hi.x - a.x, d.x))
            case 2: p = LatticePoint(a.x + Lattice.mulDiv(d.x, lo.y - a.y, d.y), lo.y)
            default: p = LatticePoint(a.x + Lattice.mulDiv(d.x, hi.y - a.y, d.y), hi.y)
            }
            p = pointwiseMin(pointwiseMax(p, lo), hi)
            return p
        }
        return (enter >= 0 && t0 > 0 ? at(enter) : a, leave >= 0 && t1 < 1 ? at(leave) : b)
    }

    // MARK: - Joining ink

    /// Where a line's end goes: the nearest ink within reach, otherwise where it was drawn.
    /// A line meets the ink as it lies, the end moved onto it (the nearest vertex when one is
    /// within `TemplateEditor.vertexSnap`, else the nearest point), the canvas frame always
    /// counting as ink.
    mutating func joinPoint(near p: LatticePoint) -> LatticePoint {
        let reachSquared = TemplateEditor.reach * TemplateEditor.reach
        var best: (point: LatticePoint, d2: Int64, edge: Int?, stroke: Int?, segment: Int)?
        func offer(_ hit: (point: LatticePoint, distanceSquared: Int64), edge: Int?, stroke: Int?, segment: Int) {
            if hit.distanceSquared <= reachSquared, best == nil || hit.distanceSquared < best!.d2 {
                best = (hit.point, hit.distanceSquared, edge, stroke, segment)
            }
        }
        let reach = TemplateEditor.reach
        let near = Lattice.position(p), farF = Float(Double(reach) / Double(Lattice.unit)) + 1
        for e in t.edges.indices where !edgeDead[e] && (isFrame(e) || isInked(e) || splitting) {
            let b = box(of: e)
            guard p.x >= b.lo.x - reach, p.x <= b.hi.x + reach, p.y >= b.lo.y - reach, p.y <= b.hi.y + reach else { continue }
            let pts = lattice(of: e)
            for j in 0..<(pts.count - 1) { offer(Lattice.nearest(to: p, on: pts[j], pts[j + 1]), edge: e, stroke: nil, segment: j) }
        }
        for (i, stroke) in strokes.enumerated() where stroke.joinsLines && !splitting {
            // A step whose box is more than the reach from the point offers nothing: only those
            // near it are measured (a tracing's strokes run to tens of thousands of steps).
            // Told first in canvas units, a unit wider than the reach (a point's lattice rounding).
            for j in 0..<(stroke.points.count - 1) {
                let u = stroke.points[j], v = stroke.points[j + 1]
                guard near.x >= min(u.x, v.x) - farF, near.x <= max(u.x, v.x) + farF,
                      near.y >= min(u.y, v.y) - farF, near.y <= max(u.y, v.y) + farF else { continue }
                let a = Lattice.point(u), b = Lattice.point(v)
                guard p.x >= min(a.x, b.x) - reach, p.x <= max(a.x, b.x) + reach,
                      p.y >= min(a.y, b.y) - reach, p.y <= max(a.y, b.y) + reach else { continue }
                offer(Lattice.nearest(to: p, on: a, b), edge: nil, stroke: i, segment: j)
            }
        }
        guard let best else { return p }
        let a: LatticePoint, b: LatticePoint
        if let e = best.edge {
            a = latticePoint(e, best.segment)
            b = latticePoint(e, best.segment + 1)
        } else {
            a = Lattice.point(strokes[best.stroke!].points[best.segment])
            b = Lattice.point(strokes[best.stroke!].points[best.segment + 1])
        }
        var target = best.point
        let snap = TemplateEditor.vertexSnap * TemplateEditor.vertexSnap
        let da = Lattice.distanceSquared(a, target), db = Lattice.distanceSquared(b, target)
        if min(da, db) <= snap { target = da <= db ? a : b }
        // The ink passes through the point from now on: a point off it (the lattice has no point
        // on most segments) is made a vertex, nudging the line by under a lattice step.
        if target != a, target != b, Lattice.orient(a, b, target) != 0 {
            if let e = best.edge {
                insertVertex(edge: e, segment: best.segment, target)
            } else {
                strokes[best.stroke!].points.insert(Lattice.position(target), at: best.segment + 1)
            }
        }
        summary.joins += 1
        return target
    }

    // MARK: - Laying a line

    static func dedupe(_ points: [LatticePoint]) -> [LatticePoint] {
        var out: [LatticePoint] = []
        for p in points where p != out.last { out.append(p) }
        return out
    }

    /// A polyline that meets itself only where consecutive segments share an end.
    static func isSimple(_ points: [LatticePoint]) -> Bool {
        let n = points.count - 1
        guard n >= 1 else { return false }
        let closed = points.first == points.last
        for i in 0..<n {
            for j in (i + 1)..<max(n, i + 1) {
                let adjacent = j == i + 1 || (closed && i == 0 && j == n - 1)
                let c = Lattice.contact(points[i], points[i + 1], points[j], points[j + 1])
                switch c {
                case .none: continue
                case .touch: if !adjacent { return false }
                case .cross, .overlap: return false
                }
            }
        }
        return true
    }

    struct Contact {
        var edge: Int
        var segment: Int
        var mine: Int
        var contact: Lattice.Contact
    }

    /// Every contact of `poly` with the alive edges, in the order of the edges, their segments
    /// and its own. `grid`, made since the edges last changed, says which edges to look at.
    mutating func contacts(of poly: [LatticePoint], near grid: EdgeGrid? = nil) -> [Contact] {
        var lo = LatticePoint(repeating: .max), hi = LatticePoint(repeating: .min)
        for p in poly { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
        var out: [Contact] = []
        for e in grid?.edges(meeting: lo, hi) ?? Array(t.edges.indices) where !edgeDead[e] {
            let b = box(of: e)
            guard b.lo.x <= hi.x, b.hi.x >= lo.x, b.lo.y <= hi.y, b.hi.y >= lo.y else { continue }
            let start = Int(t.edges[e].pointStart), count = Int(t.edges[e].pointCount)
            for j in 0..<(count - 1) {
                let a0 = Lattice.point(t.points[start + j]), a1 = Lattice.point(t.points[start + j + 1])
                guard max(a0.x, a1.x) >= lo.x, min(a0.x, a1.x) <= hi.x, max(a0.y, a1.y) >= lo.y, min(a0.y, a1.y) <= hi.y else { continue }
                for k in 0..<(poly.count - 1) {
                    let c = Lattice.contact(poly[k], poly[k + 1], a0, a1)
                    if c != .none { out.append(Contact(edge: e, segment: j, mine: k, contact: c)) }
                }
            }
        }
        return out
    }

    /// Lays one polyline, wholly on the canvas, on the template. Its ends meet the ink they are
    /// near; it is cut where it meets the drawing (the edges, itself, and the strokes it touches,
    /// `node`; never writing, `WorkStroke.joinsLines`) into chains; each chain, with the outline of
    /// the region it lies in, either closes off part of the region (`splitRegion`) or is a stroke.
    /// `ink`, a bent line laid again (`bendInk`): its ends stay exactly where they are, and it is
    /// drawn in that layer and weight rather than as the painter's outline.
    mutating func drawRun(_ input: [LatticePoint], nudging: Bool = false, ink: (layer: UInt8, weight: UInt8)? = nil) throws {
        var run = Self.dedupe(input)
        guard run.count >= 2 else { return }
        if ink == nil, !(run.count >= 4 && run.first == run.last) {
            let reach = TemplateEditor.reach
            var length = 0.0
            for (a, b) in zip(run, run.dropFirst()) { length += Double(Lattice.distanceSquared(a, b)).squareRoot() }
            if run.count >= 4, Lattice.distanceSquared(run[0], run[run.count - 1]) <= reach * reach, length > 4 * Double(reach) {
                // An end that lands on the other closes the line into a loop.
                run[run.count - 1] = run[0]
            } else {
                run[0] = joinPoint(near: run[0])
                run[run.count - 1] = joinPoint(near: run[run.count - 1])
            }
        }
        run = Self.dedupe(run)
        guard run.count >= 2, Set(run).count >= 2 else { return }
        if nudging {
            run = throughJunctions(run)
        } else if ink == nil, nudgeIdle, throughJunctions(run) != run {
            nudgeIdle = false
        }
        guard TemplateEditor.Rules(editor: editor).localLines, !splitting else {
            try lay(run, ink: ink, local: nil)
            return
        }
        // A laying near the line (`strokesBounding`, a ring of faces round the strokes it meets
        // wider) is laid again a ring wider where cutting a piece away opens a piece the line
        // drew (`LocalLayingOpened`), and at last on every stroke of the web.
        let before = self
        for rings in 1...Self.localRings {
            do {
                try lay(run, ink: ink, local: rings)
                return
            } catch is LocalLayingOpened {
                self = before
            }
        }
        try lay(run, ink: ink, local: nil)
    }

    /// How many rings of faces round the strokes it meets a laying near the line widens by
    /// before it meets every stroke of the web. It starts a ring wide: on a page traced from
    /// scratch, cutting a sliver away opened a piece the line drew on most lines at 10,000, and
    /// the ring closed it again.
    static let localRings = 2

    /// Cutting away a piece too small for a number, in a laying near the line, left a stroke of a
    /// piece the line drew hanging that, with every stroke of the area, still lies between two
    /// faces: laid on more strokes, the piece may close again.
    struct LocalLayingOpened: Error {}

    /// The rest of `drawRun`: the line `run` laid on the strokes it may meet, near it (`local`,
    /// `strokesBounding`) or every stroke of the webs it touches.
    private mutating func lay(_ run: [LatticePoint], ink: (layer: UInt8, weight: UInt8)?, local rings: Int?) throws {
        // The strokes the line might meet: simple ones that stay clear of every outline, those
        // it touches and those touching them, however far the chain of them runs. Each was
        // looked for only inside the line's own box, so a lip drawn in pieces, some wholly above
        // the line that closes it, closed nothing (QA, November 3).
        var lo = LatticePoint(repeating: .max), hi = LatticePoint(repeating: .min)
        for p in run { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
        // A split divides paint, not ink: the drawing's strokes are no part of it.
        // Each stroke's box (empty for one that is no shape: not part of the drawing, or a
        // point), measured in place; its points are made only for the strokes looked at.
        let boxes: [(lo: LatticePoint, hi: LatticePoint)] = strokes.map { stroke in
            var slo = LatticePoint(repeating: .max), shi = LatticePoint(repeating: .min)
            guard stroke.joinsLines, !splitting, let first = stroke.points.first else { return (slo, shi) }
            let p0 = Lattice.point(first)
            var distinct = false
            for p in stroke.points {
                let q = Lattice.point(p)
                if q != p0 { distinct = true }
                slo = pointwiseMin(slo, q)
                shi = pointwiseMax(shi, q)
            }
            return distinct ? (slo, shi) : (LatticePoint(repeating: .max), LatticePoint(repeating: .min))
        }
        func hasShape(_ i: Int) -> Bool { boxes[i].lo.x <= boxes[i].hi.x }
        var shapePoints = [[LatticePoint]?](repeating: nil, count: strokes.count)
        func points(of i: Int) -> [LatticePoint] {
            if let known = shapePoints[i] { return known }
            let pts = Self.dedupe(strokes[i].points.map(Lattice.point))
            shapePoints[i] = pts
            return pts
        }
        var judged = [(ok: Bool, touchesOutline: Bool)?](repeating: nil, count: strokes.count)
        // What each stroke judged meets of the edges, which noding meets again first.
        var judgedContacts = [[Contact]?](repeating: nil, count: strokes.count)
        // The edges stand still while the strokes are judged: one grid serves every stroke.
        var grid: EdgeGrid?
        func judge(_ i: Int) -> (ok: Bool, touchesOutline: Bool) {
            if let known = judged[i] { return known }
            let pts = points(of: i)
            if grid == nil { grid = edgeGrid() }
            let found = contacts(of: pts, near: grid)
            let verdict = (
                ok: Self.isSimple(pts) && !found.contains { c in
                    switch c.contact {
                    case .cross, .overlap: return true
                    default: return false
                    }
                },
                touchesOutline: !found.isEmpty)
            judged[i] = verdict
            judgedContacts[i] = found
            return verdict
        }
        func isCandidate(_ i: Int) -> Bool { judge(i).ok }
        func meet(_ a: [LatticePoint], _ b: [LatticePoint]) -> Bool {
            for k in 0..<(a.count - 1) {
                for l in 0..<(b.count - 1) where Lattice.contact(a[k], a[k + 1], b[l], b[l + 1]) != .none { return true }
            }
            return false
        }
        func meets(_ i: Int, _ line: [LatticePoint], within lo: LatticePoint, _ hi: LatticePoint) -> Bool {
            let box = boxes[i]
            guard box.lo.x <= hi.x, box.hi.x >= lo.x, box.lo.y <= hi.y, box.hi.y >= lo.y, hasShape(i) else { return false }
            return meet(line, points(of: i)) && isCandidate(i)
        }
        // The strokes filed by their boxes: following the chain looks up, for each stroke taken,
        // only those whose boxes may meet its own (a tracing's strokes, touching end to end, make
        // one web of thousands).
        var strokeGrid = emptyGrid
        for (i, box) in boxes.enumerated() { strokeGrid.file(i, box.lo, box.hi) }
        var taken = [Bool](repeating: false, count: strokes.count)
        for i in strokeGrid.edges(meeting: lo, hi) where meets(i, run, within: lo, hi) { taken[i] = true }
        var local = false
        if let rings {
            // The strokes on the outlines of the faces the line lies on, but the rest of the area
            // (`strokesBounding`), which reach as far as those shapes' outlines run; where it
            // can't tell (a web the line closes clear of the outline), all of them, as before.
            let touched = strokes.indices.filter { taken[$0] }
            let given = touched.map { (index: $0, points: points(of: $0)) }
            let shaped = boxes.indices.map(hasShape)
            let more = try strokesBounding(run, touched: given, shaped: shaped, rings: rings)
            // `strokesBounding` cut the edges where the line meets them: what the strokes meet of
            // them is found again.
            grid = nil
            judgedContacts = [[Contact]?](repeating: nil, count: strokes.count)
            if let more {
                for i in more where isCandidate(i) { taken[i] = true }
                local = true
            }
        }
        if !local {
            // And the strokes of the regions the line runs through that touch those regions'
            // outlines: two of them can close a shape between them without meeting at all, as two
            // lines drawn from one shape to another do round the strip between (a stem from a flower
            // to its pot, QA, November 5: the second line closed nothing).
            var crossed = Set<Int>()
            for (a, b) in zip(run, run.dropFirst()) {
                if let r = locate(a &+ b, scale: 2) { crossed.insert(r) }
            }
            for i in strokes.indices where !taken[i] && hasShape(i) && crossed.contains(strokes[i].region) {
                let verdict = judge(i)
                if verdict.ok && verdict.touchesOutline { taken[i] = true }
            }
            var frontier = strokes.indices.filter { taken[$0] }
            while let a = frontier.popLast() {
                let shape = points(of: a), box = boxes[a]
                for b in strokeGrid.edges(meeting: box.lo, box.hi) where !taken[b] && meets(b, shape, within: box.lo, box.hi) {
                    taken[b] = true
                    frontier.append(b)
                }
            }
        }
        // In the strokes' order, as they were when the box held them all.
        let candidates = strokes.indices.filter { taken[$0] }.map { (index: $0, points: points(of: $0)) }
        let members = Array(candidates.indices)

        var lines = [NodedLine(points: run)] + members.map { NodedLine(points: candidates[$0].points) }
        try node(&lines, known: [nil] + candidates.map { judgedContacts[$0.index] })

        // The line and the strokes of the graph, cut at the points they meet the drawing.
        struct Chain {
            var points: [LatticePoint]
            var layer: UInt8
            var weight: UInt8
            var region: Int?
            var fresh: Bool
        }
        var all: [Chain] = []
        for points in Self.chains(of: lines[0].points, nodes: lines[0].nodes) {
            all.append(Chain(
                points: points, layer: ink?.layer ?? (splitting ? LineLayer.color.rawValue : LineLayer.outline.rawValue),
                weight: ink?.weight ?? (splitting ? 0 : 255), region: nil, fresh: true))
        }
        for (k, a) in members.enumerated() {
            let stroke = strokes[candidates[a].index]
            strokes[candidates[a].index].alive = false
            for points in Self.chains(of: lines[k + 1].points, nodes: lines[k + 1].nodes) {
                all.append(Chain(points: points, layer: stroke.layer, weight: stroke.weight, region: stroke.region, fresh: false))
            }
        }

        // Where two chains are the same line (or one is an edge already), it is there once.
        var chosen = SameLines()
        var dropped = Set<Int>()
        for (i, c) in all.enumerated() {
            if let j = chosen[c.points] {
                if all[j].fresh && !c.fresh {
                    dropped.insert(j)
                    chosen[c.points] = i
                } else {
                    dropped.insert(i)
                }
            } else {
                chosen[c.points] = i
            }
        }
        let ends = Set(all.flatMap { [$0.points[0], $0.points[$0.points.count - 1]] })
        for e in t.edges.indices where !edgeDead[e] {
            let n = Int(t.edges[e].pointCount)
            guard ends.contains(latticePoint(e, 0)), ends.contains(latticePoint(e, n - 1)),
                  let i = chosen[lattice(of: e)], !dropped.contains(i) else { continue }
            dropped.insert(i)
            if !isInked(e) {
                layers[e] = all[i].layer
                weights[e] = all[i].weight
            }
        }
        all = all.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)

        for c in all.indices where all[c].region == nil {
            let p = all[c].points
            guard let r = locate(p[0] &+ p[1], scale: 2) else { throw EditFailure.degenerate("a line lies outside every region") }
            all[c].region = r
        }
        var byRegion: [Int: [Int]] = [:]
        var fresh = Set<Int>()
        for chain in all {
            let e = addEdge(
                left: chain.region!, right: chain.region!, points: chain.points, layer: chain.layer, weight: chain.weight)
            byRegion[chain.region!, default: []].append(e)
            if chain.fresh {
                fresh.insert(e)
                lineEdges.append(e)
            }
        }
        layingLocally = local
        defer { layingLocally = false }
        for r in byRegion.keys.sorted() { try splitRegion(r, chains: byRegion[r]!, fresh: fresh) }
        summary.lines += 1
    }

    /// `run` passing through each junction (an end of an edge) within `TemplateEditor.reach` (the
    /// width of ink) of a point where it crosses that edge: the junction becomes a vertex of the
    /// line in its place. Otherwise the line clips the corner there, and the sliver it closes off
    /// has no room for even a detail area's number (a right angle cut 2 units from its tip leaves
    /// about 0.8 of room, against a floor of about 1): it stays uncut, the shape's line beside it
    /// only a stroke there. The line moves by under the ink's width, as an end joining ink does
    /// (`joinPoint`); the drawing's lines never move. A nudge that would make the line double
    /// back on itself is not made.
    mutating func throughJunctions(_ run: [LatticePoint]) -> [LatticePoint] {
        let reachSquared = TemplateEditor.reach * TemplateEditor.reach
        var inserts: [(segment: Int, point: LatticePoint)] = []
        for c in contacts(of: run) {
            guard case .cross(let p) = c.contact else { continue }
            let n = Int(t.edges[c.edge].pointCount)
            var best: (point: LatticePoint, d2: Int64)?
            for j in [latticePoint(c.edge, 0), latticePoint(c.edge, n - 1)] {
                let d2 = Lattice.distanceSquared(j, p)
                if d2 <= reachSquared, best == nil || d2 < best!.d2 || (d2 == best!.d2 && Lattice.lexicographicallyBefore(j, best!.point)) {
                    best = (j, d2)
                }
            }
            if let best { inserts.append((c.mine, best.point)) }
        }
        guard !inserts.isEmpty else { return run }
        let nudged = Self.dedupe(Self.inserting(inserts, into: run))
        guard nudged.count >= 2 else { return run }
        for i in 0..<(nudged.count - 1) {
            for j in (i + 1)..<(nudged.count - 1) {
                if case .overlap = Lattice.contact(nudged[i], nudged[i + 1], nudged[j], nudged[j + 1]) { return run }
            }
        }
        return nudged
    }

    /// `points` cut into chains at the vertices in `nodes`: a loop is cut at its first node,
    /// or is one chain when it has none.
    static func chains(of points: [LatticePoint], nodes given: [LatticePoint]) -> [[LatticePoint]] {
        let nodes = Nodes(given)
        var sequence = points
        if points.first == points.last, points.count >= 3 {
            let body = Array(points.dropLast())
            guard let first = body.firstIndex(where: { nodes.contains($0) }) else { return [points] }
            sequence = Array(body[first...]) + Array(body[..<first]) + [body[first]]
        }
        var out: [[LatticePoint]] = []
        var current: [LatticePoint] = [sequence[0]]
        for p in sequence.dropFirst() {
            current.append(p)
            if nodes.contains(p) {
                out.append(current)
                current = [p]
            }
        }
        if current.count >= 2 { out.append(current) }
        return out
    }
}

/// A line's nodes looked up: most lines have a few, read in place; the line laid has many.
struct Nodes {
    private let few: [LatticePoint]
    private let many: Set<LatticePoint>?

    init(_ nodes: [LatticePoint]) {
        few = nodes
        many = nodes.count > 16 ? Set(nodes) : nil
    }

    func contains(_ p: LatticePoint) -> Bool { many?.contains(p) ?? few.contains(p) }
}

/// A polyline being brought to meet the drawing, with the vertices where it meets it.
struct NodedLine {
    var points: [LatticePoint]
    /// The vertices it is cut at, each as often as it was met there.
    var nodes: [LatticePoint] = []
}

/// Lines told apart by their points, a line and its reverse the same (`drawRun`'s chains that are
/// one line): an index by line, kept by the line's ends and length and found by its points.
struct SameLines {
    private struct Ends: Hashable {
        var first: LatticePoint
        var last: LatticePoint
        var count: Int
    }
    private var lines: [Ends: [(points: [LatticePoint], reversed: Bool, value: Int)]] = [:]

    /// Whether `p` is taken backwards: its reverse comes first, point by point.
    private static func reversed(_ p: [LatticePoint]) -> Bool {
        var a = 0, b = p.count - 1
        while a < p.count {
            if Lattice.lexicographicallyBefore(p[b], p[a]) { return true }
            if Lattice.lexicographicallyBefore(p[a], p[b]) { return false }
            a += 1
            b -= 1
        }
        return false
    }

    private static func ends(_ p: [LatticePoint], _ reversed: Bool) -> Ends {
        reversed ? Ends(first: p[p.count - 1], last: p[0], count: p.count) : Ends(first: p[0], last: p[p.count - 1], count: p.count)
    }

    private static func same(_ p: [LatticePoint], _ pr: Bool, _ q: [LatticePoint], _ qr: Bool) -> Bool {
        let n = p.count
        guard q.count == n else { return false }
        for k in 0..<n where p[pr ? n - 1 - k : k] != q[qr ? n - 1 - k : k] { return false }
        return true
    }

    subscript(_ p: [LatticePoint]) -> Int? {
        get {
            let r = Self.reversed(p)
            return lines[Self.ends(p, r)]?.first { Self.same($0.points, $0.reversed, p, r) }?.value
        }
        set {
            let r = Self.reversed(p)
            let key = Self.ends(p, r)
            var bucket = lines[key] ?? []
            if let k = bucket.firstIndex(where: { Self.same($0.points, $0.reversed, p, r) }) {
                if let newValue { bucket[k].value = newValue } else { bucket.remove(at: k) }
            } else if let newValue {
                bucket.append((p, r, newValue))
            }
            lines[key] = bucket
        }
    }
}

extension EditWork {
    /// Cuts `lines` and the edges at every point where they meet, so that afterwards they meet
    /// only at vertices both have: a crossing is a point nearest the true one on the lattice, a
    /// vertex on a line one that line passes through. Inserting such a point moves a line off its
    /// path by under a lattice step, which can make it meet another line elsewhere (two lines
    /// close and nearly parallel): the lines are checked again, until they meet only at vertices.
    /// Lines that lay along one another for a stretch are given vertices at its ends.
    ///
    /// `known`: the contacts lines have with the edges as they stand (`contacts(of:near:)`, by
    /// line, nil where not found already). After the first pass a pair of lines neither of which
    /// moved, or a line that did not move and meets no edge that did, meets as it did: the marks it
    /// makes are made, and only the lines that moved and those beside them are met again (a line
    /// laid on a tracing's web of thousands of strokes moves a few).
    mutating func node(_ lines: inout [NodedLine], known: [[Contact]?] = []) throws {
        // Nil in the first pass, when every line is met.
        var moved: [Bool]?
        var movedEdges: [Int] = []
        for _ in 0..<8 {
            var inserts = [[(segment: Int, point: LatticePoint)]](repeating: [], count: lines.count)
            var edgeInserts: [Int: [(segment: Int, point: LatticePoint)]] = [:]
            var grew = false
            func mark(_ i: Int, _ segment: Int, _ p: LatticePoint) {
                lines[i].nodes.append(p)
                if p != lines[i].points[segment], p != lines[i].points[segment + 1] {
                    inserts[i].append((segment, p))
                    grew = true
                }
            }
            // Lines whose boxes are apart have no contact (`Lattice.contact` finds none between
            // segments whose boxes are apart): only the pairs whose boxes meet are walked.
            let boxes = lines.map { line in
                var lo = LatticePoint(repeating: .max), hi = LatticePoint(repeating: .min)
                for p in line.points { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
                return (lo: lo, hi: hi)
            }
            // The pairs are found through a grid of the boxes, each line's in order, as the walk
            // of every pair had them.
            var lineGrid = emptyGrid
            for (i, box) in boxes.enumerated() { lineGrid.file(i, box.lo, box.hi) }
            for a in lines.indices {
                for b in lineGrid.edges(meeting: boxes[a].lo, boxes[a].hi) where b >= a {
                    if let moved, !moved[a], !moved[b] { continue }
                    guard boxes[a].lo.x <= boxes[b].hi.x, boxes[b].lo.x <= boxes[a].hi.x,
                          boxes[a].lo.y <= boxes[b].hi.y, boxes[b].lo.y <= boxes[a].hi.y else { continue }
                    let pa = lines[a].points, pb = lines[b].points
                    let closed = pa.first == pa.last
                    for k in 0..<(pa.count - 1) {
                        for l in (a == b ? k + 1 : 0)..<max(pb.count - 1, a == b ? k + 1 : 0) {
                            let c = Lattice.contact(pa[k], pa[k + 1], pb[l], pb[l + 1])
                            if a == b, l == k + 1 || (closed && k == 0 && l == pa.count - 2) {
                                if case .overlap = c { throw EditFailure.declined(.lineDoublesBack) }
                                continue
                            }
                            switch c {
                            case .none: continue
                            case .cross(let p):
                                let q = snapped(p, to: [pa[k], pa[k + 1], pb[l], pb[l + 1]])
                                mark(a, k, q)
                                mark(b, l, q)
                            case .touch(let p):
                                mark(a, k, p)
                                mark(b, l, p)
                            case .overlap(let p, let q):
                                for point in [p, q] {
                                    mark(a, k, point)
                                    mark(b, l, point)
                                }
                            }
                        }
                    }
                }
            }
            // The edges are cut only once every line has been met with them, so one grid serves
            // all the lines; filing every edge pays only when there are a few lines to look up.
            let grid = lines.count >= 8 ? edgeGrid() : nil
            // Edges that moved, looked at for each line that did not while there are a few.
            let movedBoxes = movedEdges.count <= 64 ? movedEdges.map { box(of: $0) } : nil
            for i in lines.indices {
                if let moved, !moved[i], let movedBoxes {
                    let b = boxes[i]
                    guard movedBoxes.contains(where: { $0.lo.x <= b.hi.x && b.lo.x <= $0.hi.x && $0.lo.y <= b.hi.y && b.lo.y <= $0.hi.y })
                    else { continue }
                }
                let found = (moved == nil && i < known.count ? known[i] : nil) ?? contacts(of: lines[i].points, near: grid)
                for c in found {
                    var found: [LatticePoint] = []
                    switch c.contact {
                    case .none: continue
                    case .cross(let p):
                        found = [snapped(p, to: [
                            lines[i].points[c.mine], lines[i].points[c.mine + 1], latticePoint(c.edge, c.segment),
                            latticePoint(c.edge, c.segment + 1),
                        ])]
                    case .touch(let p): found = [p]
                    case .overlap(let p, let q): found = [p, q]
                    }
                    let last = Int(t.edges[c.edge].pointCount) - 1
                    for p in found {
                        mark(i, c.mine, p)
                        if p != latticePoint(c.edge, 0), p != latticePoint(c.edge, last) {
                            edgeInserts[c.edge, default: []].append((c.segment, p))
                            grew = true
                        }
                    }
                }
            }
            guard grew else { return }
            var next = [Bool](repeating: false, count: lines.count)
            for i in lines.indices where !inserts[i].isEmpty {
                lines[i].points = Self.inserting(inserts[i], into: lines[i].points)
                next[i] = true
            }
            moved = next
            movedEdges = []
            for e in edgeInserts.keys.sorted() { movedEdges += split(edge: e, at: edgeInserts[e]!) }
        }
        throw EditFailure.collision("the lines meet too closely")
    }

    /// A crossing within `snapRadius` lattice steps of an end of either segment is that end: two
    /// lines that meet there would otherwise leave a stub a step long, which two edges meeting at
    /// the end would both pass through, one on the other. A stub is a problem as long as the
    /// edges at its end are closer than a step apart there, so the radius grows (up to a few
    /// hundredths of a unit) when an edit meets lines too close to be told apart.
    func snapped(_ p: LatticePoint, to ends: [LatticePoint]) -> LatticePoint {
        var best = p
        var distance = Int64.max
        for e in ends where abs(e.x - p.x) <= snapRadius && abs(e.y - p.y) <= snapRadius {
            let d = Lattice.distanceSquared(e, p)
            if d < distance || (d == distance && Lattice.lexicographicallyBefore(e, best)) {
                best = e
                distance = d
            }
        }
        return best
    }

    /// `points` with each insert's point made a vertex, on the segment it is given for.
    static func inserting(_ inserts: [(segment: Int, point: LatticePoint)], into points: [LatticePoint]) -> [LatticePoint] {
        let ordered = inserts.sorted { a, b in
            if a.segment != b.segment { return a.segment < b.segment }
            let d = points[a.segment + 1] &- points[a.segment]
            return Lattice.dot(a.point &- points[a.segment], d) < Lattice.dot(b.point &- points[b.segment], d)
        }
        var out: [LatticePoint] = []
        var next = 0
        for i in 0..<(points.count - 1) {
            out.append(points[i])
            while next < ordered.count && ordered[next].segment == i {
                let p = ordered[next].point
                next += 1
                if p != out[out.count - 1], p != points[i + 1] { out.append(p) }
            }
        }
        out.append(points[points.count - 1])
        return out
    }
}
