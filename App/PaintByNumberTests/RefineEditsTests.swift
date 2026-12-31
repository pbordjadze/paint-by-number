import Foundation
import PaintCore
import Testing
@testable import PaintByNumber

/// What Refine's queue is made of: the changes to the generator's inputs, the history Undo steps
/// through, and what the painter is told.
struct RefineEditsTests {
    static let found: [SIMD2<Float>] = [SIMD2(0.1, 0.1), SIMD2(0.3, 0.1), SIMD2(0.3, 0.15), SIMD2(0.1, 0.15)]

    /// A change lands on the refinements as they are, whatever came before it: a marked line
    /// comes and goes, a found line is turned off and on again (found a little differently the
    /// second time, as when a painting is regenerated).
    @Test func changesLandOnTheRefinementsAsTheyAre() {
        var refinements = TemplateRefinements()
        refinements.edits = [.draw(points: [SIMD2(1, 2), SIMD2(3, 4)], closed: false)]

        let marked = TemplateRefinements.textLine(from: SIMD2(0.1, 0.1), to: SIMD2(0.4, 0.2))
        RefineChange.markText(marked).apply(to: &refinements)
        #expect(refinements.addedText == [marked])
        RefineChange.unmarkText(marked).apply(to: &refinements)
        RefineChange.unmarkText(marked).apply(to: &refinements)
        #expect(refinements.addedText.isEmpty)

        RefineChange.toggleFound(Self.found).apply(to: &refinements)
        #expect(refinements.hiddenText == [Self.found])
        RefineChange.toggleFound(Self.found.map { $0 + SIMD2(0.004, 0.001) }).apply(to: &refinements)
        #expect(refinements.hiddenText.isEmpty)
        #expect(refinements.edits.count == 1, "A change to the generator's inputs touched the edits")
    }

    /// Undo goes back a step at a time, and a new change leaves nothing to redo; the steps kept
    /// are bounded, the newest ones.
    @Test func theHistoryIsBounded() {
        var history = RefineHistory()
        var refinements = TemplateRefinements()
        for k in 0..<(RefineHistory.limit + 20) {
            history.push(refinements)
            refinements.edits.append(.eraseLine(at: SIMD2(Float(k), 0), reach: 8))
        }
        #expect(history.undo.count == RefineHistory.limit)
        #expect(history.undo.last?.edits.count == RefineHistory.limit + 19)
        #expect(history.undo.first?.edits.count == 20)
        history.redo = [refinements]
        history.push(refinements)
        #expect(history.redo.isEmpty)
        #expect(RefineHistory(opening: refinements).opening == refinements)
    }

    /// The steps keep their edits in runs shared with the step under them, and give back each
    /// state exactly as it was: edits added, taken out of the middle and changed, and the rest
    /// of the refinements, the editor's version too.
    @Test func theHistoryGivesBackEachStateAsItWas() {
        var steps = RefineHistory.Steps()
        var states: [TemplateRefinements] = []
        var refinements = TemplateRefinements()
        refinements.editorVersion = 3
        for k in 0..<(3 * RefineHistory.Steps.run + 7) {
            refinements.edits.append(.eraseLine(at: SIMD2(Float(k), 1), reach: 8))
            if k == 70 { refinements.edits.remove(at: 5) }
            if k == 140 { refinements.hiddenText.append([SIMD2(0.1, 0.2)]) }
            if k % 50 == 0 { refinements.edits[k / 3] = .fill(at: SIMD2(Float(k), 2), color: SIMD3(0.5, 0, 0)) }
            states.append(refinements)
            steps.append(refinements)
        }
        #expect(steps.count == states.count && steps.first == states.first && steps.last == states.last)
        while let state = steps.popLast() {
            let expected = states.removeLast()
            #expect(state == expected)
        }
        #expect(states.isEmpty && steps.isEmpty)
    }

    /// A change in the place of the last (the color picker still moving) is part of the last
    /// step, and, like a step of its own, leaves nothing to redo: Redo would bring back an older
    /// color over the newer.
    @Test func aChangeInTheLastOnesPlaceLeavesNothingToRedo() {
        var history = RefineHistory()
        var refinements = TemplateRefinements()
        history.push(refinements)
        refinements.edits = [.eraseLine(at: .zero, reach: 8)]
        history.redo = [refinements]
        history.take(refinements, step: false)
        #expect(history.undo.count == 1 && history.redo.isEmpty)
        history.redo = [refinements]
        history.take(refinements, step: true)
        #expect(history.undo.count == 2 && history.redo.isEmpty)
    }

    /// A painting with as many edits as Refine keeps is full, which Refine says in its own words
    /// for any tool: an edit refused at the cap is not a line drawn badly. A painting of a photo
    /// past `maximumEdits` is frozen, not full (painting-company row 405).
    @Test func aPaintingWithEveryEditKeptIsFull() {
        var refinements = TemplateRefinements()
        refinements.edits = Array(repeating: .eraseLine(at: .zero), count: TemplateRefinements.maximumEdits + 1)
        #expect(!refinements.isFull && refinements.isFrozen)
        refinements.edits = Array(repeating: .eraseLine(at: .zero), count: TemplateRefinements.maximumBlankEdits - 1)
        #expect(!refinements.isFull)
        refinements.edits.append(.eraseLine(at: .zero))
        #expect(refinements.isFull)
        #expect(RefineNote(kind: .full).text == "This painting has as many changes as Edit can keep. Undo a change to make room.")
    }

    /// Each kind of declined edit has its own words, and a count of edits left out reads right in
    /// the singular and the plural.
    @Test func notesSayWhatHappened() {
        #expect(RefineNote.Kind(declined: .draw(points: [])) == .notDrawn)
        #expect(RefineNote.Kind(declined: .erase(path: [], radius: 1)) == .notErased)
        #expect(RefineNote.Kind(declined: .eraseLine(at: .zero)) == .notErased)
        #expect(RefineNote.Kind(declined: .fill(at: .zero, color: .zero)) == .notFilled)
        #expect(RefineNote.Kind(declined: .clearFill(at: .zero, color: .zero)) == .notCleared)
        #expect(RefineNote.Kind(declined: .split(points: [])) == .notSplit)
        #expect(RefineNote.Kind(declined: .cellEdge(points: [])) == .notDivided)
        #expect(RefineNote.Kind(declined: .merge(points: [])) == .notMerged)
        #expect(RefineNote.Kind(declined: .merge(points: []), because: .mergeStaysInOneArea) == .oneArea)
        #expect(RefineNote.Kind(declined: .draw(points: []), because: .mergeStaysInOneArea) == .notDrawn)
        #expect(RefineNote.Kind(declined: .brush(path: [], radius: 4, color: .zero)) == .notPainted)
        #expect(RefineNote.Kind(declined: .reshape(from: .zero, to: .one)) == .notReshaped)
        #expect(RefineNote.Kind(declined: .moveLabel(from: .zero, to: .one)) == .notMoved)
        #expect(RefineNote.Kind(declined: .draw(points: []), because: .lineDoublesBack) == .doublesBack)
        #expect(RefineNote.Kind(declined: .reshape(from: .zero, to: .one), because: .noLineNear) == .grabLine)
        #expect(RefineNote.Kind(declined: .reshape(from: .zero, to: .one, target: .edge), because: .noLineNear) == .grabEdge)
        #expect(RefineNote.Kind(declined: .reshape(from: .zero, to: .one), because: .lineHeldThere) == .grabLine)
        #expect(RefineNote.Kind(declined: .reshape(from: .zero, to: .one, target: .edge), because: .lineHeldThere) == .grabEdge)
        #expect(RefineNote.Kind(declined: .moveLabel(from: .zero, to: .one), because: .noNumberNear) == .grabNumber)
        #expect(RefineNote.Kind(declined: .paintArea(at: .zero, color: .zero)) == .notRecolored)
        let kinds: [RefineNote.Kind] = [.notDrawn, .notErased, .notFilled, .notCleared, .notSplit, .notDivided, .notMerged, .notPainted,
                                        .notReshaped, .notMoved, .tooSmall, .grabNumber, .grabLine, .grabEdge, .doublesBack,
                                        .tapLine, .pickPaint, .left(1), .left(3), .full, .oneArea]
        let texts = kinds.map { RefineNote(kind: $0).text }
        #expect(texts.allSatisfy { !$0.isEmpty } && Set(texts).count == kinds.count)
        #expect(RefineNote(kind: .tooSmall).text == "That shape is too small for a number.")
        #expect(RefineNote(kind: .grabNumber).text == "Start the drag on a number.")
        #expect(RefineNote(kind: .doublesBack).text == "That line doubles back on itself.")
        #expect(RefineNote(kind: .tapLine).text == "Tap a line to erase it.")
        #expect(RefineNote(kind: .pickPaint).text.hasPrefix("Pick a paint first"))
        #expect(RefineNote(kind: .left(1)).text.hasPrefix("1 edit no longer fits"))
        #expect(RefineNote(kind: .left(3)).text.hasPrefix("3 edits no longer fit"))
        #expect(RefineNote(kind: .tooSmall) != RefineNote(kind: .tooSmall), "Two notes are one note")
    }

    /// "Too small for a number" is said the first time, not again while shapes too small keep
    /// coming, and again after a quiet spell: both its time and more than its edits without one.
    @Test func tooSmallIsSaidAgainAfterAQuietSpell() {
        var notes = TooSmallNotes()
        // `#expect` can't take a mutating call: each answer is taken first.
        func said(_ tooSmall: Bool, at now: ContinuousClock.Instant) -> Bool {
            notes.made(tooSmall: tooSmall, at: now)
        }
        let start = ContinuousClock.now
        var answer = said(false, at: start)
        #expect(!answer)
        answer = said(true, at: start)
        #expect(answer)
        answer = said(true, at: start + .seconds(2))
        #expect(!answer, "Said again at once")
        // Long after, but the very next edit: a painter who paused to look.
        answer = said(true, at: start + .seconds(60))
        #expect(!answer, "Said again after one edit")
        // Many edits quickly: a painter inking fast.
        var now = start + .seconds(60)
        for _ in 0..<TooSmallNotes.quietEdits + 2 {
            now += .seconds(1)
            answer = said(false, at: now)
            #expect(!answer)
        }
        answer = said(true, at: now)
        #expect(!answer, "Said again within its quiet time")
        // A quiet spell: more than `quietEdits` edits and `quietTime` with no shape too small.
        for k in 1...TooSmallNotes.quietEdits + 1 {
            answer = said(false, at: now + .seconds(Double(k)))
            #expect(!answer)
        }
        answer = said(true, at: now + TooSmallNotes.quietTime + .seconds(5))
        #expect(answer)
    }

    /// `wouldSay` answers ahead what `made(tooSmall: true)` would at that moment, without
    /// counting an edit: Refine tells a graze from a shape too small only when it would be said.
    @Test func wouldSayAnswersAsAShapeTooSmallWould() {
        var notes = TooSmallNotes()
        let start = ContinuousClock.now
        #expect(notes.wouldSay(at: start))
        _ = notes.made(tooSmall: true, at: start)
        var now = start
        for k in 0..<TooSmallNotes.quietEdits + 2 {
            now = start + TooSmallNotes.quietTime + .seconds(Double(k))
            let ahead = notes.wouldSay(at: now)
            var copy = notes
            let said = copy.made(tooSmall: true, at: now)
            #expect(ahead == said)
            _ = notes.made(tooSmall: false, at: now)
        }
        #expect(notes.wouldSay(at: now + .seconds(1)))
    }

    /// A line laid without telling a graze (`wouldSay` false as it was sent) says nothing as it
    /// lands, even past the quiet spell, and starts the spell again as a shape too small does.
    @Test func aLineLaidUntoldSaysNothingAsItLands() {
        var notes = TooSmallNotes()
        let start = ContinuousClock.now
        var said = notes.made(tooSmall: true, at: start)
        #expect(said)
        let late = start + TooSmallNotes.quietTime + .seconds(5)
        for k in 0..<TooSmallNotes.quietEdits + 1 { _ = notes.made(tooSmall: false, at: start + .seconds(Double(k))) }
        said = notes.made(tooSmall: true, at: late, told: false)
        #expect(!said)
        #expect(!notes.wouldSay(at: late + .seconds(1)), "the untold one keeps the spell quiet")
    }
}
