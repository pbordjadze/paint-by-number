import CoreGraphics
import PaintCore
import Testing
@testable import PaintByNumber

/// Refine's state without its screen (`RefineModel`): which tool is the finger's as tools and
/// groups are picked, and what Undo takes back first.
@MainActor
struct RefineModelTests {
    /// A tool picked keeps the one before it for the Pencil, and a group comes back on the tool
    /// last picked in it, a new one on its first.
    @Test func aGroupComesBackOnItsLastTool() {
        let refine = RefineModel(model: CreateModel(), practice: nil)
        #expect(refine.tool == .pen)
        #expect(refine.group == .ink)
        refine.pick(.eraser)
        #expect(refine.tool == .eraser)
        #expect(refine.previousTool == .pen)
        refine.choose(.paint)
        #expect(refine.tool == .bucket)
        #expect(refine.group == .paint)
        refine.choose(.ink)
        #expect(refine.tool == .eraser)
        #expect(refine.group == .ink)
    }

    /// A Line Eraser's touch is a tap when it slides a little; a small scrub back and forth, all
    /// of it within the slop of where it began, is a rub.
    @Test func aSmallScrubOfTheLineEraserIsNoTap() {
        // A picture 1000 points wide and tall: a picture point of 0.001 is a point on screen.
        let screen = RefineScreen(
            canvas: CGSize(width: 1000, height: 1000), picture: CGSize(width: 1000, height: 1000),
            view: CGSize(width: 1000, height: 1000), lineWidth: 1.5)
        func trace(_ xs: [Float]) -> [SIMD2<Float>] { xs.map { SIMD2(0.5 + $0 / 1000, 0.5) } }
        #expect(RefineModel.isLineEraserTap(trace([0, 3, 6]), on: screen))
        #expect(!RefineModel.isLineEraserTap(trace([0, 13]), on: screen))
        #expect(!RefineModel.isLineEraserTap(trace([0, 8, 0, 8, 0]), on: screen))
        #expect(!RefineModel.isLineEraserTap([], on: screen))
    }

    /// Undo while a curve waits to be bent takes the curve back and leaves the flow's history
    /// alone.
    @Test func undoTakesBackACurveWaitingToBeBent() {
        let refine = RefineModel(model: CreateModel(), practice: nil)
        refine.curve = (SIMD2<Float>(0.1, 0.1), SIMD2<Float>(0.5, 0.5))
        refine.trace = [SIMD2<Float>(0.2, 0.2)]
        refine.undo()
        #expect(refine.curve == nil)
        #expect(refine.trace == nil)
    }

    /// A tool picked or an Undo in the middle of Writing's drag leaves no dashed box behind.
    @Test func aWritingDragLeavesNoBoxBehind() {
        let refine = RefineModel(model: CreateModel(), practice: nil)
        refine.marking = (SIMD2<Float>(0.1, 0.1), SIMD2<Float>(0.4, 0.2))
        refine.pick(.eraser)
        #expect(refine.marking == nil)
        refine.marking = (SIMD2<Float>(0.1, 0.1), SIMD2<Float>(0.4, 0.2))
        refine.undo()
        #expect(refine.marking == nil)
    }
}
