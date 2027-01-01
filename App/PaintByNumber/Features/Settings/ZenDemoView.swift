import PaintCore
import SwiftUI

/// Settings › Zen Mode: a little painting with today's Zen flying over it (PaintCore's `ZenDemo`,
/// painting-company row 394), so the day's temperament shows the one way Zen Mode ever shows it,
/// in how it moves. The view's frame is the camera: it glides from area to area, frames each as
/// close as the day likes, waits while the area is painted, and rests as long as the day rests.
/// Reduce Motion cuts from area to area. VoiceOver skips it: it is motion alone, and the
/// section's footer says what it is.
struct ZenDemoView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var demo = ZenDemo(temperament: ZenTemperament.today())
    @State private var start = Date.now

    /// The demo's four paints, quiet ones of the app's own mood (no gold: that is for stars).
    nonisolated private static let paints: [Color] = [
        Color(red: 0.29, green: 0.37, blue: 0.58),
        Color(red: 0.55, green: 0.66, blue: 0.53),
        Color(red: 0.80, green: 0.55, blue: 0.56),
        Color(red: 0.62, green: 0.55, blue: 0.76),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : nil)) { timeline in
            let frame = demo.frame(at: timeline.date.timeIntervalSince(start), glides: !reduceMotion)
            let look = Look(paper: Theme.paper, outline: Theme.outline, accent: Theme.accent,
                            isDark: colorScheme == .dark)
            Canvas { context, size in Self.draw(frame, look: look, in: &context, size: size) }
        }
        .aspectRatio(CGFloat(ZenDemo.size.x / ZenDemo.size.y), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
        .accessibilityHidden(true)
        .accessibilityIdentifier("settings-zen-demo")
    }

    /// The theme's colors, read on the main actor for the canvas's renderer.
    private struct Look: Sendable {
        var paper: Color
        var outline: Color
        var accent: Color
        var isDark: Bool
    }

    nonisolated private static func draw(_ frame: ZenDemo.Frame, look: Look, in context: inout GraphicsContext,
                                         size: CGSize) {
        let scale = size.width / CGFloat(ZenDemo.size.x)
        func point(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x) * scale, y: CGFloat(p.y) * scale) }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(look.paper))
        let wash = look.isDark ? 0.28 : 0.2
        for (index, area) in ZenDemo.areas.enumerated() {
            let r = CGFloat(area.radius) * scale
            let c = point(area.center)
            let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            let painted = Double(frame.painted[index])
            let paint = Self.paints[area.paint % Self.paints.count]
            context.fill(circle, with: .color(paint.opacity(wash + (1 - wash) * painted)))
            context.stroke(circle, with: .color(look.outline), lineWidth: 1)
            if painted < 1 && area.radius >= 12 {
                let number = Text(verbatim: String(area.paint + 1))
                    .font(.system(size: max(9, r * 0.6), design: .serif))
                    .foregroundStyle(Color.primary.opacity(0.6 * (1 - painted)))
                context.draw(number, at: c)
            }
        }
        // The view: as high as the span, as wide as the screen it stands for (3:2).
        let height = CGFloat(frame.span) * scale
        let width = height * 1.5
        let c = point(frame.focus)
        let view = CGRect(x: c.x - width / 2, y: c.y - height / 2, width: width, height: height)
        let shape = Path(roundedRect: view, cornerRadius: min(10, height * 0.12), style: .continuous)
        // Dimmed around it, as the rest of the painting is off screen.
        var outside = Path(CGRect(origin: .zero, size: size))
        outside.addPath(shape)
        context.fill(outside, with: .color(Color.black.opacity(look.isDark ? 0.35 : 0.12)),
                     style: FillStyle(eoFill: true))
        context.stroke(shape, with: .color(look.accent), lineWidth: 1.5)
    }
}
