import Foundation

/// The little painting Settings shows Zen Mode's day on (painting-company row 394): a handful of
/// round areas, and Zen's view flying from one to the next as `ZenTemperament` has it today,
/// pausing, framing and choosing as it does on a painting. Words say nothing of the day; only the
/// motion does. A pure function of the temperament and the time, so the app's view only draws it.
///
/// Each step: the view flies to the next area (`flight`), the painter paints it
/// (`ZenDemo.paints`), and it rests (`pause`) before the next. The areas are chosen as
/// `PaintingSession`'s Zen chooses, by `ZenTemperament.score` from where the view is. Once every
/// area is painted, the painting rests and starts again.
public struct ZenDemo: Equatable, Sendable {
    public struct Area: Equatable, Sendable {
        /// In the demo's canvas, `ZenDemo.size` points across.
        public var center: SIMD2<Float>
        public var radius: Float
        /// Which of the demo's paints, 0 to 3.
        public var paint: Int

        public var area: Float { .pi * radius * radius }
    }

    /// The demo's canvas, in points: a wide strip.
    public static let size = SIMD2<Float>(320, 120)

    /// Broad areas and small ones, near and far, so a calm day and a lively one choose apart.
    public static let areas: [Area] = [
        Area(center: [52, 60], radius: 34, paint: 0),
        Area(center: [118, 22], radius: 12, paint: 1),
        Area(center: [150, 80], radius: 28, paint: 2),
        Area(center: [190, 30], radius: 9, paint: 3),
        Area(center: [214, 90], radius: 14, paint: 1),
        Area(center: [244, 40], radius: 22, paint: 0),
        Area(center: [282, 82], radius: 26, paint: 2),
        Area(center: [300, 22], radius: 10, paint: 3),
        Area(center: [20, 18], radius: 8, paint: 3),
        Area(center: [96, 100], radius: 9, paint: 1),
    ]

    /// Seconds the painter takes to paint an area once the view is there.
    public static let paints = 0.6
    /// Seconds a fill takes to pour: the last of `paints`.
    public static let pour = 0.25
    /// Seconds the finished painting rests before it starts again.
    public static let rest = 1.6

    public let temperament: ZenTemperament
    /// The areas in the order Zen visits them (indices into `areas`).
    public let order: [Int]

    public init(temperament: ZenTemperament) {
        self.temperament = temperament
        let areas = Self.areas
        let diagonal = (Self.size * Self.size).sum().squareRoot()
        var here = Self.size / 2
        var left = Array(areas.indices)
        var order: [Int] = []
        while !left.isEmpty {
            var best = 0
            var bestScore = Float.infinity
            for (i, index) in left.enumerated() {
                let d = areas[index].center - here
                let score = temperament.score(distanceSquared: (d * d).sum(), area: areas[index].area,
                                              diagonal: diagonal)
                if score < bestScore { bestScore = score; best = i }
            }
            let next = left.remove(at: best)
            order.append(next)
            here = areas[next].center
        }
        self.order = order
    }

    /// Seconds one area takes: the flight there, the painting, the pause after.
    public var step: Double { temperament.flight + Self.paints + temperament.pause }
    /// Seconds from a blank painting to the next one.
    public var cycle: Double { step * Double(order.count) + Self.rest }

    /// Where the view is and what is painted at a moment.
    public struct Frame: Equatable, Sendable {
        /// The view's center, in the canvas.
        public var focus: SIMD2<Float>
        /// The view's height: the area it frames spans `closeness` of it.
        public var span: Float
        /// How much of each area is painted, 0 to 1, by index into `areas`.
        public var painted: [Float]
    }

    /// The frame at `time` seconds (any time: the demo repeats every `cycle`). `glides` false
    /// (Reduce Motion) cuts to each area instead of flying there.
    public func frame(at time: Double, glides: Bool = true) -> Frame {
        let areas = Self.areas
        var t = time.truncatingRemainder(dividingBy: cycle)
        if t < 0 { t += cycle }
        var painted = [Float](repeating: 0, count: areas.count)
        func span(of index: Int) -> Float { 2 * areas[index].radius / Float(temperament.closeness) }
        let whole = Self.size.y
        let stepIndex = min(Int(t / step), order.count)
        for i in 0..<stepIndex { painted[order[i]] = 1 }
        guard stepIndex < order.count else {
            // Finished: the view eases back out to the whole painting.
            let last = order[order.count - 1]
            let s = glides ? Float(ease(min(1, (t - step * Double(order.count)) / temperament.flight))) : 1
            return Frame(focus: mix(areas[last].center, Self.size / 2, s),
                         span: span(of: last) + (whole - span(of: last)) * s, painted: painted)
        }
        let target = order[stepIndex]
        let from = stepIndex == 0 ? Self.size / 2 : areas[order[stepIndex - 1]].center
        let fromSpan = stepIndex == 0 ? whole : span(of: order[stepIndex - 1])
        let local = t - step * Double(stepIndex)
        let s = glides ? Float(ease(min(1, local / temperament.flight))) : (local > 0 ? 1 : 0)
        let pouring = (local - temperament.flight - Self.paints + Self.pour) / Self.pour
        painted[target] = Float(min(max(pouring, 0), 1))
        return Frame(focus: mix(from, areas[target].center, s),
                     span: fromSpan + (span(of: target) - fromSpan) * s, painted: painted)
    }

    private func mix(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ s: Float) -> SIMD2<Float> { a + (b - a) * s }

    /// Smoothstep: the camera's flights start and land gently.
    private func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}
