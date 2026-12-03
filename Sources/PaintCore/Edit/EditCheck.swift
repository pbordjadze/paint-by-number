import Foundation

extension EditWork {
    /// Whether what this edit changed of `input` holds in `result` (the template `finish` made of
    /// it): `Template.validate`'s invariants asked only of what the edit made or moved, from
    /// editor 11 (`TemplateEditor.Rules.checksChanges`), where an edit was checked whole before.
    /// What it left as it was is taken as it was: on a template from scratch with thousands of
    /// lines, the whole check was the larger part of every line's laying.
    ///
    /// Looked at: the result's references (`validateReferences`, all of it); the edges the edit
    /// made or changed, for their sides and against every other edge (`GeometryValidator
    /// .dirtyEdgesConflict`); each region whose outline, triangles, numbers, paint or pixels
    /// changed, or that is new, as `validate` looks at a region (`checkRegion`); the area of
    /// those regions, together, the same lattice area as that of the regions they replace, so
    /// the regions still cover the canvas once; and the strokes in them, made, moved or
    /// reshaped, against the pixels (`validateLines`). False sends the edit to the whole check,
    /// which says what is wrong.
    func changesHold(in result: Template, laidOn input: Template, mapping: Mapping, minLabelRadius: Float) -> Bool {
        guard (try? result.validateReferences()) != nil else { return false }

        // Edges.
        var dirty = [Bool](repeating: false, count: result.edges.count)
        for e in edgeDirty.indices where edgeDirty[e] && mapping.edgeIndex[e] >= 0 { dirty[mapping.edgeIndex[e]] = true }
        for (i, e) in result.edges.enumerated() where dirty[i] {
            let sidesOK = e.left != e.right && Int(e.left) < result.regions.count
                && (e.right == BoundaryEdge.outside || Int(e.right) < result.regions.count)
            guard sidesOK, e.pointCount >= 2 else { return false }
        }
        if GeometryValidator.dirtyEdgesConflict(points: result.points, edges: result.edges, dirty: dirty) { return false }

        // Regions: those the edit changed, by what it did and by what came of it.
        var changed = [Bool](repeating: false, count: result.regions.count)
        var replaced: [Int] = []
        for r in regionAlive.indices {
            let n = mapping.regionIndex[r]
            guard n >= 0 else {
                if r < input.regions.count { replaced.append(r) }
                continue
            }
            var differs = r >= input.regions.count || rings[r] != nil || labels[r] != nil || remesh.contains(r) || regionTouched[r]
            if !differs {
                let a = input.regions[r], b = result.regions[n]
                differs = a.colorIndex != b.colorIndex || a.area != b.area || a.bounds != b.bounds
                    || a.inscribedRadius != b.inscribedRadius || a.ringCount != b.ringCount || a.labelCount != b.labelCount
                    || a.indexCount != b.indexCount || input.isDetailRegion(r) != result.isDetailRegion(n)
            }
            if !differs {
                // Its rings are the template's (`rings[r]` is nil): read in place.
                let first = Int(t.regions[r].ringStart)
                search: for ring in t.rings[first..<(first + Int(t.regions[r].ringCount))] {
                    for ref in t.ringEdges[Int(ring.edgeStart)..<Int(ring.edgeStart) + Int(ring.edgeCount)] where edgeDirty[Int(ref.edge)] {
                        differs = true
                        break search
                    }
                }
            }
            if differs {
                changed[n] = true
                if r < input.regions.count { replaced.append(r) }
            }
        }
        // Pixels that changed hands: both regions' strokes are looked at.
        var pixelsMoved = [Bool](repeating: false, count: result.regions.count)
        guard input.regionMap.storage.count == result.regionMap.storage.count else { return false }
        input.regionMap.storage.withUnsafeBufferPointer { old in
            result.regionMap.storage.withUnsafeBufferPointer { new in
                for i in 0..<old.count {
                    let o = Int(old[i]), n = Int(new[i])
                    let was = o < mapping.continued.count ? mapping.continued[o] : -1
                    guard was != n else { continue }
                    if n < pixelsMoved.count { pixelsMoved[n] = true }
                    if was >= 0 { pixelsMoved[was] = true }
                }
            }
        }

        // The changed regions cover what those they replace covered, exactly.
        func area2(_ t: Template, _ r: Int) -> Int64 {
            let region = t.regions[r]
            var sum: Int64 = 0
            for k in 0..<Int(region.ringCount) { sum += Lattice.area2(t.polygon(of: t.rings[Int(region.ringStart) + k]).map(Lattice.point)) }
            return sum
        }
        var before: Int64 = 0, after: Int64 = 0
        for r in replaced { before += area2(input, r) }
        for n in changed.indices where changed[n] { after += area2(result, n) }
        guard before == after else { return false }

        var work = ValidationWorkBudget(counts: [Int.max])
        var scratch: [UInt64] = []
        for n in changed.indices where changed[n] {
            let check = result.checkRegion(n, minLabelRadius: minLabelRadius, work: &work, scratch: &scratch)
            guard check.exceeded == nil, check.ringsOK, check.meshOK, check.labelOK, check.roomOK else { return false }
        }

        // Strokes.
        guard let lines = result.lineArt, let before = input.lineArt else { return false }
        var checking = [Bool](repeating: false, count: lines.strokes.count)
        for (i, stroke) in strokes.enumerated() where stroke.alive {
            let k = mapping.strokeIndex[i]
            guard k >= 0 else { continue }
            let region = Int(lines.strokes[k].region)
            var look = i >= originalStrokeCount || movedStrokes.contains(i) || changed[region] || pixelsMoved[region]
            if !look {
                let old = before.strokes[i]
                look = mapping.continued[Int(old.region)] != region
                    || !before.strokePoints[Int(old.pointStart)..<Int(old.pointStart) + Int(old.pointCount)].elementsEqual(stroke.points)
            }
            checking[k] = look
        }
        return result.validateLines(lines, checking: checking).isEmpty
    }
}
