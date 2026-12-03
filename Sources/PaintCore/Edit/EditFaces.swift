import Foundation

extension EditWork {
    // MARK: - Tracing faces

    /// The boundaries of the faces on the left of `halves`, each a cycle of half edges. At a
    /// vertex the walk leaves along the half edge that turns most sharply to the left (the first
    /// clockwise from the way it came, in raw coordinates where a face's outer boundary runs
    /// counter-clockwise): the rule `BoundaryGraph.assembleRings` follows on the pixel lattice,
    /// so a region that meets itself at a vertex gets the rings it always had.
    func trace(_ halves: [HalfEdge]) throws -> [[HalfEdge]] {
        let starts = halves.map(start), ends = halves.map(end)
        let heads = halves.map(heading), backs = halves.map(arrival)
        var outgoing: [LatticePoint: [Int]] = [:]
        for i in halves.indices { outgoing[starts[i], default: []].append(i) }
        var used = [Bool](repeating: false, count: halves.count)
        var cycles: [[HalfEdge]] = []
        for first in halves.indices where !used[first] {
            var cycle: [HalfEdge] = []
            var current = first
            repeat {
                used[current] = true
                cycle.append(halves[current])
                guard let candidates = outgoing[ends[current]] else { throw EditFailure.collision("an outline is open") }
                var best = candidates[0]
                for c in candidates.dropFirst() where Lattice.clockwiseBefore(from: backs[current], heads[c], heads[best]) {
                    best = c
                }
                current = best
                if used[current] && current != first { throw EditFailure.collision("outlines share a half edge") }
            } while current != first
            cycles.append(cycle)
        }
        return cycles
    }

    /// One area the lines cut a region into: its outer boundary and the holes in it.
    struct Piece {
        var outer: [HalfEdge]
        var holes: [[HalfEdge]]
        var rings: [[LatticePoint]]
        var area2: Int64
        var plan: LabelPlan?
    }

    // MARK: - Splitting a region

    /// Cuts region `r` along the chain edges `chains` (provisional edges inside it, `left` and
    /// `right` both `r`, with the layer and weight they get as a boundary), wherever they close
    /// off part of it together with its outline. A chain edge that closes nothing (a dangling
    /// end, a slit between a ring and its hole) is not a boundary: it goes back to being a
    /// stroke. A piece with no room for a number, even a detail area's, is not cut off: the
    /// chain edges round it go back to strokes too, and the cell stays as it was.
    ///
    /// Each piece keeps the paint of the region (a piece with room only for a detail area's
    /// number becomes one), the largest keeps the region's index. The numbers stay where they
    /// were while their room does (`labelPlan`), the pixels go to the piece their centre is in,
    /// and the strokes of the region to the piece they lie in.
    /// A piece thin for the picture and long, as where a wheel's circle pokes a point into the
    /// car's body above it: it has room for a number, but nobody sees it at the size the picture
    /// is drawn at, let alone paints it apart, and the painting couldn't be finished without
    /// finding it (QA, November 5). `splitRegion` asks only of a closed draw's pieces that ink
    /// there before bounds in part, of pieces the line drew none of, and of an open drawn line's
    /// pieces with room only for a detail area's number (a band between a frame's parallel lines
    /// a few units apart, numbered at 2 to 3 points on screen: a replayed tracing of a whole
    /// painting, December 2, left half its areas such bands); such a piece is not cut off: the
    /// shape beside it keeps it, then and when a later line meets the ink round it, and the line
    /// stays as ink. A small round shape (an eye's highlight) is no sliver.
    static func isSliver(room: Float, area2: Int64, longSide: Int) -> Bool {
        guard room < Float(longSide) / Self.sliverWidths else { return false }
        let unit = Double(Lattice.unit)
        let area = Double(area2) / 2 / (unit * unit)
        return area > Self.sliverLength * Double.pi * Double(room) * Double(room)
    }

    /// Room no number in a piece with outer ring `ring` can have, or more: a disc inside the ring
    /// is no wider than the ring's extent across any direction (across its four longest steps,
    /// where a thin piece is thinnest, and the axes and diagonals), with a margin over the rounding
    /// of the distances a label's room is measured by: `labelPlan` finds no more, and `isSliver` of
    /// it holds for any room less.
    static func roomBound(_ ring: [LatticePoint]) -> Double {
        guard ring.count >= 3 else { return 0 }
        var directions: [SIMD2<Double>] = [SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, -1)]
        var steps: [(length: Int64, index: Int)] = []
        for i in ring.indices {
            steps.append((Lattice.distanceSquared(ring[i], ring[(i + 1) % ring.count]), i))
        }
        steps.sort { $0.length != $1.length ? $0.length > $1.length : $0.index < $1.index }
        for step in steps.prefix(4) where step.length > 0 {
            let d = Lattice.double(ring[(step.index + 1) % ring.count]) - Lattice.double(ring[step.index])
            directions.append(SIMD2(-d.y, d.x))
        }
        var narrowest = Double.infinity
        for direction in directions {
            let n = direction / (direction.x * direction.x + direction.y * direction.y).squareRoot()
            var low = Double.infinity, high = -Double.infinity
            for p in ring {
                let v = Lattice.double(p)
                let along = v.x * n.x + v.y * n.y
                low = min(low, along)
                high = max(high, along)
            }
            narrowest = min(narrowest, high - low)
        }
        return narrowest / 2 + 1e-6
    }

    /// How many of a piece's widest disc's radius fit along the picture's long side for it to be
    /// thin: on a page from scratch (1500 px) about 6 units, a point and a half on a phone.
    static let sliverWidths: Float = 250
    /// How many times the area of its widest disc a thin piece covers to be a sliver: a lens
    /// where a circle overlaps a line by a point covers about 8 to 17, a disc 1, a square 1.3.
    static let sliverLength = 4.0

    mutating func splitRegion(_ r: Int, chains: [Int], fresh: Set<Int>) throws {
        let original = ringsOf(r)
        var ringsAt: [LatticePoint: [Int]] = [:]
        for (k, ring) in original.enumerated() {
            for h in halves(ring) { ringsAt[start(h), default: []].append(k) }
        }
        // The rings the chains attach to, and those that touch them at a vertex: tracing leaves
        // out no half edge a vertex of the traced ones also has.
        var seeded = Set<Int>()
        var queue: [Int] = []
        for c in chains {
            for p in [latticePoint(c, 0), latticePoint(c, Int(t.edges[c].pointCount) - 1)] {
                for k in ringsAt[p] ?? [] where seeded.insert(k).inserted { queue.append(k) }
            }
        }
        while let k = queue.popLast() {
            for h in halves(original[k]) {
                for j in ringsAt[start(h)] ?? [] where seeded.insert(j).inserted { queue.append(j) }
            }
        }
        let ringHalves = seeded.sorted().flatMap { halves(original[$0]) }
        let color = t.regions[r].colorIndex
        let wasDetail = regionDetail[r]
        let hints = hints(from: [r])

        var live = Set(chains)
        var pruned: [Int] = []
        var pieces: [Piece] = []
        while true {
            if live.isEmpty { break }
            let cycles = try trace(ringHalves + live.sorted().flatMap { [HalfEdge(edge: $0, reversed: false), HalfEdge(edge: $0, reversed: true)] })
            var cycleOf: [HalfEdge: Int] = [:]
            for (k, cycle) in cycles.enumerated() { for h in cycle { cycleOf[h] = k } }
            let loose = live.filter { cycleOf[HalfEdge(edge: $0, reversed: false)] == cycleOf[HalfEdge(edge: $0, reversed: true)] }
            if !loose.isEmpty {
                live.subtract(loose)
                pruned.append(contentsOf: loose.sorted())
                continue
            }

            // Faces (counter-clockwise cycles) and the holes in them.
            struct Cycle { var halves: [HalfEdge]; var polygon: [LatticePoint]; var area2: Int64 }
            var faces: [Cycle] = [], holes: [Cycle] = []
            func sort(_ halves: [HalfEdge]) throws {
                let polygon = self.polygon(halves)
                let area2 = Lattice.area2(polygon)
                guard area2 != 0 else { throw EditFailure.collision("an outline encloses nothing") }
                if area2 > 0 { faces.append(Cycle(halves: halves, polygon: polygon, area2: area2)) }
                else { holes.append(Cycle(halves: halves, polygon: polygon, area2: area2)) }
            }
            for cycle in cycles { try sort(cycle) }
            for (k, ring) in original.enumerated() where !seeded.contains(k) { try sort(halves(ring)) }

            var held = [[Cycle]](repeating: [], count: faces.count)
            for hole in holes {
                var home: Int?
                for (f, face) in faces.enumerated() where home == nil || face.area2 < faces[home!].area2 {
                    // A hole that is a face's own far side has every vertex on its outline.
                    for p in hole.polygon {
                        let place = Lattice.contains([face.polygon], p)
                        if place == .boundary { continue }
                        if place == .inside { home = f }
                        break
                    }
                }
                guard let home else { throw EditFailure.collision("a hole belongs to no area") }
                held[home].append(hole)
            }
            pieces = faces.indices.map { f in
                Piece(
                    outer: faces[f].halves, holes: held[f].map(\.halves), rings: [faces[f].polygon] + held[f].map(\.polygon),
                    area2: faces[f].area2 + held[f].reduce(0) { $0 + $1.area2 }, plan: nil)
            }
            let freshLines = splitting ? [] : pruned.filter { fresh.contains($0) }.map { lattice(of: $0).map(Lattice.position) }
            let faintRule = TemplateEditor.Rules(editor: editor).declinesOpenSlivers && openDraw && !wasDetail
            let usualRoom = LabelSizing.minimumRadius(digits: LabelSizing.digitCount(colorIndex: color))
            let detailRoom = Double(LabelSizing.minimumRadius(digits: LabelSizing.digitCount(colorIndex: color), detail: true))
            for i in pieces.indices {
                // A piece judged below and thin for any room it could have is a sliver whatever its
                // numbers would be: a band between a frame's parallel lines, met again by every line
                // the strokes round it join, is told without looking for its pole.
                let outline = pieces[i].outer + pieces[i].holes.flatMap { $0 }
                let drawn = outline.filter { fresh.contains($0.edge) }.count
                let bound = Self.roomBound(pieces[i].rings[0])
                if bound < detailRoom {
                    // No spot in it holds even a detail area's number (`labelPlan`).
                    pieces[i].plan = nil
                    continue
                }
                let room = Float(bound)
                if drawn == 0 || (closedDraw && drawn < outline.count) || (faintRule && room < usualRoom),
                   Self.isSliver(room: room, area2: pieces[i].area2, longSide: max(t.width, t.height)) {
                    pieces[i].plan = nil
                    continue
                }
                pieces[i].plan = labelPlan(
                    rings: pieces[i].rings, color: color, detail: wasDetail, hints: hints, region: r, keepOut: freshLines)
                // A closed figure's piece beside ink there before (the lens where a wheel pokes
                // into the car), or a piece the line drew none of, closed by a stroke it met (that
                // lens's arc, met by a later line across the body). Any other thin piece is cut: a
                // stripe a Cell Edge divides, a strip a line closes off, a stem drawn whole.
                // An open line's piece too, where its number would be a detail area's, for a list
                // editor 9 began alone (`TemplateEditor.Rules.declinesOpenSlivers`): a band between
                // near-parallel lines, left with the area it came from; every other editor cuts it
                // as a detail area, since the line left inside that area let a fill flood it. A closed draw's own
                // shape keeps it (a Shape, a dot), as does a reshape's, and an area already a
                // detail area (a shape the painter filled) is divided as it always was.
                if let plan = pieces[i].plan {
                    let room = plan.labels.map(\.radius).max() ?? 0
                    let faint = faintRule && room < usualRoom
                    let judged = drawn == 0 || (closedDraw && drawn < outline.count) || faint
                    if judged, Self.isSliver(room: room, area2: pieces[i].area2, longSide: max(t.width, t.height)) {
                        pieces[i].plan = nil
                    }
                }
            }
            let failing = pieces.filter { $0.plan == nil }
            if failing.isEmpty { break }
            var removed = false
            for piece in failing {
                for h in piece.outer + piece.holes.flatMap({ $0 }) where live.remove(h.edge) != nil {
                    pruned.append(h.edge)
                    removed = true
                }
            }
            guard removed else { throw EditFailure.invalid("an area the lines left has no room for its number") }
            for piece in failing { summary.declined.append(Self.centre(of: piece.rings[0])) }
        }

        if live.isEmpty {
            let outline = Areas([(id: r, rings: [])])
            for e in pruned.sorted() { release(e, among: outline) }
            return
        }

        func corner(_ piece: Piece) -> LatticePoint { piece.rings[0].min { Lattice.lexicographicallyBefore($0, $1) }! }
        pieces.sort { a, b in
            a.area2 != b.area2 ? a.area2 > b.area2 : Lattice.lexicographicallyBefore(corner(a), corner(b))
        }
        let strokesHere = strokes.indices.filter { strokes[$0].alive && strokes[$0].region == r }
        var ids = [r]
        for piece in pieces.dropFirst() {
            ids.append(addRegion(color: color, detail: wasDetail || piece.plan!.needsDetail))
        }
        regionDetail[r] = wasDetail || pieces[0].plan!.needsDetail
        for (k, piece) in pieces.enumerated() {
            let id = ids[k]
            let cycles = [piece.outer] + piece.holes
            setRings(id, cycles.enumerated().map { i, cycle in
                WorkRing(refs: cycle.map { EdgeRef(edge: UInt32($0.edge), reversed: $0.reversed) }, isHole: i > 0)
            })
            for cycle in cycles {
                for h in cycle {
                    if h.reversed {
                        if t.edges[h.edge].right != UInt32(id) { t.edges[h.edge].right = UInt32(id); edgeDirty[h.edge] = true }
                    } else if t.edges[h.edge].left != UInt32(id) {
                        t.edges[h.edge].left = UInt32(id)
                        edgeDirty[h.edge] = true
                    }
                }
            }
            labels[id] = piece.plan!.labels.map { Label(position: $0.position, radius: $0.radius, region: UInt32(id)) }
            remesh.insert(id)
            regionTouched[id] = true
        }
        let shapes = Areas(pieces.indices.map { (id: ids[$0], rings: pieces[$0].rings) })
        distribute(
            region: r, among: pieces.indices.map { (id: ids[$0], rings: pieces[$0].rings, pole: pieces[$0].plan!.labels[0].position) })
        for e in pruned.sorted() { release(e, among: shapes) }
        reassign(strokes: strokesHere, among: shapes, cutters: live.sorted())
        summary.regionsSplit += pieces.count - 1
        summary.detailAreas += pieces.indices.filter { pieces[$0].plan!.needsDetail }.count
        summary.touched.formUnion(ids)
        summary.pieces.formUnion(ids)
    }

    /// Turns a chain edge that bounds nothing back into a stroke of the area it lies in.
    mutating func release(_ e: Int, among areas: Areas) {
        let points = lattice(of: e)
        let layer = layers[e], weight = weights[e]
        kill(e)
        // A split's stretch that closes nothing was never ink: it goes.
        if splitting && layer == LineLayer.color.rawValue { return }
        addStroke(points, layer: layer, weight: weight, region: areaContaining(points, among: areas))
    }

    /// The mean of a ring's vertices, canvas units: where a declined area is.
    static func centre(of ring: [LatticePoint]) -> SIMD2<Float> {
        var sum = SIMD2<Double>(repeating: 0)
        for p in ring { sum += Lattice.double(p) }
        return SIMD2<Float>(sum / Double(max(ring.count, 1)))
    }

    /// The areas a region was cut into, each with its rings, made ready to say which one a
    /// polyline lies in (`areaContaining`) for every line it is asked of.
    struct Areas {
        let ids: [Int]
        /// Each area's rings, doubled (a step's midpoint is a sum), filed; none for one area.
        let rings: [Lattice.RingIndex]

        init(_ areas: [(id: Int, rings: [[LatticePoint]])]) {
            ids = areas.map(\.id)
            rings = areas.count == 1 ? [] : areas.map { Lattice.RingIndex($0.rings.map { ring in ring.map { $0 &* 2 } }) }
        }
    }

    /// The area of `areas` a polyline lies in, judged by the midpoints of its steps (the first
    /// that is not on an outline); the first area if none decides.
    func areaContaining(_ points: [LatticePoint], among areas: Areas) -> Int {
        if areas.ids.count == 1 { return areas.ids[0] }
        for (a, b) in zip(points, points.dropFirst()) {
            for (k, rings) in areas.rings.enumerated() where rings.contains(a &+ b) == .inside { return areas.ids[k] }
        }
        return areas.ids[0]
    }

    /// Gives the strokes `indices` (of the region just cut) to the area they lie in, cutting a
    /// stroke that crosses or touches the new boundary `cutters` where it does (writing, which a
    /// drawn line never joins, meets the line it lies across this way).
    mutating func reassign(strokes indices: [Int], among areas: Areas, cutters: [Int]) {
        let boundaries = cutters.map { lattice(of: $0) }
        for i in indices {
            let points = strokes[i].points.map(Lattice.point)
            var inserts: [(segment: Int, point: LatticePoint)] = []
            for k in 0..<(points.count - 1) {
                for boundary in boundaries {
                    for j in 0..<(boundary.count - 1) {
                        switch Lattice.contact(points[k], points[k + 1], boundary[j], boundary[j + 1]) {
                        case .cross(let p), .touch(let p): inserts.append((k, p))
                        case .none, .overlap: continue
                        }
                    }
                }
            }
            let cut = inserts.isEmpty ? (parts: [], grown: false) : Self.cut(points, at: inserts)
            if cut.parts.isEmpty {
                let home = areaContaining(points, among: areas)
                if home != strokes[i].region { movedStrokes.insert(i) }
                strokes[i].region = home
                continue
            }
            let stroke = strokes[i]
            strokes[i].alive = false
            for part in cut.parts {
                guard Set(part).count >= 2 else { continue }
                strokes.append(WorkStroke(
                    points: part.map(Lattice.position), layer: stroke.layer, weight: stroke.weight,
                    region: areaContaining(part, among: areas), writing: stroke.writing))
            }
        }
    }
}
