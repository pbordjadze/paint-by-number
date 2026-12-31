import CoreGraphics
import Foundation
import PaintCore
import Testing
@testable import PaintByNumber

/// The Refine step's refinements: the lines drawn and erased, the focus a brush paints, how it
/// moves the importance and edge maps, the text corrections, their file, and what they do to a
/// template.
struct TemplateRefinementsTests {
    static func stroke(
        _ kind: TemplateRefinements.Stroke.Kind, _ points: [SIMD2<Float>], radius: Float = 0.1
    ) -> TemplateRefinements.Stroke {
        TemplateRefinements.Stroke(kind: kind, radius: radius, points: points)
    }

    /// A line of text the app found: a rectangle in `TextFinder`'s order.
    static let found: [SIMD2<Float>] = [SIMD2(0.1, 0.1), SIMD2(0.3, 0.1), SIMD2(0.3, 0.15), SIMD2(0.1, 0.15)]

    /// A stroke is +1 (more) or −1 (less) along its path, soft at its edge and nothing beyond it;
    /// a later stroke covers the ones before, and the eraser takes them back to nothing. The
    /// same strokes give the same grid.
    @Test func strokesPaintTheFocusInOrder() throws {
        var refinements = TemplateRefinements()
        #expect(refinements.isEmpty && refinements.focus(width: 10, height: 10) == nil)
        refinements.strokes = [Self.stroke(.more, [SIMD2(0.25, 0.5), SIMD2(0.75, 0.5)])]
        let more = try #require(refinements.focus(width: 100, height: 50))
        #expect(more[25 * 100 + 50] == 1)
        #expect(more[2 * 100 + 50] == 0)
        // The radius is 10 pixels (a tenth of the long side); its outer 35 % fades.
        #expect(more[34 * 100 + 50] > 0 && more[34 * 100 + 50] < 1)

        refinements.strokes.append(Self.stroke(.less, [SIMD2(0.5, 0.5)]))
        refinements.strokes.append(Self.stroke(.erase, [SIMD2(0.3, 0.5)]))
        let focus = try #require(refinements.focus(width: 100, height: 50))
        #expect(focus[25 * 100 + 50] == -1, "A later stroke doesn't cover an earlier one")
        #expect(focus[25 * 100 + 30] == 0, "The eraser didn't clear")
        #expect(focus[25 * 100 + 70] == 1)
        #expect(refinements.focus(width: 100, height: 50) == focus)
        #expect(refinements.changeCount == 3)
    }

    @Test func damagedBrushPointsAreClampedBeforeScaling() throws {
        var damaged = TemplateRefinements()
        damaged.strokes = [Self.stroke(.more, [SIMD2(-1e16, 0.5), SIMD2(1e16, 0.5)]),
                           Self.stroke(.less, [SIMD2(0.5, -Float.greatestFiniteMagnitude),
                                               SIMD2(0.5, Float.greatestFiniteMagnitude)])]
        var bounded = damaged
        bounded.strokes[0].points = [SIMD2(-0.5, 0.5), SIMD2(1.5, 0.5)]
        bounded.strokes[1].points = [SIMD2(0.5, -0.5), SIMD2(0.5, 1.5)]
        let focus = try #require(damaged.focus(width: 1000, height: 100))
        #expect(focus == bounded.focus(width: 1000, height: 100))
        #expect(focus[50 * 1000 + 500] == -1)
        #expect(focus[50 * 1000 + 100] == 1)
    }

    /// More detail raises importance to 1 and strengthens the edge maps, contours too; less
    /// lowers it to `lessImportance` and weakens them; the rest is left as it was.
    @Test func moreAndLessMoveImportanceAndTheEdgeMaps() throws {
        var refinements = TemplateRefinements()
        refinements.strokes = [Self.stroke(.more, [SIMD2(0.25, 0.5)]), Self.stroke(.less, [SIMD2(0.75, 0.5)])]
        let edges = EdgeMap(width: 100, height: 50, values: [UInt8](repeating: 100, count: 5000))
        let refined = refinements.refining(
            importance: PaintCore.Grid(width: 100, height: 50, repeating: 0.4), lineArt: LineArtInput(edges: edges, contours: edges),
            aspect: 2)
        let importance = try #require(refined.importance)
        #expect(importance[25, 25] == 1)
        #expect(abs(importance[75, 25] - TemplateRefinements.lessImportance) < 1e-6)
        #expect(importance[50, 3] == 0.4)
        let art = try #require(refined.lineArt)
        #expect(art.edges.values[25 * 100 + 25] == 130 && art.edges.values[25 * 100 + 75] == 55)
        #expect(art.contours?.values[25 * 100 + 75] == 55)
        #expect(art.edges.values[3 * 100 + 50] == 100)
    }

    /// Without a map from Vision, strokes brush a neutral one of the photo's shape; with nothing
    /// refined, the inputs pass through as they were.
    @Test func withoutVisionANeutralMapIsBrushed() throws {
        var refinements = TemplateRefinements()
        refinements.strokes = [Self.stroke(.more, [SIMD2(0.5, 0.5)])]
        let neutral = try #require(refinements.refining(importance: nil, lineArt: nil, aspect: 2).importance)
        #expect(neutral.width == 256 && neutral.height == 128)
        #expect(neutral[128, 64] == 1 && neutral[10, 10] == 0.5)

        let edges = EdgeMap(width: 4, height: 2, values: [1, 2, 3, 4, 5, 6, 7, 8])
        let untouched = TemplateRefinements().refining(importance: nil, lineArt: LineArtInput(edges: edges), aspect: 2)
        #expect(untouched.importance == nil && untouched.lineArt?.edges == edges)
    }

    /// A line the painter turned off goes, even found a little differently when regenerated; a
    /// line they marked joins, as a rectangle in `TextFinder`'s order and quantum; the maps stay.
    @Test func textCorrectionsEditTheWriting() throws {
        let edges = EdgeMap(width: 10, height: 10, values: [UInt8](repeating: 9, count: 100))
        var refinements = TemplateRefinements()
        refinements.hiddenText = [Self.found.map { $0 + SIMD2(0.005, 0.002) }]
        let marked = TemplateRefinements.textLine(from: SIMD2(0.8, 0.9), to: SIMD2(0.5, 0.7))
        refinements.addedText = [marked]
        let refined = refinements.refining(importance: nil, lineArt: LineArtInput(edges: edges, writing: [Self.found]), aspect: 1)
        #expect(refined.lineArt?.writing == [marked])
        #expect(refined.importance == nil && refined.lineArt?.edges == edges)

        let quantum = Float(TextFinder.quantum)
        #expect(marked.count == 4 && marked.allSatisfy { ($0 * quantum).rounded(.toNearestOrEven) == $0 * quantum })
        #expect(marked[0].x < marked[1].x && marked[1].y < marked[2].y && marked[3].x == marked[0].x)
        #expect(abs(marked[0].x - 0.5) < 1 / quantum && abs(marked[2].y - 0.9) < 1 / quantum)
        #expect(!TemplateRefinements.sameLine(Self.found, marked))
    }

    /// Lines drawn and erased and shapes filled join the line art's input as its edits, in their
    /// order, and count as changes; without line art there is nothing to draw on.
    @Test func linesBecomeTheLineArtsEdits() throws {
        var refinements = TemplateRefinements()
        refinements.lines = Self.lines
        #expect(!refinements.isEmpty && refinements.changeCount == 4)
        let edges = EdgeMap(width: 10, height: 10, values: [UInt8](repeating: 9, count: 100))
        let refined = refinements.refining(importance: nil, lineArt: LineArtInput(edges: edges), aspect: 1)
        let edits = try #require(refined.lineArt?.edits)
        #expect(edits.map(\.kind) == [.draw, .erase, .eraseLine, .fill])
        #expect(edits.map(\.points) == Self.lines.map(\.points) && edits.map(\.radius) == Self.lines.map(\.radius))
        #expect(refined.importance == nil && refined.lineArt?.edges == edges)
        #expect(refinements.refining(importance: nil, lineArt: nil, aspect: 1).lineArt == nil)
    }

    /// A line drawn, the eraser's pass, a line tapped away and a shape filled.
    static let lines: [TemplateRefinements.Line] = [
        .init(kind: .draw, radius: 0, points: [SIMD2(0.1, 0.1), SIMD2(0.4, 0.3)]),
        .init(kind: .erase, radius: 0.02, points: [SIMD2(0.5, 0.5)]),
        .init(kind: .eraseLine, radius: 0.003, points: [SIMD2(0.2, 0.6), SIMD2(0.7, 0.6)]),
        .init(kind: .fill, radius: 0, points: [SIMD2(0.25, 0.2)]),
    ]

    /// The file round-trips, and a line, stroke or field it can't read (from a newer app) is
    /// left out rather than costing the rest.
    @Test func refinementsRoundTripAndDecodeTolerantly() throws {
        var refinements = TemplateRefinements()
        refinements.lines = Self.lines
        refinements.strokes = [Self.stroke(.more, [SIMD2(0.2, 0.3), SIMD2(0.4, 0.5)]), Self.stroke(.erase, [SIMD2(0.3, 0.4)])]
        refinements.hiddenText = [Self.found]
        refinements.addedText = [TemplateRefinements.textLine(from: SIMD2(0.1, 0.6), to: SIMD2(0.4, 0.65))]
        let data = try JSONEncoder().encode(refinements)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: data) == refinements)

        let newer = #"{"strokes":[{"kind":"blur","radius":0.1,"points":[[0.5,0.5]]},"#
            + #"{"kind":"less","radius":0.1,"points":[[0.5,0.5]]}],"hiddenText":"?","future":1,"#
            + #""lines":[{"kind":"spray","radius":0,"points":[[0.5,0.5]]},{"kind":"draw","radius":0,"points":[[0.1,0.2],[0.3,0.4]]}]}"#
        let tolerant = try JSONDecoder().decode(TemplateRefinements.self, from: Data(newer.utf8))
        #expect(tolerant.strokes == [Self.stroke(.less, [SIMD2(0.5, 0.5)])])
        #expect(tolerant.lines == [.init(kind: .draw, radius: 0, points: [SIMD2(0.1, 0.2), SIMD2(0.3, 0.4)])])
        // A fill reads as written beside a kind this app doesn't know (an app before fills left
        // a fill out the same way).
        let filled = #"{"lines":[{"kind":"fill","radius":0,"points":[[0.25,0.75]]},{"kind":"spray","radius":0,"points":[[0.5,0.5]]}]}"#
        let fills = try JSONDecoder().decode(TemplateRefinements.self, from: Data(filled.utf8)).lines
        #expect(fills == [.init(kind: .fill, radius: 0, points: [SIMD2(0.25, 0.75)])])
        #expect(tolerant.hiddenText.isEmpty && tolerant.addedText.isEmpty)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: Data("{}".utf8)).isEmpty)
    }

    /// Edits made by hand to the template are kept in the file, in order, and count as changes; a
    /// file from before them reads as it did (no edits, its lines the generator's input as ever); an
    /// edit this app can't read is left out rather than costing the rest; and they are no input of
    /// the generator.
    @Test func editsAreKeptInTheFileAndOlderFilesReadAsTheyDid() throws {
        let edits: [TemplateEditor.Edit] = [
            .draw(points: [SIMD2(15, -4), SIMD2(18.5, 30.25), SIMD2(15, 71)], closed: false),
            .erase(path: [SIMD2(55, 44), SIMD2(65, 44.5)], radius: 3),
            .eraseLine(at: SIMD2(10, 72), reach: 5),
            .fill(at: SIMD2(140, 55), color: SIMD3(0.7, -0.125, 0.0625)),
        ]
        var refinements = TemplateRefinements()
        refinements.lines = Self.lines
        refinements.edits = edits
        refinements.strokes = [Self.stroke(.more, [SIMD2(0.2, 0.3)])]
        #expect(refinements.changeCount == Self.lines.count + edits.count + 1)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(refinements)) == refinements)

        let older = #"{"lines":[{"kind":"draw","radius":0,"points":[[0.1,0.2],[0.3,0.4]]}],"strokes":[],"hiddenText":[],"addedText":[]}"#
        let before = try JSONDecoder().decode(TemplateRefinements.self, from: Data(older.utf8))
        #expect(before.edits.isEmpty && before.lines == [.init(kind: .draw, radius: 0, points: [SIMD2(0.1, 0.2), SIMD2(0.3, 0.4)])])
        #expect(before.changeCount == 1 && before.generatorInputs == before)

        let newer = #"{"edits":[{"kind":"smudge","points":[[1,2]]},{"kind":"draw","points":[[1,2],[3,4]],"future":1},"?"]}"#
        let tolerant = try JSONDecoder().decode(TemplateRefinements.self, from: Data(newer.utf8))
        #expect(tolerant.edits == [.draw(points: [SIMD2(1, 2), SIMD2(3, 4)], closed: false)])
        let wrong = try JSONDecoder().decode(TemplateRefinements.self, from: Data(#"{"edits":"?","strokes":[]}"#.utf8))
        #expect(wrong.isEmpty)

        // Edits alone are a refinement, but not an input of the generator.
        var only = TemplateRefinements()
        only.edits = edits
        #expect(!only.isEmpty && only.generatorInputs.isEmpty && only.generatorInputs != only)
        #expect(refinements.generatorInputs.edits.isEmpty && refinements.generatorInputs.lines == Self.lines)
        let edges = EdgeMap(width: 10, height: 10, values: [UInt8](repeating: 9, count: 100))
        let refined = only.refining(importance: nil, lineArt: LineArtInput(edges: edges), aspect: 1)
        #expect(refined.importance == nil && refined.lineArt?.edges == edges && refined.lineArt?.edits.isEmpty == true)

        // A file with more edits than the app lays keeps the first ones.
        let hostile = #"{"edits":["# + Array(repeating: #"{"kind":"draw","points":[[1,2],[3,4]]}"#, count: TemplateRefinements.maximumEdits + 50)
            .joined(separator: ",") + "]}"
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: Data(hostile.utf8)).edits.count == TemplateRefinements.maximumEdits)
    }

    /// The editor's version is kept with the edits: new refinements carry this build's and a file
    /// keeps the one it recorded (a newer app's too); a file with edits and none it can read was
    /// laid before the editor kept one (0); without edits none is written, and a file without any
    /// reads as new refinements do. It is no input of the generator.
    @Test func theEditorVersionIsKeptWithTheEdits() throws {
        let draw = TemplateEditor.Edit.draw(points: [SIMD2(1, 2), SIMD2(3, 4)], closed: false)
        var refinements = TemplateRefinements()
        #expect(refinements.editorVersion == TemplateEditor.version)
        refinements.edits = [draw]
        let data = try JSONEncoder().encode(refinements)
        let object = try JSONSerialization.jsonObject(with: data)
        let fields = try #require(object as? [String: Any])
        #expect(fields["editorVersion"] as? Int == TemplateEditor.version)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: data) == refinements)

        let newer = #"{"edits":[{"kind":"draw","points":[[1,2],[3,4]]}],"editorVersion":99}"#
        let kept = try JSONDecoder().decode(TemplateRefinements.self, from: Data(newer.utf8))
        #expect(kept.editorVersion == 99 && kept.edits == [draw])
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(kept)) == kept)

        let older = #"{"lines":[],"edits":[{"kind":"draw","points":[[1,2],[3,4]]}],"strokes":[],"hiddenText":[],"addedText":[]}"#
        let before = try JSONDecoder().decode(TemplateRefinements.self, from: Data(older.utf8))
        #expect(before.editorVersion == 0 && before.edits == [draw])
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(before)) == before)
        let wrong = #"{"edits":[{"kind":"draw","points":[[1,2],[3,4]]}],"editorVersion":"one"}"#
        let unreadable = try JSONDecoder().decode(TemplateRefinements.self, from: Data(wrong.utf8))
        #expect(unreadable.editorVersion == 0 && unreadable.edits == [draw])

        // Without edits there is nothing for it to be about.
        var lined = TemplateRefinements()
        lined.lines = Self.lines
        let plain = try JSONEncoder().encode(lined)
        #expect(!String(decoding: plain, as: UTF8.self).contains("editorVersion"))
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: plain) == lined)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: Data(#"{"editorVersion":"?"}"#.utf8)) == TemplateRefinements())
        #expect(before.generatorInputs == TemplateRefinements() && kept.generatorInputs == before.generatorInputs)
    }

    /// A line laid as drawn joining edits an older editor began raises their version to the first
    /// editor that lays one so, and no further; a file keeps what it recorded, and the old edits
    /// are untouched.
    @Test func aLineAsDrawnRaisesAnOlderEditorsVersion() throws {
        let old = #"{"edits":[{"kind":"draw","points":[[1,2],[3,4]],"paints":[]}],"editorVersion":7}"#
        var refinements = try JSONDecoder().decode(TemplateRefinements.self, from: Data(old.utf8))
        #expect(refinements.editorVersion == 7)
        let first = try #require(refinements.edits.first)
        #expect(!TemplateEditor.isAsDrawn(first))
        refinements.edits.append(.draw(points: [SIMD2(5, 6), SIMD2(7, 8)], paints: [], asDrawn: true))
        #expect(refinements.editorVersion == TemplateEditor.asDrawnVersion && refinements.edits.first == first)
        let read = try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(refinements))
        #expect(read == refinements)
        let newer = #"{"edits":[{"kind":"draw","points":[[1,2],[3,4]],"paints":[],"asDrawn":true}],"editorVersion":99}"#
        var kept = try JSONDecoder().decode(TemplateRefinements.self, from: Data(newer.utf8))
        kept.edits.append(.draw(points: [SIMD2(5, 6), SIMD2(7, 8)], paints: [], asDrawn: true))
        #expect(kept.editorVersion == 99)
    }

    /// A fill taken out in place joining edits editor 11 began records them with editor 12, whose
    /// rules are 11's, so an older build asks for an update rather than leave the clear out; a
    /// newer file keeps its own.
    @Test func aClearInPlaceRaisesTheEditorTo12() throws {
        let old = #"{"edits":[{"kind":"fill","points":[[10,20]],"color":[0.5,0.1,-0.1]}],"editorVersion":11}"#
        var refinements = try JSONDecoder().decode(TemplateRefinements.self, from: Data(old.utf8))
        #expect(refinements.editorVersion == 11)
        refinements.edits.append(.clearFill(at: SIMD2(10, 20), color: SIMD3(0.5, 0.1, -0.1)))
        #expect(refinements.editorVersion == TemplateEditor.clearFillVersion)
        #expect(TemplateEditor.sameRules(11, TemplateEditor.clearFillVersion))
        let read = try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(refinements))
        #expect(read == refinements)
        let newer = #"{"edits":[{"kind":"fill","points":[[10,20]],"color":[0.5,0.1,-0.1]}],"editorVersion":99}"#
        var kept = try JSONDecoder().decode(TemplateRefinements.self, from: Data(newer.utf8))
        kept.edits.append(.clearFill(at: SIMD2(10, 20), color: SIMD3(0.5, 0.1, -0.1)))
        #expect(kept.editorVersion == 99)
    }

    /// A blank start is kept in the file and is a refinement and a generator input, though it
    /// counts no change; one that starts from the generator's template writes no `start`, so its
    /// file is what it was before starts; a file from before them, or with a start this app
    /// doesn't know, starts from the generator's template and keeps the rest.
    @Test func aBlankStartIsKeptAndOtherFilesStartGenerated() throws {
        func keys(_ refinements: TemplateRefinements) throws -> Set<String> {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(refinements))
            let fields = try #require(object as? [String: Any])
            return Set(fields.keys)
        }
        var edited = TemplateRefinements()
        edited.edits = [.draw(points: [SIMD2(1, 2), SIMD2(3, 4)], closed: false)]
        #expect(try keys(TemplateRefinements()) == ["lines", "edits", "strokes", "hiddenText", "addedText"])
        #expect(try keys(edited).contains("start") == false)

        var blank = TemplateRefinements()
        #expect(blank.start == .generated && blank.isEmpty)
        blank.start = .blank
        #expect(!blank.isEmpty && blank.changeCount == 0)
        #expect(blank.generatorInputs == blank && blank.generatorInputs != TemplateRefinements())
        let data = try JSONEncoder().encode(blank)
        #expect(String(decoding: data, as: UTF8.self).contains(#""start":"blank""#))
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: data) == blank)

        let draw = TemplateEditor.Edit.draw(points: [SIMD2(1, 2), SIMD2(3, 4)], closed: false)
        let older = #"{"lines":[],"edits":[{"kind":"draw","points":[[1,2],[3,4]]}],"strokes":[],"hiddenText":[],"addedText":[]}"#
        let before = try JSONDecoder().decode(TemplateRefinements.self, from: Data(older.utf8))
        #expect(before.start == .generated && before.edits == [draw])

        let newer = #"{"start":"stencil","edits":[{"kind":"draw","points":[[1,2],[3,4]]}]}"#
        let unknown = try JSONDecoder().decode(TemplateRefinements.self, from: Data(newer.utf8))
        #expect(unknown.start == .generated && unknown.edits == [draw])
        let wrong = try JSONDecoder().decode(TemplateRefinements.self, from: Data(#"{"start":7}"#.utf8))
        #expect(wrong.start == .generated && wrong.isEmpty)
    }

    /// A page from scratch's trail (painting-company row 405): a box drawn on a small blank page,
    /// then `rubs` passes of the eraser over bare paper, which change nothing but are steps of
    /// the list, as many as a long sitting's lines.
    static func scratchTrail(rubs: Int) throws -> EditTrail {
        let paper = RGBAImage(width: 200, height: 200, fill: SIMD4(255, 255, 255, 255))
        let page = try TemplateEditor.blank(width: 200, height: 200, photo: paper, colorSpace: .sRGB)
        let box = TemplateEditor.Edit.draw(
            points: [SIMD2(60, 60), SIMD2(140, 60), SIMD2(140, 140), SIMD2(60, 140)], closed: true)
        let passes = (0..<rubs).map { TemplateEditor.Edit.erase(path: [SIMD2(20, 20 + Float($0) / 1000)], radius: 2) }
        var trail = EditTrail(base: page)
        try trail.move(to: [box] + passes)
        return trail
    }

    /// `folded` is written only by a start that folds some (a blank one, or a generated one
    /// frozen), so every other file is what it was; it reads back as written (the literal is its
    /// first shape, which every later build reads), and a negative or an impossible count reads
    /// 0. It is a generator input and counts as changes. Every start keeps far more edits than a
    /// generated one lays on a base made again, a generated one past them frozen; a blank base
    /// reads no text, so a correction on it makes nothing again.
    @Test func foldedIsWrittenOnlyForAStartThatFolds() throws {
        let draw = TemplateEditor.Edit.draw(points: [SIMD2(1, 2), SIMD2(3, 4)], closed: false)
        var blank = TemplateRefinements()
        blank.start = .blank
        blank.edits = [draw]
        #expect(!String(decoding: try JSONEncoder().encode(blank), as: UTF8.self).contains("folded"))
        var folded = blank
        folded.folded = 1200
        #expect(folded.changeCount == 1201 && folded.generatorInputs != blank.generatorInputs)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(folded)) == folded)
        let first = #"{"start":"blank","folded":1200,"lines":[],"edits":[{"kind":"draw","points":[[1,2],[3,4]]}],"editorVersion":"#
            + "\(TemplateEditor.version)" + #","strokes":[],"hiddenText":[],"addedText":[]}"#
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: Data(first.utf8)) == folded)
        for wrong in [#"{"start":"blank","folded":-5}"#, #"{"start":"blank","folded":1e12}"#, #"{"start":"blank","folded":"?"}"#, #"{"folded":-1}"#] {
            #expect(try JSONDecoder().decode(TemplateRefinements.self, from: Data(wrong.utf8)).folded == 0, "\(wrong)")
        }
        let frozen = try JSONDecoder().decode(TemplateRefinements.self, from: Data(#"{"folded":5}"#.utf8))
        #expect(frozen.folded == 5 && frozen.start == .generated && frozen.isFrozen && frozen.foldsEdits)

        let many = Array(repeating: #"{"kind":"draw","points":[[1,2],[3,4]]}"#, count: TemplateRefinements.maximumEdits + 50).joined(separator: ",")
        let long = try JSONDecoder().decode(TemplateRefinements.self, from: Data((#"{"start":"blank","edits":["# + many + "]}").utf8))
        #expect(long.edits.count == TemplateRefinements.maximumEdits + 50 && !long.isFull)
        var generated = long
        generated.start = .generated
        #expect(!generated.isFull && generated.editLimit == TemplateRefinements.maximumBlankEdits && generated.isFrozen)
        let read = try JSONDecoder().decode(TemplateRefinements.self, from: Data((#"{"edits":["# + many + "]}").utf8))
        #expect(read.edits.count == TemplateRefinements.maximumEdits + 50 && read.isFrozen)
        generated.edits = Array(generated.edits.prefix(TemplateRefinements.maximumEdits))
        #expect(!generated.isFrozen && !generated.foldsEdits)

        var corrected = blank
        corrected.addedText = [TemplateRefinements.textLine(from: SIMD2(0.1, 0.1), to: SIMD2(0.4, 0.2))]
        #expect(corrected.generatorInputs == blank.generatorInputs)
        generated = corrected
        generated.start = .generated
        #expect(generated.generatorInputs.addedText == corrected.addedText)
    }

    /// Saved (`saving(trail:)`), a blank start's edits but its last few hundred are folded into
    /// the template the trail kept for them: the base and the edits left lay exactly the template
    /// on screen, nothing is counted lost, and saved again from where it is it folds on. A
    /// generated start, a short list or no trail laid is saved as it is.
    @Test func aBlankStartIsSavedFoldedAndLaysAsItDid() throws {
        let trail = try Self.scratchTrail(rubs: 500)
        var refinements = TemplateRefinements()
        refinements.start = .blank
        refinements.edits = trail.edits
        let saved = refinements.saving(trail: trail)
        let count = saved.refinements.folded
        #expect(count > 124 && count <= 200)
        #expect(saved.refinements.edits == Array(trail.edits.dropFirst(count)))
        #expect(saved.refinements.edits.count >= TemplateRefinements.editsKept)
        #expect(saved.refinements.changeCount == refinements.changeCount)
        let base = try #require(saved.base)
        #expect(base.regions.count == 2, "the box is in the base")
        #expect(saved.trail?.base == base && saved.trail?.template == trail.template && saved.trail?.edits == saved.refinements.edits)
        let laid = try ArtworkFactory.laying(saved.refinements.edits, on: base, editor: saved.refinements.editorVersion)
        #expect(laid.encoded() == trail.template.encoded())
        // Taken up again, it keeps no template among the edits it resumed: a sitting of a few
        // edits more folds nothing, and once the list is past twice the edits kept it folds on,
        // however few that leaves.
        func resumed(adding count: Int) throws -> (refinements: TemplateRefinements, trail: EditTrail) {
            let kept = try #require(saved.trail)
            var trail = try #require(EditTrail(base: base, resuming: kept))
            var next = saved.refinements
            next.edits += (0..<count).map { TemplateEditor.Edit.erase(path: [SIMD2(30, 30 + Float($0) / 1000)], radius: 2) }
            try trail.move(to: next.edits)
            return (next, trail)
        }
        let sitting = try resumed(adding: 100)
        #expect(sitting.refinements.saving(trail: sitting.trail).refinements == sitting.refinements)
        let longer = try resumed(adding: 2 * TemplateRefinements.editsKept + 10 - saved.refinements.edits.count)
        let again = longer.refinements.saving(trail: longer.trail)
        #expect(again.refinements.folded > count && again.refinements.changeCount == longer.refinements.changeCount)
        let againBase = try #require(again.base)
        #expect(try ArtworkFactory.laying(again.refinements.edits, on: againBase).encoded() == longer.trail.template.encoded())

        var generated = refinements
        generated.start = .generated
        let same = generated.saving(trail: trail)
        #expect(same.refinements == generated && same.base == nil && same.trail?.edits == trail.edits)
        let short = try Self.scratchTrail(rubs: 10)
        var few = refinements
        few.edits = short.edits
        let unfolded = few.saving(trail: short)
        #expect(unfolded.refinements == few && unfolded.base == nil && unfolded.trail?.edits == short.edits)
        #expect(refinements.saving(trail: nil).refinements == refinements)
        // Every edit folded: the template is the base, nothing left to lay.
        let all = saved.refinements.foldingAll()
        #expect(all.edits.isEmpty && all.folded == refinements.edits.count && all.changeCount == refinements.changeCount)
    }

    /// A generated start past `maximumEdits` edits is frozen (painting-company row 405): saved,
    /// its edits but the last few hundred are folded into the template the trail kept for them,
    /// as a blank start's are, the base and the edits left laying exactly the template on screen,
    /// and it reads back frozen, still a generated start (its title, its photo). At the limit,
    /// before anything is folded, it is a recipe again.
    @Test func aGeneratedStartPastTheLimitIsFrozenAndSavedFolded() throws {
        let trail = try Self.scratchTrail(rubs: TemplateRefinements.maximumEdits)
        var refinements = TemplateRefinements()
        refinements.edits = trail.edits
        #expect(refinements.isFrozen && refinements.foldsEdits && !refinements.isFull)
        let saved = refinements.saving(trail: trail)
        let count = saved.refinements.folded
        #expect(count > 0 && saved.refinements.start == .generated && saved.refinements.isFrozen)
        #expect(saved.refinements.edits == Array(trail.edits.dropFirst(count)))
        #expect(saved.refinements.edits.count >= TemplateRefinements.editsKept)
        #expect(saved.refinements.changeCount == refinements.changeCount)
        let base = try #require(saved.base)
        let laid = try ArtworkFactory.laying(saved.refinements.edits, on: base, editor: saved.refinements.editorVersion)
        #expect(laid.encoded() == trail.template.encoded())
        let read = try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(saved.refinements))
        #expect(read == saved.refinements && read.isFrozen)

        var atLimit = refinements
        atLimit.edits = Array(trail.edits.prefix(TemplateRefinements.maximumEdits))
        #expect(!atLimit.isFrozen && !atLimit.foldsEdits)
    }

    /// The pin (`TemplateRefinements.Pin`, painting-company row 278) is written only with one, so
    /// refinements without it write as they did, reads back as written (the literal is its first
    /// shape, which every later build reads), and one that doesn't hold up is left out, never the
    /// rest. It is no generator input and no change.
    @Test func thePinIsWrittenOnlyWithOneAndReadTolerantly() throws {
        var edited = TemplateRefinements()
        edited.edits = [.merge(points: [SIMD2(1, 2), SIMD2(30, 4)])]
        let without = try JSONEncoder().encode(edited)
        #expect(!String(decoding: without, as: UTF8.self).contains("pin"))

        let first = #"{"lines":[],"edits":[{"kind":"merge","points":[[1,2],[30,4]]}],"strokes":[],"hiddenText":[],"addedText":[],"#
            + #""pin":{"palette":[{"oklab":[0.5,0.1,0],"rgb":[0.75,0.375,0.25]}],"colorCount":12,"width":1200,"height":800}}"#
        let read = try JSONDecoder().decode(TemplateRefinements.self, from: Data(first.utf8))
        let pin = try #require(read.pin)
        #expect(pin.colorCount == 12 && pin.width == 1200 && pin.height == 800)
        #expect(pin.palette == [PaletteColor(oklab: SIMD3(0.5, 0.1, 0), rgb: SIMD3(0.75, 0.375, 0.25))])
        #expect(read.edits == edited.edits && read.changeCount == 1)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: JSONEncoder().encode(read)) == read)
        #expect(read.generatorInputs == edited.generatorInputs && read.generatorInputs.pin == nil)

        for hostile in [
            #""pin":{"palette":[],"colorCount":12,"width":1200,"height":800}"#,
            #""pin":{"palette":[{"oklab":[0.5,0.1,0],"rgb":[0.7,0.3,0.2]}],"colorCount":0,"width":1200,"height":800}"#,
            #""pin":{"palette":[{"oklab":[0.5,0.1,0],"rgb":[0.7,0.3,0.2]}],"colorCount":12,"width":0,"height":800}"#,
            #""pin":{"palette":[{"oklab":[0.5,0.1,0],"rgb":[0.7,0.3,0.2]}],"colorCount":12,"width":1200,"height":9000000}"#,
            #""pin":{"palette":"nope"}"#,
        ] {
            let json = #"{"edits":[{"kind":"merge","points":[[1,2],[30,4]]}],"# + hostile + "}"
            let damaged = try JSONDecoder().decode(TemplateRefinements.self, from: Data(json.utf8))
            #expect(damaged.pin == nil && damaged.edits == edited.edits, "\(hostile)")
        }
    }

    /// The pin's paints make a base of as many paints while there are edits on a generated start;
    /// the edits are carried onto a base of another canvas scaled, and onto one of paints chosen
    /// anew with each repaint sent to the nearest paint, the pin then that base's.
    @Test func editsAreCarriedOntoAnotherBase() throws {
        let base = Fixtures.stripes()
        let settings = GenerationSettings(colorCount: 12)
        var refinements = TemplateRefinements()
        #expect(refinements.rebased(onto: base, colorCount: 12).refinements == refinements)
        let from = try #require(base.palette.first?.oklab)
        let merge = TemplateEditor.Edit.merge(points: [SIMD2(10, 20), SIMD2(40, 20)])
        let repaint = TemplateEditor.Edit.repaint(from: SIMD3(from.x + 0.01, from.y, from.z), to: SIMD3(0.3, 0.1, 0), family: false)
        refinements.edits = [merge, repaint]
        #expect(refinements.pinnedPalette(for: settings) == nil, "no pin, no pinned paints")
        let doubled = TemplateRefinements.Pin(
            palette: [PaletteColor(oklab: SIMD3(from.x + 0.01, from.y, from.z), space: .sRGB)], colorCount: 12,
            width: base.width * 2, height: base.height * 2)
        refinements.pin = doubled
        #expect(refinements.pinnedPalette(for: settings) == doubled.palette)
        #expect(refinements.pinnedPalette(for: GenerationSettings(colorCount: 13)) == nil)
        var blank = refinements
        blank.start = .blank
        #expect(blank.pinnedPalette(for: settings) == nil)
        var none = refinements
        none.edits = []
        #expect(none.pinnedPalette(for: settings) == nil)

        // The same paints on a canvas half the size: points halved, the paints' pin kept.
        let smaller = refinements.rebased(onto: base, colorCount: 12)
        #expect(smaller.repainted == 0)
        #expect(smaller.refinements.edits == [merge.scaled(x: 0.5, y: 0.5), repaint])
        #expect(smaller.refinements.pin?.palette == doubled.palette && smaller.refinements.pin?.width == base.width)
        #expect(smaller.refinements.rebased(onto: base, colorCount: 12).refinements == smaller.refinements)

        // Another number of paints: the repaint goes to the base's nearest, the pin keeping its
        // paints and number and which repaint it moved; the number back puts it back exactly.
        let anew = refinements.rebased(onto: base, colorCount: 7)
        #expect(anew.repainted == 1)
        #expect(anew.refinements.edits[1] == .repaint(from: from, to: SIMD3(0.3, 0.1, 0), family: false))
        let moved = try #require(anew.refinements.pin)
        #expect(moved.palette == doubled.palette && moved.colorCount == 12 && moved.moved.count == 1)
        #expect(anew.refinements.rebased(onto: base, colorCount: 7).repainted == 0, "told twice")
        let back = anew.refinements.rebased(onto: base, colorCount: 12)
        #expect(back.refinements.edits == [merge.scaled(x: 0.5, y: 0.5), repaint] && back.refinements.pin?.moved.isEmpty == true)
        #expect(back.refinements == smaller.refinements)
        // The moves are kept in the file, and a pin without any writes as it did.
        let file = try JSONEncoder().encode(anew.refinements)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: file) == anew.refinements)
        #expect(!String(decoding: try JSONEncoder().encode(smaller.refinements), as: UTF8.self).contains("moved"))

        // A moved repaint whose color is picked again at the other number goes back too, and two
        // repaints of two paints to one color each go back to their own.
        var picked = anew.refinements
        picked.edits[1] = .repaint(from: from, to: SIMD3(0.2, 0.2, 0), family: false)
        #expect(picked.rebased(onto: base, colorCount: 12).refinements.edits[1]
            == .repaint(from: SIMD3(from.x + 0.01, from.y, from.z), to: SIMD3(0.2, 0.2, 0), family: false))
        var twice = refinements
        let other = SIMD3<Float>(from.x - 0.01, from.y, from.z)
        twice.pin?.palette.append(PaletteColor(oklab: other, space: .sRGB))
        twice.edits.append(.repaint(from: other, to: SIMD3(0.3, 0.1, 0), family: false))
        let both7 = twice.rebased(onto: base, colorCount: 7)
        #expect(both7.repainted == 2 && both7.refinements.pin?.moved.count == 2)
        #expect(both7.refinements.rebased(onto: base, colorCount: 12).refinements.edits == twice.rebased(onto: base, colorCount: 12).refinements.edits)

        // Another number's paints, taken once a base of it was laid with edits, make its bases.
        var both = refinements
        let seven = [PaletteColor(oklab: SIMD3(0.4, 0, 0.05), space: .sRGB)]
        both.pin?.others = [.init(colorCount: 7, palette: seven)]
        #expect(both.pinnedPalette(for: GenerationSettings(colorCount: 7)) == seven)
        #expect(both.pinnedPalette(for: settings) == doubled.palette)
        #expect(both.pinnedPalette(for: GenerationSettings(colorCount: 8)) == nil)
        let written = try JSONEncoder().encode(both)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: written) == both)
        let damaged = String(decoding: written, as: UTF8.self).replacingOccurrences(of: #""colorCount":7"#, with: #""colorCount":-7"#)
        let read = try JSONDecoder().decode(TemplateRefinements.self, from: Data(damaged.utf8))
        #expect(read.pin?.others.isEmpty == true && read.pin?.palette == doubled.palette, "a damaged number's paints cost the pin")
    }

    /// A line drawn on a template draws: one across the middle of a coloring book adds to its
    /// drawing; erased again it is gone.
    @Test func aDrawnLineShowsInTheTemplate() throws {
        let url = try #require(Bundle.main.url(forResource: "great-wave", withExtension: "jpg"))
        let photo = try PhotoLoader.load(url: url, maxPixelSize: 480)
        let blank = EdgeMap(width: 64, height: 43, values: [UInt8](repeating: 0, count: 64 * 43))
        let line: [SIMD2<Float>] = [SIMD2(0.1, 0.5), SIMD2(0.9, 0.5)]
        func drawn(_ lines: [TemplateRefinements.Line]) throws -> Int {
            var refinements = TemplateRefinements()
            refinements.lines = lines
            let inputs = refinements.refining(importance: nil, lineArt: LineArtInput(edges: blank), aspect: 1)
            let template = try TemplateGenerator(settings: GenerationSettings(colorCount: 12, detail: 0.2))
                .generate(from: photo, importance: inputs.importance, lineArt: inputs.lineArt, cancel: .none)
                .template
            let art = try #require(template.lineArt)
            return art.edgeLayers.filter { $0 != LineLayer.color.rawValue }.count + art.strokes.count
        }
        #expect(try drawn([]) == 0)
        #expect(try drawn([.init(kind: .draw, radius: 0, points: line)]) > 0)
        #expect(try drawn([.init(kind: .draw, radius: 0, points: line), .init(kind: .erase, radius: 0.03, points: line)]) == 0)
    }

    /// What is brushed shows in the template: more detail down one half leaves it more regions
    /// than less detail there does.
    @Test func brushedDetailMovesTheRegions() throws {
        let url = try #require(Bundle.main.url(forResource: "great-wave", withExtension: "jpg"))
        let photo = try PhotoLoader.load(url: url, maxPixelSize: 480)
        let aspect = Float(photo.width) / Float(photo.height)
        func regionsOnTheLeft(_ kind: TemplateRefinements.Stroke.Kind) throws -> Int {
            var refinements = TemplateRefinements()
            refinements.strokes = [Self.stroke(kind, [SIMD2(0.22, 0.05), SIMD2(0.22, 0.95)], radius: 0.18)]
            let inputs = refinements.refining(importance: nil, lineArt: nil, aspect: aspect)
            let template = try TemplateGenerator(settings: GenerationSettings(colorCount: 16, detail: 0.3))
                .generate(from: photo, importance: inputs.importance, cancel: .none)
                .template
            return Set(template.labels.filter { $0.position.x < 0.4 * Float(template.width) }.map(\.region)).count
        }
        let more = try regionsOnTheLeft(.more), less = try regionsOnTheLeft(.less)
        #expect(Double(more) > 1.5 * Double(less), "More detail left \(more) regions, less detail \(less)")
    }
}
