import CoreGraphics
import Foundation
import PaintCore
import Testing
@testable import PaintByNumber

/// Paint Now (painting-company row 239): the Paint page's Tonight's Picture, the painting's ✎
/// Change saving its new template with the painted areas kept, and its length chip's re-cut.
@MainActor
struct PaintNowTests {
    let root = Fixtures.temporaryDirectory()

    private func makeLibrary() -> Library { Library(store: ArtworkStore(root: root)) }

    private func photo() throws -> CGImage {
        try #require(TemplateRasterizer.image(Fixtures.stripes(), style: .painting, maxPixelSize: 120))
    }

    /// The stripes, painted where asked, with settings the drawing tools' model makes again exactly.
    private func draft(painted: [Int] = [], photo: CGImage? = nil) -> ArtworkDraft {
        var progress = PaintProgress(regionCount: 3)
        for region in painted { _ = progress.paint(region) }
        return ArtworkDraft(
            title: "Stripes", template: Fixtures.stripes(), settings: GenerationSettings(colorCount: 12).normalized,
            settingsOrigin: .suggested, paintingLength: .quick, photo: photo, progress: painted.isEmpty ? nil : progress)
    }

    @Test func tonightsPictureIsOneLibraryPaintingADay() throws {
        let paintings = Sample.all(of: .painting)
        try #require(paintings.count > 1)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 7)))
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 23)))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: morning))
        let today = try #require(Sample.tonight(on: morning, calendar: calendar))
        #expect(paintings.contains(today))
        #expect(Sample.tonight(on: night, calendar: calendar) == today, "Tonight's Picture changed within the day")
        #expect(Sample.tonight(on: tomorrow, calendar: calendar) != today, "Tonight's Picture stayed the next day")
        // Every painting comes round.
        let days = (0..<paintings.count).compactMap { calendar.date(byAdding: .day, value: $0, to: morning) }
        #expect(Set(days.compactMap { Sample.tonight(on: $0, calendar: calendar)?.id }) == Set(paintings.map(\.id)))
    }

    /// The gallery's Tonight's Picture and the nights after it (painting-company row 317):
    /// tonight's first, then the next nights' in turn, skipping what the gallery holds.
    @Test func theGalleryOffersTheNightsItDoesNotHold() throws {
        let paintings = Sample.all(of: .painting)
        try #require(paintings.count > 4)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 20)))
        let next = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let tonight = try #require(Sample.tonight(on: day, calendar: calendar))
        let nights = Sample.nights(from: day, count: 3, calendar: calendar)
        #expect(nights.count == 3)
        #expect(nights.first == tonight)
        #expect(nights[1] == Sample.tonight(on: next, calendar: calendar))
        let held = Sample.nights(from: day, count: 3, excluding: [tonight.id], calendar: calendar)
        #expect(held == Array(Sample.nights(from: day, count: 4, calendar: calendar).dropFirst()))
        #expect(Sample.nights(from: day, count: paintings.count + 5, calendar: calendar).count == paintings.count)
        #expect(Sample.nights(from: day, count: 5, excluding: Set(paintings.map(\.id)), calendar: calendar).isEmpty)
    }

    /// ✎ Change's Done: the new template and refinements replace the painting's, and the painted
    /// areas are carried onto it.
    @Test func adoptingAChangeKeepsThePaintedAreas() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0, 2], photo: try photo()))
        var refinements = TemplateRefinements()
        refinements.edits = [.draw(points: [SIMD2(5, 5), SIMD2(30, 30)])]
        var changed = draft()
        changed.refinements = refinements

        let document = try await library.adopt(changed, into: artwork.id)
        #expect(document.progress.painted == [true, false, true])
        #expect(document.notice == nil)
        #expect(try library.store.readRefinements(artwork.id) == refinements)
        #expect(library.artwork(with: artwork.id)?.paintedCount == 2)
        let reopened = try await library.loadForPainting(artwork.id)
        #expect(reopened.progress.painted == [true, false, true])

        // Every edit undone: no refinements left on disk.
        _ = try await library.adopt(draft(), into: artwork.id)
        #expect(!FileManager.default.fileExists(atPath: library.store.url(.refinements, of: artwork.id).path))
    }

    @Test func changeOpensOnThePaintingsPhotoAndRefinements() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(photo: try photo()))
        let inputs = try await library.changeInputs(for: artwork.id)
        #expect(!inputs.photo.isEmpty)
        #expect(inputs.refinements.isEmpty)

        // Refinements from a newer editor may hold edits this one couldn't read: Done would write
        // them away, so ✎ Change doesn't open on them.
        try Data(#"{"editorVersion": 9999, "edits": []}"#.utf8).write(to: library.store.url(.refinements, of: artwork.id))
        await #expect(throws: Library.OpenError.needsNewerApp) {
            _ = try await library.changeInputs(for: artwork.id)
        }

        let bare = try await library.create(draft())
        await #expect(throws: ArtworkFactory.FactoryError.sourceUnavailable) {
            _ = try await library.changeInputs(for: bare.id)
        }
    }

    /// ✎ Change's edits not yet kept by Done stay on disk, so iOS ending the app loses none: the
    /// next ✎ Change opens on them, and a new template for the painting lets them go.
    @Test func changeKeepsUnsavedEdits() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(photo: try photo()))
        #expect(try await library.changeInputs(for: artwork.id).unsaved == nil)

        var edited = TemplateRefinements()
        edited.start = .blank
        library.keepChange(edited, for: artwork.id)
        await library.flush()
        #expect(try await library.changeInputs(for: artwork.id).unsaved == edited)

        library.keepChange(nil, for: artwork.id)
        await library.flush()
        #expect(try await library.changeInputs(for: artwork.id).unsaved == nil)

        library.keepChange(edited, for: artwork.id)
        await library.flush()
        _ = try await library.regenerate(artwork: artwork.id, settings: GenerationSettings(colorCount: 6, detail: 0).normalized)
        #expect(!FileManager.default.fileExists(atPath: library.store.url(.change, of: artwork.id).path))
        // Each kept on the diary a tester's feedback carries (`Breadcrumbs`).
        let diary = String(decoding: try #require(Breadcrumbs.read()), as: UTF8.self)
        #expect(diary.contains("change kept \(artwork.id.uuidString), edits: 0"))
        #expect(diary.contains("change kept \(artwork.id.uuidString), edits: -1"))
    }

    /// ✎ Change's edits are never deleted: each save leaves a copy among the vault's last saves,
    /// a half-written `change.json` opens on the newest of them, and Cancel and a remade painting
    /// move the edits waiting into the vault, which the remake carries over.
    @Test func changeVaultLosesNothing() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(photo: try photo()))
        let store = library.store
        var edited = TemplateRefinements()
        edited.start = .blank
        for _ in 0..<10 { library.keepChange(edited, for: artwork.id) }
        await library.flush()
        #expect(store.vaulted(artwork.id, kind: ArtworkStore.Vault.save).count == ArtworkStore.Vault.keeps[ArtworkStore.Vault.save])

        try Data("{\"edits\": [".utf8).write(to: store.url(.change, of: artwork.id))
        #expect(try await library.changeInputs(for: artwork.id).unsaved == edited)

        library.keepChange(nil, for: artwork.id)
        await library.flush()
        #expect(try await library.changeInputs(for: artwork.id).unsaved == nil)
        #expect(store.vaulted(artwork.id, kind: ArtworkStore.Vault.letGo).count == 1)
        // Saves from before edits were let go are never brought back.
        try Data("{".utf8).write(to: store.url(.change, of: artwork.id))
        #expect(try await library.changeInputs(for: artwork.id).unsaved == nil)
        library.keepChange(nil, for: artwork.id)
        await library.flush()

        // A clock set back still writes after the newest, never pruned at once.
        let vault = store.directory(for: artwork.id).appending(path: ArtworkStore.Vault.folder)
        try Data("{}".utf8).write(to: vault.appending(path: "save-500000000000000.json"))
        var later = edited
        later.start = .generated
        library.keepChange(later, for: artwork.id)
        await library.flush()
        let newest = try #require(store.vaulted(artwork.id, kind: ArtworkStore.Vault.save).last)
        #expect(try JSONDecoder().decode(TemplateRefinements.self, from: Data(contentsOf: newest)) == later)

        library.keepChange(edited, for: artwork.id)
        await library.flush()
        _ = try await library.regenerate(artwork: artwork.id, settings: GenerationSettings(colorCount: 6, detail: 0).normalized)
        #expect(!FileManager.default.fileExists(atPath: store.url(.change, of: artwork.id).path))
        let letGo = store.vaulted(artwork.id, kind: ArtworkStore.Vault.letGo)
        #expect(letGo.count == 3)
        let kept = try JSONDecoder().decode(TemplateRefinements.self, from: Data(contentsOf: try #require(letGo.last)))
        #expect(kept == edited)
        #expect(store.vaulted(artwork.id, kind: ArtworkStore.Vault.save).count == ArtworkStore.Vault.keeps[ArtworkStore.Vault.save])
        // The painting still opens as ever beside its vault.
        _ = try await library.loadForPainting(artwork.id)
    }

    /// An unedited painting opens in the drawing tools as it stands: its template is the base,
    /// nothing made again.
    @Test func changeOpensOnTheTemplateAsItStands() async throws {
        let library = makeLibrary()
        let created = try await library.create(draft(photo: try photo()))
        // A template the generator made, as a painting's is (the stripes fixture's numbers are
        // smaller than Debug builds' preview check allows).
        let made = try await library.regenerate(artwork: created.id, settings: GenerationSettings(colorCount: 6, detail: 0).normalized)
        let artwork = try #require(library.artwork(with: created.id))
        let inputs = try await library.changeInputs(for: artwork.id)
        let model = CreateModel(previewStyle: .painting)
        model.load(artwork: artwork, photo: inputs.photo, template: made.template, refinements: inputs.refinements)
        await model.settled()
        #expect(model.canRefine)
        #expect(model.preview?.template == made.template)
        #expect(model.settings == artwork.settings)
        let draft = try await model.makeDraft()
        #expect(draft.template == made.template)
    }

    /// ✎ Change's Done tapped as a stroke ends: the edit, still being laid, is in the
    /// refinements once the queue has had its turn (`editsLaid`), so Done keeps it rather than
    /// taking the tools for unchanged. And edits it left unsaved (iOS ended the app) on a painting
    /// with no saved edits come back laid on the painting's own template, not on a base made
    /// again from its photo, which can come out another; Refine says they are back.
    @Test func changeKeepsAnEditStillBeingLaidAndBringsItBackOnThePainting() async throws {
        let library = makeLibrary()
        let created = try await library.create(draft(photo: try photo()))
        let made = try await library.regenerate(artwork: created.id, settings: GenerationSettings(colorCount: 6, detail: 0).normalized)
        let artwork = try #require(library.artwork(with: created.id))
        let inputs = try await library.changeInputs(for: artwork.id)
        #expect(inputs.refinements.edits.isEmpty)
        // A template the photo no longer makes exactly (as `source.jpg` may not).
        let painting = made.template.mirrored()
        let model = CreateModel(previewStyle: .painting)
        model.load(artwork: artwork, photo: inputs.photo, template: painting, refinements: inputs.refinements, saved: inputs.refinements)
        await model.settled()
        #expect(model.preview?.template == painting)
        model.beginRefining()
        let opened = model.refinements
        let w = Float(painting.width), h = Float(painting.height)
        let box = TemplateEditor.Edit.draw(
            points: [SIMD2(0.3 * w, 0.3 * h), SIMD2(0.7 * w, 0.3 * h), SIMD2(0.7 * w, 0.7 * h), SIMD2(0.3 * w, 0.7 * h)], closed: true)
        let serial = model.edit(box)
        // Done comes as the stroke ends: the edit isn't in the refinements yet.
        #expect(model.refinements == opened)
        await model.editsLaid()
        #expect(model.settledEdits >= serial)
        #expect(model.refinements.edits.count == 1 && model.refinements != opened)
        let changed = try #require(model.preview?.template)
        #expect(changed != painting)
        let draft = try await model.makeDraft()
        #expect(draft.refinements == model.refinements && draft.template == changed)
        model.cancelAll()

        let again = CreateModel(previewStyle: .painting)
        again.load(artwork: artwork, photo: inputs.photo, template: painting, refinements: model.refinements, saved: inputs.refinements)
        again.opensOnUnsavedEdits = true
        await again.settled()
        #expect(again.keptTrail?.base == painting)
        #expect(again.preview?.template == changed)
        again.beginRefining()
        await again.editsLaid()
        #expect(again.note?.kind == .restored)
        again.cancelAll()
    }

    /// ✎ Change's Done keeps the trail its edits were laid on beside the painting, so the next ✎
    /// Change opens on the painting's own base and template with nothing made or laid again (a
    /// base made again from the photo can come out another); a template made any other way
    /// leaves it behind, and the edits are laid again.
    @Test func doneKeepsTheTrailForTheNextChange() async throws {
        let library = makeLibrary()
        let created = try await library.create(draft(photo: try photo()))
        let made = try await library.regenerate(artwork: created.id, settings: GenerationSettings(colorCount: 6, detail: 0).normalized)
        let artwork = try #require(library.artwork(with: created.id))
        var inputs = try await library.changeInputs(for: artwork.id)
        #expect(inputs.trail == nil)
        // A template the photo no longer makes exactly (as `source.jpg` may not).
        let painting = made.template.mirrored()
        let model = CreateModel(previewStyle: .painting)
        model.load(artwork: artwork, photo: inputs.photo, template: painting, refinements: inputs.refinements, saved: inputs.refinements)
        await model.settled()
        model.beginRefining()
        let w = Float(painting.width), h = Float(painting.height)
        model.edit(.draw(
            points: [SIMD2(0.3 * w, 0.3 * h), SIMD2(0.7 * w, 0.3 * h), SIMD2(0.7 * w, 0.7 * h), SIMD2(0.3 * w, 0.7 * h)], closed: true))
        await model.editsLaid()
        let draft = try await model.makeDraft()
        #expect(draft.trail?.base == painting && draft.trail?.template == draft.template && draft.trail?.made == [true])
        let document = try await library.adopt(draft, into: artwork.id)
        model.cancelAll()

        inputs = try await library.changeInputs(for: artwork.id)
        let trail = try #require(inputs.trail)
        #expect(trail.base == painting && trail.made == [true])
        let adopted = try #require(library.artwork(with: artwork.id))
        let again = CreateModel(previewStyle: .painting)
        again.load(
            artwork: adopted, photo: inputs.photo, template: document.template, refinements: inputs.refinements,
            saved: inputs.refinements, trail: inputs.trail)
        await again.settled()
        #expect(again.keptTrail?.base == painting)
        #expect(again.preview?.template == document.template)
        again.cancelAll()

        // Made again, the painting has no trail: its template is another's.
        _ = try await library.regenerate(artwork: artwork.id, settings: adopted.settings)
        #expect(try await library.changeInputs(for: artwork.id).trail == nil)
    }

    /// Try Painting in a painting's ✎ Change names the paints as that painting does, a received
    /// one by its sender's seed at its recorded vocabulary (painting-company row 269); in a create
    /// flow, as the painting Start will make.
    @Test func changeNamesPaintsAsThePaintingDoes() async throws {
        let library = makeLibrary()
        let created = try await library.create(draft(photo: try photo()))
        let made = try await library.regenerate(artwork: created.id, settings: GenerationSettings(colorCount: 6, detail: 0).normalized)
        var artwork = try #require(library.artwork(with: created.id))
        let inputs = try await library.changeInputs(for: artwork.id)
        artwork.sentNicknameSeed = 0x9E37_79B9_7F4A_7C15
        artwork.nicknameVersion = 1
        let model = CreateModel(previewStyle: .painting)
        #expect(model.paintNames == SharedPainting.Nicknames(
            seed: ColorNickname.seed(for: model.paintingID), version: ColorNickname.currentVersion))
        model.load(artwork: artwork, photo: inputs.photo, template: made.template, refinements: inputs.refinements)
        await model.settled()
        #expect(model.paintNames == SharedPainting.Nicknames(seed: 0x9E37_79B9_7F4A_7C15, version: 1))
    }

    /// The length chip's re-cut records the length it was cut for.
    @Test func recuttingRecordsTheLength() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(photo: try photo()))
        let document = try await library.recut(artwork: artwork.id, length: .detailed)
        #expect(document.notice == nil)
        #expect(document.progress.paintedCount == 0)
        let recut = try #require(library.artwork(with: artwork.id))
        #expect(recut.paintingLength == PaintingLength.detailed.rawValue)
        #expect(recut.regionCount == document.template.regions.count)
        #expect(recut.settings.lineArt == artwork.settings.lineArt)
    }

    /// Back to a length the painting had: that very cut, not one made again (the Mac's QA, 347
    /// areas then 344), the length recorded and nothing painted.
    @Test func aCutPutBackIsTheSameTemplate() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(photo: try photo()))
        let first = try await library.loadForPainting(artwork.id).template
        _ = try await library.recut(artwork: artwork.id, length: .detailed)
        let back = try await library.restoreCut(
            artwork: artwork.id, length: .relaxed, template: first, settings: artwork.settings)
        #expect(back.template == first)
        #expect(try library.store.readTemplate(artwork.id) == first)
        let restored = try #require(library.artwork(with: artwork.id))
        #expect(restored.paintingLength == PaintingLength.relaxed.rawValue)
        #expect(restored.settings == artwork.settings && restored.regionCount == first.regions.count)
        #expect(back.progress.paintedCount == 0)
    }

    /// A painting made over in place (✎ Change's Done, a re-cut) keeps the paint in hand: the same
    /// paint while it has areas left, else the nearest one that has; none when all are done.
    @Test func thePaintInHandStaysInHand() {
        let palette: [SIMD3<Float>] = [SIMD3(0.9, 0, 0), SIMD3(0.5, 0.1, 0), SIMD3(0.52, 0.1, 0.01), SIMD3(0.2, -0.1, 0.1)]
        let open = [true, true, true, true]
        #expect(ArtworkPaintingView.keptColor(palette[2], palette: palette, open: open) == 2)
        #expect(ArtworkPaintingView.keptColor(palette[2], palette: palette, open: [true, true, false, true]) == 1)
        #expect(ArtworkPaintingView.keptColor(SIMD3(0.21, -0.1, 0.1), palette: palette, open: open) == 3)
        #expect(ArtworkPaintingView.keptColor(palette[0], palette: palette, open: [false, false, false, false]) == nil)
    }

    /// The menu's time for the cut on screen and the cuts made while open is the chip's estimate;
    /// a length not cut yet shows the band it aims for.
    @Test func theLengthMenuSaysWhatTheChipSays() {
        let chip = PaintingTimeText.approximate(PaintingTime.estimate(regionCount: 406))
        #expect(LengthChip.rowTime(of: .relaxed, chosen: .relaxed, regionCount: 406, cutAreas: [:]) == chip)
        let quick = PaintingTimeText.approximate(PaintingTime.estimate(regionCount: 150))
        #expect(LengthChip.rowTime(of: .quick, chosen: .relaxed, regionCount: 406, cutAreas: [.quick: 150]) == quick)
        #expect(LengthChip.rowTime(of: .detailed, chosen: .relaxed, regionCount: 406, cutAreas: [.quick: 150])
            == LengthChip.band(of: .detailed))
    }

    /// A length not cut yet offers its band where the cuts made agree with it, and narrows it
    /// where they don't (the Mac's re-check, November 10: a five-area photo's Quick offered
    /// "8 min – 25 min" and came out ~5 min, Detailed "40 min – 2 hr" beside Relaxed's ~5 min).
    @Test func aLengthNotCutYetPromisesNoTimeTheCutsRuleOut() {
        let minute = 60.0
        // A five-area photo cut Relaxed: Quick can be no longer, Detailed may be as short.
        let tiny = [PaintingLength.relaxed: PaintingTime.estimate(regionCount: 5)]
        #expect(LengthChip.expectedTimes(of: .quick, known: tiny) == tiny[.relaxed]!...tiny[.relaxed]!)
        #expect(LengthChip.expectedTimes(of: .detailed, known: tiny) == tiny[.relaxed]!...(120 * minute))
        #expect(LengthChip.rowTime(of: .quick, chosen: .relaxed, regionCount: 5, cutAreas: [:])
            == PaintingTimeText.approximate(PaintingTime.estimate(regionCount: 5)))
        // A cut inside its band: the next length's band holds, from that cut up.
        #expect(LengthChip.expectedTimes(of: .detailed, known: [.relaxed: 25 * minute]) == (40 * minute)...(120 * minute))
        #expect(LengthChip.expectedTimes(of: .quick, known: [.relaxed: 21 * minute]) == (8 * minute)...(21 * minute))
        #expect(LengthChip.expectedTimes(of: .relaxed, known: [.quick: 24 * minute, .detailed: 45 * minute])
            == (24 * minute)...(45 * minute))
        #expect(LengthChip.expectedTimes(of: .relaxed, known: [:]) == PaintingLength.relaxed.timeBand)
    }
}
