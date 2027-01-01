import Testing
@testable import PaintCore

@Suite("Zen Mode's demo in Settings")
struct ZenDemoTests {
    private let calm = ZenDemo(temperament: .mood(1, closeness: 0))
    private let lively = ZenDemo(temperament: .mood(-1, closeness: 0))

    private func travel(_ demo: ZenDemo) -> Float {
        zip(demo.order, demo.order.dropFirst()).reduce(0) { sum, pair in
            let d = ZenDemo.areas[pair.1].center - ZenDemo.areas[pair.0].center
            return sum + (d * d).sum().squareRoot()
        }
    }

    @Test func everyAreaIsVisitedOnce() {
        for demo in [calm, lively, ZenDemo(temperament: .balanced)] {
            #expect(demo.order.sorted() == Array(ZenDemo.areas.indices))
        }
    }

    @Test func aCalmDayAndALivelyOneMoveApart() {
        // Calm goes to the broad areas first, lingers and glides; lively picks small ones,
        // wanders farther between them and is quicker about it.
        let first = { (demo: ZenDemo) in demo.order.prefix(3).map { ZenDemo.areas[$0].area }.reduce(0, +) }
        #expect(first(calm) > first(lively))
        #expect(travel(lively) > travel(calm))
        #expect(calm.cycle > lively.cycle + 5)
        #expect(calm.order != lively.order)
    }

    @Test func framesPaintInOrderAndRepeat() {
        let demo = lively
        let start = demo.frame(at: 0)
        #expect(start.painted.allSatisfy { $0 == 0 })
        #expect(start.focus == ZenDemo.size / 2)
        // Just after the first area is poured, it alone is painted and framed at its closeness.
        let t = demo.temperament.flight + ZenDemo.paints + 0.01
        let first = demo.frame(at: t)
        #expect(first.painted[demo.order[0]] == 1)
        #expect(first.painted.filter { $0 > 0 }.count == 1)
        #expect(first.focus == ZenDemo.areas[demo.order[0]].center)
        #expect(first.span > 0)
        let framed = 2 * ZenDemo.areas[demo.order[0]].radius / first.span
        #expect(abs(Double(framed) - demo.temperament.closeness) < 1e-4)
        // Finished, then the same again a cycle later.
        #expect(demo.frame(at: demo.cycle - 0.01).painted.allSatisfy { $0 == 1 })
        #expect(demo.frame(at: demo.cycle + t) == first)
        #expect(demo.frame(at: -demo.cycle + t) == first)
    }

    @Test func reduceMotionCutsInsteadOfGliding() {
        let demo = calm
        let midFlight = demo.frame(at: demo.temperament.flight / 2, glides: false)
        #expect(midFlight.focus == ZenDemo.areas[demo.order[0]].center)
        let gliding = demo.frame(at: demo.temperament.flight / 2)
        #expect(gliding.focus != midFlight.focus)
    }
}
