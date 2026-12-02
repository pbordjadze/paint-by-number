import Foundation
import PaintCore
import SwiftUI
import UIKit

/// The Refine Toolbox's current paint: a color as on screen (OKLab), which the Bucket gives a cell
/// (`TemplateEditor.Edit.paintArea`, which lands it on the paint of that color, or adds it as a
/// paint of its own). Held as a color, not a number, so a color the painting has no paint for yet
/// (from the color picker or the photo) can be current; it follows its paint as edits change the
/// palette (`following`).
nonisolated enum RefinePalette {
    /// The paint of exactly `color`, as on screen.
    static func index(of color: SIMD3<Float>?, in palette: [PaletteColor]) -> Int? {
        guard let color else { return nil }
        return palette.firstIndex { $0.oklab == color }
    }

    /// `color`, or the paint within a just-noticeable difference of it (PaintCore's
    /// `SegmentationParameters.jnd`, the paintArea's own reach), which a Bucket tap would give.
    static func snapped(_ color: SIMD3<Float>, to palette: [PaletteColor]) -> SIMD3<Float> {
        let nearest = palette.min { ColorScience.distance($0.oklab, color) < ColorScience.distance($1.oklab, color) }
        guard let nearest, ColorScience.distance(nearest.oklab, color) <= justNoticeable else { return color }
        return nearest.oklab
    }

    /// A just-noticeable difference in OKLab.
    static let justNoticeable: Float = 0.02

    /// The current paint once the palette went from `before` to `after`: still its color when a
    /// paint has it. A color no paint had (from the picker or the photo) stays, or becomes the
    /// paint within a just-noticeable difference of it. A paint that took another color takes it
    /// along: the paint of its number, when that number's color is new (a look, a repaint);
    /// otherwise (paints made one, a paint gone) the paint nearest it. With none, the first paint.
    static func following(_ current: SIMD3<Float>?, from before: [PaletteColor]?, to after: [PaletteColor]) -> SIMD3<Float>? {
        guard let current else { return after.first?.oklab }
        if index(of: current, in: after) != nil { return current }
        guard let before, let k = index(of: current, in: before) else { return snapped(current, to: after) }
        if before.count == after.count, index(of: after[k].oklab, in: before) == nil { return after[k].oklab }
        return after.min { ColorScience.distance($0.oklab, current) < ColorScience.distance($1.oklab, current) }?.oklab
    }

    /// A repaint sent while its paint was the current one: the edit, the color it gives that
    /// paint (`TemplateEditor.recolor(_:by:)`), and the current paint as it was sent.
    struct Repainted: Equatable {
        let edit: TemplateEditor.Edit
        let color: SIMD3<Float>
        let current: SIMD3<Float>?
    }

    /// The current paint once a template lands with `after` (`before` the last's), and whether
    /// `repainted` still waits. The template whose last edit is the repaint makes its paint the
    /// current one, so Edit Paint's open picker goes on with it: followed from its old color, a
    /// repaint whose paints came out alike (and so were numbered anew) left the picker on another
    /// paint, which its next pick recolored (QA, October 26). Otherwise the current paint follows
    /// its paint (`following`) and the repaint waits for its template, let go once another paint
    /// is the current one. One that never lands (declined, replaced) waits harmlessly: only a
    /// template with it last is its.
    static func landing(
        _ current: SIMD3<Float>?, from before: [PaletteColor]?, to after: [PaletteColor],
        repainted: Repainted?, lastEdit: TemplateEditor.Edit?
    ) -> (current: SIMD3<Float>?, waiting: Bool) {
        let followed = following(current, from: before, to: after)
        guard let repainted, repainted.current == current else { return (followed, false) }
        guard lastEdit == repainted.edit else { return (followed, true) }
        guard let k = index(of: snapped(repainted.color, to: after), in: after) else { return (followed, false) }
        return (after[k].oklab, false)
    }

    /// `lab` as a SwiftUI color, in the template's color space.
    static func color(_ lab: SIMD3<Float>, space: RGBColorSpace) -> Color {
        let rgb = ColorScience.okLabToEncoded(lab, space: space)
        return Color(space == .displayP3 ? .displayP3 : .sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }
}

/// The painting's paints in a row, in Cells and Paint, the current one ringed; the colors picked
/// that no paint has yet (`unpoured`) show after them, each until a pour makes it a paint, and the
/// system color picker at the end picks any color as the current paint. A swatch dragged onto a cell of the picture pours its paint there (the canvas
/// takes the drop, `color(of:in:)`). With `merge` (Edit Paint), a paint dragged onto another
/// becomes it, and VoiceOver offers the same on each paint (into the current one).
struct RefinePaletteBar: View {
    let template: Template
    @Binding var current: SIMD3<Float>?
    /// The colors the color wheel picked that no paint had, in the order picked
    /// (`RefineModel.newColors`): they show as new paints, so several picked in a row are all kept
    /// (QA, November 3).
    var picked: Binding<[SIMD3<Float>]> = .constant([])
    /// Makes paint `from` the paint `into` (both indices of the palette).
    var merge: ((_ from: Int, _ into: Int) -> Void)?
    /// Whether it stands in glass of its own, else in a band that holds it with Select's bar
    /// (one band, not two strips: Rikyū, `factory/pieces/refine-phase3`).
    var glass = true

    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The color wheel's picker is up (`RefineColorWheel`).
    @State private var picksNewPaint = false

    var body: some View {
        Group {
            if glass { row.glassEffect(.regular, in: .capsule) } else { row }
        }
        .frame(maxWidth: 720)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Palette"))
        .accessibilityIdentifier("refine-palette")
    }

    private var row: some View {
        let selected = RefinePalette.index(of: current, in: template.palette)
        return HStack(spacing: 10) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(template.palette.indices, id: \.self) { index in
                            mergeable(swatch(index, selected: selected == index), index, current: selected).id(index)
                        }
                        let unpoured = Self.unpoured(picked.wrappedValue, current: current, palette: template.palette)
                        ForEach(unpoured.indices, id: \.self) { k in
                            newPaint(unpoured[k], selected: unpoured[k] == current, k).id("new-\(k)")
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 3)
                }
                .scrollIndicators(.hidden)
                .onChange(of: selected) { _, index in
                    guard let index else { return }
                    withAnimation(reduceMotion ? nil : .snappy) { reader.scrollTo(index) }
                }
                // A color just picked, in view at the row's end.
                .onChange(of: current) { _, color in
                    let unpoured = Self.unpoured(picked.wrappedValue, current: color, palette: template.palette)
                    guard selected == nil, let color, let k = unpoured.firstIndex(of: color) else { return }
                    withAnimation(reduceMotion ? nil : .snappy) { reader.scrollTo("new-\(k)") }
                }
                // Back in Cells or Paint, the current paint in view (QA, October 28).
                .onAppear { if let selected { reader.scrollTo(selected) } }
            }
            // The system picker in a popover of SwiftUI's own (a sheet on iPhone), as the area
            // card's is: SwiftUI's ColorPicker here presented nothing for a newcomer's first taps,
            // in every QA session of November 5, while the Tool Guide's, over Refine, opened at once.
            Button { picksNewPaint = true } label: {
                RefineColorWheel.Swatch(color: current.map { RefinePalette.color($0, space: template.colorSpace) })
            }
            .buttonStyle(.plain)
            .contentShape(.hoverEffect, Circle())
            .hoverEffect(.highlight)
            .popover(isPresented: $picksNewPaint, arrowEdge: .bottom) {
                RefineColorWheel(color: wheel, title: String(localized: "New Paint")) { picksNewPaint = false }
                    .frame(idealWidth: 360, idealHeight: 560)
                    .presentationDetents([.medium, .large])
            }
            .accessibilityLabel(Text("New Paint"))
            .accessibilityHint(Text(String(
                localized: "refine.palette.new.hint", defaultValue: "Picks any color as the current paint. The Bucket adds it to the painting.",
                comment: "Refine screen, the palette: VoiceOver hint of the color picker at its end, which makes a color the current paint; the Bucket then adds it as a paint")))
            .accessibilityIdentifier("refine-palette-new")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func swatch(_ index: Int, selected: Bool) -> some View {
        Button {
            FeedbackEngine.shared.selectionChanged()
            current = template.palette[index].oklab
        } label: {
            Text(verbatim: "\(index + 1)")
                .font(.system(size: 12, weight: .bold, design: .serif))
                .monospacedDigit()
                .foregroundStyle(PaletteBar.numeralInk(template, index))
                .frame(width: 32, height: 32)
                .background(Circle().fill(PaletteBar.paint(template, index)))
                .overlay { Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
                .padding(3)
                .overlay { Circle().stroke(selected ? Theme.signature : .clear, lineWidth: 2.5) }
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, Circle())
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(ColorNameText.numbered(number: index + 1, name: template.palette[index].colorName)))
        .accessibilityHint(Text(String(
            localized: "refine.palette.paint.hint", defaultValue: "Makes this the current paint.",
            comment: "Refine screen, the palette: VoiceOver hint of a paint's swatch, which makes it the paint the Bucket gives and Edit Paint changes")))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("refine-paint-\(index + 1)")
        .accessibilityShowsLargeContentViewer {
            Text(ColorNameText.numbered(number: index + 1, name: template.palette[index].colorName))
        }
    }

    /// How many colors picked the palette keeps waiting: a row's worth.
    nonisolated static let pickedKept = 12

    /// What a swatch's drag carries before its paint's index.
    nonisolated static let dragPrefix = "refine-paint:"
    /// What the new paint's drag carries before its color (OKLab, three numbers).
    nonisolated static let colorPrefix = "refine-color:"

    /// The color a swatch's drag carries (`dragPrefix`, `colorPrefix`), as `template` has it; nil
    /// for any other text.
    nonisolated static func color(of payload: String, in template: Template) -> SIMD3<Float>? {
        if payload.hasPrefix(dragPrefix), let index = Int(payload.dropFirst(dragPrefix.count)),
           template.palette.indices.contains(index) {
            return template.palette[index].oklab
        }
        guard payload.hasPrefix(colorPrefix) else { return nil }
        let parts = payload.dropFirst(colorPrefix.count).split(separator: ",").compactMap { Float($0) }
        guard parts.count == 3, parts.allSatisfy(\.isFinite) else { return nil }
        return SIMD3(parts[0], parts[1], parts[2])
    }

    /// The new paint's drag: its color, exactly.
    nonisolated static func payload(of color: SIMD3<Float>) -> String {
        colorPrefix + [color.x, color.y, color.z].map { "\($0)" }.joined(separator: ",")
    }

    /// A swatch dragged onto the picture, and in Edit Paint onto another swatch, which takes
    /// another's drop.
    @ViewBuilder
    private func mergeable(_ swatch: some View, _ index: Int, current: Int?) -> some View {
        if let merge {
            swatch
                .draggable(Self.dragPrefix + String(index))
                .dropDestination(for: String.self) { items, _ in
                    // Only a swatch's own drag: text from elsewhere that reads as a number isn't one.
                    guard let item = items.first, item.hasPrefix(Self.dragPrefix),
                          let from = Int(item.dropFirst(Self.dragPrefix.count)), from != index, template.palette.indices.contains(from)
                    else { return false }
                    merge(from, index)
                    return true
                }
                .accessibilityActions {
                    if let current, current != index {
                        Button {
                            merge(index, current)
                        } label: {
                            Text("Merge Into Current Paint")
                        }
                    }
                }
        } else {
            swatch.draggable(Self.dragPrefix + String(index))
        }
    }

    /// The colors picked that no paint has, in the order picked, and the current color after them
    /// when no paint has it and it wasn't picked (the photo's, from the Eyedropper).
    nonisolated static func unpoured(_ picked: [SIMD3<Float>], current: SIMD3<Float>?, palette: [PaletteColor]) -> [SIMD3<Float>] {
        var colors: [SIMD3<Float>] = []
        for color in picked + (current.map { [$0] } ?? []) where !colors.contains(color) && RefinePalette.index(of: color, in: palette) == nil {
            colors.append(color)
        }
        return colors
    }

    /// A color no paint has yet, with a plus, as the Bucket will add it; ringed while current, and
    /// a tap makes it current again.
    private func newPaint(_ color: SIMD3<Float>, selected: Bool, _ k: Int) -> some View {
        Button {
            FeedbackEngine.shared.selectionChanged()
            current = color
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.5), radius: 1)
                .frame(width: 32, height: 32)
                .background(Circle().fill(RefinePalette.color(color, space: template.colorSpace)))
                .overlay { Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
                .padding(3)
                .overlay { Circle().stroke(selected ? Theme.signature : .clear, lineWidth: 2.5) }
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, Circle())
        .hoverEffect(.highlight)
        .draggable(Self.payload(of: color))
        .accessibilityLabel(Text("New Paint"))
        // Its color's name, so the new paints waiting are told apart.
        .accessibilityValue(Text(ColorNameText.title(ColorName(oklab: color))))
        .accessibilityHint(Text(String(
            localized: "refine.palette.paint.hint", defaultValue: "Makes this the current paint.",
            comment: "Refine screen, the palette: VoiceOver hint of a paint's swatch, which makes it the paint the Bucket gives and Edit Paint changes")))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(selected ? "refine-paint-new" : "refine-new-\(k + 1)")
    }

    /// The picker's color: the current paint's; a color picked becomes the current paint, or the
    /// painting's paint that a Bucket tap would give for it.
    private var wheel: Binding<Color> {
        Binding(
            get: { current.map { RefinePalette.color($0, space: template.colorSpace) } ?? .gray },
            set: { color in
                let resolved = color.resolve(in: environment)
                let lab = ColorScience.linearSRGBToOKLab(SIMD3(resolved.linearRed, resolved.linearGreen, resolved.linearBlue))
                let color = RefinePalette.snapped(lab, to: template.palette)
                current = color
                guard RefinePalette.index(of: color, in: template.palette) == nil, !picked.wrappedValue.contains(color) else { return }
                picked.wrappedValue.append(color)
                if picked.wrappedValue.count > Self.pickedKept { picked.wrappedValue.removeFirst(picked.wrappedValue.count - Self.pickedKept) }
            })
    }
}

/// The cell Select picked: its paint and how many areas share it, and Change Color, which opens
/// its card (`RefineAreaCard`). It once said how much of the picture the cell covers too, which
/// read as the paint's (the Lamplit Table, October 28: the cell's outline shows it). It sits in
/// one band with the palette, or on iPhone with the card that takes the palette's place.
struct RefineSelectionBar: View {
    let template: Template
    let region: Int
    /// Whether the card is open in the band (iPhone): Change Color is then Close.
    var cardOpen = false
    let changeColor: () -> Void

    var body: some View {
        let paint = Int(template.regions[region].colorIndex)
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Text(verbatim: "\(paint + 1)")
                    .font(.display(.headline))
                    .monospacedDigit()
                    // Three digits in the circle at larger text, never "1…".
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(PaletteBar.numeralInk(template, paint))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(PaletteBar.paint(template, paint)))
                    .overlay { Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ColorNameText.title(template.palette[paint].colorName))
                        .font(.subheadline.weight(.semibold))
                    Text(RefineAreaCard.subtitle(paint: paint, count: RefineAreaCard.areaCount(of: paint, in: template)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(action: changeColor) {
                Group {
                    if cardOpen {
                        Label { Text("Close") } icon: { Image(systemName: "xmark") }
                    } else {
                        Label { Text("Change Color") } icon: { Image(systemName: "drop.halffull") }
                    }
                }
                .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.glass)
            .accessibilityIdentifier("refine-selection-color")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("refine-selection")
    }
}

/// The cells' undrawn edges (the boundaries between colors with no ink: a cell edge, a soft edge
/// of the photo), dashed over the drawing in `rect` while a Cells tool or Bend Line is picked, so every cell
/// shows whatever its paint. Their path is made once per template (`path(of:)`, in `land`), so a
/// zoom only moves it.
struct RefineCellEdges: View, Equatable {
    /// The template's id, its canvas, and its undrawn edges in canvas units.
    let id: UUID?
    let size: CGSize
    let path: Path
    let rect: CGRect

    nonisolated static func == (a: RefineCellEdges, b: RefineCellEdges) -> Bool {
        a.id == b.id && a.size == b.size && a.rect == b.rect
    }

    /// The undrawn edges between regions of `t`, in canvas units: none for a classic template,
    /// whose every edge is drawn.
    nonisolated static func edges(of t: Template) -> [[SIMD2<Float>]] {
        guard let drawable = DrawableLineArt(t) else { return [] }
        return t.edges.indices.compactMap { e in
            let edge = t.edges[e]
            guard edge.right != BoundaryEdge.outside, !DrawableLineArt.isDrawn(drawable.edgeLayers[e]) else { return nil }
            return Array(t.points(of: edge))
        }
    }

    /// `edges(of:)` as one path.
    nonisolated static func path(of t: Template) -> Path {
        var path = Path()
        for line in edges(of: t) where line.count >= 2 {
            path.addLines(line.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        }
        return path
    }

    var body: some View {
        let size = size, rect = rect, path = path, color = Theme.signature
        Canvas { context, _ in
            guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return }
            let s = max(rect.width / size.width, rect.height / size.height)
            let origin = CGPoint(x: rect.midX - size.width * s / 2, y: rect.midY - size.height * s / 2)
            var dashed = context
            dashed.clip(to: Path(rect))
            dashed.translateBy(x: origin.x, y: origin.y)
            dashed.scaleBy(x: s, y: s)
            var style = StrokeStyle(lineWidth: 1.25 / s, lineCap: .butt, lineJoin: .round)
            style.dash = [4 / s, 3 / s]
            dashed.stroke(path, with: .color(color.opacity(0.8)), style: style)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The line Bend Line or Move Edge holds, while the finger moves: where it was, faint, and where
/// it goes, in the signature color, as it will be laid (`TemplateEditor.reshapedChain`).
struct RefineBendPreview: View {
    /// The chain, as it was and moved, in canvas units.
    let original: [SIMD2<Float>]
    let moved: [SIMD2<Float>]
    /// The template's canvas, canvas units.
    let size: CGSize
    let rect: CGRect
    let lineWidth: CGFloat

    var body: some View {
        let original = original, moved = moved, size = size, rect = rect, lineWidth = lineWidth
        let color = Theme.signature, paper = LineArtDrawing.paper
        Canvas { context, _ in
            guard size.width > 0, size.height > 0, rect.width > 0 else { return }
            func path(_ points: [SIMD2<Float>]) -> Path {
                var path = Path()
                path.addLines(points.map {
                    CGPoint(x: rect.minX + CGFloat($0.x) / size.width * rect.width, y: rect.minY + CGFloat($0.y) / size.height * rect.height)
                })
                return path
            }
            var canvas = context
            canvas.clip(to: Path(rect))
            // The line as it was, washed out, so the moved one reads as the one that will be.
            canvas.stroke(path(original), with: .color(paper.opacity(0.7)), style: RefineInkLayer.style(lineWidth + 2))
            canvas.stroke(path(moved), with: .color(color), style: RefineInkLayer.style(max(lineWidth, 2.5)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The number Move Number holds, under the finger: its paint's number on a disc of the paint,
/// ringed in the signature color.
struct RefineHeldNumber: View {
    let template: Template
    let paint: Int
    /// Where the finger has it, normalized to the picture.
    let at: SIMD2<Float>
    let rect: CGRect

    var body: some View {
        Text(verbatim: "\(paint + 1)")
            .font(.system(size: 13, weight: .bold, design: .serif))
            .monospacedDigit()
            .foregroundStyle(PaletteBar.numeralInk(template, paint))
            .frame(width: 30, height: 30)
            .background(Circle().fill(PaletteBar.paint(template, paint)))
            .overlay { Circle().stroke(Theme.signature, lineWidth: 2.5) }
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            .position(x: rect.minX + CGFloat(at.x) * rect.width, y: rect.minY + CGFloat(at.y) * rect.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The areas' numbers over the drawing in `rect` while Numbers is picked or Paper shows, as a
/// page shows them (`LabelSizing`, `TemplateRasterizer`'s size): Move Number has something to
/// take, and Paper is the page as it will be painted. Over the painting or the photo Refine
/// shows none.
struct RefineNumbers: View, Equatable {
    let base: CreateModel.Preview
    let rect: CGRect
    /// The paint shows under the numbers (its layer on, at most half see-through): each takes
    /// the ink its paint's swatch has, light on a dark paint, which the drawing's ink vanished
    /// into (a car's black wheels, QA, November 5).
    var overPaint = false

    nonisolated static func == (a: RefineNumbers, b: RefineNumbers) -> Bool {
        a.base.id == b.base.id && a.rect == b.rect && a.overPaint == b.overPaint
    }

    var body: some View {
        let template = base.template, rect = rect
        let size = CGSize(width: template.width, height: template.height)
        Canvas { context, area in
            guard size.width > 0, size.height > 0, rect.width > 0 else { return }
            let s = max(rect.width / size.width, rect.height / size.height)
            let origin = CGPoint(x: rect.midX - size.width * s / 2, y: rect.midY - size.height * s / 2)
            // Zoomed in, most numbers are off screen: a frame draws only those it shows (Paper
            // shows them through every zoom and move).
            // As large as a page draws them (`TemplateRasterizer`): a big area carries several
            // numbers of this size, which unbounded piled up over each other.
            let maximum = LabelSizing.sheetMaximumFraction * Float(max(template.width, template.height))
            // A number whose centre is just off screen still shows part of itself.
            let reach = max(40, 1.5 * CGFloat(maximum) * s)
            let shown = CGRect(origin: .zero, size: area).insetBy(dx: -reach, dy: -reach)
            for label in template.labels {
                let region = Int(label.region)
                guard region < template.regions.count else { continue }
                let paint = template.regions[region].colorIndex
                let digits = LabelSizing.digitCount(colorIndex: paint)
                let points = CGFloat(LabelSizing.fontSize(
                    radius: label.radius, digits: digits, maximum: maximum, detail: template.isDetailRegion(region))) * s
                let at = CGPoint(x: origin.x + CGFloat(label.position.x) * s, y: origin.y + CGFloat(label.position.y) * s)
                guard points >= 4, shown.contains(at) else { continue }
                let text = Text(verbatim: "\(paint + 1)")
                    .font(.system(size: points, weight: .semibold, design: .serif))
                    .foregroundStyle(
                        overPaint && Int(paint) < template.palette.count
                            ? PaletteBar.numeralInk(template, Int(paint)) : LineArtDrawing.ink.opacity(0.75))
                context.draw(text, at: at)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The system color picker (`UIColorPickerViewController`) for the palette's New Paint, shown in
/// a presentation of SwiftUI's own: a color picked lands in `color` once it rests, and its close
/// button is `done`.
struct RefineColorWheel: UIViewControllerRepresentable {
    @Binding var color: Color
    let title: String
    let done: () -> Void

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.title = title
        picker.selectedColor = UIColor(color)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIColorPickerViewController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    /// A drag's color not yet landed lands as the picker goes, however it is closed.
    static func dismantleUIViewController(_ picker: UIColorPickerViewController, coordinator: Coordinator) {
        coordinator.land()
    }

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        var parent: RefineColorWheel
        /// A color a drag is passing through, landed when it rests or the picker goes.
        private var moving: UIColor?

        init(parent: RefineColorWheel) { self.parent = parent }

        /// Once a pick rests: each color a drag passes through would wait in the palette.
        func colorPickerViewController(_ picker: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
            moving = color
            guard !continuously else { return }
            land()
        }

        func colorPickerViewControllerDidFinish(_ picker: UIColorPickerViewController) {
            land()
            parent.done()
        }

        func land() {
            guard let color = moving else { return }
            moving = nil
            let parent = parent
            // Out of the view update the picker's going may come in.
            Task { @MainActor in parent.color = Color(uiColor: color) }
        }
    }

    /// The wheel at the palette's end: the system's ring of hues round the current color.
    struct Swatch: View {
        let color: Color?

        var body: some View {
            ZStack {
                Circle().strokeBorder(
                    AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 4)
                Circle().fill(color ?? .clear).padding(6)
            }
            .frame(width: 32, height: 32)
            .padding(2)
            .contentShape(Circle())
        }
    }
}
