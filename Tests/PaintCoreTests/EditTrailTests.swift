import Foundation
import Testing
@testable import PaintCore

/// A template with the painter's edits laid on it, in order (`EditTrail`), on the editor's scenes
/// (`TemplateEditorTests`): that it is the editor's own result, that taking an edit back or
/// putting it back costs no editing, that edits which no longer fit are left out and counted, and
/// that a list laid again gives the same template.
@Suite("Edit trail")
struct EditTrailTests {
    typealias Edit = TemplateEditor.Edit

    /// Five edits that are each made, in this order, on the editor's scene.
    static let edits: [Edit] = [
        .draw(points: [SIMD2(15, -4), SIMD2(18.5, 30.25), SIMD2(15, 71)]),
        .draw(points: [SIMD2(100, 25), SIMD2(110.5, 31), SIMD2(104.1, 40)]),
        .erase(path: [SIMD2(55, 44), SIMD2(65, 44.5)], radius: 3),
        .fill(at: SIMD2(140, 55), color: SIMD3(0.7, -0.1, 0.1)),
        .eraseLine(at: SIMD2(10, 72), reach: 5),
    ]

    /// A line that doubles back on itself, which the editor declines.
    static let doublingBack: Edit = .draw(points: [SIMD2(100, 10), SIMD2(100, 30), SIMD2(100, 20)])

    /// An eraser over bare paper, which has nothing to change.
    static let overPaper: Edit = .erase(path: [SIMD2(150, 130)], radius: 2)

    /// The template `edits` make one after another, edit by edit, as the editor does.
    static func laid(_ edits: [Edit], on base: Template = TemplateEditorTests.scene) throws -> Template {
        try edits.reduce(base) { try TemplateEditor.apply($1, to: $0).template }
    }

    @Test func anEditAddedIsTheEditorsResult() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        #expect(trail.template == trail.base && trail.edits.isEmpty)
        for (k, edit) in Self.edits.enumerated() {
            #expect(trail.add(edit) == .made(tooSmall: false))
            #expect(trail.edits == Array(Self.edits.prefix(k + 1)))
        }
        let expected = try Self.laid(Self.edits)
        #expect(trail.template == expected)
        expectValid(trail.template)
    }

    /// A trail kept beside its edits is taken up again as it was, laying nothing, only on the base
    /// it was laid on and with the edits it laid; a list moved on from it is the editor's again.
    @Test func aKeptTrailIsTakenUpAgainOnlyAsItWas() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        try trail.move(to: Self.edits + [Self.doublingBack, Self.overPaper])
        let kept = trail.kept
        let resumed = try #require(EditTrail(base: TemplateEditorTests.scene, edits: kept.edits, resuming: kept))
        #expect(resumed.template == trail.template && resumed.edits == trail.edits)
        #expect(resumed.replayed.made == Self.edits.count && resumed.replayed.left == 2)
        #expect(EditTrail(base: TemplateEditorTests.scene, edits: Array(kept.edits.dropLast()), resuming: kept) == nil)
        #expect(EditTrail(base: try Self.laid([Self.edits[0]]), edits: kept.edits, resuming: kept) == nil)
        // Laid by one editor version's rules, it is no list's laid by another's (10's differ from
        // this one's), and it is the list of a version whose rules are the same (11's are 12's).
        #expect(kept.editor == TemplateEditor.version)
        #expect(EditTrail(base: TemplateEditorTests.scene, edits: kept.edits, resuming: kept, editor: 10) == nil)
        #expect(TemplateEditor.sameRules(11, TemplateEditor.version))
        #expect(EditTrail(base: TemplateEditorTests.scene, edits: kept.edits, resuming: kept, editor: 11) != nil)
        let older = EditTrail(base: TemplateEditorTests.scene, editor: TemplateEditor.version - 1).kept
        #expect(older.editor == TemplateEditor.version - 1)
        #expect(EditTrail(base: TemplateEditorTests.scene, resuming: older, editor: TemplateEditor.version - 1)?.editor
            == TemplateEditor.version - 1)
        var undone = resumed
        try undone.move(to: Array(Self.edits.dropLast()))
        #expect(undone.template == (try Self.laid(Array(Self.edits.dropLast()))))
        var more = resumed
        more.add(.eraseLine(at: SIMD2(100, 25), reach: 5))
        var fresh = EditTrail(base: TemplateEditorTests.scene)
        try fresh.move(to: more.edits)
        #expect(more.template == fresh.template)
    }

    /// Taking an edit back, or putting it back, lays nothing when the template is kept.
    @Test func undoAndRedoNeedNoEditing() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        for edit in Self.edits { trail.add(edit) }
        let full = trail.template

        var replay = try trail.move(to: Array(Self.edits.prefix(4)))
        #expect(replay == EditTrail.Replay(), "taking back one edit laid some")
        let four = try Self.laid(Array(Self.edits.prefix(4)))
        #expect(trail.template == four)
        replay = try trail.move(to: Array(Self.edits.prefix(3)))
        #expect(replay == EditTrail.Replay())
        let three = try Self.laid(Array(Self.edits.prefix(3)))
        #expect(trail.template == three)

        // Putting back lays nothing either: the templates taken back are kept.
        replay = try trail.move(to: Array(Self.edits.prefix(4)))
        #expect(replay == EditTrail.Replay())
        replay = try trail.move(to: Self.edits)
        #expect(replay == EditTrail.Replay())
        #expect(trail.template == full)

        // All the way back is the base, exactly, and forward again is the same template.
        replay = try trail.move(to: [])
        #expect(replay == EditTrail.Replay() && trail.template == trail.base && trail.edits.isEmpty)
        replay = try trail.move(to: Self.edits)
        #expect(replay == EditTrail.Replay() && trail.template == full)
        #expect(trail.replayed.made == Self.edits.count)
    }

    /// An edit taken out of the middle is laid again from there: what comes before it is not.
    @Test func aListChangedInTheMiddleIsLaidFromWhereItParts() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        for edit in Self.edits { trail.add(edit) }
        var target = Self.edits
        target.remove(at: 2)
        let replay = try trail.move(to: target)
        #expect(replay.made + replay.left == 2, "laid more than the edits after the one taken out")
        let expected = try Self.laid(target)
        #expect(trail.template == expected)
        #expect(trail.edits == target)
        expectValid(trail.template)
    }

    @Test func anEditThatDoesNothingIsNotAdded() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        trail.add(Self.edits[0])
        let before = trail.template
        if case .declined = trail.add(Self.doublingBack) {} else { Issue.record("a line that doubles back was made") }
        #expect(trail.add(Self.overPaper) == .nothing)
        // A tap off the canvas has no shape to fill.
        if case .declined = trail.add(.fill(at: SIMD2(1e9, -1e9), color: SIMD3(0.5, 0, 0))) {} else { Issue.record("a fill off the canvas was made") }
        #expect(trail.template == before && trail.edits == [Self.edits[0]])
        // Nor does it spoil the way back.
        #expect(try trail.move(to: []) == EditTrail.Replay())
        #expect(trail.template == trail.base)
    }

    /// A list laid on a base it does not fit keeps what fits, and counts the rest.
    @Test func editsThatNoLongerFitAreLeftOutAndCounted() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        var list = Self.edits
        list.insert(Self.doublingBack, at: 1)
        list.append(Self.overPaper)
        let replay = try trail.move(to: list)
        #expect(replay.made == Self.edits.count && replay.left == 2 && replay.tooSmall == 0)
        #expect(trail.edits == list, "the edits that did nothing stay in the list")
        let expected = try Self.laid(Self.edits)
        #expect(trail.template == expected)
        // Laid again on another trail, the same list gives the same template and the same count.
        var again = EditTrail(base: TemplateEditorTests.scene)
        #expect(try again.move(to: list) == replay)
        #expect(again.template == trail.template && again.template.encoded() == trail.template.encoded())
    }

    /// An eraser's rub, or a Line Eraser's tap, laid again on a base made again that draws its line
    /// a little way off is carried onto that line, and the list keeps it as made; a new rub with
    /// nothing under it, or one with no line near, is still nothing (painting-company row 322).
    @Test func aRubLaidAgainFollowsItsLineALittleWayOff() throws {
        let line: [SIMD2<Float>] = [SIMD2(15, -4), SIMD2(18.5, 30.25), SIMD2(15, 71)]
        let made = try Self.laid([.draw(points: line)])
        let remade = try Self.laid([.draw(points: line.map { $0 + SIMD2(5, 0) })])
        let rub: Edit = .erase(path: [SIMD2(15, 40), SIMD2(18, 40)], radius: 2)
        let tap: Edit = .eraseLine(at: SIMD2(10, 40), reach: 8)
        for edit in [rub, tap] {
            #expect(try TemplateEditor.apply(edit, to: made).outcome.changed, "the edit takes ink out where it was made")
            #expect(try !TemplateEditor.apply(edit, to: remade).outcome.changed, "the line moved out of its reach")

            var trail = EditTrail(base: remade)
            let replay = try trail.move(to: [edit])
            #expect(replay.made == 1 && replay.left == 0)
            #expect(trail.edits == [edit], "the list keeps the edit as it was made")
            let moved = try #require(TemplateEditor.reanchored(edit, on: remade))
            #expect(trail.template == (try Self.laid([moved], on: remade)))
            expectValid(trail.template)
            // On the base it was made on it lays as it was.
            var first = EditTrail(base: made)
            try first.move(to: [edit])
            #expect(first.template == (try Self.laid([edit], on: made)))
            // The painter's new edit lays as it comes.
            var fresh = EditTrail(base: remade)
            #expect(fresh.add(edit) == .nothing)
        }
        #expect(TemplateEditor.reanchored(.erase(path: [SIMD2(15, 40), SIMD2(18, 40)], radius: 2), on: TemplateEditorTests.scene) == nil,
                "no line within reach")
        #expect(TemplateEditor.reanchored(.fill(at: SIMD2(15, 40), color: SIMD3(0.5, 0, 0)), on: remade) == nil)
        // A point that isn't finite is left out, as the editor leaves it out.
        let unfinite = TemplateEditor.reanchored(.erase(path: [SIMD2(.nan, 40), SIMD2(15, 40), SIMD2(18, 40)], radius: 2), on: remade)
        #expect(unfinite == TemplateEditor.reanchored(rub, on: remade))
    }

    /// A shape too small for a number is drawn as a stroke; the trail says so.
    @Test func aShapeTooSmallForANumberIsReported() throws {
        let tiny: [SIMD2<Float>] = [SIMD2(99.2, 24.2), SIMD2(100.8, 24.2), SIMD2(100.8, 25.8), SIMD2(99.2, 25.8)]
        var trail = EditTrail(base: TemplateEditorTests.scene)
        #expect(trail.add(.draw(points: tiny, closed: true)) == .made(tooSmall: true))
        var other = EditTrail(base: TemplateEditorTests.scene)
        #expect(try other.move(to: trail.edits).tooSmall == 1)
        #expect(other.template == trail.template)
    }

    /// A shape cut off is not too small for the sliver its line also closes against ink: here the
    /// rectangle's foot dips two units into the disc's cap, a sliver with no room for any number.
    @Test func aSliverBesideAShapeCutOffIsNotReported() throws {
        let rectangle: [SIMD2<Float>] = [SIMD2(40, 20), SIMD2(80, 20), SIMD2(80, 47), SIMD2(40, 47)]
        let (_, outcome) = try TemplateEditor.apply(.draw(points: rectangle, closed: true), to: TemplateEditorTests.scene)
        #expect(outcome.regionsSplit >= 1 && !outcome.tooSmall.isEmpty, "the cap is declined, the rectangle cut")
        var trail = EditTrail(base: TemplateEditorTests.scene)
        #expect(trail.add(.draw(points: rectangle, closed: true)) == .made(tooSmall: false))
    }

    /// The templates kept are bounded however many edits there are: the nearest few decoded,
    /// the rest encoded, each one near the template shown and sparser further back
    /// (`EditTrail.spacing(at:)`), none past the Undo window but the opening's.
    @Test func keptTemplatesAreBounded() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        // Rubs over bare paper change nothing, so a long list is quick to lay, and each prefix
        // is a list of its own.
        let list: [Edit] = (0..<500).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        try trail.move(to: list)
        #expect(trail.snapshotCount <= EditTrail.snapshotsKept)
        let counts = trail.stopCounts
        for count in counts {
            let distance = list.count - count
            #expect(EditTrail.spacing(at: distance).map { count % $0 == 0 } == true, "a template kept \(distance) edits back")
        }
        #expect(counts.count < 120 && counts.contains(list.count - 1) && counts.contains(list.count - 8))
        #expect(counts.allSatisfy { list.count - $0 <= 376 })
        // Anywhere in the Undo window, the way back lays fewer edits than the spacing there.
        for back in [1, 9, 30, 100, 299] {
            var undone = trail
            let replay = try undone.move(to: Array(list.dropLast(back)))
            #expect(replay.made + replay.left < (EditTrail.spacing(at: back) ?? 0), "\(back) back")
        }
        // Adding one at a time keeps the same bound.
        var added = EditTrail(base: TemplateEditorTests.scene)
        for k in 0..<12 {
            let x = Float(12 + 11 * k)
            added.add(.draw(points: [SIMD2(x, 98), SIMD2(x + 4, 114)]))
            #expect(added.snapshotCount <= EditTrail.snapshotsKept)
        }
        let near = max(1, added.edits.count - 8)..<added.edits.count
        #expect(near.allSatisfy(added.stopCounts.contains), "each template near the newest is kept")
    }

    /// Over the budget the stops thin where they are densest for their distance: the near ones
    /// stay and the farthest still reach back, so an Undo deep in the window lays a stretch, never
    /// the list from the base.
    @Test func overTheBudgetTheStopsThinAndStillReachBack() throws {
        let list: [Edit] = (0..<400).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        var trail = EditTrail(base: TemplateEditorTests.scene)
        // Rubs over nothing: templates alike, which share every piece, counted as different ones.
        trail.countsEachStopWhole = true
        let one = EditTrail.wholeBytes(of: TemplateEditorTests.scene)
        trail.budget = 12 * one
        try trail.move(to: list)
        let counts = trail.stopCounts
        #expect(counts.count <= 12 + EditTrail.snapshotsKept)
        #expect((1...3).allSatisfy { counts.contains(list.count - $0) })
        #expect(counts.contains { list.count - $0 > 250 }, "the far stops thin, not go: \(counts)")
        var undone = trail
        let replay = try undone.move(to: Array(list.dropLast(299)))
        #expect(replay.made + replay.left < 100)
        #expect(undone.template == TemplateEditorTests.scene)
        // Undo after Undo, the Redo side filling up, the way back keeps its reach.
        var stepped = trail
        var most = 0
        for back in 1...300 {
            let replay = try stepped.move(to: Array(list.dropLast(back)))
            most = max(most, replay.made + replay.left)
        }
        #expect(most < 70, "an Undo in a row laid \(most)")
    }

    /// Over the budget, edits added one at a time leave no stretch of the Undo window bare, and
    /// after Cancel and its Undo the stops near the end are still there: a fill taken back from
    /// near the end lays the edits after it and few more (at 3,362 edits of a tracing, 49 to 177
    /// were laid for one 10 from the end).
    @Test func addedOverTheBudgetTheStopsStayNearTheEnd() throws {
        let list: [Edit] = (0..<400).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        var trail = EditTrail(base: TemplateEditorTests.scene)
        trail.countsEachStopWhole = true
        trail.budget = 12 * EditTrail.wholeBytes(of: TemplateEditorTests.scene)
        for k in 1...list.count {
            try trail.move(to: Array(list.prefix(k)))
            if k == 100 { trail.markOpening() }
        }
        var stepped = trail
        var most = 0
        for back in 1...300 {
            let replay = try stepped.move(to: Array(list.dropLast(back)))
            most = max(most, replay.made + replay.left)
        }
        #expect(most < 70, "an Undo in a row laid \(most): \(trail.stopCounts)")
        try trail.move(to: Array(list.prefix(100)))
        #expect(try trail.move(to: list) == EditTrail.Replay(), "Cancel's Undo lays nothing")
        var taken = list
        taken.remove(at: list.count - 30)
        let replay = try trail.move(to: taken)
        #expect(replay.made + replay.left < 50, "a rub taken back 30 from the end laid \(replay.made + replay.left)")
        #expect(trail.template == TemplateEditorTests.scene)
    }

    /// A memory warning (`relieve(to:)`) thins the stops to the lower budget and keeps one
    /// decoded; the opening stays, the template shown is the same, and an Undo still lays the
    /// template the shorter list makes.
    @Test func reliefThinsTheStopsAndKeepsTheOpening() throws {
        let list: [Edit] = (0..<400).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        var trail = EditTrail(base: TemplateEditorTests.scene)
        trail.countsEachStopWhole = true
        let one = EditTrail.wholeBytes(of: TemplateEditorTests.scene)
        try trail.move(to: Array(list.prefix(100)))
        trail.markOpening()
        try trail.move(to: list)
        let shown = trail.template
        #expect(!trail.isRelieved)
        trail.relieve(to: 6 * one)
        #expect(trail.isRelieved && trail.snapshotCount <= 1 && trail.template == shown)
        #expect(trail.holding.encodedBytes <= 6 * one + 3 * one)
        #expect(trail.stopCounts.contains(100), "the opening stays")
        try trail.move(to: Array(list.dropLast(50)))
        #expect(trail.template == TemplateEditorTests.scene && trail.snapshotCount <= 1 && trail.isRelieved)
    }

    /// Whatever the moves, the template shown is the one the list makes laid whole from the
    /// base, byte for byte, and so is what the trail says of each edit: a template taken from a
    /// kept one is never another.
    @Test func everyMoveShowsTheTemplateTheListMakes() throws {
        let scene = TemplateEditorTests.scene
        var pool: [Edit] = Self.edits + [Self.doublingBack, Self.overPaper]
        for k in 0..<8 { pool.append(.draw(points: [SIMD2(Float(12 + 11 * k), 98), SIMD2(Float(16 + 11 * k), 114)])) }
        pool.append(.fill(at: SIMD2(30, 120), color: SIMD3(0.4, 0.1, -0.1)))
        var rng = SplitMix64(seed: 7)
        func below(_ n: Int) -> Int { Int(rng.next() % UInt64(max(n, 1))) }
        var trail = EditTrail(base: scene)
        trail.markOpening()
        var list: [Edit] = []
        for step in 0..<40 {
            var target = list
            switch below(6) {
            case 0, 1: target.append(pool[below(pool.count)])
            case 2: target = Array(target.dropLast(1 + below(3)))
            case 3: if !target.isEmpty { target.remove(at: below(target.count)) }
            case 4: target.insert(pool[below(pool.count)], at: below(target.count + 1))
            default: target = step % 3 == 0 ? [] : list + [pool[below(pool.count)]]
            }
            try trail.move(to: target)
            list = target
            var fresh = EditTrail(base: scene)
            try fresh.move(to: target)
            #expect(trail.edits == target)
            #expect(trail.template.encoded() == fresh.template.encoded(), "step \(step)")
            #expect(trail.replayed == fresh.replayed && trail.kept.made == fresh.kept.made, "step \(step)")
            #expect(trail.snapshotCount <= EditTrail.snapshotsKept)
        }
    }

    /// Refine's opening stays kept however far the edits go on, so Cancel lays nothing.
    @Test func theOpeningIsKeptForCancel() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        trail.add(Self.edits[0])
        trail.markOpening()
        let opening = trail.template
        let rubs: [Edit] = (0..<420).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        try trail.move(to: [Self.edits[0]] + rubs)
        #expect(try trail.move(to: [Self.edits[0]]) == EditTrail.Replay())
        #expect(trail.template == opening)
    }

    /// A trail taken up again from what it kept goes on from there: a list that goes on from its
    /// edits lays only the new ones, and any other is laid from the base, as the trail it was
    /// would have (its templates before the newest are not kept).
    @Test func aKeptTrailGoesOnToAnotherList() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        for edit in Self.edits.prefix(4) { trail.add(edit) }
        var resumed = try #require(EditTrail(base: TemplateEditorTests.scene, resuming: trail.kept))
        #expect(resumed.template == trail.template && resumed.edits == Array(Self.edits.prefix(4)))
        var replay = try resumed.move(to: Self.edits)
        #expect(replay.made + replay.left == 1)
        #expect(resumed.template == (try Self.laid(Self.edits)))
        var target = Self.edits
        target.remove(at: 1)
        var other = try #require(EditTrail(base: TemplateEditorTests.scene, resuming: trail.kept))
        replay = try other.move(to: target)
        #expect(replay.made + replay.left == target.count)
        #expect(other.template.encoded() == (try Self.laid(target)).encoded())
        #expect(EditTrail(base: try Self.laid([Self.edits[0]]), resuming: trail.kept) == nil)
    }

    /// A trail's first edits folded into its base (a page drawn from scratch saved as its
    /// painting and its last edits): taken up again it lays nothing, and its edits laid afresh on
    /// the folded base make the same template, byte for byte, a repaint folded away included,
    /// whose colors the edits kept bring with them.
    @Test func editsFoldedIntoTheBaseLayAsTheyDid() throws {
        let scene = TemplateEditorTests.scene
        let from = scene.palette[0].oklab, to = SIMD3<Float>(0.45, 0.12, 0.06)
        let repaint = Edit.repaint(from: from, to: to, family: false)
        let list: [Edit] = [repaint, Self.edits[0], Self.edits[1], .fill(at: SIMD2(140, 55), color: from), Self.edits[4]]
        var trail = EditTrail(base: scene)
        for edit in list { #expect(trail.add(edit).isMade) }
        #expect(trail.foldPoint(keeping: list.count) == nil)
        #expect(trail.foldPoint(keeping: 2) == 3)
        #expect(trail.foldPoint(keeping: 0) == list.count)
        for count in 0...list.count {
            let kept = try #require(trail.kept(foldedAt: count), "\(count) folded")
            #expect(kept.edits.count == list.count - count && kept.made.count == kept.edits.count)
            // Before the fill, whose color the repaint changes as the trail lays it, the editor's own.
            if count <= 3 { #expect(kept.base.encoded() == (try Self.laid(Array(list.prefix(count)), on: scene)).encoded()) }
            let resumed = try #require(EditTrail(base: kept.base, resuming: kept))
            #expect(resumed.template == trail.template)
            var fresh = EditTrail(base: kept.base)
            try fresh.move(to: kept.edits)
            #expect(fresh.template.encoded() == trail.template.encoded(), "\(count) folded, laid afresh")
        }
        // The fill kept after the repaint folded brings the repainted color.
        let folded = try #require(trail.kept(foldedAt: 1))
        #expect(folded.edits[2] == .fill(at: SIMD2(140, 55), color: TemplateEditor.recolor(from, by: repaint)))
        #expect(trail.kept(foldedAt: list.count + 1) == nil)
        // Only a template the trail keeps can be folded to: none past the Undo window.
        let rubs: [Edit] = (0..<500).map { .erase(path: [SIMD2(150, 130 + Float($0) / 1000)], radius: 2) }
        var long = EditTrail(base: scene)
        try long.move(to: rubs)
        #expect(long.foldPoint(keeping: 450) == nil)
        let point = try #require(long.foldPoint(keeping: 300))
        #expect(point <= 200 && point > 124)
        #expect(long.kept(foldedAt: 10) == nil && long.kept(foldedAt: point) != nil)
    }

    /// Prefixes' prints: equal lists are equal prints, and the stretch two lists share is found.
    @Test func printsTellAListsPrefix() {
        typealias Print = EditTrail.Print
        let a = Print.extended([Print()], by: Self.edits, from: 0)
        var other = Self.edits
        other[3] = Self.overPaper
        let b = Print.extended([Print()], by: other, from: 0)
        #expect(a.count == Self.edits.count + 1 && a[0] == Print())
        #expect(Array(a.prefix(4)) == Array(b.prefix(4)) && a[4] != b[4] && a[5] != b[5])
        #expect(Print.common(a, 5, b, 5) == 3)
        #expect(Print.common(a, 5, a, 2) == 2 && Print.common(a, 0, b, 5) == 0)
        #expect(Print.extended(a, by: other, from: 3) == b)
    }

    @Test func aCancelledMoveLeavesTheTrailAsItWas() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        trail.add(Self.edits[0])
        let before = trail
        do {
            try trail.move(to: Self.edits, cancel: CancellationCheck { true })
            Issue.record("a cancelled move went through")
        } catch is CancellationError {}
        #expect(trail.edits == before.edits && trail.template == before.template)
        #expect(try trail.move(to: Self.edits).made == Self.edits.count - 1)
    }

    /// A template without line art has nothing to edit: every edit is declined, none is lost.
    @Test func aClassicTemplateDeclinesEveryEdit() throws {
        var classic = TemplateEditorTests.scene
        classic.lineArt = nil
        var trail = EditTrail(base: classic)
        if case .declined = trail.add(Self.edits[0]) {} else { Issue.record("an edit was made without line art") }
        let replay = try trail.move(to: Self.edits)
        #expect(replay.made == 0 && replay.left == Self.edits.count && trail.template == classic)
    }

    /// What the trail reports of an edit is the laying that made its template: after a look, a
    /// fill in a color of the photo lands on the paint the look made of it and adds none. The
    /// same fill laid on its own on that template, its color not brought through the look, is
    /// another edit with other counts (what `pbn refine` once reported: painting-company row 90).
    @Test func anEditsOutcomeIsOfTheLayingThatMadeTheTemplate() throws {
        let scene = TemplateEditorTests.scene
        let at = SIMD2<Float>(140, 55)
        let under = scene.regions[try TemplateEditorTests.region(scene, at.x, at.y)].colorIndex
        let look = TemplateEditor.look(.moonlit, strength: 1, on: scene)
        var trail = EditTrail(base: scene)
        #expect(trail.lay(look).outcome.paintsChanged > 0)
        let looked = trail.template
        try #require(looked.palette.count == scene.palette.count)
        // A paint of the photo's that is not the tapped area's.
        let other = try #require(scene.palette.indices.first { $0 != Int(under) })
        let fill = Edit.fill(at: at, color: scene.palette[other].oklab)

        let laid = trail.lay(fill)
        let through = try TemplateEditor.apply(TemplateEditor.recolored(fill, by: [look]), to: looked)
        #expect(laid.verdict == .made(tooSmall: false) && laid.failure == nil)
        #expect(laid.outcome == through.outcome && trail.template == through.template)
        #expect(laid.outcome.fills == 1 && laid.outcome.paintsAdded == 0)
        let alone = try TemplateEditor.apply(fill, to: looked)
        #expect(alone.outcome.paintsAdded == 1 && alone.template != trail.template)

        // A list laid at once reports the same, edit by edit.
        let list = try TemplateEditor.apply([look, fill], to: scene)
        #expect(list.template == trail.template && list.outcomes.count == 2 && list.outcomes[1] == laid.outcome)
    }

    /// An edit that does nothing reports that too, and leaves the trail as it was.
    @Test func anEditLeftOutReportsItsOutcome() throws {
        var trail = EditTrail(base: TemplateEditorTests.scene)
        let nothing = trail.lay(Self.overPaper)
        #expect(nothing.verdict == .nothing && !nothing.outcome.changed && nothing.outcome.declined == nil)
        let declined = trail.lay(Self.doublingBack)
        #expect(!declined.outcome.changed && declined.outcome.declined != nil && declined.failure == nil)
        if case .declined = declined.verdict {} else { Issue.record("a line doubling back was not declined") }
        #expect(trail.edits.isEmpty && trail.template == trail.base)

        var classic = TemplateEditorTests.scene
        classic.lineArt = nil
        var none = EditTrail(base: classic)
        let failed = none.lay(Self.edits[0])
        #expect(failed.failure != nil && failed.outcome.declined != nil && !failed.outcome.changed)
        #expect(throws: TemplateEditor.Failure.self) { try TemplateEditor.apply(Self.edits, to: classic) }
    }

    /// Why an edit was declined is a value a caller switches on, the same from the editor and
    /// from the trail; its words, which `pbn`'s reports give, stay as they were.
    @Test func aDeclinedEditSaysWhyAsAValue() throws {
        typealias Reason = TemplateEditor.Declined.Reason
        let scene = TemplateEditorTests.scene
        let cases: [(Edit, Reason, String)] = [
            (Self.doublingBack, .lineDoublesBack, "the line doubles back on itself"),
            (.moveLabel(from: SIMD2(2, 2), to: SIMD2(30, 30)), .noNumberNear, "no number is near enough to move"),
            (.reshape(from: SIMD2(100, 20), to: SIMD2(100, 30)), .noLineNear, "no line is near enough to move"),
            (.reshape(from: SIMD2(100, 20), to: SIMD2(100, 30), target: .ink), .noLineNear, "no line is near enough to move"),
            (.reshape(from: SIMD2(89, 72), to: SIMD2(89, 60)), .lineHeldThere, "the line is held where it was grabbed"),
            (.merge(points: [EditMergeToolTests.sky]), .mergeStaysInOneArea, "the merge stays in one area"),
        ]
        for (edit, reason, words) in cases {
            let outcome = try TemplateEditor.apply(edit, to: scene).outcome
            #expect(outcome.declined?.reason == reason && outcome.declined?.description == words, "\(edit)")
            var trail = EditTrail(base: scene)
            #expect(trail.add(edit) == .declined(reason), "\(edit)")
            #expect(reason.description == words)
        }
        // Any other reason is the editor's words, told from these by its case.
        let other = try TemplateEditor.apply(.merge(points: []), to: scene).outcome.declined
        #expect(other?.reason == .other("the merge joins no areas") && other?.description == "the merge joins no areas")
        #expect(Reason.other("the merge stays in one area") != .mergeStaysInOneArea)
    }
}
