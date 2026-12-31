import Foundation

/// Why an edit could not be made. `TemplateEditor` turns these into a declined edit: the
/// template it was asked about is returned as it was.
enum EditFailure: Error, Equatable {
    /// The template is not one the editor works on (no line art, or a canvas it cannot bound).
    case unsupported(String)
    /// The edit meets the drawing where exact arithmetic gives no single answer (a line laid
    /// along another for a stretch).
    case degenerate(String)
    /// Making the edit would break an invariant of the template.
    case invalid(String)
    /// Lines lie closer than the lattice can tell apart, and the arrangement they make has
    /// outlines that touch or overlap.
    case collision(String)
    /// The edit cannot be made for a reason its caller tells from the others
    /// (`TemplateEditor.Declined.Reason`).
    case declined(TemplateEditor.Declined.Reason)
}

/// A directed use of an edge: the edge walked forwards or backwards.
struct HalfEdge: Hashable {
    var edge: Int
    var reversed: Bool
    var twin: HalfEdge { HalfEdge(edge: edge, reversed: !reversed) }
}

/// A template being edited. Geometry stays in the template's own arrays and only grows (new
/// points, edges, regions); what an edit replaces is flagged dead, or overridden per region
/// (`rings`, `labels`), until `finish` lays the survivors out again. Everything an edit leaves
/// alone is copied through as it was.
struct EditWork {
    struct WorkRing: Equatable {
        var refs: [EdgeRef]
        var isHole: Bool
    }

    struct WorkStroke {
        var points: [SIMD2<Float>]
        var layer: UInt8
        var weight: UInt8
        var region: Int
        /// Traced writing (`TemplateLineArt.writingStrokes`), kept by the pieces it is cut into.
        var writing = false
        var alive = true

        /// Whether a drawn line meets it as part of the drawing (`drawRun`): its ends join it and
        /// it is cut into the line's chains, which may bound a cell. Writing is letters over the
        /// drawing, not part of it: a line that met a letter that way would make the letter an
        /// outline, no longer writing, and a loop of it (an "o") a cell.
        var joinsLines: Bool { alive && LineLayer.isDrawn(layer) && !writing }
    }

    var t: Template
    var layers: [UInt8]
    var weights: [UInt8]
    var strokes: [WorkStroke]
    /// Strokes from this index on are the edit's; `movedStrokes` are older ones given another region.
    let originalStrokeCount: Int
    var movedStrokes: Set<Int> = []
    var edgeDead: [Bool]
    /// Edges whose points or sides this edit changed or made: the ones to validate and to keep
    /// stored with `left < right`.
    var edgeDirty: [Bool]
    var regionAlive: [Bool]
    var regionDetail: [Bool]
    /// Regions whose paint, outline or numbers changed (or that an edit made): the strokes in them
    /// are checked against the pixel map.
    var regionTouched: [Bool]
    var rings: [Int: [WorkRing]] = [:] { didSet { shapesChanged() } }
    var labels: [Int: [Label]] = [:]
    /// Regions to triangulate again, and those whose numbers must be checked against the
    /// outline they now have.
    var remesh: Set<Int> = []
    var verifyLabels: Set<Int> = []
    /// Lines this edit left inside a region as strokes: numbers keep off them.
    var freshInk: [Int: [[SIMD2<Float>]]] = [:]
    /// Each edge's box once measured (`box(of:)`), by index (`addEdge` keeps it as long as
    /// `t.edges`): nil until then and after its points change. An array, not a dictionary: a
    /// line drawn on a busy drawing looks thousands of edges up for every stroke it judges.
    var edgeBoxes: [(lo: LatticePoint, hi: LatticePoint)?]
    /// The distance between a region's numbers (`RegionFills.addExtraLabels`' spacing).
    let labelSpacing: Float
    /// What the edit did, counted.
    struct Tally {
        var lines = 0, joins = 0, regionsSplit = 0, regionsMerged = 0, detailAreas = 0, strokes = 0, erased = 0
        var fills = 0, paintsAdded = 0, recolored = 0, paintsChanged = 0, paintsMerged = 0, reshaped = 0, labelsMoved = 0
        var declined: [SIMD2<Float>] = []
        /// A fill that took one area alone: the paint (OKLab) the area had before it.
        var paintBefore: SIMD3<Float>?
        var touched = Set<Int>()
        /// The pieces drawn lines cut regions into (`splitRegion`).
        var pieces = Set<Int>()

        /// Whether the edit did anything to the template: a count of something done to it. The
        /// others only say how (a line's joins, the regions, detail areas and strokes it made,
        /// the paints added), and never stand without one of these. A new count says here which
        /// it is.
        var changed: Bool {
            lines > 0 || erased > 0 || fills > 0 || recolored > 0 || paintsChanged > 0 || paintsMerged > 0 || regionsMerged > 0
                || reshaped > 0 || labelsMoved > 0
        }
    }
    var summary = Tally()
    /// The region each merged-away region continues as.
    var successor: [Int: Int] = [:]

    /// See `snapped`.
    let snapRadius: Int64
    /// The regions' outlines measured while nothing changed them (`polygons(of:)`, `contains`),
    /// as of `shapeStamp`, which every change to an outline takes anew (`shapesChanged`). A
    /// copy of the work shares the memo: a stamp is never given twice, so a copy put back
    /// (`self = saved`) finds what was measured of it and nothing measured since.
    let memo = ShapeMemo()
    var shapeStamp = 0
    /// The edit is a split (`TemplateEditor.Edit.split`): the line it lays is an undrawn boundary,
    /// its ends meet any edge, and what of it closes nothing leaves no stroke.
    var splitting = false
    /// A line laid near it (`strokesBounding`), not on every stroke of the webs it touches.
    var layingLocally = false
    /// The editor version whose rules lay the edit (`TemplateEditor.Rules`).
    var editor = TemplateEditor.version
    /// The edit is a closed draw (a figure from Shapes, a loop of the Pen): a sliver of it that ink
    /// there before bounds in part is not cut off (`isSliver`).
    var closedDraw = false
    /// The edit is an open drawn line (`TemplateEditor.Edit.draw`, not closed): the one edit whose
    /// thin pieces with room only for a detail area's number are not cut off (`splitRegion`), in
    /// a list editor 9 began (`TemplateEditor.Rules.declinesOpenSlivers`). A
    /// reshape, a Cell Edge, a split and the Brush lay lines too, and cut as they always have.
    var openDraw = false
    /// The boundaries this edit's line laid (the chains of its line; `drawRun`): a split's
    /// undrawn ones, a drawn line's inked ones.
    var lineEdges: [Int] = []
    /// The drawn edges a bend lifted off the drawing (`bendInk`), now undrawn, and the pieces later
    /// lines cut them into.
    var lifted: Set<Int> = []
    /// A reshape's bend ends on a junction as a rod pinned there bends, at a slant (`falloff`),
    /// rather than along the line: Bend Line's first try (`TemplateEditor.apply`).
    var roundedBows = false
    /// A line laid without its nudge (`drawRun`) would have been laid the same with it: no run of
    /// it passes beside a junction it would move to (`throughJunctions` changes none). Nudged, the
    /// line would then be drawn just as it was, so a laying of it nudged (`EditTrail`'s telling of a
    /// graze) makes what this one makes.
    var nudgeIdle = true

    init(_ template: Template, snapRadius: Int64 = 1) throws {
        self.snapRadius = snapRadius
        guard template.width > 0, template.height > 0,
              template.width <= Lattice.maximumCanvas, template.height <= Lattice.maximumCanvas
        else { throw EditFailure.unsupported("canvas size") }
        guard let art = template.lineArt, art.edgeLayers.count == template.edges.count,
              art.edgeWeights.count == template.edges.count
        else { throw EditFailure.unsupported("the template has no line art") }
        t = template
        layers = art.edgeLayers
        weights = art.edgeWeights
        strokes = art.strokes.enumerated().map { i, s in
            WorkStroke(
                points: Array(art.strokePoints[Int(s.pointStart)..<Int(s.pointStart) + Int(s.pointCount)]),
                layer: s.layer, weight: s.weight, region: Int(s.region), writing: art.isWritingStroke(i))
        }
        originalStrokeCount = art.strokes.count
        edgeDead = [Bool](repeating: false, count: template.edges.count)
        edgeBoxes = Array(repeating: nil, count: template.edges.count)
        edgeDirty = edgeDead
        regionAlive = [Bool](repeating: true, count: template.regions.count)
        regionDetail = (0..<template.regions.count).map { template.isDetailRegion($0) }
        regionTouched = [Bool](repeating: false, count: template.regions.count)
        let radii = template.regions.map(\.inscribedRadius).filter { $0 >= 1 }.sorted()
        let typical = min(max(radii.isEmpty ? 4 : radii[radii.count / 2], 3), 8)
        labelSpacing = max(10 * typical, Float(max(template.width, template.height)) / 16)
    }

    // MARK: - Geometry access

    func lattice(of e: Int) -> [LatticePoint] {
        let edge = t.edges[e]
        return t.points[Int(edge.pointStart)..<Int(edge.pointStart) + Int(edge.pointCount)].map(Lattice.point)
    }

    func latticePoint(_ e: Int, _ index: Int) -> LatticePoint {
        Lattice.point(t.points[Int(t.edges[e].pointStart) + index])
    }

    mutating func box(of e: Int) -> (lo: LatticePoint, hi: LatticePoint) {
        if let b = edgeBoxes[e] { return b }
        let edge = t.edges[e]
        var lo = LatticePoint(repeating: .max), hi = LatticePoint(repeating: .min)
        for p in t.points[Int(edge.pointStart)..<Int(edge.pointStart) + Int(edge.pointCount)] {
            let q = Lattice.point(p)
            lo = pointwiseMin(lo, q)
            hi = pointwiseMax(hi, q)
        }
        edgeBoxes[e] = (lo, hi)
        return (lo, hi)
    }

    /// Boxes (of the alive edges, `edgeGrid()`; of strokes or lines, `drawRun` and `node`) filed by
    /// the cells of a uniform grid over the canvas that they cover: the ones a box may meet, found
    /// without walking them all. Good only while none of them changes (`contacts(of:near:)`).
    struct EdgeGrid {
        static let side = 64
        let cell: Int64
        /// Each cell's indices, in increasing order.
        var cells: [[Int]]

        /// An empty grid over a canvas `extent` lattice units on its long side.
        init(extent: Int64) {
            cell = max(1, (extent + Int64(Self.side) - 1) / Int64(Self.side))
            cells = Array(repeating: [], count: Self.side * Self.side)
        }

        /// Files `index` (each larger than the one filed before) under the cells its box covers. An
        /// empty box meets nothing and is not filed.
        mutating func file(_ index: Int, _ lo: LatticePoint, _ hi: LatticePoint) {
            guard lo.x <= hi.x, lo.y <= hi.y else { return }
            let (xs, ys) = span(lo, hi)
            for y in ys { for x in xs { cells[y * Self.side + x].append(index) } }
        }

        /// The cells a box covers, as column and row ranges (clamped to the grid: a box off the
        /// canvas files, and is found, in the cells at its edge).
        func span(_ lo: LatticePoint, _ hi: LatticePoint) -> (ClosedRange<Int>, ClosedRange<Int>) {
            func index(_ v: Int64) -> Int { min(max(Int(Lattice.floorDiv(v, cell)), 0), Self.side - 1) }
            return (index(lo.x)...index(hi.x), index(lo.y)...index(hi.y))
        }

        /// The indices filed whose boxes may meet the box `lo`–`hi`, each once, in order.
        func edges(meeting lo: LatticePoint, _ hi: LatticePoint) -> [Int] {
            guard lo.x <= hi.x, lo.y <= hi.y else { return [] }
            let (xs, ys) = span(lo, hi)
            // Most boxes lie in one cell, whose list is the answer as it is.
            if xs.count == 1, ys.count == 1 { return cells[ys.lowerBound * Self.side + xs.lowerBound] }
            var found: [Int] = []
            for y in ys { for x in xs { found.append(contentsOf: cells[y * Self.side + x]) } }
            found.sort()
            var out: [Int] = []
            for e in found where e != out.last { out.append(e) }
            return out
        }
    }

    /// A grid over this canvas.
    var emptyGrid: EdgeGrid { EdgeGrid(extent: Int64(max(t.width, t.height)) * Lattice.unit) }

    mutating func edgeGrid() -> EdgeGrid {
        var grid = emptyGrid
        for e in t.edges.indices where !edgeDead[e] {
            let b = box(of: e)
            // An edge with no points has an empty box, which meets nothing (as the full walk has it).
            grid.file(e, b.lo, b.hi)
        }
        return grid
    }

    func isFrame(_ e: Int) -> Bool { t.edges[e].right == BoundaryEdge.outside }
    func isInked(_ e: Int) -> Bool { LineLayer.isDrawn(layers[e]) }

    mutating func setPoints(_ e: Int, _ points: [LatticePoint]) {
        t.edges[e].pointStart = UInt32(t.points.count)
        t.edges[e].pointCount = UInt32(points.count)
        t.points.append(contentsOf: points.map(Lattice.position))
        edgeBoxes[e] = nil
        edgeDirty[e] = true
        shapesChanged()
    }

    mutating func addEdge(left: Int, right: Int?, points: [LatticePoint], layer: UInt8, weight: UInt8) -> Int {
        let e = t.edges.count
        t.edges.append(BoundaryEdge(
            left: UInt32(left), right: right.map { UInt32($0) } ?? BoundaryEdge.outside,
            pointStart: UInt32(t.points.count), pointCount: UInt32(points.count)))
        t.points.append(contentsOf: points.map(Lattice.position))
        layers.append(layer)
        weights.append(weight)
        edgeDead.append(false)
        edgeDirty.append(true)
        edgeBoxes.append(nil)
        return e
    }

    mutating func kill(_ e: Int) {
        edgeDead[e] = true
        edgeBoxes[e] = nil
    }

    func left(_ e: Int) -> Int { Int(t.edges[e].left) }
    /// The region on the right, nil outside the canvas.
    func right(_ e: Int) -> Int? { t.edges[e].right == BoundaryEdge.outside ? nil : Int(t.edges[e].right) }

    func start(_ h: HalfEdge) -> LatticePoint {
        let edge = t.edges[h.edge]
        return Lattice.point(t.points[Int(edge.pointStart) + (h.reversed ? Int(edge.pointCount) - 1 : 0)])
    }

    func end(_ h: HalfEdge) -> LatticePoint { start(h.twin) }

    /// The first step of a half edge, leaving its start.
    func heading(_ h: HalfEdge) -> LatticePoint {
        let edge = t.edges[h.edge], s = Int(edge.pointStart), n = Int(edge.pointCount)
        return h.reversed
            ? Lattice.point(t.points[s + n - 2]) &- Lattice.point(t.points[s + n - 1])
            : Lattice.point(t.points[s + 1]) &- Lattice.point(t.points[s])
    }

    /// The way back from a half edge's end along its last step.
    func arrival(_ h: HalfEdge) -> LatticePoint { heading(h.twin) }

    /// A half edge's points in the order it is walked.
    func walk(_ h: HalfEdge) -> [LatticePoint] {
        let pts = lattice(of: h.edge)
        return h.reversed ? pts.reversed() : pts
    }

    // MARK: - Rings

    func ringsOf(_ r: Int) -> [WorkRing] {
        if let rings = rings[r] { return rings }
        let region = t.regions[r]
        return (0..<Int(region.ringCount)).map { k in
            let ring = t.rings[Int(region.ringStart) + k]
            return WorkRing(
                refs: Array(t.ringEdges[Int(ring.edgeStart)..<Int(ring.edgeStart) + Int(ring.edgeCount)]), isHole: ring.isHole)
        }
    }

    mutating func setRings(_ r: Int, _ new: [WorkRing]) { rings[r] = new }

    func halves(_ ring: WorkRing) -> [HalfEdge] { ring.refs.map { HalfEdge(edge: Int($0.edge), reversed: $0.reversed) } }

    /// A ring as a polygon (no closing point).
    func polygon(_ ring: WorkRing) -> [LatticePoint] { polygon(halves(ring)) }

    func polygon(_ cycle: [HalfEdge]) -> [LatticePoint] {
        var out: [LatticePoint] = []
        for h in cycle { out.append(contentsOf: walk(h).dropLast()) }
        return out
    }

    func polygons(of r: Int) -> [[LatticePoint]] {
        memo.sync(shapeStamp)
        if let known = memo.polygons[r] { return known }
        let made = ringsOf(r).map(polygon)
        memo.polygons[r] = made
        return made
    }

    /// Where `p` lies against region `r`: inside, on its outline, or outside. With `scale`,
    /// `p` is in units of 1/`scale` of a lattice step (a midpoint is twice a sum). A region asked
    /// about again, as the giant one of a page from scratch is for every piece of a line, is asked
    /// of its rings filed by rows (`Lattice.RingIndex`, the same answer).
    func contains(_ r: Int, _ p: LatticePoint, scale: Int64 = 1) -> Lattice.Containment {
        memo.sync(shapeStamp)
        let key = ShapeMemo.Key(region: r, scale: scale)
        if let index = memo.indexes[key] { return index.contains(p) }
        let rings = polygons(of: r)
        let scaled = scale == 1 ? rings : rings.map { $0.map { $0 &* scale } }
        if memo.asked.insert(key).inserted { return Lattice.contains(scaled, p) }
        let index = Lattice.RingIndex(scaled)
        memo.indexes[key] = index
        return index.contains(p)
    }

    /// The outlines changed (a ring or an edge's points): what the memo knew is for the work as
    /// it was.
    mutating func shapesChanged() { shapeStamp = memo.stamp() }

    mutating func replaceRef(in region: Int, edge e: Int, reversed: Bool, with refs: [EdgeRef]) {
        var all = ringsOf(region)
        search: for k in all.indices {
            for i in all[k].refs.indices where Int(all[k].refs[i].edge) == e && all[k].refs[i].reversed == reversed {
                all[k].refs.replaceSubrange(i...i, with: refs)
                break search
            }
        }
        rings[region] = all
    }

    // MARK: - Splitting an edge

    /// Cuts edge `e` at the given points, each lying on (or, within a lattice step, beside)
    /// segment `segment` of its polyline, and returns the pieces in order, the first keeping
    /// the edge's index. A point that is an end of the edge is no cut; one that is not yet a
    /// vertex becomes one. The regions on either side have their rings follow.
    @discardableResult
    mutating func split(edge e: Int, at inserts: [(segment: Int, point: LatticePoint)]) -> [Int] {
        guard !inserts.isEmpty else { return [e] }
        let cut = Self.cut(lattice(of: e), at: inserts)
        guard !cut.parts.isEmpty else { return [e] }
        var pieces = [e]
        let edge = t.edges[e], layer = layers[e], weight = weights[e]
        setPoints(e, cut.parts[0])
        for part in cut.parts.dropFirst() {
            pieces.append(addEdge(left: Int(edge.left), right: right(e), points: part, layer: layer, weight: weight))
        }
        replaceRef(
            in: Int(edge.left), edge: e, reversed: false, with: pieces.map { EdgeRef(edge: UInt32($0), reversed: false) })
        if let r = right(e) {
            replaceRef(in: r, edge: e, reversed: true, with: pieces.reversed().map { EdgeRef(edge: UInt32($0), reversed: true) })
        }
        // A boundary of this edit's line cut by a later run of it stays the line's in every part.
        if lineEdges.contains(e) { lineEdges.append(contentsOf: pieces.dropFirst()) }
        if lifted.contains(e) { lifted.formUnion(pieces) }
        if cut.grown { noteNewVertex(on: e) }
        return pieces
    }

    /// The parts of polyline `old` cut at the given points (each on or beside segment
    /// `segment`): in order along it, new points made vertices, a point that is an end of the
    /// polyline or repeats a cut being no cut. `parts` is empty when nothing is cut. `grown`:
    /// a cut point was not a vertex before.
    static func cut(_ old: [LatticePoint], at inserts: [(segment: Int, point: LatticePoint)]) -> (parts: [[LatticePoint]], grown: Bool) {
        let ordered = inserts.sorted { a, b in
            if a.segment != b.segment { return a.segment < b.segment }
            let d = old[a.segment + 1] &- old[a.segment]
            return Lattice.dot(a.point &- old[a.segment], d) < Lattice.dot(b.point &- old[b.segment], d)
        }
        var points: [LatticePoint] = []
        var grown = false
        var next = 0
        for i in 0..<(old.count - 1) {
            points.append(old[i])
            while next < ordered.count && ordered[next].segment == i {
                let p = ordered[next].point
                next += 1
                guard p != points[points.count - 1], p != old[i + 1] else { continue }
                points.append(p)
                grown = true
            }
        }
        points.append(old[old.count - 1])
        let cutAt = Set(ordered.map(\.point))
        let cuts = (1..<max(points.count - 1, 1)).filter { cutAt.contains(points[$0]) }
        guard !cuts.isEmpty else { return ([], false) }
        let bounds = [0] + cuts + [points.count - 1]
        return ((0..<(bounds.count - 1)).map { Array(points[bounds[$0]...bounds[$0 + 1]]) }, grown)
    }

    /// Adds a vertex to segment `segment` of edge `e` without cutting it: the polyline passes
    /// through `p` from then on.
    mutating func insertVertex(edge e: Int, segment: Int, _ p: LatticePoint) {
        var pts = lattice(of: e)
        guard p != pts[segment], p != pts[segment + 1] else { return }
        pts.insert(p, at: segment + 1)
        setPoints(e, pts)
        noteNewVertex(on: e)
    }

    /// An edge has a vertex the regions on its sides did not: their fills need it, and their
    /// numbers were measured against the outline without it.
    mutating func noteNewVertex(on e: Int) {
        for r in [left(e), right(e)].compactMap({ $0 }) {
            remesh.insert(r)
            verifyLabels.insert(r)
        }
    }

    // MARK: - Regions and strokes

    mutating func addRegion(color: UInt32, detail: Bool) -> Int {
        let r = t.regions.count
        t.regions.append(Region(colorIndex: color, area: 0, bounds: .empty, inscribedRadius: 0))
        regionAlive.append(true)
        regionDetail.append(detail)
        regionTouched.append(true)
        return r
    }

    mutating func addStroke(_ points: [LatticePoint], layer: UInt8, weight: UInt8, region: Int) {
        var clean: [LatticePoint] = []
        for p in points where p != clean.last { clean.append(p) }
        guard clean.count >= 2 else { return }
        strokes.append(WorkStroke(points: clean.map(Lattice.position), layer: layer, weight: weight, region: region))
        freshInk[region, default: []].append(clean.map(Lattice.position))
        summary.strokes += 1
        summary.touched.insert(region)
    }

    func area(of r: Int) -> Double {
        if let rings = rings[r] {
            return rings.reduce(0.0) { $0 + Double(Lattice.area2(polygon($1))) } / (2 * Double(Lattice.unit * Lattice.unit))
        }
        return Double(t.regions[r].area)
    }

    // MARK: - Locating

    /// The region a point lies in (`scale` as for `contains`), found exactly. A point on an
    /// outline goes to the first region that has it there.
    func locate(_ p: LatticePoint, scale: Int64 = 1) -> Int? {
        let x = min(max(Int(p.x / (scale * Lattice.unit)), 0), t.width - 1)
        let y = min(max(Int(p.y / (scale * Lattice.unit)), 0), t.height - 1)
        var candidates: [Int] = []
        func consider(_ dx: Int, _ dy: Int) {
            guard t.regionMap.contains(x: x + dx, y: y + dy) else { return }
            let r = Int(t.regionMap[x + dx, y + dy])
            if r < regionAlive.count, regionAlive[r], !candidates.contains(r) { candidates.append(r) }
        }
        consider(0, 0)
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { consider(dx, dy) } }
        var onOutline: Int?
        for r in candidates {
            switch contains(r, p, scale: scale) {
            case .inside: return r
            case .boundary: onOutline = onOutline ?? r
            case .outside: break
            }
        }
        // The pixel's neighbourhood misses the region only where its outline has drifted far
        // from the pixels; every region is searched then.
        for r in 0..<regionAlive.count where regionAlive[r] && !candidates.contains(r) {
            switch contains(r, p, scale: scale) {
            case .inside: return r
            case .boundary: onOutline = onOutline ?? r
            case .outside: break
            }
        }
        return onOutline
    }
}

/// What `EditWork` measured of its regions' outlines at one stamp of them (`shapeStamp`).
final class ShapeMemo: @unchecked Sendable {
    struct Key: Hashable {
        var region: Int
        var scale: Int64
    }

    private var given = 0
    private var at = 0
    var polygons: [Int: [[LatticePoint]]] = [:]
    var asked: Set<Key> = []
    var indexes: [Key: Lattice.RingIndex] = [:]

    /// A stamp no work sharing this memo had.
    func stamp() -> Int {
        given += 1
        return given
    }

    /// Forgets what was measured at another stamp.
    func sync(_ stamp: Int) {
        guard stamp != at else { return }
        at = stamp
        polygons.removeAll(keepingCapacity: true)
        asked.removeAll(keepingCapacity: true)
        indexes.removeAll(keepingCapacity: true)
    }
}
