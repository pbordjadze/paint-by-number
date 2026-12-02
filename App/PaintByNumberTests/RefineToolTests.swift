import CoreGraphics
import Foundation
import PaintCore
import SwiftUI
import Testing
import UIKit
@testable import PaintByNumber

/// Refine's tools: the Pencil's double tap, and what a tap of Fill does. Its geometry and
/// gestures are PaintCore's (`RefineGeometryTests`, `RefineGesturesTests`).
struct RefineToolTests {
    /// Two or three fingers held keep undoing or redoing only as the fingertips of one hand:
    /// never thumbs gripping the iPad's sides (a tester's session undone as she picked it up,
    /// November 27), a touch beside a stroke or hold under way, or a palm by the Pencil.
    @Test func onlyOneHandsFingersKeepUndoing() {
        let two = [CGPoint(x: 400, y: 500), CGPoint(x: 460, y: 520)]
        #expect(RefineFingerSteps.mayStep(fingers: two, drawing: false, sincePencil: nil))
        #expect(RefineFingerSteps.mayStep(fingers: two + [CGPoint(x: 520, y: 480)], drawing: false, sincePencil: 30))
        // Thumbs on the two sides of an iPad, upright and on its side.
        #expect(!RefineFingerSteps.mayStep(fingers: [CGPoint(x: 30, y: 600), CGPoint(x: 790, y: 640)], drawing: false, sincePencil: nil))
        #expect(!RefineFingerSteps.mayStep(fingers: [CGPoint(x: 40, y: 500), CGPoint(x: 1300, y: 520)], drawing: false, sincePencil: nil))
        // A third finger far from the other two.
        #expect(!RefineFingerSteps.mayStep(fingers: two + [CGPoint(x: 1000, y: 500)], drawing: false, sincePencil: nil))
        #expect(!RefineFingerSteps.mayStep(fingers: two, drawing: true, sincePencil: nil))
        #expect(!RefineFingerSteps.mayStep(fingers: two, drawing: false, sincePencil: 0.4))
        #expect(!RefineFingerSteps.mayStep(fingers: [CGPoint(x: 400, y: 500)], drawing: false, sincePencil: nil))
    }

    /// A tap of fingers is refused only as thumbs on the screen's two sides: fingers spread wide
    /// in the middle still tap.
    @Test func onlyThumbsOnBothSidesAreAGrip() {
        #expect(RefineFingerSteps.gripping(fingers: [CGPoint(x: 30, y: 600), CGPoint(x: 800, y: 640)], width: 834))
        #expect(!RefineFingerSteps.gripping(fingers: [CGPoint(x: 418, y: 100), CGPoint(x: 418, y: 1300)], width: 834))
        #expect(!RefineFingerSteps.gripping(fingers: [CGPoint(x: 30, y: 600), CGPoint(x: 90, y: 640)], width: 834))
        #expect(!RefineFingerSteps.gripping(fingers: [CGPoint(x: 400, y: 500), CGPoint(x: 460, y: 520)], width: 834))
    }

    /// The Pencil's double tap switches between drawing (the Pen or Shapes) and the Eraser; the
    /// cell and paint tools and Text have no partner.
    @Test func thePencilSwitchesPenAndEraser() {
        #expect(RefineTool.pen.pencilPartner == .eraser && RefineTool.eraser.pencilPartner == .pen)
        #expect(RefineTool.shape.pencilPartner == .eraser && RefineTool.smartEraser.pencilPartner == .pen)
        #expect(RefineTool.cellEdge.pencilPartner == nil && RefineTool.text.pencilPartner == nil)
        #expect(RefineTool.fill.pencilPartner == nil && !RefineTool.fill.erases)
        let tools: [RefineTool] = [
            .select, .cellEdge, .merge, .brush, .bucket, .eyedropper, .editPaint, .bendLine, .moveEdge, .moveNumber, .tryPainting,
        ]
        for tool in tools {
            #expect(tool.pencilPartner == nil && !tool.erases, "\(tool)")
        }
        // The tools that change paint alone show the painting beneath them; the Eyedropper may
        // read the photo.
        #expect(RefineTool.bucket.paints && RefineTool.brush.paints && RefineTool.cellEdge.paints && RefineTool.editPaint.paints)
        #expect(!RefineTool.merge.paints)
        #expect(!RefineTool.eyedropper.paints && !RefineTool.pen.paints && !RefineTool.select.paints)
    }

    /// Switch to Eraser toggles: Shapes to the Eraser and back to Shapes, not on to the Pen; an
    /// eraser picked by hand goes to the Pen.
    @Test func thePencilSwitchesBackToTheToolBeforeTheEraser() {
        #expect(RefineTool.shape.pencilSwitch(after: .pen) == .eraser)
        #expect(RefineTool.eraser.pencilSwitch(after: .shape) == .shape)
        #expect(RefineTool.eraser.pencilSwitch(after: .pen) == .pen)
        #expect(RefineTool.eraser.pencilSwitch(after: .bucket) == .pen)
        #expect(RefineTool.smartEraser.pencilSwitch(after: .shape) == .pen)
        #expect(RefineTool.bucket.pencilSwitch(after: .eraser) == nil)
    }

    /// Colors' changes to the edits: the photo's colors start from the edits without looks (a
    /// painting's from before Looks left) and repaints, and a repaint of the color the last one
    /// repainted takes its place.
    @Test func colorsChangeTheirOwnEditsAlone() {
        let red = SIMD3<Float>(0.6, 0.2, 0.1), blue = SIMD3<Float>(0.6, -0.05, -0.2)
        let drawn = TemplateEditor.Edit.draw(points: [SIMD2(1, 1), SIMD2(5, 5)])
        let moonlit = TemplateEditor.Edit.look(.moonlit, strength: 0.5)
        let repaint = TemplateEditor.Edit.repaint(from: red, to: blue, family: true)
        let edits = [drawn, moonlit, repaint]
        #expect(RefineColors.withoutColors(edits) == [drawn])
        #expect(RefineColors.repaint(from: red, to: red, family: false).replacesLast(of: edits))
        #expect(!RefineColors.repaint(from: blue, to: red, family: true).replacesLast(of: edits))
        #expect(!RefineColors.repaint(from: red, to: blue, family: true).replacesLast(of: [drawn]))
        #expect(!RefineColors.photo.replacesLast(of: edits))
    }

    /// The color picker's last color is laid once the picker rests, in place of the ones before
    /// it, or at once when its view goes (`flush`), and then only once; one something else took
    /// the place of is never laid.
    @MainActor
    @Test func aPickedColorIsLaidOnceThePickerRestsOrItsViewGoes() async throws {
        var laid: [Int] = []
        let pending = RefinePendingPick()
        pending.pick { laid.append(1) }
        pending.pick { laid.append(2) }
        #expect(laid.isEmpty)
        try await waitUntil(polling: .milliseconds(10)) { !laid.isEmpty }
        #expect(laid == [2])

        pending.pick { laid.append(3) }
        pending.flush()
        #expect(laid == [2, 3])
        pending.flush()
        try await Task.sleep(for: RefinePendingPick.rest * 3)
        #expect(laid == [2, 3], "A color laid as its view went was laid again")

        pending.pick { laid.append(4) }
        pending.drop()
        try await Task.sleep(for: RefinePendingPick.rest * 3)
        #expect(laid == [2, 3])
    }

    /// A picked paint glows in every area that uses it, including separated areas.
    @Test func aPickedPaintFindsExactlyItsAreas() {
        var template = Fixtures.stripes(count: 4)
        template.regions[0].colorIndex = 2
        template.regions[3].colorIndex = 2
        #expect(RefinePaintGlow.areas(of: 2, in: template) == [0, 2, 3])
        #expect(RefinePaintGlow.areas(of: 1, in: template) == [1])
        // Paint zero is still in the palette, but no area uses it.
        #expect(RefinePaintGlow.areas(of: 0, in: template).isEmpty)
    }

    /// The Toolbox's groups hold every tool once, at most five on a phone's row, the Pen first;
    /// ink, cells, paint and what shows apart.
    @Test func theToolboxGroupsHoldEveryToolOnce() {
        let all = RefineGroup.allCases.flatMap(\.tools)
        #expect(Set(all).count == all.count)
        #expect(RefineGroup.allCases.allSatisfy { !$0.tools.isEmpty && $0.tools.count <= 5 })
        #expect(RefineGroup.ink.tools.first == .pen)
        #expect(all == RefineTool.allCases, "every tool stands in its group, in the order declared")
        #expect(RefineGroup.ink.tools == [.pen, .shape, .bendLine, .eraser, .smartEraser])
        #expect(RefineGroup.cells.tools == [.select, .cellEdge, .merge, .moveEdge, .fill])
        #expect(RefineGroup.paint.tools == [.bucket, .brush, .eyedropper, .editPaint])
        #expect(RefineGroup.of(.smartEraser) == .ink && RefineGroup.of(.cellEdge) == .cells && RefineGroup.of(.fill) == .cells)
        #expect(RefineGroup.of(.bucket) == .paint && RefineGroup.of(.editPaint) == .paint && RefineGroup.of(.text) == .see)
        #expect(RefineGroup.of(.merge) == .cells && RefineGroup.of(.brush) == .paint)
        #expect(RefineGroup.of(.bendLine) == .ink && RefineGroup.of(.moveEdge) == .cells && RefineGroup.of(.moveNumber) == .numbers)
        #expect(RefineGroup.of(.tryPainting) == .see)
    }

    /// Several colors picked in a row all wait in the palette as new paints, in the order picked
    /// (QA, November 3: only the last was kept); one a paint now has (poured) leaves them, and
    /// the photo's color held as current shows after them.
    @Test func everyColorPickedWaitsUntilPoured() {
        let palette = [PaletteColor(oklab: SIMD3(0.3, 0.1, 0), space: .sRGB)]
        let orange = SIMD3<Float>(0.7, 0.1, 0.12), green = SIMD3<Float>(0.6, -0.15, 0.1), photo = SIMD3<Float>(0.5, 0, 0)
        #expect(RefinePaletteBar.unpoured([orange, green], current: green, palette: palette) == [orange, green])
        #expect(RefinePaletteBar.unpoured([orange, green], current: palette[0].oklab, palette: palette) == [orange, green])
        let poured = palette + [PaletteColor(oklab: orange, space: .sRGB)]
        #expect(RefinePaletteBar.unpoured([orange, green], current: orange, palette: poured) == [green])
        #expect(RefinePaletteBar.unpoured([orange], current: photo, palette: palette) == [orange, photo])
        #expect(RefinePaletteBar.unpoured([], current: nil, palette: palette).isEmpty)
    }

    /// The current paint is a color: a paint's exactly, a new one's, or within a just-noticeable
    /// difference of a paint, that paint's. It follows its paint through a look (same count, new
    /// colors) and through paints made one, stays when a paint is added, and with none is the
    /// first paint.
    @Test func theCurrentPaintFollowsItsPaint() {
        let palette = [
            PaletteColor(oklab: SIMD3(0.3, 0.1, 0), space: .sRGB), PaletteColor(oklab: SIMD3(0.7, -0.1, 0.05), space: .sRGB),
        ]
        let second = palette[1].oklab
        #expect(RefinePalette.index(of: second, in: palette) == 1)
        #expect(RefinePalette.index(of: second + SIMD3(0.001, 0, 0), in: palette) == nil)
        #expect(RefinePalette.index(of: nil, in: palette) == nil)
        #expect(RefinePalette.snapped(second + SIMD3(0.01, 0, 0), to: palette) == second)
        let new = SIMD3<Float>(0.5, 0.2, 0.2)
        #expect(RefinePalette.snapped(new, to: palette) == new)

        var looked = palette
        looked[0].oklab = SIMD3(0.25, 0.05, 0.02)
        looked[1].oklab = SIMD3(0.75, -0.05, 0.1)
        #expect(RefinePalette.following(second, from: palette, to: looked) == looked[1].oklab)
        #expect(RefinePalette.following(second, from: palette, to: palette + [PaletteColor(oklab: new, space: .sRGB)]) == second)
        #expect(RefinePalette.following(new, from: palette, to: palette + [PaletteColor(oklab: new, space: .sRGB)]) == new)
        #expect(RefinePalette.following(new, from: palette, to: looked) == new)
        // Two paints made one (a look that made them alike): the paint nearest it, never a new one.
        let merged = [PaletteColor(oklab: SIMD3(0.68, -0.08, 0.04), space: .sRGB)]
        #expect(RefinePalette.following(second, from: palette, to: merged) == merged[0].oklab)
        #expect(RefinePalette.following(nil, from: nil, to: palette) == palette[0].oklab)
        #expect(RefinePalette.following(nil, from: nil, to: []) == nil)
    }

    /// A repaint of the current paint keeps its paint current once a template has it last, even
    /// when paints came out alike and were numbered anew (followed from its old color, the current
    /// paint went to another); until then the paint follows as ever and the repaint waits, let go
    /// once another paint is chosen.
    @Test func aRepaintedPaintStaysCurrentOnceItLands() {
        let red = SIMD3<Float>(0.6, 0.2, 0.1), teal = SIMD3<Float>(0.6, -0.1, -0.05), green = SIMD3<Float>(0.7, -0.15, 0.1)
        let before = [red, teal, green].map { PaletteColor(oklab: $0, space: .sRGB) }
        let edit = TemplateEditor.Edit.repaint(from: red, to: green, family: false)
        let repainted = RefinePalette.Repainted(edit: edit, color: green, current: red)
        // Red became green, alike the old green: one paint, numbered anew.
        let merged = [teal, green].map { PaletteColor(oklab: $0, space: .sRGB) }
        #expect(RefinePalette.following(red, from: before, to: merged) == teal)
        let landed = RefinePalette.landing(red, from: before, to: merged, repainted: repainted, lastEdit: edit)
        #expect(landed.current == green && !landed.waiting)

        // An earlier edit lands first: the paint follows, and the repaint waits.
        let earlier = RefinePalette.landing(red, from: before, to: before, repainted: repainted, lastEdit: .eraseLine(at: .zero, reach: 8))
        #expect(earlier.current == red && earlier.waiting)
        // Another paint was chosen meanwhile: it stays, and the repaint is let go.
        let chosen = RefinePalette.landing(teal, from: before, to: merged, repainted: repainted, lastEdit: edit)
        #expect(chosen.current == teal && !chosen.waiting)
        // No repaint: the paint follows.
        let none = RefinePalette.landing(red, from: before, to: before, repainted: nil, lastEdit: edit)
        #expect(none.current == red && !none.waiting)
    }

    /// The Studio's Pen draws ink alone: its line goes as a draw with no paints to give (laid
    /// nudged, no area recolored), unless Color from Photo is on, when the model reads the
    /// photo's colors for it. Other edits pass as they are.
    @Test func thePenDrawsInkAlone() {
        let line = TemplateEditor.Edit.draw(points: [SIMD2(1, 1), SIMD2(9, 9)], closed: true)
        #expect(RefineView.inked(line, colorsFromPhoto: false) == .draw(points: [SIMD2(1, 1), SIMD2(9, 9)], closed: true, paints: []))
        #expect(RefineView.inked(line, colorsFromPhoto: true) == line)
        let erase = TemplateEditor.Edit.erase(path: [SIMD2(1, 1)], radius: 2)
        #expect(RefineView.inked(erase, colorsFromPhoto: false) == erase)
        let painted = TemplateEditor.Edit.draw(points: [SIMD2(1, 1), SIMD2(9, 9)], paints: [.init(at: SIMD2(2, 2), color: SIMD3(0.5, 0, 0))])
        #expect(RefineView.inked(painted, colorsFromPhoto: false) == painted)
    }

    /// Shapes offers the hexagon and the star after the first four.
    @Test func shapesOffersTheToolboxsFigures() {
        #expect(RefineShape.allCases == [.line, .rectangle, .oval, .curve, .polygon, .star])
        #expect(RefineShape.polygon.isClosed && RefineShape.star.isClosed)
    }

    /// Only a coloring book's undrawn edges between cells show as cell edges: none for a classic
    /// template, whose every edge is drawn, and none along the frame.
    @Test func cellEdgesAreTheUndrawnOnes() {
        var template = Fixtures.stripes(count: 3)
        #expect(RefineCellEdges.edges(of: template).isEmpty)
        let layers = template.edges.indices.map { e -> UInt8 in
            template.edges[e].right == BoundaryEdge.outside || e % 2 == 0 ? LineLayer.outline.rawValue : LineLayer.color.rawValue
        }
        template.lineArt = TemplateLineArt(
            edgeLayers: layers, edgeWeights: Array(repeating: 255, count: layers.count), style: .coloringBook)
        let undrawn = template.edges.indices.filter { layers[$0] == LineLayer.color.rawValue }
        #expect(!undrawn.isEmpty)
        #expect(RefineCellEdges.edges(of: template) == undrawn.map { Array(template.points(of: template.edges[$0])) })
    }

    /// A card counts the areas of its paint, separate ones too, as the glow finds them.
    @Test func anAreaCardCountsItsPaintsAreas() {
        var template = Fixtures.stripes(count: 4)
        template.regions[0].colorIndex = 2
        template.regions[3].colorIndex = 2
        #expect(RefineAreaCard.areaCount(of: 2, in: template) == 3)
        #expect(RefineAreaCard.areaCount(of: 1, in: template) == 1)
        #expect(RefineAreaCard.areaCount(of: 0, in: template) == 0)
        #expect(RefineAreaCard.subtitle(paint: 1, count: 3) == "Paint 2 · 3 areas")
        #expect(RefineAreaCard.subtitle(paint: 0, count: 1) == "Paint 1 · 1 area")
    }

    /// Only numbers near their floor count as tiny, top to bottom; the zoom frames each one.
    @Test func tinyNumbersAreThoseNearTheirFloor() {
        var template = Fixtures.stripes(count: 3)
        #expect(RefineTinyAreas.find(in: template).isEmpty)
        let region = Int(template.labels[0].region)
        template.labels[0].radius = LabelSizing.minimumRadius(digits: 1)
        let found = RefineTinyAreas.find(in: template)
        #expect(found.map(\.region) == [region])
        let rect = RefineTinyAreas.focus(on: found[0].label, in: template)
        let p = found[0].label.position
        #expect(rect.contains(CGPoint(x: CGFloat(p.x) / CGFloat(template.width), y: CGFloat(p.y) / CGFloat(template.height))))
    }

    /// The sparkles stay within a shape's smaller side.
    @Test func aShapesExtentIsItsSmallerSide() {
        #expect(CreateModel.extent(of: [SIMD2(0, 0), SIMD2(10, 4), SIMD2(3, 2)]) == 4)
        #expect(CreateModel.extent(of: [SIMD2(5, 5)]) == 0)
        #expect(CreateModel.extent(of: []) == 0)
    }

    /// A tap anywhere in the detail area a fill made takes out the fills made there (not those
    /// elsewhere); a tap in another area, or in a detail area no fill made, is a new fill. On three
    /// stripes 20 units wide, the middle one a detail area.
    @Test func aTapInAFilledAreaClearsItsFills() {
        var t = Fixtures.stripes(count: 3, stripeWidth: 20, height: 40)
        t.detailRegions = [1]
        let color = SIMD3<Float>(0.6, 0.05, 0.05)
        let inMiddle = TemplateEditor.Edit.fill(at: SIMD2(30, 20), color: color)
        let again = TemplateEditor.Edit.fill(at: SIMD2(27, 8), color: color)
        let onLeft = TemplateEditor.Edit.fill(at: SIMD2(6, 20), color: color)
        let drawn = TemplateEditor.Edit.draw(points: [SIMD2(1, 1), SIMD2(5, 5)])
        let edits = [inMiddle, onLeft, drawn, again]
        #expect(EditFills.cleared(by: SIMD2(36, 36), edits: edits, on: t) == [0, 3])
        #expect(EditFills.cleared(by: SIMD2(10, 20), edits: edits, on: t).isEmpty)
        #expect(EditFills.cleared(by: SIMD2(36, 36), edits: [onLeft, drawn], on: t).isEmpty)
        #expect(EditFills.cleared(by: SIMD2(-5, 99), edits: edits, on: t).isEmpty)
    }
}

/// Phase 2 of Refine's road to release (painting-company row 143): the Layers panel's stack, what
/// the Pencil's settings ask, the palette's drags and the Eyedropper's loupe.
@MainActor
struct RefineFamiliarTests {
    /// The layers' presets: the painting (Refine opens on it), the paper with its numbers, the
    /// photo, and the painting at half over the photo for tracing; the Eyedropper reads the photo
    /// only where the photo shows more than the paint over it.
    @Test func theLayersShowWhatTheViewsShowed() {
        let painting = RefineLayers.painting
        #expect(painting.ink && painting.paint && !painting.photo && !painting.numbers && painting.paintOpacity == 1)
        #expect(!painting.photoReads)
        #expect(RefineLayers.paper.numbers && !RefineLayers.paper.paint && !RefineLayers.paper.photoReads)
        #expect(RefineLayers.photograph.photoReads && RefineLayers.photograph.photoStrength == 1)
        #expect(!RefineLayers.tracing.photoReads, "half and half reads the paint, as Photo Behind's middle did")
        var tracing = RefineLayers.tracing
        tracing.paintOpacity = 0.3
        #expect(tracing.photoReads)
        tracing.photo = false
        #expect(!tracing.photoReads && tracing.photoStrength == 0)

        var layers = RefineLayers.painting
        for layer in RefineLayers.Layer.allCases {
            layers.set(layer, shown: false)
            #expect(!layers.shows(layer), "\(layer)")
            layers.set(layer, shown: true)
            #expect(layers.shows(layer), "\(layer)")
        }
        #expect(RefineLayers.Layer.allCases == [.numbers, .ink, .paint, .photo], "the stack from the top")
    }

    /// Each tool's layer: the Ink group's the ink, the Cells' and the Paint's the paint, Move
    /// Number the numbers, Writing and Try Painting none.
    @Test func eachToolWorksOnALayer() {
        for tool in RefineTool.allCases {
            switch tool.group {
            case .ink: #expect(tool.layer == .ink, "\(tool)")
            case .cells, .paint: #expect(tool.layer == .paint, "\(tool)")
            case .numbers: #expect(tool.layer == .numbers, "\(tool)")
            case .see: #expect(tool.layer == nil, "\(tool)")
            }
        }
    }

    /// The Pencil's double tap and squeeze do what iPadOS's Apple Pencil settings ask: the eraser,
    /// the last tool, or the tools and palette; nothing for Ignore or a system shortcut.
    @Test func thePencilFollowsItsSettings() {
        #expect(RefinePencilAction(.switchEraser) == .switchEraser)
        #expect(RefinePencilAction(.switchPrevious) == .switchPrevious)
        #expect(RefinePencilAction(.showColorPalette) == .showPalette)
        #expect(RefinePencilAction(.showInkAttributes) == .showPalette)
        #expect(RefinePencilAction(.showContextualPalette) == .showPalette)
        #expect(RefinePencilAction(.ignore) == nil)
        #expect(RefinePencilAction(.runSystemShortcut) == nil)
    }

    /// A swatch's drag carries its paint, and the new paint's its color exactly; other text, and
    /// a paint the painting doesn't have, carry nothing.
    @Test func aSwatchsDragCarriesItsPaint() {
        let template = Fixtures.stripes()
        for index in template.palette.indices {
            #expect(RefinePaletteBar.color(of: RefinePaletteBar.dragPrefix + String(index), in: template) == template.palette[index].oklab)
        }
        let color = SIMD3<Float>(0.6123457, -0.0412, 0.1873)
        #expect(RefinePaletteBar.color(of: RefinePaletteBar.payload(of: color), in: template) == color)
        #expect(RefinePaletteBar.color(of: RefinePaletteBar.dragPrefix + String(template.palette.count), in: template) == nil)
        #expect(RefinePaletteBar.color(of: "3", in: template) == nil)
        #expect(RefinePaletteBar.color(of: RefinePaletteBar.colorPrefix + "0.5,nan,0", in: template) == nil)
        #expect(RefinePaletteBar.color(of: RefinePaletteBar.colorPrefix + "0.5,0", in: template) == nil)
    }

    /// The loupe sits above the finger, below it near the top, and never past the canvas's sides.
    @Test func theLoupeStaysInSightOfTheFinger() {
        let size = CGSize(width: 400, height: 600)
        let middle = RefineLoupe.position(over: CGPoint(x: 200, y: 300), in: size)
        #expect(middle.x == 200 && middle.y == 300 - RefineLoupe.lift)
        #expect(RefineLoupe.position(over: CGPoint(x: 200, y: 20), in: size).y == 20 + RefineLoupe.lift)
        let corner = RefineLoupe.position(over: CGPoint(x: 2, y: 300), in: size)
        #expect(corner.x >= RefineLoupe.diameter / 2)
        #expect(RefineLoupe.position(over: CGPoint(x: 399, y: 300), in: size).x <= 400 - RefineLoupe.diameter / 2)
    }

    /// The keys pick tools of the Toolbox, each key once.
    @Test func eachKeyPicksOneTool() {
        let keys = RefineView.toolKeys
        #expect(Set(keys.map(\.tool)).count == keys.count)
        #expect(Set(keys.map { "\($0.key)\($0.modifiers.rawValue)" }).count == keys.count)
        #expect(keys.allSatisfy { $0.tool != .tryPainting })
    }
}
