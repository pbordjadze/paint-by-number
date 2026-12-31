import Foundation

extension EditWork {
    /// The shape under `p` made one area of its own, painted `color` (OKLab): the closed shape
    /// the ink round the tapped region encloses, found by flooding across undrawn edges, or the
    /// tapped region alone when that reaches the canvas frame (a shape left open) so a fill
    /// never runs into the background. Its regions become one (any ink between them stays as
    /// strokes), painted the paint nearest `color` within the tolerance a drawn line's piece takes
    /// a paint by (`TemplateEditor.paintTolerance`: `color` is the photo's there, as a line's
    /// pieces' are; editor version 9 on (`TemplateEditor.Rules`). Before, and still for a list an earlier editor began, a
    /// just-noticeable difference, which filled the palette with twins of its paints), else a new
    /// paint added last (no other number changes), and it is a detail area, kept whatever its
    /// size, numbered down to the detail floor, as a fill has always made it. A paint it
    /// leaves with no area leaves the palette, the numbers after it closing up, as Merge's
    /// does (editor version 2: before, the paint stayed, and the painting's numbers skipped it).
    mutating func fill(at p: LatticePoint, color: SIMD3<Float>) throws {
        guard let tapped = locate(p) else { throw EditFailure.invalid("the tap is off the canvas") }
        var members = [tapped]
        var seen: Set<Int> = [tapped]
        var open = false
        var next = 0
        while next < members.count {
            let r = members[next]
            next += 1
            for ring in ringsOf(r) {
                for ref in ring.refs {
                    let e = Int(ref.edge)
                    guard let other = right(e) else {
                        open = true
                        continue
                    }
                    if !isInked(e) {
                        let across = left(e) == r ? other : left(e)
                        if seen.insert(across).inserted { members.append(across) }
                    }
                }
            }
        }
        if open { members = [tapped] }
        members.sort()

        let used = livePaints
        let tolerance = TemplateEditor.Rules(editor: editor).fillsWithinPaintTolerance ? TemplateEditor.paintTolerance(t.palette) : SegmentationParameters.jnd
        let color = UInt32(paint(matching: color, within: tolerance))
        let keep = members.contains(tapped) ? tapped : members[0]
        if members.count > 1 {
            try merge(members, keep: keep, color: color, detail: true)
        } else {
            guard let plan = labelPlan(
                rings: polygons(of: keep), color: color, detail: true, hints: hints(from: [keep]), region: keep, keepOut: [])
            else { throw EditFailure.invalid("the area has no room for the number of its paint") }
            summary.paintBefore = t.palette[Int(t.regions[keep].colorIndex)].oklab
            t.regions[keep].colorIndex = color
            labels[keep] = plan.labels
            regionDetail[keep] = true
            regionTouched[keep] = true
            refreshColorWeights(around: keep)
            summary.touched.insert(keep)
        }
        try dropPaints(emptiedFrom: used)
        summary.fills += 1
        summary.detailAreas += 1
    }

    /// The paint a tapped color (OKLab) takes: the nearest within `tolerance`, by default a
    /// just-noticeable difference (a color the painter picked: Only This Area, the Brush), else a
    /// new paint of that color, added last so no other number changes.
    mutating func paint(matching color: SIMD3<Float>, within tolerance: Float = SegmentationParameters.jnd) -> Int {
        var paint = -1
        var nearest = Float.infinity
        for (k, c) in t.palette.enumerated() {
            let d = ColorScience.distance(c.oklab, color)
            if d < nearest { paint = k; nearest = d }
        }
        if paint < 0 || nearest > tolerance {
            t.palette.append(PaletteColor(oklab: color, space: t.colorSpace))
            paint = t.palette.count - 1
            summary.paintsAdded += 1
        }
        return paint
    }

    /// The region under `p` alone, flooding nothing (Refine's Only This Area: the generator had
    /// given a husky's eyes the sky's blue), painted `color` (OKLab) with the paint a fill would
    /// take (`paint(matching:)`). It stays a detail area or not as it was, and its numbers are
    /// sized for the new paint's digits: an area without room for them is declined. A paint it
    /// leaves with no area goes, the numbers after it closing up as a repaint's merge closes them
    /// (`renumberPaints`); no other region's paint changes. Where the area then meets one of its
    /// new paint across an undrawn boundary, the two become one area (`joinAreas`). A color whose
    /// paint the region has already changes nothing. `color` is one of the template on screen,
    /// as sent, not a photo's brought through the looks (`TemplateEditor.recolored`).
    mutating func paintArea(at p: LatticePoint, color: SIMD3<Float>) throws {
        guard let r = locate(p) else { throw EditFailure.invalid("the tap is off the canvas") }
        let before = t.regions.map(\.colorIndex)
        let old = Int(before[r])
        var new = paint(matching: color)
        guard new != old else { return }
        if !t.regions.indices.contains(where: { $0 != r && regionAlive[$0] && Int(t.regions[$0].colorIndex) == old }) {
            // The area was its paint's last: that paint becomes the new one, so the area's number
            // is the new paint's once the numbers after the old have closed up.
            var target = Array(t.palette.indices)
            target[old] = new
            try renumberPaints(into: target, colors: t.palette.map(\.oklab))
            new = Int(t.regions[r].colorIndex)
            summary.paintsMerged += 1
        }
        guard recolor(r, to: new, adding: nil) else {
            throw EditFailure.invalid("the area has no room for the number of its new paint")
        }
        try joinAreas(paintedBefore: before)
    }
}

extension EditWork {
    /// A fill taken out where it lies (editor 12, Refine's tap in a filled area): the detail area
    /// under `p` becomes an ordinary area again, numbered at the usual floor, painted the paint
    /// nearest `color` (as Refine sends it, the paint the area had before the fill,
    /// `EditFills.clearing`, so the same paint where it is still there; within
    /// `TemplateEditor.paintTolerance`, else a new paint of that color added last). An area with room
    /// only for a detail area's number stays a detail area, as a piece a line cut that small is
    /// one. A paint it leaves with no area leaves the palette, as a fill's does. Nothing else
    /// changes: the template the edits after the fill made stays as it is, where taking the fill
    /// out of the list laid every one of them again (minutes, thousands of edits on). Where a fill
    /// took one area alone, the area comes back as it was before the fill but for its number's
    /// place and, where the paint it had went with the fill, that paint's number; the app takes a
    /// fill that joined cells out of the list instead, which brings them back (`EditTrail.clearsInPlace`).
    /// A tap on an area that is no detail area changes nothing.
    mutating func clearFill(at p: LatticePoint, color: SIMD3<Float>) throws {
        guard let r = locate(p) else { throw EditFailure.invalid("the tap is off the canvas") }
        guard regionDetail[r] else { return }
        let used = livePaints
        let paint = UInt32(paint(matching: color, within: TemplateEditor.paintTolerance(t.palette)))
        guard let plan = labelPlan(
            rings: polygons(of: r), color: paint, detail: false, hints: hints(from: [r]), region: r, keepOut: freshInk[r] ?? [])
        else { throw EditFailure.invalid("the area has no room for the number of its paint") }
        // Too small to be anything but a detail area, and in that paint already: as it was.
        guard !plan.needsDetail || paint != t.regions[r].colorIndex else { return }
        t.regions[r].colorIndex = paint
        labels[r] = plan.labels
        regionDetail[r] = plan.needsDetail
        regionTouched[r] = true
        refreshColorWeights(around: r)
        summary.touched.insert(r)
        try dropPaints(emptiedFrom: used)
        summary.fills += 1
    }
}
