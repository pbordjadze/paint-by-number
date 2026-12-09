import CoreGraphics
import Foundation
import PaintCore
import Testing
@testable import PaintByNumber

/// The create flow's draft: what is kept (`CreateDraft`, `DraftStore`), when it is written and
/// removed (`Drafts`), that a damaged one is no draft, and that a flow resumes from one.
@MainActor
struct DraftTests {
    let root = Fixtures.temporaryDirectory()

    private var store: DraftStore { DraftStore(root: root.appending(path: "Drafts", directoryHint: .isDirectory)) }

    private func photo(_ size: Int = 300) throws -> CGImage {
        try #require(TemplateRasterizer.image(Fixtures.stripes(), style: .painting, maxPixelSize: size))
    }

    private func refinements() -> TemplateRefinements {
        var refinements = TemplateRefinements()
        refinements.lines = [
            .init(kind: .draw, radius: 0, points: [SIMD2(0.2, 0.4), SIMD2(0.7, 0.45)]),
            .init(kind: .erase, radius: 0.02, points: [SIMD2(0.5, 0.5)]),
        ]
        refinements.edits = [
            .draw(points: [SIMD2(220, 290), SIMD2(480, 262), SIMD2(770, 330)], closed: false),
            .erase(path: [SIMD2(500, 400)], radius: 12),
            .fill(at: SIMD2(300, 150), color: SIMD3(0.6, 0.05, 0.05)),
        ]
        refinements.strokes = [TemplateRefinements.Stroke(kind: .more, radius: 0.1, points: [SIMD2(0.3, 0.3)])]
        refinements.addedText = [TemplateRefinements.textLine(from: SIMD2(0.1, 0.1), to: SIMD2(0.4, 0.2))]
        return refinements
    }

    private func draft(_ photoID: UUID = UUID(), title: String = "Stripes") -> CreateDraft {
        CreateDraft(
            photoID: photoID, title: title, defaultTitle: "March 3",
            settings: GenerationSettings(colorCount: 12, detail: 0.25, smoothness: 0.75), lines: 0.8,
            sampleName: "great-wave", refinements: refinements())
    }

    private func exists(_ file: DraftStore.File) -> Bool {
        FileManager.default.fileExists(atPath: store.url(file).path)
    }

    private func photoWidth() -> Int? { ImageCodec.image(at: store.url(.source))?.width }

    // MARK: The store

    /// The trail a draft's edits made is kept beside them and read back only for those edits; a
    /// trail of other edits is not kept, and a damaged one is no trail, the draft whole without it.
    @Test func keepsTheTrailItsEditsMade() throws {
        let store = store
        let saved = draft()
        let base = Fixtures.stripes()
        let kept = EditTrail.Kept(base: base, edits: saved.refinements.edits, made: [true, false, true], template: base)
        try store.write(saved, photo: try photo(), kept: kept)
        #expect(store.kept(refinements: saved.refinements) == kept)
        var fewer = saved.refinements
        fewer.edits.removeLast()
        #expect(store.kept(refinements: fewer) == nil)

        var other = saved
        other.refinements.edits.removeLast()
        try store.write(other, photo: nil, kept: kept)
        #expect(store.kept(refinements: other.refinements) == nil)
        for file in DraftStore.KeptFile.allCases {
            #expect(!FileManager.default.fileExists(atPath: store.url(file).path), "\(file.rawValue)")
        }

        try store.write(saved, photo: nil, kept: kept)
        try Data("not a template".utf8).write(to: store.url(DraftStore.KeptFile.laid))
        #expect(store.kept(refinements: saved.refinements) == nil)
        #expect(try store.read() == saved)
    }

    /// A draft begun with an earlier editor keeps the trail its editor's rules laid, and is taken
    /// up again with it, nothing laid; a trail laid by another editor's rules is not kept.
    @Test func aDraftOfAnEarlierEditorIsTakenUpAgainAsItWas() throws {
        let store = store
        var saved = draft()
        saved.refinements.editorVersion = TemplateEditor.version - 1
        let base = Fixtures.stripes()
        let older = EditTrail.Kept(
            base: base, edits: saved.refinements.edits, made: [true, false, true], template: base,
            editor: saved.refinements.editorVersion)
        try store.write(saved, photo: try photo(), kept: older)
        let read = try #require(store.kept(refinements: saved.refinements))
        #expect(read == older && read.editor == saved.refinements.editorVersion)
        let resumed = EditTrail(base: base, edits: saved.refinements.edits, resuming: read, editor: saved.refinements.editorVersion)
        #expect(resumed?.template == base)

        let current = EditTrail.Kept(base: base, edits: saved.refinements.edits, made: [true, false, true], template: base)
        try store.write(saved, photo: nil, kept: current)
        #expect(store.kept(refinements: saved.refinements) == nil)
    }

    /// A list begun below editor 8 is raised to 8 by its first line laid as drawn, and 7's and 8's
    /// rules lay alike (`TemplateEditor.Rules`): the trail 7 laid is kept and taken up under 8. 8's
    /// and 9's, and 9's and 10's, differ: such a trail is laid again.
    @Test func aTrailIsKeptAndTakenUpByAnEditorWithTheSameRules() throws {
        let store = store
        var saved = draft()
        saved.refinements.editorVersion = 8
        let base = Fixtures.stripes()
        let seven = EditTrail.Kept(base: base, edits: saved.refinements.edits, made: [true, false, true], template: base, editor: 7)
        try store.write(saved, photo: try photo(), kept: seven)
        let read = try #require(store.kept(refinements: saved.refinements))
        #expect(read.base == base && read.made == seven.made && read.template == base)
        #expect(EditTrail(base: base, edits: saved.refinements.edits, resuming: seven, editor: 8)?.template == base)

        for (laid, recorded) in [(8, 9), (9, 10)] {
            saved.refinements.editorVersion = recorded
            let other = EditTrail.Kept(
                base: base, edits: saved.refinements.edits, made: [true, false, true], template: base, editor: laid)
            try store.write(saved, photo: nil, kept: other)
            #expect(store.kept(refinements: saved.refinements) == nil)
            #expect(EditTrail(base: base, edits: saved.refinements.edits, resuming: other, editor: recorded) == nil)
        }
    }

    @Test func roundTripsItsSettingsRefinementsAndPhoto() throws {
        let store = store
        let saved = draft()
        #expect(try store.read() == nil)
        try store.write(saved, photo: try photo())
        for file in DraftStore.File.allCases { #expect(exists(file), "\(file.rawValue)") }
        #expect(try store.read() == saved)
        #expect(try store.read()?.refinements.edits == refinements().edits, "The draft's edits weren't kept in its refinements.json")
        #expect(photoWidth() == 300)
        #expect(try !store.photoData().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Drafts/.staging").path).isEmpty)
    }

    @Test func rewritingKeepsTheStoredPhoto() throws {
        let store = store
        let saved = draft()
        try store.write(saved, photo: try photo())
        let first = try Data(contentsOf: store.url(.source))

        var changed = saved
        changed.title = "Renamed"
        changed.refinements.lines.removeLast()
        try store.write(changed, photo: nil)
        #expect(try store.read() == changed)
        #expect(try Data(contentsOf: store.url(.source)) == first)

        let empty = DraftStore(root: root.appending(path: "Empty", directoryHint: .isDirectory))
        #expect(throws: DraftStore.StoreError.missingPhoto) { try empty.write(saved, photo: nil) }
        #expect(try empty.read() == nil)
    }

    /// A page from scratch's draft of `trail`'s edits, its first ones folded as Drafts saves it
    /// (painting-company row 405).
    private func foldedDraft(_ trail: EditTrail) -> (draft: CreateDraft, saved: TemplateRefinements.Saved) {
        var refinements = TemplateRefinements()
        refinements.start = .blank
        refinements.edits = trail.edits
        let saved = refinements.saving(trail: trail)
        let draft = CreateDraft(
            photoID: UUID(), title: "", defaultTitle: "Drawing, March 3", settings: GenerationSettings(), lines: 0.5,
            sampleName: nil, refinements: saved.refinements, scratch: true)
        return (draft, saved)
    }

    /// A draft that folds edits keeps the base they made beside it, given or carried over from the
    /// draft on disk that folds as many, and a write with neither leaves the disk as it was. Its
    /// base is read back with or without the trail that laid its edits.
    @Test func aFoldedDraftKeepsItsBase() throws {
        let store = store
        let (folded, saved) = try foldedDraft(TemplateRefinementsTests.scratchTrail(rubs: 500))
        let base = try #require(saved.base)
        #expect(folded.refinements.folded > 0)
        #expect(try store.write(folded, photo: try photo(), kept: nil, base: base) == false)
        #expect(store.foldedBase() == base && store.kept(refinements: folded.refinements) == nil)
        // Written again with no base: the one on disk folds as many, and stays.
        var renamed = folded
        renamed.title = "Moon"
        try store.write(renamed, photo: nil)
        #expect(try store.read() == renamed && store.foldedBase() == base)
        // Its trail kept: the trail's base is the folded base.
        #expect(try store.write(renamed, photo: nil, kept: saved.trail))
        #expect(store.foldedBase() == base && store.kept(refinements: renamed.refinements) == saved.trail)
        // Folding more with no base to give is refused, and the disk is as it was.
        var further = renamed
        further.refinements.folded += 10
        further.refinements.edits.removeFirst(10)
        #expect(throws: DraftStore.StoreError.missingBase) { try store.write(further, photo: nil) }
        #expect(try store.read() == renamed && store.foldedBase() == base)
    }

    /// Opened, a folded draft gives the flow its base to lay its edits on, its kept trail
    /// with it; its base lost, the template its edits made stands for it with every edit folded;
    /// with neither, it is damaged and removed.
    @Test func aFoldedDraftOpensOnItsBase() async throws {
        let store = store
        let trail = try TemplateRefinementsTests.scratchTrail(rubs: 500)
        let (folded, saved) = foldedDraft(trail)
        let base = try #require(saved.base)
        try store.write(folded, photo: try photo(), base: base)
        let opened = try #require(await Drafts(store: store).open())
        #expect(opened.draft == folded)
        #expect(opened.kept == EditTrail.Kept(base: base, edits: [], made: [], template: base, editor: folded.refinements.editorVersion))

        try store.write(folded, photo: nil, kept: saved.trail)
        try FileManager.default.removeItem(at: store.url(DraftStore.KeptFile.base))
        let lost = try #require(await Drafts(store: store).open())
        #expect(lost.draft.refinements == folded.refinements.foldingAll())
        #expect(lost.kept?.base == trail.template && lost.kept?.edits.isEmpty == true)

        try FileManager.default.removeItem(at: store.url(DraftStore.KeptFile.laid))
        #expect(await Drafts(store: store).open() == nil)
        #expect(try store.read() == nil, "a folded draft with no base is removed")
    }

    /// Drafts saves a page from scratch folded from the trail on screen, and the flow's own
    /// draft, unfolded, is what it compares with: handed over again unchanged, nothing is
    /// written; a flow resumes the folded draft on its base, showing the same template with
    /// nothing made from the photo.
    @Test func aPageFromScratchIsSavedFoldedAndResumes() async throws {
        // The settings and paper a page from scratch has.
        let page = CreateModel()
        page.loadScratch()
        try await waitUntil { page.isFinal }
        let paper = try #require(page.source?.preview)
        page.cancelAll()
        let trail = try TemplateRefinementsTests.scratchTrail(rubs: 500)
        var refinements = TemplateRefinements()
        refinements.start = .blank
        refinements.edits = trail.edits
        let live = CreateDraft(
            photoID: UUID(), title: "", defaultTitle: "Drawing, March 3", settings: page.settings, lines: page.lines,
            sampleName: nil, refinements: refinements, scratch: true)
        let drafts = Drafts(store: store)
        drafts.keep(live, photo: paper, trail: trail)
        await drafts.flush()
        let current = try #require(drafts.current)
        #expect(current.refinements.folded > 0 && current.refinements.folded + current.refinements.edits.count == trail.edits.count)
        #expect(store.foldedBase() != nil && store.kept(refinements: current.refinements)?.template == trail.template)
        let modified = try FileManager.default.attributesOfItem(atPath: store.url(.refinements).path)[.modificationDate] as? Date
        drafts.keep(live, photo: paper, trail: trail)
        await drafts.flush()
        #expect(try FileManager.default.attributesOfItem(atPath: store.url(.refinements).path)[.modificationDate] as? Date == modified)

        let opened = try #require(await drafts.open())
        let model = CreateModel()
        model.load(draft: opened.draft, photo: opened.photo, kept: opened.kept)
        try await waitUntil { model.isFinal }
        // Its paints pinned as any refined base's are (`takePin`); its edits and fold as saved.
        #expect(model.isScratch && model.isBlankStart)
        #expect(model.refinements.edits == current.refinements.edits && model.refinements.folded == current.refinements.folded)
        #expect(model.preview?.template == trail.template)
        model.cancelAll()

        // Handed a trail of other edits (one undone, not yet laid): it is not kept, and nothing
        // is folded by it.
        var undone = live
        undone.refinements.edits.removeLast()
        drafts.keep(undone, photo: paper, trail: trail)
        await drafts.flush()
        let unlaid = try #require(drafts.current)
        #expect(unlaid.refinements.folded == 0 && unlaid.refinements.edits == undone.refinements.edits)
        #expect(store.kept(refinements: unlaid.refinements) == nil)
    }

    // MARK: Keeping it

    @Test func writesAtOnceOnDemandAndSurvivesALaunch() async throws {
        let drafts = Drafts(store: store)
        let saved = draft()
        drafts.keep(saved, photo: try photo())
        #expect(drafts.current == nil, "The draft was written before its delay")
        drafts.saveNow()
        await drafts.flush()
        #expect(drafts.current == saved)

        let relaunched = Drafts(store: store)
        #expect(relaunched.current == saved)
        let opened = try #require(await relaunched.open())
        #expect(opened.draft == saved)
        #expect(!opened.photo.isEmpty)
    }

    @Test func writesTheLatestChangeAndEncodesThePhotoOnce() async throws {
        let drafts = Drafts(store: store)
        let id = UUID()
        drafts.keep(draft(id, title: "One"), photo: try photo(300))
        drafts.keep(draft(id, title: "Two"), photo: try photo(300))
        await drafts.flush()
        #expect(drafts.current?.title == "Two")
        #expect(try store.read()?.title == "Two")
        #expect(photoWidth() == 300)

        // Another change to the same photo keeps the file: the photo handed in now is not used.
        drafts.keep(draft(id, title: "Three"), photo: try photo(200))
        await drafts.flush()
        #expect(try store.read()?.title == "Three")
        #expect(photoWidth() == 300)
    }

    @Test func anotherPhotoReplacesTheDraft() async throws {
        let drafts = Drafts(store: store)
        drafts.keep(draft(), photo: try photo(300))
        await drafts.flush()
        let replacement = draft(title: "Second")
        drafts.keep(replacement, photo: try photo(200))
        await drafts.flush()
        #expect(drafts.current == replacement)
        #expect(try store.read() == replacement)
        #expect(photoWidth() == 200)
    }

    // MARK: Removing it

    @Test func droppingRemovesOnlyItsOwnPhotosDraft() async throws {
        let drafts = Drafts(store: store)
        let saved = draft()
        drafts.keep(saved, photo: try photo())
        await drafts.flush()

        drafts.drop(photoID: UUID())
        await drafts.flush()
        #expect(drafts.current == saved && exists(.draft), "Another photo's flow removed the draft")

        drafts.drop(photoID: saved.photoID)
        await drafts.flush()
        #expect(drafts.current == nil)
        for file in DraftStore.File.allCases { #expect(!exists(file), "\(file.rawValue)") }
        #expect(Drafts(store: store).current == nil)
    }

    @Test func droppingCancelsAWriteStillWaiting() async throws {
        let drafts = Drafts(store: store)
        let kept = draft()
        drafts.keep(kept, photo: try photo())
        await drafts.flush()

        // A new photo's draft undone before it landed leaves the earlier draft alone.
        let newer = draft()
        drafts.keep(newer, photo: try photo(200))
        drafts.drop(photoID: newer.photoID)
        await drafts.flush()
        #expect(drafts.current == kept)
        #expect(try store.read() == kept)
        #expect(photoWidth() == 300)
    }

    @Test func discardRemovesTheDraft() async throws {
        let drafts = Drafts(store: store)
        drafts.keep(draft(), photo: try photo())
        await drafts.flush()
        #expect(drafts.current != nil)

        drafts.discard()
        await drafts.flush()
        #expect(drafts.current == nil)
        #expect(try store.read() == nil)
        #expect(await drafts.open() == nil)
    }

    @Test func aWriteWaitingWhenTheDraftIsDiscardedNeverLands() async throws {
        let drafts = Drafts(store: store)
        drafts.keep(draft(), photo: try photo())
        drafts.discard()
        await drafts.flush()
        #expect(drafts.current == nil)
        #expect(try store.read() == nil)
    }

    // MARK: A failed write

    /// Makes the drafts' folder read-only, so every write fails until `allow` is called.
    private func refuseWrites() throws -> () -> Void {
        let fm = FileManager.default
        let folder = store.url(.draft).deletingLastPathComponent().deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        return { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
    }

    /// A write that fails is said (`saveFailed`) and its draft waits: the painter's Retry writes it
    /// once the disk takes it, and the notice goes.
    @Test func aFailedWriteIsSaidAndRetried() async throws {
        let drafts = Drafts(store: store)
        let allow = try refuseWrites()
        defer { allow() }
        let saved = draft()
        drafts.keep(saved, photo: try photo())
        await drafts.flush()
        #expect(drafts.current == nil)
        #expect(drafts.saveFailed == saved.photoID)

        // Still failing: said again.
        drafts.retry()
        await drafts.flush()
        #expect(drafts.saveFailed == saved.photoID)

        allow()
        drafts.retry()
        #expect(drafts.saveFailed == nil)
        await drafts.flush()
        #expect(drafts.current == saved)
        #expect(try store.read() == saved)
        #expect(drafts.saveFailed == nil)
    }

    /// The next save after a failure writes the newest draft, and its landing clears the notice.
    @Test func theNextSaveAfterAFailureWritesTheNewest() async throws {
        let drafts = Drafts(store: store)
        let allow = try refuseWrites()
        defer { allow() }
        let id = UUID()
        drafts.keep(draft(id, title: "One"), photo: try photo())
        await drafts.flush()
        #expect(drafts.saveFailed == id)

        allow()
        drafts.keep(draft(id, title: "Two"), photo: try photo())
        await drafts.flush()
        #expect(try store.read()?.title == "Two")
        #expect(drafts.saveFailed == nil)
    }

    /// A write that fails behind a newer draft already queued doesn't come back over it.
    @Test func aFailedWriteNeverReturnsOverANewerDraft() async throws {
        let drafts = Drafts(store: store)
        let allow = try refuseWrites()
        defer { allow() }
        let id = UUID()
        drafts.keep(draft(id, title: "One"), photo: try photo())
        drafts.saveNow()
        drafts.keep(draft(id, title: "Two"), photo: try photo())
        drafts.saveNow()
        await drafts.flush()
        #expect(drafts.saveFailed == id)

        allow()
        drafts.retry()
        await drafts.flush()
        #expect(try store.read()?.title == "Two")
        // Nothing older is left waiting to be written over it.
        drafts.saveNow()
        await drafts.flush()
        #expect(try store.read()?.title == "Two")
        #expect(drafts.saveFailed == nil)
    }

    /// A draft dropped or discarded while its write was failing stays gone.
    @Test(arguments: [false, true])
    func aFailedWriteOfADraftLetGoStaysGone(discards: Bool) async throws {
        let drafts = Drafts(store: store)
        let allow = try refuseWrites()
        defer { allow() }
        let saved = draft()
        drafts.keep(saved, photo: try photo())
        drafts.saveNow()
        if discards { drafts.discard() } else { drafts.drop(photoID: saved.photoID) }
        await drafts.flush()
        #expect(drafts.saveFailed == nil)

        allow()
        await drafts.flush()
        #expect(drafts.current == nil)
        #expect(try store.read() == nil)
    }

    // MARK: Damage

    @Test(arguments: DraftStore.File.allCases)
    func aDamagedDraftIsNoDraftAndIsRemoved(file: DraftStore.File) throws {
        let store = store
        try store.write(draft(), photo: try photo())
        switch file {
        case .draft, .refinements: try Data("not json".utf8).write(to: store.url(file))
        case .source: try FileManager.default.removeItem(at: store.url(file))
        }
        let folder = store.url(.draft).deletingLastPathComponent()

        let drafts = Drafts(store: store)
        #expect(drafts.current == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path), "The damaged draft was kept")
    }

    /// A draft that can't be read just now (here: no permission, as a data protection error would
    /// leave it) is no damage: it is kept, and the next launch that can read it has it.
    @Test func aDraftThatCantBeReadNowIsKept() throws {
        let store = store
        let saved = draft()
        try store.write(saved, photo: try photo())
        let fm = FileManager.default
        let json = store.url(.draft).path
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: json)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: json) }

        #expect(Drafts(store: store).current == nil)
        #expect(fm.fileExists(atPath: json), "A draft that couldn't be read just now was removed")

        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: json)
        #expect(Drafts(store: store).current == saved)
    }

    @Test func aDraftWhosePhotoCantBeReadNowIsKeptWhenOpening() async throws {
        let store = store
        let saved = draft()
        try store.write(saved, photo: try photo())
        let fm = FileManager.default
        let source = store.url(.source).path
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: source)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: source) }

        let drafts = Drafts(store: store)
        #expect(await drafts.open() == nil)
        #expect(drafts.current == saved, "A draft that couldn't be opened just now was dropped")
        #expect(fm.fileExists(atPath: source), "A draft that couldn't be opened just now was removed")

        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: source)
        #expect(await drafts.open()?.draft == saved)
    }

    @Test func aPhotoThatDoesNotDecodeIsFoundWhenOpening() async throws {
        let store = store
        try store.write(draft(), photo: try photo())
        try Data("not a jpeg".utf8).write(to: store.url(.source))

        let drafts = Drafts(store: store)
        #expect(drafts.current != nil, "Only opening looks into the photo")
        #expect(await drafts.open() == nil)
        #expect(drafts.current == nil)
        #expect(try store.read() == nil)
    }

    @Test func staleStagingIsClearedAtLaunch() throws {
        let stale = root.appending(path: "Drafts/.staging/Current", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        _ = Drafts(store: store)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
    }

    // MARK: In the library

    /// The drafts folder beside the artworks is not an artwork, and a draft outlives the library
    /// reloading.
    @Test func theLibraryKeepsItsDraftBesideTheArtworks() async throws {
        func library() -> Library { Library(store: ArtworkStore(root: root)) }
        let first = library()
        let saved = draft()
        first.drafts.keep(saved, photo: try photo())
        await first.drafts.flush()
        let artwork = try await first.create(
            ArtworkDraft(title: "Stripes", template: Fixtures.stripes(), settings: GenerationSettings(colorCount: 12)))

        let second = library()
        #expect(second.artworks.map(\.id) == [artwork.id])
        #expect(second.drafts.current == saved)
    }

    // MARK: The create flow

    /// A flow has a draft once its photo is refined, with what the painter set.
    @Test func aFlowHasADraftOnlyOnceItIsRefined() async throws {
        let model = CreateModel()
        #expect(model.draft == nil)
        model.load(sample: try #require(Sample.named("red-fox")))
        try await waitUntil { model.isFinal }
        #expect(model.draft == nil, "A painting nobody refined has a draft")

        model.title = "Winter Fox"
        model.refine(refinements())
        let kept = try #require(model.draft)
        #expect(kept.title == "Winter Fox" && kept.defaultTitle == model.defaultTitle)
        #expect(kept.photoID == model.photoID && kept.sampleName == "red-fox")
        #expect(kept.settings == model.settings && kept.lines == model.lines)
        #expect(kept.refinements == refinements())

        model.refine(TemplateRefinements())
        #expect(model.draft == nil, "Refinements undone to nothing left a draft")
        model.load(sample: try #require(Sample.named("milkmaid")))
        #expect(model.photoID != kept.photoID)
        model.cancelAll()
    }

    /// Resuming a draft puts back its photo, title, settings (not the suggestion's) and
    /// refinements, and generates them.
    @Test func aFlowResumesWhereTheDraftLeftOff() async throws {
        let model = CreateModel()
        model.load(sample: try #require(Sample.named("red-fox")))
        try await waitUntil { model.isFinal }
        let suggested = model.settings
        model.detail = suggested.detail < 0.75 ? Double(suggested.detail) + 0.25 : Double(suggested.detail) - 0.25
        model.settingsChanged()
        model.title = "Winter Fox"
        model.refine(refinements())
        try await waitUntil { model.isFinal }
        let saved = try #require(model.draft)
        let source = try #require(model.source)
        let jpeg = try #require(ImageCodec.jpegData(source.preview, quality: 0.88))

        let resumed = CreateModel()
        resumed.load(draft: saved, photo: jpeg)
        #expect(resumed.draft == nil, "The draft was offered before its settings were put back")
        try await waitUntil { resumed.isFinal }
        #expect(resumed.draft == saved)
        #expect(resumed.photoID == saved.photoID && resumed.source?.sampleName == "red-fox")
        #expect(resumed.refinements == saved.refinements && resumed.settings == saved.settings)
        #expect(resumed.preview?.refinements == saved.refinements && resumed.preview?.settings == saved.settings)
        #expect(resumed.decision != nil && resumed.settingsOrigin == .custom)

        let made = try await resumed.makeDraft()
        #expect(made.title == "Winter Fox" && made.refinements == saved.refinements && made.settings == saved.settings)
        #expect(made.sampleName == "red-fox")
    }

    /// A draft keeps the suggestion its flow showed, and the resumed flow's chip, detents and Reset
    /// to Suggested go by it, not by a suggestion made again from the draft's JPEG (the Mac's
    /// interruptions round: a draft nobody adjusted came back "Custom"). A draft before it falls
    /// back on the suggestion made now.
    @Test func aResumedDraftKeepsTheSuggestionItWasMadeUnder() async throws {
        let model = CreateModel()
        model.load(sample: try #require(Sample.named("red-fox")))
        try await waitUntil { model.isFinal }
        #expect(model.suggested != nil && model.settingsOrigin == .suggested)
        model.refine(refinements())
        try await waitUntil { model.isFinal }
        let saved = try #require(model.draft)
        #expect(saved.suggested == model.suggested)
        let preview = try #require(model.source?.preview)
        let jpeg = try #require(ImageCodec.jpegData(preview, quality: 0.88))
        model.cancelAll()

        // Settings the suggestion made now won't pick, recorded as the draft's suggestion.
        var unadjusted = saved
        unadjusted.settings.detail = saved.settings.detail < 0.75 ? saved.settings.detail + 0.25 : saved.settings.detail - 0.25
        unadjusted.suggested = unadjusted.settings
        let resumed = CreateModel()
        resumed.load(draft: unadjusted, photo: jpeg)
        try await waitUntil { resumed.isFinal }
        #expect(resumed.decision != nil && resumed.settings == unadjusted.settings)
        #expect(resumed.suggested == unadjusted.settings && resumed.settingsOrigin == .suggested)
        // Its edits carried onto the canvas this Detail makes (painting-company row 278): scaled,
        // the pin's canvas with them; the rest of the draft as recorded.
        let shown = try #require(resumed.preview?.template)
        #expect(shown.width != saved.refinements.pin?.width, "this Detail left the canvas as it was")
        var carried = unadjusted
        carried.refinements = unadjusted.refinements.rebased(onto: shown, colorCount: unadjusted.settings.colorCount).refinements
        #expect(resumed.draft == carried)
        #expect(resumed.draft?.refinements.pin?.width == shown.width)
        resumed.detail = Double(saved.settings.detail)
        resumed.settingsChanged()
        #expect(resumed.settingsOrigin == .custom)
        resumed.resetToSuggested()
        #expect(resumed.settings == unadjusted.settings && resumed.settingsOrigin == .suggested)
        resumed.cancelAll()

        var older = unadjusted
        older.suggested = nil
        let fallback = CreateModel()
        fallback.load(draft: older, photo: jpeg)
        try await waitUntil { fallback.isFinal }
        let decision = try #require(fallback.decision)
        #expect(fallback.suggested == fallback.mixed(decision.settings))
        #expect(fallback.settingsOrigin == (fallback.settings == fallback.suggested ? .suggested : .custom))
        fallback.cancelAll()
    }

    /// A blank start is a refinement of its own: the flow keeps a draft of it before any edit, and
    /// the draft resumes blank, the photo as one area.
    @Test func aBlankStartIsKeptAndResumesBlank() async throws {
        let model = CreateModel()
        model.load(sample: try #require(Sample.named("red-fox")))
        try await waitUntil { model.isFinal }
        #expect(!model.isBlankStart)
        model.start(from: .blank)
        try await waitUntil { model.refinements.start == .blank && model.isFinal }
        #expect(model.isBlankStart, "Blank's base is the photo as one area: no sliders")
        let saved = try #require(model.draft, "A blank start left no draft")
        #expect(saved.refinements.start == .blank && saved.refinements.edits.isEmpty)

        let store = store
        try store.write(saved, photo: try #require(model.source?.preview))
        let stored = try store.read()
        let read = try #require(stored)
        #expect(read == saved)

        let resumed = CreateModel()
        resumed.load(draft: read, photo: try store.photoData())
        try await waitUntil { resumed.isFinal }
        #expect(resumed.refinements.start == .blank && resumed.draft == read)
        #expect(resumed.preview?.template.regions.count == 1)
        model.cancelAll()
        resumed.cancelAll()
    }

    /// A draft keeps the trail its edits made once they are laid on the base of the settings now
    /// (not while a slider's new base is being made), and resuming its settings shows that base
    /// with nothing made or laid again: a kept template marked as the base alone is what shows.
    /// A kept trail of other edits is not taken up: the draft's are laid on the kept base.
    @Test func aDraftsKeptTrailIsShownWithoutLayingItsEdits() async throws {
        let model = CreateModel()
        model.load(sample: try #require(Sample.named("red-fox")))
        try await waitUntil { model.isFinal }
        let template = try #require(model.preview?.template)
        let w = Float(template.width), h = Float(template.height)
        let serial = model.edit(.draw(points: [SIMD2(0.42 * w, 0.5 * h), SIMD2(0.5 * w, 0.46 * h), SIMD2(0.58 * w, 0.5 * h)]))
        try await waitUntil { model.settledEdits >= serial && model.isFinal }
        let saved = try #require(model.draft)
        let kept = try #require(model.keptTrail)
        #expect(kept.edits == saved.refinements.edits && kept.template == model.preview?.template)

        // A slider moved: the old base's trail is not the draft's until the new one is laid.
        model.colorCount += 2
        model.settingsChanged()
        #expect(model.keptTrail == nil)
        model.colorCount -= 2
        model.settingsChanged()
        try await waitUntil { model.isFinal && model.keptTrail != nil }

        let store = store
        let marked = EditTrail.Kept(base: kept.base, edits: kept.edits, made: kept.made, template: kept.base)
        try store.write(saved, photo: try #require(model.source?.preview), kept: marked)
        let read = try #require(try store.read())
        let resumed = CreateModel()
        resumed.load(draft: read, photo: try store.photoData(), kept: store.kept(refinements: read.refinements))
        try await waitUntil { resumed.isFinal }
        #expect(resumed.preview?.template == kept.base, "The kept trail wasn't taken up")
        // Back from another slider position, the draft's settings lay its edits on the kept base,
        // not on one made from the draft's JPEG of the photo.
        resumed.colorCount += 2
        resumed.settingsChanged()
        try await waitUntil { resumed.isFinal && resumed.preview?.template != kept.base }
        resumed.colorCount -= 2
        resumed.settingsChanged()
        try await waitUntil { resumed.isFinal && resumed.preview?.template == kept.template }

        let other = EditTrail.Kept(base: kept.base, edits: [], made: [], template: kept.base)
        let relaid = CreateModel()
        relaid.load(draft: read, photo: try store.photoData(), kept: other)
        try await waitUntil { relaid.isFinal }
        #expect(relaid.preview?.template == kept.template, "A trail of other edits was taken up")
        model.cancelAll()
        resumed.cancelAll()
        relaid.cancelAll()
    }

    /// The edits a draft keeps are laid again on resuming it, in order, as the editor lays them:
    /// the template shown is the editor's result on the template the generator makes, which
    /// clearing the edits shows.
    @Test func resumingADraftLaysItsEditsAgain() async throws {
        let model = CreateModel()
        model.load(sample: try #require(Sample.named("red-fox")))
        try await waitUntil { model.isFinal }
        let template = try #require(model.preview?.template)
        let w = Float(template.width), h = Float(template.height)
        let drawn = TemplateEditor.Edit.draw(points: [SIMD2(0.42 * w, 0.5 * h), SIMD2(0.5 * w, 0.46 * h), SIMD2(0.58 * w, 0.5 * h)])
        let serial = model.edit(drawn)
        try await waitUntil { model.settledEdits >= serial && model.isFinal }
        let edit = TemplateEditor.painted(drawn, on: template, photo: try #require(model.source?.image))
        let saved = try #require(model.draft)
        #expect(saved.refinements.edits == [edit])

        let store = store
        let photo = try #require(model.source?.preview)
        try store.write(saved, photo: photo)
        let stored = try store.read()
        let read = try #require(stored)
        #expect(read == saved && read.refinements.edits == [edit])

        let resumed = CreateModel()
        resumed.load(draft: read, photo: try store.photoData())
        try await waitUntil { resumed.isFinal }
        #expect(resumed.refinements.edits == [edit] && resumed.draft == read)
        let laid = try #require(resumed.preview?.template)
        resumed.refine(TemplateRefinements())
        try await waitUntil { resumed.refinements.isEmpty && resumed.isFinal }
        let base = try #require(resumed.preview?.template)
        #expect(laid != base)
        #expect(try TemplateEditor.apply(edit, to: base).template == laid)
        model.cancelAll()
        resumed.cancelAll()
    }
}
