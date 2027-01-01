import Foundation
import QuartzCore
import SwiftUI
import Testing
import UIKit
@testable import PaintByNumber

/// Settings › Zen Mode's little painting moves at every frame its row is on screen, so it is
/// measured, not judged from a still (painting-company row 394): the main thread's refreshes
/// with the demo showing, beside the same Form without it, in one window and one sitting. A
/// refresh that comes more than a frame and a half after the last is a hitch, as `TourLog`'s pulse
/// counts them. The numbers are attached (`zen-demo-pacing.txt`); the test fails only if the demo
/// makes the screen clearly worse than the Form alone.
@MainActor
struct ZenDemoPacingTests {
    @Test func theDemoKeepsTheSettingsScreenSmooth() async throws {
        let plain = try await measure(AnyView(Form { Section { Text(verbatim: "—") } }))
        let demo = try await measure(AnyView(Form { Section { ZenDemoView() } }))
        let report = "plain: \(plain)\ndemo:  \(demo)\n"
        Attachment.record(Data(report.utf8), named: "zen-demo-pacing.txt")
        #expect(demo.frames > 0 && plain.frames > 0)
        #expect(demo.hitchShare <= plain.hitchShare + 0.03, "\(report)")
        #expect(demo.rate >= plain.rate * 0.9, "\(report)")
    }

    struct Pacing: CustomStringConvertible {
        var frames = 0
        var hitches = 0
        var longest = 0.0
        var seconds = 0.0
        var hitchShare: Double { frames == 0 ? 1 : Double(hitches) / Double(frames) }
        var rate: Double { seconds == 0 ? 0 : Double(frames) / seconds }
        var description: String {
            String(format: "%d refreshes in %.1f s (%.1f a second), %d hitches (%.1f%%), longest gap %.1f ms",
                   frames, seconds, rate, hitches, hitchShare * 100, longest * 1000)
        }
    }

    /// Shows the view in a window of its own, lets it settle, and counts the refreshes for a while.
    private func measure(_ view: AnyView, for seconds: Double = 6) async throws -> Pacing {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        try await Task.sleep(for: .seconds(1.5))
        let pulse = Pulse()
        pulse.start()
        try await Task.sleep(for: .seconds(seconds))
        pulse.stop()
        return pulse.pacing
    }

    /// A display link on the main run loop: each beat the main thread answered.
    @MainActor
    private final class Pulse: NSObject {
        private var link: CADisplayLink?
        private var first: CFTimeInterval = 0
        private var last: CFTimeInterval = 0
        var pacing = Pacing()

        func start() {
            let link = CADisplayLink(target: self, selector: #selector(beat(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
            pacing.seconds = last - first
        }

        @objc private func beat(_ link: CADisplayLink) {
            let frame = link.targetTimestamp - link.timestamp
            if last == 0 {
                first = link.timestamp
            } else {
                let gap = link.timestamp - last
                pacing.frames += 1
                pacing.longest = max(pacing.longest, gap)
                if gap > frame * 1.5 { pacing.hitches += 1 }
            }
            last = link.timestamp
        }
    }
}
