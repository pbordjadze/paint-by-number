import AVFoundation
import CoreGraphics
import Foundation
import PaintCore
import Testing
@testable import PaintByNumber

@MainActor
struct LibraryTests {
    let root = Fixtures.temporaryDirectory()
    let faults = WriteFaults()

    private func makeLibrary() -> Library { Library(store: ArtworkStore(root: root, writeFaults: faults)) }

    private func draft(title: String = "Stripes", painted: [Int] = [], photo: CGImage? = nil) -> ArtworkDraft {
        var progress = PaintProgress(regionCount: 3)
        for region in painted { progress.paint(region) }
        return ArtworkDraft(
            title: title, template: Fixtures.stripes(), settings: GenerationSettings(colorCount: 12),
            photo: photo, sampleName: nil, progress: painted.isEmpty ? nil : progress)
    }

    @Test func createsAndReloads() async throws {
        let library = makeLibrary()
        let photo = try #require(TemplateRasterizer.image(Fixtures.stripes(), style: .painting, maxPixelSize: 300))
        let artwork = try await library.create(draft(photo: photo))
        #expect(library.artworks.map(\.id) == [artwork.id])
        #expect(artwork.regionCount == 3 && artwork.colorCount == 3)
        #expect(artwork.width == 60 && artwork.height == 40)
        // Every file but the refinements, which only a refined painting has, and the folded base,
        // which only a page from scratch that folded its first edits has.
        for file in ArtworkStore.File.allCases where file != .refinements && file != .change && file != .base {
            #expect(FileManager.default.fileExists(atPath: library.store.url(file, of: artwork.id).path), "\(file.rawValue)")
        }
        #expect(!FileManager.default.fileExists(atPath: library.store.url(.refinements, of: artwork.id).path))

        let reloaded = makeLibrary()
        #expect(reloaded.artworks == [artwork])
        let document = try await reloaded.loadForPainting(artwork.id)
        #expect(document.template == Fixtures.stripes())
        #expect(document.progress.paintedCount == 0)
        #expect(reloaded.store.source(artwork.id)?.width == 300)
    }

    /// A painting under the name the app gave it (a date, a subject) is made distinct from the
    /// paintings' names and isn't named until the painter names it; renamed, or kept as it was
    /// through Name Your Painting's Save, it is named for good, after a relaunch too (the critic's
    /// round on item 4: the button must not come back). A `meta.json` before the flag is named.
    @Test func unnamedPaintingsAreDistinctUntilNamed() async throws {
        let library = makeLibrary()
        let typed = try await library.create(draft(title: "November 9"))
        #expect(typed.isNamed && typed.titled == nil)
        var given = draft(title: "November 9")
        given.isNamed = false
        let first = try await library.create(given)
        #expect(first.title == "November 9, No. 2" && !first.isNamed)
        given.id = UUID()
        let second = try await library.create(given)
        #expect(second.title == "November 9, No. 3" && !second.isNamed)
        #expect(makeLibrary().artwork(with: first.id)?.isNamed == false)

        library.rename(first.id, to: "Sunday Walk")
        #expect(library.artwork(with: first.id)?.title == "Sunday Walk")
        #expect(library.artwork(with: first.id)?.isNamed == true)
        // Saved under the name it was given: that name is its own now.
        library.rename(second.id, to: "November 9, No. 3")
        #expect(library.artwork(with: second.id)?.isNamed == true)
        await library.flush()
        let relaunched = makeLibrary()
        #expect(relaunched.artwork(with: first.id)?.isNamed == true)
        #expect(relaunched.artwork(with: second.id)?.isNamed == true)
        #expect(relaunched.artwork(with: second.id)?.title == "November 9, No. 3")

        // An older app's meta.json has no flag: named, never asked.
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: library.store.url(.meta, of: first.id))) as? [String: Any]
        json?["titled"] = nil
        try JSONSerialization.data(withJSONObject: json ?? [:]).write(to: library.store.url(.meta, of: first.id))
        #expect(makeLibrary().artwork(with: first.id)?.isNamed == true)
    }

    /// A refined painting keeps its refinements beside it, through a regeneration too, which
    /// reads them again.
    @Test func refinementsAreKeptWithThePainting() async throws {
        let library = makeLibrary()
        var refinements = TemplateRefinements()
        refinements.strokes = [TemplateRefinements.Stroke(kind: .more, radius: 0.1, points: [SIMD2(0.3, 0.3)])]
        refinements.addedText = [TemplateRefinements.textLine(from: SIMD2(0.1, 0.1), to: SIMD2(0.4, 0.2))]
        let photo = try #require(TemplateRasterizer.image(Fixtures.stripes(), style: .painting, maxPixelSize: 300))
        var refined = draft(photo: photo)
        refined.refinements = refinements
        let artwork = try await library.create(refined)
        #expect(try library.store.readRefinements(artwork.id) == refinements)

        _ = try await library.regenerate(artwork: artwork.id, settings: GenerationSettings(colorCount: 6, detail: 0))
        #expect(try library.store.readRefinements(artwork.id) == refinements, "Regenerating lost the refinements")
        try Data("not json".utf8).write(to: library.store.url(.refinements, of: artwork.id))
        #expect(try library.store.readRefinements(artwork.id).isEmpty)
    }

    @Test func regeneratingWaitsForRefinementsThatCantBeReadNow() async throws {
        let library = makeLibrary()
        var refinements = TemplateRefinements()
        refinements.edits = [.draw(points: [SIMD2(20, 60), SIMD2(90, 56), SIMD2(160, 62)])]
        var refined = draft(photo: try stripesPhoto())
        refined.refinements = refinements
        let artwork = try await library.create(refined)
        let fm = FileManager.default
        let file = library.store.url(.refinements, of: artwork.id).path
        let template = try Data(contentsOf: library.store.url(.template, of: artwork.id))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file) }

        await #expect(throws: Library.OpenError.unreadable) {
            _ = try await library.regenerate(artwork: artwork.id, settings: GenerationSettings(colorCount: 6, detail: 0))
        }
        #expect(try Data(contentsOf: library.store.url(.template, of: artwork.id)) == template, "Regenerated without the edits")
    }

    /// A painting refined by hand regenerates the way it was made: the template from the photo and
    /// the settings, then the painter's edits laid on it in order, as the create flow showed them.
    @Test func regeneratingARefinedPaintingLaysItsEditsAgain() async throws {
        let library = makeLibrary()
        let settings = GenerationSettings(colorCount: 6, detail: 0)
        let edit = TemplateEditor.Edit.draw(points: [SIMD2(20, 60), SIMD2(90, 56), SIMD2(160, 62)])
        var refinements = TemplateRefinements()
        refinements.edits = [edit]
        var refined = draft(photo: try stripesPhoto())
        refined.refinements = refinements
        let artwork = try await library.create(refined)

        let document = try await library.regenerate(artwork: artwork.id, settings: settings)
        let photo = try ArtworkFactory.sourcePhoto(of: artwork, in: library.store)
        let base = try await ArtworkFactory.template(from: photo, settings: settings, progress: nil)
        #expect(base.lineArt != nil, "The coloring book has no drawing to edit")
        let expected = try ArtworkFactory.laying([edit], on: base)
        #expect(document.template == expected)
        #expect(document.template != base, "The edit wasn't laid")
        #expect(try library.store.readRefinements(artwork.id) == refinements)
    }

    /// A painting started blank regenerates the way it was made: the photo as one area on the
    /// canvas the generator would make of it, the painter's line laid on that, never on the
    /// generator's template; and the same each time.
    @Test func regeneratingABlankStartMakesTheSameTemplate() async throws {
        let library = makeLibrary()
        let settings = GenerationSettings(colorCount: 6, detail: 0)
        var refinements = TemplateRefinements()
        refinements.start = .blank
        var refined = draft(photo: try stripesPhoto())
        refined.refinements = refinements
        let artwork = try await library.create(refined)
        let photo = try ArtworkFactory.sourcePhoto(of: artwork, in: library.store)
        let size = settings.workingSize(sourceWidth: photo.width, sourceHeight: photo.height)
        let blank = try TemplateEditor.blank(width: size.width, height: size.height, photo: photo, colorSpace: photo.colorSpace)
        #expect(try ArtworkFactory.blank(from: photo, settings: settings) == blank)
        let edit = TemplateEditor.painted(
            .draw(points: [SIMD2(Float(size.width) / 2, -6), SIMD2(Float(size.width) / 2, Float(size.height) + 6)]),
            on: blank, photo: photo)
        // The line as Refine would have drawn it on that blank, its pieces in the photo's colors.
        refinements.edits = [edit]
        try JSONEncoder().encode(refinements).write(to: library.store.url(.refinements, of: artwork.id))

        let document = try await library.regenerate(artwork: artwork.id, settings: settings)
        #expect(document.template == (try ArtworkFactory.laying([edit], on: blank)))
        #expect(document.template.regions.count == 2, "The line didn't cut the blank in two")
        let again = try await library.regenerate(artwork: artwork.id, settings: settings)
        #expect(again.template == document.template)
        #expect(try library.store.readRefinements(artwork.id) == refinements)
    }

    @Test func savesProgressCompletionAndThumbnail() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        var progress = PaintProgress(regionCount: 3)
        progress.paint(1)
        library.saveProgress(progress, for: artwork.id)
        #expect(library.artwork(with: artwork.id)?.paintedCount == 1)
        await library.flush()

        let reloaded = makeLibrary()
        #expect(reloaded.artworks.first?.paintedCount == 1)
        let document = try await reloaded.loadForPainting(artwork.id)
        #expect(document.progress.isPainted(1) && !document.progress.isPainted(0))

        progress.paint(0)
        progress.paint(2)
        reloaded.saveProgress(progress, for: artwork.id)
        #expect(reloaded.finished.map(\.id) == [artwork.id])
        #expect(reloaded.inProgress.isEmpty)
        #expect(reloaded.artwork(with: artwork.id)?.completedAt != nil)

        await reloaded.refreshThumbnail(artwork.id, progress: progress)
        #expect(reloaded.artwork(with: artwork.id)?.thumbnailVersion == 2)
        await reloaded.flush()
        let thumbnail = try #require(reloaded.store.thumbnail(artwork.id))
        let pixels = PixelReader(thumbnail)
        #expect(pixels[pixels.width / 6, pixels.height / 2] == SIMD3(255, 0, 0))
        #expect(makeLibrary().artwork(with: artwork.id)?.thumbnailVersion == 2)
    }

    /// A painting the app ended in (a crash) kept its fills and never made the thumbnail that
    /// closing it makes: the next launch makes it, once (QA, November 6: "1% painted" beside a
    /// tile with no paint).
    @Test func aThumbnailBehindItsProgressIsMadeAgain() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        #expect(await library.refreshStaleThumbnails().isEmpty, "A new painting's thumbnail was made again")
        var progress = PaintProgress(regionCount: 3)
        for region in 0..<3 { progress.paint(region) }
        library.saveProgress(progress, for: artwork.id)
        await library.flush()
        // The thumbnail as the painting's opening left it, a minute before the fills.
        let thumbnailURL = library.store.url(.thumbnail, of: artwork.id)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-60)], ofItemAtPath: thumbnailURL.path)
        let before = PixelReader(try #require(library.store.thumbnail(artwork.id)))
        #expect(before[before.width / 6, before.height / 2] != SIMD3(255, 0, 0))

        let relaunched = makeLibrary()
        #expect(await relaunched.refreshStaleThumbnails() == [artwork.id])
        await relaunched.flush()
        #expect(relaunched.artwork(with: artwork.id)?.thumbnailVersion == 2)
        let pixels = PixelReader(try #require(relaunched.store.thumbnail(artwork.id)))
        #expect(pixels[pixels.width / 6, pixels.height / 2] == SIMD3(255, 0, 0))
        #expect(await makeLibrary().refreshStaleThumbnails().isEmpty, "The thumbnail was made again a second time")
    }

    /// A painting with no photo (one sent without it) opens with none to peek at, so the painting
    /// screen offers no Photo button that does nothing (QA, November 6).
    @Test func aPaintingWithoutAPhotoOpensWithoutOne() async throws {
        let library = makeLibrary()
        let bare = try await library.create(draft())
        #expect(try await library.loadForPainting(bare.id).hasPhoto == false)
        let photographed = try await library.create(draft(photo: try stripesPhoto()))
        #expect(try await library.loadForPainting(photographed.id).hasPhoto)
    }

    /// A painting drawn on a blank start opens saying so: its photo is the page it was drawn on,
    /// and the painting screen offers no tip about peeking at it (painting-company row 240).
    @Test func aPaintingDrawnOnABlankStartOpensSayingSo() async throws {
        let library = makeLibrary()
        var drawn = draft(photo: try stripesPhoto())
        drawn.refinements.start = .blank
        let page = try await library.create(drawn)
        #expect(try await library.loadForPainting(page.id).startsBlank)
        let photographed = try await library.create(draft(photo: try stripesPhoto()))
        #expect(try await library.loadForPainting(photographed.id).startsBlank == false)
    }

    /// A painting keeps the id its create flow chose (`CreateModel.paintingID`), which seeds its
    /// paints' nicknames, so Try Painting, before it exists, names them as it will (QA, November 7).
    @Test func aNewPaintingKeepsTheIdItsFlowChose() async throws {
        let library = makeLibrary()
        var chosen = draft()
        let id = UUID()
        chosen.id = id
        let artwork = try await library.create(chosen)
        #expect(artwork.id == id)
        #expect(makeLibrary().artwork(with: id) != nil)
        #expect(CreateModel(previewStyle: .painting).paintingID != CreateModel(previewStyle: .painting).paintingID)
    }

    @Test func exportsShareFiles() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(title: "Stripes: Blue/Red", painted: [2, 0, 1]))
        #expect(artwork.isComplete)

        let png = try await PaintingImageFile(store: library.store, artwork: artwork).export()
        #expect(png.lastPathComponent == "Stripes- Blue-Red.png")
        #expect(ImageCodec.image(at: png)?.width == ArtworkExporter.imagePixelSize)

        let movie = try await TimelapseRequest(title: artwork.title, source: .saved(store: library.store, artwork: artwork))
            .render(longSide: 320)
        #expect(movie.pathExtension == "mp4")
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 2)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        #expect(size.width == 320 && size.height == 212)
    }

    @Test func renamesAndRestarts() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0]))
        #expect(artwork.paintedCount == 1)
        library.rename(artwork.id, to: "  Sunset  ")
        #expect(library.artwork(with: artwork.id)?.title == "Sunset")
        library.rename(artwork.id, to: "   ")
        #expect(library.artwork(with: artwork.id)?.title == "Sunset")

        await library.restart(artwork.id)
        #expect(library.artwork(with: artwork.id)?.paintedCount == 0)
        await library.flush()

        let reloaded = makeLibrary()
        #expect(reloaded.artworks.map(\.title) == ["Sunset"])
        #expect(try await reloaded.loadForPainting(artwork.id).progress.paintedCount == 0)
    }

    @Test func deletionCanBeUndoneOrFinalized() async throws {
        let library = makeLibrary()
        let a = try await library.create(draft(title: "A"))
        let b = try await library.create(draft(title: "B"))

        library.delete(a.id)
        #expect(library.artwork(with: a.id) == nil)
        #expect(library.recentlyDeleted?.id == a.id)
        await library.flush()
        #expect(!library.store.exists(a.id))
        #expect(library.store.isInTrash(a.id))

        library.undoDelete()
        #expect(library.recentlyDeleted == nil)
        #expect(library.artwork(with: a.id) != nil)
        await library.flush()
        #expect(library.store.exists(a.id))

        library.delete(b.id)
        library.finalizeDeletion()
        await library.flush()
        #expect(!library.store.exists(b.id))
        #expect(!library.store.isInTrash(b.id))
        #expect(makeLibrary().artworks.map(\.id) == [a.id])
    }

    @Test func toleratesCorruptFiles() async throws {
        let library = makeLibrary()
        let good = try await library.create(draft(title: "Good"))
        let badTemplate = try await library.create(draft(title: "Bad template"))
        let badProgress = try await library.create(draft(title: "Bad progress", painted: [0, 1]))
        let store = library.store
        let fm = FileManager.default

        let badMeta = UUID()
        try fm.createDirectory(at: store.directory(for: badMeta), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: store.url(.meta, of: badMeta))
        try fm.createDirectory(at: store.directory(for: UUID()), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: store.root.appending(path: "notes.txt"))
        try fm.createDirectory(at: store.root.appending(path: ".staging/\(UUID().uuidString)"), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: store.url(.template, of: badTemplate.id))
        try Data("garbage".utf8).write(to: store.url(.progress, of: badProgress.id))

        let reloaded = makeLibrary()
        #expect(Set(reloaded.artworks.map(\.id)) == [good.id, badTemplate.id, badProgress.id])
        #expect(try fm.contentsOfDirectory(atPath: store.root.appending(path: ".staging").path).isEmpty)
        // Neither a stored photo nor a sample to regenerate from.
        await #expect(throws: Library.OpenError.damaged(canRegenerate: false)) {
            try await reloaded.loadForPainting(badTemplate.id)
        }

        // Unreadable progress: the painting opens fresh, says so once, and keeps its place.
        let modifiedAt = try #require(reloaded.artwork(with: badProgress.id)).modifiedAt
        let recovered = try await reloaded.loadForPainting(badProgress.id)
        #expect(recovered.notice == .progressReset)
        #expect(recovered.progress == PaintProgress(regionCount: 3))
        #expect(reloaded.artwork(with: badProgress.id)?.paintedCount == 0)
        await reloaded.flush()
        #expect(try store.readMeta(badProgress.id).paintedCount == 0)
        let reopened = try await reloaded.loadForPainting(badProgress.id)
        #expect(reopened.notice == nil)
        #expect(reloaded.artwork(with: badProgress.id)?.modifiedAt == modifiedAt)
        #expect(makeLibrary().artwork(with: badProgress.id)?.modifiedAt == modifiedAt)

        // A template that decompresses but is truncated must also be rejected.
        let encoded = Fixtures.stripes().encoded()
        let truncated = try (encoded.prefix(encoded.count / 2) as NSData).compressed(using: .lzfse) as Data
        try truncated.write(to: store.url(.template, of: good.id))
        await #expect(throws: Library.OpenError.damaged(canRegenerate: false)) {
            try await reloaded.loadForPainting(good.id)
        }
    }

    @Test func damagedProgressTimesOpenAndAutosaveSafely() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0, 2]))
        let url = library.store.url(.progress, of: artwork.id)
        var bytes = try Data(contentsOf: url)
        withUnsafeBytes(of: Double(1e157)) { bytes.replaceSubrange(12..<20, with: $0) }
        withUnsafeBytes(of: Float.greatestFiniteMagnitude) { bytes.replaceSubrange(28..<32, with: $0) }
        try bytes.write(to: url)

        let reloaded = makeLibrary()
        let document = try await reloaded.loadForPainting(artwork.id)
        #expect(document.notice == nil)
        #expect(document.progress.log.map(\.region) == [0, 2])
        #expect(document.progress.activeSeconds == PaintProgress.maximumActiveSeconds)
        #expect(document.progress.log[0].time == Float(PaintProgress.maximumActiveSeconds))
        let session = try PaintingSession(template: document.template, progress: document.progress)
        reloaded.saveProgress(session.progress, for: artwork.id)
        await reloaded.flush()

        let nextLaunch = makeLibrary()
        let card = try #require(nextLaunch.artwork(with: artwork.id))
        #expect(card.paintedCount == 2 && card.activeSeconds == PaintProgress.maximumActiveSeconds)
        #expect(!PaintingTimeText.spent(card.activeSeconds).isEmpty)
        #expect(try await nextLaunch.loadForPainting(artwork.id).progress == document.progress)
    }

    @Test(arguments: [Artwork.currentFormat, 99])
    func damagedMetadataTimesStillList(format: Int) async throws {
        let artwork = try await makeLibrary().create(draft(painted: [0]))
        let store = ArtworkStore(root: root)
        let url = store.url(.meta, of: artwork.id)
        let original = try Data(contentsOf: url)
        let damagedSeconds: [Double] = [-10.0, 125 * 60, 1e157]
        for seconds in damagedSeconds {
            var fields = try #require(try JSONSerialization.jsonObject(with: original) as? [String: Any])
            fields["activeSeconds"] = seconds
            fields["format"] = format
            let bytes = try JSONSerialization.data(withJSONObject: fields)
            try bytes.write(to: url)
            let reloaded = makeLibrary()
            let card = try #require(reloaded.artwork(with: artwork.id))
            #expect(card.activeSeconds == min(max(seconds, 0), PaintProgress.maximumActiveSeconds))
            #expect(card.paintedCount == 1)
            #expect(!PaintingTimeText.spent(card.activeSeconds).isEmpty)
            if format == Artwork.currentFormat {
                #expect(try await reloaded.loadForPainting(artwork.id).progress.isPainted(0))
            } else {
                await #expect(throws: Library.OpenError.needsNewerApp) { try await reloaded.loadForPainting(artwork.id) }
            }
            await reloaded.flush()
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test func damagedRefinementPointsStillRegenerate() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0], photo: try stripesPhoto()))
        let url = library.store.url(.refinements, of: artwork.id)
        let bytes = Data(#"{"strokes":[{"kind":"more","radius":0.1,"points":[[1e16,0.5],[1e30,0.5]]}]}"#.utf8)
        try bytes.write(to: url)

        let reloaded = makeLibrary()
        #expect(try await reloaded.loadForPainting(artwork.id).progress.isPainted(0))
        let document = try await reloaded.regenerate(
            artwork: artwork.id, settings: GenerationSettings(colorCount: 6, detail: 0,
                                                             lineArt: LineArtSettings(style: .classic)))
        #expect(document.template.regions.count > 0)
        _ = try PaintingSession(template: document.template, progress: document.progress)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try await makeLibrary().loadForPainting(artwork.id).template == document.template)
    }

    @Test func templateDecompressionIsBounded() async throws {
        let library = makeLibrary()
        var item = draft()
        item.template = Fixtures.stripes(count: 200, stripeWidth: 10)
        let artwork = try await library.create(item)
        let size = item.template.encoded().count
        #expect(size > 64 * 1024, "Exercise growth beyond the initial decompression buffer")
        #expect(try library.store.readTemplate(artwork.id, maximumBytes: size) == item.template)
        #expect(throws: ArtworkStore.StoreError.unreadable("template decompression")) {
            try library.store.readTemplate(artwork.id, maximumBytes: size - 1)
        }
        #expect(try await library.loadForPainting(artwork.id).template == item.template)

        let oversized = Data(repeating: 0, count: 128 * 1024)
        let compressed = try (oversized as NSData).compressed(using: .lzfse) as Data
        try compressed.write(to: library.store.url(.template, of: artwork.id))
        #expect(throws: ArtworkStore.StoreError.unreadable("template decompression")) {
            try library.store.readTemplate(artwork.id, maximumBytes: 64 * 1024)
        }
        await #expect(throws: Library.OpenError.damaged(canRegenerate: false)) {
            try await library.loadForPainting(artwork.id)
        }
        #expect(try Data(contentsOf: library.store.url(.template, of: artwork.id)) == compressed)
    }

    /// Progress that exists but can't be read this time is not "missing": opening fails and
    /// nothing is written over it, so the painted areas survive to the next attempt.
    @Test func unreadableTemplateIsKept() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        let url = library.store.url(.template, of: artwork.id)
        let saved = try Data(contentsOf: url)
        // A directory in the file's place reads with an error other than "no such file" or
        // "corrupt": not damage, so no Regenerate is offered.
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        await #expect(throws: Library.OpenError.unreadable) { try await library.loadForPainting(artwork.id) }
        await #expect(throws: Library.OpenError.unreadable) {
            try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        }
        #expect(await !library.restart(artwork.id), "A restart that couldn't read the template reported success")
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue)

        try FileManager.default.removeItem(at: url)
        try saved.write(to: url)
        #expect(try await library.loadForPainting(artwork.id).template == Fixtures.stripes())

        // A file that is gone is damage, as before.
        try FileManager.default.removeItem(at: url)
        await #expect(throws: Library.OpenError.damaged(canRegenerate: false)) { try await library.loadForPainting(artwork.id) }
    }

    @Test func unreadableProgressIsKept() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0, 2]))
        let url = library.store.url(.progress, of: artwork.id)
        let saved = try Data(contentsOf: url)
        // A directory in the file's place reads with an error other than "no such file".
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        await #expect(throws: Library.OpenError.unreadable) { try await library.loadForPainting(artwork.id) }
        await library.flush()
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(library.artwork(with: artwork.id)?.paintedCount == 2)

        try FileManager.default.removeItem(at: url)
        try saved.write(to: url)
        let document = try await library.loadForPainting(artwork.id)
        #expect(document.notice == nil)
        #expect(document.progress.paintedCount == 2)
    }

    @Test func newerTemplateNeedsNewerApp() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        var encoded = Fixtures.stripes().encoded()
        encoded.replaceSubrange(4..<8, with: withUnsafeBytes(of: UInt32(99)) { Data($0) })
        let compressed = try (encoded as NSData).compressed(using: .lzfse) as Data
        try compressed.write(to: library.store.url(.template, of: artwork.id))
        await #expect(throws: Library.OpenError.needsNewerApp) { try await library.loadForPainting(artwork.id) }
        #expect(try Data(contentsOf: library.store.url(.template, of: artwork.id)) == compressed)
    }

    /// Progress written by a newer app is never replaced, not even by regenerating.
    @Test func newerProgressIsKept() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0], photo: try stripesPhoto()))
        let url = library.store.url(.progress, of: artwork.id)
        var bytes = try Data(contentsOf: url)
        bytes.replaceSubrange(4..<8, with: withUnsafeBytes(of: UInt32(2)) { Data($0) })
        try bytes.write(to: url)

        await #expect(throws: Library.OpenError.needsNewerApp) { try await library.loadForPainting(artwork.id) }
        await #expect(throws: Library.OpenError.needsNewerApp) {
            try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        }
        await library.flush()
        #expect(try Data(contentsOf: url) == bytes)
        #expect(library.regenerating.isEmpty)
    }

    /// Metadata from a newer app: listed (and deletable), but never opened or rewritten.
    @Test func newerMetaFormatIsReadOnly() async throws {
        let artwork = try await makeLibrary().create(draft(painted: [0]))
        let metaURL = ArtworkStore(root: root).url(.meta, of: artwork.id)
        let meta = Data(#"{"id":"\#(artwork.id.uuidString)","format":99,"title":"Future","regionCount":3,"hologram":{"layers":4}}"#.utf8)
        try meta.write(to: metaURL)

        let library = makeLibrary()
        let listed = try #require(library.artwork(with: artwork.id))
        #expect(listed.needsNewerApp)
        #expect(listed.title == "Future")
        await #expect(throws: Library.OpenError.needsNewerApp) { try await library.loadForPainting(artwork.id) }
        await #expect(throws: Library.OpenError.needsNewerApp) {
            try await library.regenerate(artwork: artwork.id, settings: listed.settings)
        }

        library.rename(artwork.id, to: "Renamed")
        var progress = PaintProgress(regionCount: 3)
        progress.paint(1)
        library.saveProgress(progress, for: artwork.id)
        #expect(await !library.restart(artwork.id))
        await library.flush()
        #expect(try Data(contentsOf: metaURL) == meta)
        #expect(library.artwork(with: artwork.id) == listed)
        #expect(library.artworks.count == 1)

        library.delete(artwork.id)
        await library.flush()
        #expect(library.store.isInTrash(artwork.id))
    }

    /// Artworks from builds before format 2 open and paint as before; regenerating writes a
    /// current-format template, and the metadata says so.
    @Test func olderMetaFormatStaysOpenable() async throws {
        let artwork = try await makeLibrary().create(draft(painted: [0], photo: try stripesPhoto()))
        #expect(artwork.format == Artwork.plainFormat)
        var older = artwork
        older.format = 1
        let store = ArtworkStore(root: root)
        try store.writeMeta(older)

        let library = makeLibrary()
        #expect(library.artwork(with: artwork.id)?.needsNewerApp == false)
        let document = try await library.loadForPainting(artwork.id)
        var progress = document.progress
        progress.paint(1)
        library.saveProgress(progress, for: artwork.id)
        await library.flush()
        #expect(try store.readMeta(artwork.id).format == 1)
        #expect(try store.readMeta(artwork.id).paintedCount == 2)

        _ = try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        await library.flush()
        #expect(library.artwork(with: artwork.id)?.format == Artwork.plainFormat)
        #expect(try store.readMeta(artwork.id).format == Artwork.plainFormat)
    }

    @Test func progressMismatchIsGraceful() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0]))
        var other = PaintProgress(regionCount: 5)
        other.paint(4)
        try library.store.writeProgress(other, for: artwork.id)
        // More regions than the template is refused before decoding the flags; fewer after.
        #expect(try library.store.readProgress(artwork.id, regionCount: 3).problem == .mismatched)
        #expect(try library.store.readProgress(artwork.id, regionCount: 6).problem == .mismatched)
        #expect(try library.store.readProgress(artwork.id, regionCount: 5).progress == other)

        let document = try await library.loadForPainting(artwork.id)
        #expect(document.notice == .progressReset)
        #expect(document.progress == PaintProgress(regionCount: 3))
        let session = try PaintingSession(template: document.template, progress: document.progress)
        #expect(session.progress.paintedCount == 0)
        #expect(library.artwork(with: artwork.id)?.paintedCount == 0)
    }

    /// Metadata that disagrees with the files is corrected on open, so saving works again.
    @Test func staleMetaIsRepairedOnOpen() async throws {
        let artwork = try await makeLibrary().create(draft(painted: [0]))
        var stale = artwork
        stale.regionCount = 7
        stale.paintedCount = 4
        let store = ArtworkStore(root: root)
        try store.writeMeta(stale)

        let library = makeLibrary()
        let modifiedAt = try #require(library.artwork(with: artwork.id)).modifiedAt
        #expect(library.artwork(with: artwork.id)?.regionCount == 7)
        let document = try await library.loadForPainting(artwork.id)
        #expect(document.notice == nil)
        #expect(document.progress.paintedCount == 1)
        let repaired = try #require(library.artwork(with: artwork.id))
        #expect(repaired.regionCount == 3 && repaired.paintedCount == 1)
        #expect(repaired.modifiedAt == modifiedAt)

        var progress = document.progress
        progress.paint(2)
        library.saveProgress(progress, for: artwork.id)
        await library.flush()
        #expect(try store.readMeta(artwork.id).regionCount == 3)
        #expect(try store.readMeta(artwork.id).paintedCount == 2)
        #expect(try store.readProgress(artwork.id, regionCount: 3).progress == progress)
    }

    /// Restarting sizes the fresh progress from the template, so stale metadata cannot make
    /// the next open discard it with a notice.
    @Test func restartWithStaleMetaFitsTheTemplate() async throws {
        let artwork = try await makeLibrary().create(draft(painted: [0, 2]))
        var stale = artwork
        stale.regionCount = 7
        let store = ArtworkStore(root: root)
        try store.writeMeta(stale)

        let library = makeLibrary()
        #expect(await library.restart(artwork.id))
        let restarted = try #require(library.artwork(with: artwork.id))
        #expect(restarted.regionCount == 3 && restarted.paintedCount == 0)
        await library.flush()
        #expect(try store.readMeta(artwork.id).regionCount == 3)
        let saved = try store.readProgress(artwork.id, regionCount: 3)
        #expect(saved.problem == nil)
        #expect(saved.progress == PaintProgress(regionCount: 3))
        let document = try await library.loadForPainting(artwork.id)
        #expect(document.notice == nil)
        #expect(document.progress.paintedCount == 0)
    }

    @Test func regenerateKeepsProgressWhenRegionMapsMatch() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0], photo: try stripesPhoto()))
        let store = library.store
        let extra = store.directory(for: artwork.id).appending(path: "future-data.bin")
        try Data([4, 2]).write(to: extra)
        let source = try Data(contentsOf: store.url(.source, of: artwork.id))
        let settings = GenerationSettings(colorCount: 6, detail: 0)

        let document = try await library.regenerate(artwork: artwork.id, settings: settings)
        #expect(document.notice == .regenerated(keptProgress: true))
        #expect(library.regenerating.isEmpty)
        let template = document.template
        #expect(template.pipelineVersion == TemplateGenerator.pipelineVersion)
        // The photo's stripes: only the left one was painted.
        let stripes = try thirds(of: template)
        #expect(Set(stripes).count == 3)
        #expect(document.progress.isPainted(stripes[0]))
        #expect(!document.progress.isPainted(stripes[1]) && !document.progress.isPainted(stripes[2]))

        let meta = try #require(library.artwork(with: artwork.id))
        #expect(meta.settings == settings)
        #expect(meta.pipelineVersion == Int(TemplateGenerator.pipelineVersion))
        #expect(meta.regionCount == template.regions.count && meta.colorCount == template.palette.count)
        #expect(meta.paintedCount == document.progress.paintedCount)
        #expect(meta.thumbnailVersion == artwork.thumbnailVersion + 1)
        #expect(try Data(contentsOf: store.url(.source, of: artwork.id)) == source)
        #expect(try Data(contentsOf: extra) == Data([4, 2]))
        #expect(try fileNames(in: store.root.appending(path: ".staging")).isEmpty)

        let reloaded = makeLibrary()
        #expect(reloaded.artwork(with: artwork.id) == meta)
        let reopened = try await reloaded.loadForPainting(artwork.id)
        #expect(reopened.template == template)
        #expect(reopened.progress == document.progress)
        #expect(reopened.notice == nil)

        // Regenerating again with the same settings carries the newer strokes, in order.
        var progress = document.progress
        progress.activeSeconds += 30
        progress.paint(stripes[1])
        library.saveProgress(progress, for: artwork.id)
        let again = try await library.regenerate(artwork: artwork.id, settings: settings)
        let regions = try thirds(of: again.template)
        #expect(again.progress.isPainted(regions[0]) && again.progress.isPainted(regions[1]))
        #expect(!again.progress.isPainted(regions[2]))
        let order = again.progress.log.map { Int($0.region) }
        let left = try #require(order.firstIndex(of: regions[0]))
        let middle = try #require(order.firstIndex(of: regions[1]))
        #expect(left < middle)
        #expect(again.progress.activeSeconds == progress.activeSeconds)
    }

    @Test func regenerateRestartsWhenTemplateUnreadable() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft(painted: [0, 1], photo: try stripesPhoto()))
        try Data("damaged".utf8).write(to: library.store.url(.template, of: artwork.id))
        await #expect(throws: Library.OpenError.damaged(canRegenerate: true)) {
            try await library.loadForPainting(artwork.id)
        }

        let document = try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        #expect(document.notice == .regenerated(keptProgress: false))
        #expect(document.progress == PaintProgress(regionCount: document.template.regions.count))
        let meta = try #require(library.artwork(with: artwork.id))
        #expect(meta.regionCount == document.template.regions.count)
        #expect(meta.paintedCount == 0 && meta.activeSeconds == 0)
        #expect(meta.pipelineVersion == Int(TemplateGenerator.pipelineVersion))

        let reopened = try await makeLibrary().loadForPainting(artwork.id)
        #expect(reopened.template == document.template)
        #expect(reopened.notice == nil)
    }

    @Test func regenerateWithoutSourceFails() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        let url = library.store.url(.template, of: artwork.id)
        let before = try Data(contentsOf: url)
        await #expect(throws: ArtworkFactory.FactoryError.sourceUnavailable) {
            try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        }
        #expect(try Data(contentsOf: url) == before)
        #expect(library.regenerating.isEmpty)
        #expect(library.artwork(with: artwork.id) == artwork)
    }

    /// The thumbnails stored in the grey sketch of 1.0 are drawn again in the wash of each area's
    /// paint, every painting once, begun or not, so a gallery never mixes the two looks (QA,
    /// painting-company row 237).
    @Test func thumbnailsAreDrawnAgainOnceInTheirNewLook() async throws {
        let suite = "PBNTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = makeLibrary()
        let ready = try await library.create(draft(title: "Ready"))
        let begun = try await library.create(draft(title: "Begun", painted: [0]))
        let versions = [ready.id, begun.id].map { library.artwork(with: $0)?.thumbnailVersion }

        await library.refreshThumbnailsForTheirLook(defaults: defaults)
        await library.flush()
        #expect([ready.id, begun.id].map { library.artwork(with: $0)?.thumbnailVersion } == versions.map { $0.map { $0 + 1 } })
        #expect(defaults.integer(forKey: Library.thumbnailLookKey) == Library.thumbnailLook)
        // The unpainted green stripe is a pale green, not a grey; the painted red one is red.
        let pixels = PixelReader(try #require(library.store.thumbnail(begun.id)))
        let wash = pixels[pixels.width / 2, pixels.height / 2]
        #expect(wash.y > wash.x + 10 && wash.y > wash.z + 10 && wash.x > 150)
        #expect(pixels[pixels.width / 6, pixels.height / 2] == SIMD3(255, 0, 0))

        await library.refreshThumbnailsForTheirLook(defaults: defaults)
        #expect(
            [ready.id, begun.id].map { library.artwork(with: $0)?.thumbnailVersion } == versions.map { $0.map { $0 + 1 } },
            "The thumbnails were drawn again a second time")
    }

    @Test func seedsStarterSamplesOnce() async throws {
        let suite = "PBNTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = makeLibrary()
        let glories = try #require(Sample.named("morning-glories"))

        let task = try #require(library.seedIfNeeded([glories], defaults: defaults))
        #expect(library.placeholders.map(\.id) == ["morning-glories"])
        #expect(!library.isEmpty)
        await task.value
        #expect(library.placeholders.isEmpty)
        #expect(library.artworks.map(\.title) == [glories.title])
        #expect(library.artworks.first?.sampleName == "morning-glories")
        #expect(defaults.bool(forKey: Library.seededKey))
        #expect(defaults.object(forKey: Library.seedFailuresKey) == nil)
        #expect(library.seedIfNeeded([glories], defaults: defaults) == nil)
    }

    @Test func seedingRetriesAfterFailuresAndGivesUpAfterThree() async throws {
        let suite = "PBNTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = makeLibrary()
        let missing = Sample(id: "missing", title: "Missing")

        for launch in 1..<Library.maxSeedAttempts {
            let task = try #require(library.seedIfNeeded([missing], defaults: defaults), "launch \(launch)")
            await task.value
            #expect(!defaults.bool(forKey: Library.seededKey))
            #expect(defaults.integer(forKey: Library.seedFailuresKey) == launch)
        }
        let last = try #require(library.seedIfNeeded([missing], defaults: defaults))
        await last.value
        #expect(defaults.bool(forKey: Library.seededKey))
        #expect(defaults.object(forKey: Library.seedFailuresKey) == nil)
        #expect(library.seedIfNeeded([missing], defaults: defaults) == nil)
        #expect(library.artworks.isEmpty)
        #expect(library.placeholders.isEmpty)
    }

    /// A launch the system ends while it seeds (memory) never reaches the completion: it counts
    /// as soon as it starts, so the starters can't end every launch.
    @Test func seedingCountsAnAttemptBeforeItFinishes() async throws {
        let suite = "PBNTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = makeLibrary()
        let glories = try #require(Sample.named("morning-glories"))

        // Three launches that ended while seeding: the fourth doesn't seed.
        defaults.set(Library.maxSeedAttempts, forKey: Library.seedFailuresKey)
        #expect(library.seedIfNeeded([glories], defaults: defaults) == nil)
        #expect(defaults.bool(forKey: Library.seededKey))
        #expect(defaults.object(forKey: Library.seedFailuresKey) == nil)
        #expect(library.artworks.isEmpty)

        defaults.removeObject(forKey: Library.seededKey)
        let task = try #require(library.seedIfNeeded([glories], defaults: defaults))
        #expect(defaults.integer(forKey: Library.seedFailuresKey) == 1)
        await task.value
        #expect(defaults.bool(forKey: Library.seededKey))
        #expect(defaults.object(forKey: Library.seedFailuresKey) == nil)
    }

    @Test func seedingCountsPartialSuccess() async throws {
        let suite = "PBNTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = makeLibrary()
        let glories = try #require(Sample.named("morning-glories"))

        let task = try #require(library.seedIfNeeded([Sample(id: "missing", title: "Missing"), glories], defaults: defaults))
        await task.value
        #expect(library.artworks.map(\.title) == [glories.title])
        #expect(defaults.bool(forKey: Library.seededKey))
        #expect(defaults.object(forKey: Library.seedFailuresKey) == nil)
    }

    // MARK: A page from scratch, folded

    /// A page from scratch saved folded (painting-company row 405): its last edits and the base
    /// its first ones made.
    private func foldedDraft(start: TemplateRefinements.Start = .blank) throws -> (draft: ArtworkDraft, trail: EditTrail) {
        // A generated start folds only frozen, past `maximumEdits` edits.
        let trail = try TemplateRefinementsTests.scratchTrail(rubs: start == .blank ? 500 : TemplateRefinements.maximumEdits)
        var refinements = TemplateRefinements()
        refinements.start = start
        refinements.edits = trail.edits
        let saved = refinements.saving(trail: trail)
        var draft = ArtworkDraft(title: "Drawing", template: trail.template, settings: GenerationSettings())
        draft.refinements = saved.refinements
        draft.trail = saved.trail
        draft.base = saved.base
        return (draft, trail)
    }

    /// The base a page from scratch's folded edits made is kept beside it, and the painting is
    /// made again from it, never from the photo (it has none to make it from here); its ✎ Change
    /// is given it. Without it the painting can't be made again, and says so.
    @Test func aFoldedPaintingIsMadeAgainFromItsBase() async throws {
        let library = makeLibrary()
        let (draft, trail) = try foldedDraft()
        #expect(draft.refinements.folded > 0)
        let artwork = try await library.create(draft)
        let store = library.store
        #expect(store.readFoldedBase(artwork.id) == draft.base)
        #expect(try store.readRefinements(artwork.id) == draft.refinements)
        #expect(store.readKeptTrail(artwork.id, refinements: draft.refinements)?.base == draft.base)
        #expect(!store.hasSource(artwork.id) && ArtworkFactory.canRegenerate(artwork, store: store))

        let document = try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        #expect(document.template.encoded() == trail.template.encoded() && document.startsBlank)
        #expect(store.readFoldedBase(artwork.id) == draft.base, "made again, it keeps its base")

        try FileManager.default.removeItem(at: store.url(ArtworkStore.File.base, of: artwork.id))
        #expect(!ArtworkFactory.canRegenerate(artwork, store: store))
        await #expect(throws: ArtworkFactory.FactoryError.sourceUnavailable) {
            try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        }
        // Nor does the photo make it: generating from it refuses folded edits.
        let paper = RGBAImage(width: 64, height: 64, fill: SIMD4(255, 255, 255, 255))
        await #expect(throws: ArtworkFactory.FactoryError.foldedBaseNeeded) {
            try await ArtworkFactory.template(from: paper, settings: artwork.settings, refinements: draft.refinements, progress: nil)
        }
    }

    /// A painting of a photo frozen past 3,000 edits (painting-company row 405) is saved folded
    /// as a page from scratch is, and is made again from its base, never from the photo; it
    /// opens folded, so no Painting Length cuts it again, and it is still no blank start.
    @Test func aFrozenPaintingIsFoldedAndMadeAgainFromItsBase() async throws {
        let library = makeLibrary()
        let (draft, trail) = try foldedDraft(start: .generated)
        #expect(draft.refinements.folded > 0 && draft.refinements.start == .generated && draft.refinements.isFrozen)
        let artwork = try await library.create(draft)
        let store = library.store
        #expect(store.readFoldedBase(artwork.id) == draft.base)
        #expect(try store.readRefinements(artwork.id) == draft.refinements)
        let opened = try await library.loadForPainting(artwork.id)
        #expect(opened.isFolded && !opened.startsBlank)
        let document = try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        #expect(document.template.encoded() == trail.template.encoded() && document.isFolded && !document.startsBlank)
        let paper = RGBAImage(width: 64, height: 64, fill: SIMD4(255, 255, 255, 255))
        await #expect(throws: ArtworkFactory.FactoryError.foldedBaseNeeded) {
            try await ArtworkFactory.template(from: paper, settings: artwork.settings, refinements: draft.refinements, progress: nil)
        }
    }

    /// A painting whose refinements fold (a page from scratch, a photo's frozen past 3,000 edits)
    /// is written as format 3, which every app before it lists read-only: they would read the
    /// edits kept as the whole recipe and make it again from the photo. Every other painting is
    /// written as 2, as before, and one unfolded by ✎ Change goes back to 2.
    @Test(arguments: [TemplateRefinements.Start.blank, .generated])
    func aFoldedPaintingIsWrittenForAppsThatKnowFolds(start: TemplateRefinements.Start) async throws {
        let library = makeLibrary()
        let plain = try await library.create(draft())
        let meta = { (id: UUID) throws -> Int? in
            let data = try Data(contentsOf: library.store.url(.meta, of: id))
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["format"] as? Int
        }
        #expect(plain.format == Artwork.plainFormat && Artwork.plainFormat == 2)
        #expect(try meta(plain.id) == 2)

        let (folded, _) = try foldedDraft(start: start)
        let artwork = try await library.create(folded)
        #expect(artwork.format == 3 && Artwork.currentFormat == 3 && !artwork.needsNewerApp)
        #expect(try meta(artwork.id) == 3)
        let reloaded = makeLibrary()
        #expect(reloaded.artwork(with: artwork.id)?.format == 3)
        _ = try await reloaded.loadForPainting(artwork.id)
        reloaded.rename(artwork.id, to: "Renamed")
        await reloaded.flush()
        #expect(try meta(artwork.id) == 3, "a rename keeps it")
        _ = try await reloaded.regenerate(artwork: artwork.id, settings: artwork.settings)
        #expect(try meta(artwork.id) == 3, "made again from its base, still folded")

        var unfolded = folded
        unfolded.refinements = TemplateRefinements()
        unfolded.refinements.start = start
        unfolded.base = nil
        unfolded.trail = nil
        _ = try await reloaded.adopt(unfolded, into: artwork.id)
        #expect(try meta(artwork.id) == 2 && reloaded.artwork(with: artwork.id)?.format == 2)

        // Edits past the limit with nothing folded yet freeze it all the same.
        var frozen = TemplateRefinements()
        frozen.start = .generated
        frozen.edits = Array(repeating: .erase(path: [SIMD2(1, 1)], radius: 1), count: TemplateRefinements.maximumEdits + 1)
        #expect(Artwork.format(for: frozen) == 3 && Artwork.format(for: TemplateRefinements()) == 2 && Artwork.format(for: nil) == 2)
    }

    /// meta.json as each format writes it decodes in this app: format 3 opens, 4 is a newer app's.
    @Test func everyFormatUpToThreeDecodes() throws {
        for format in 1...4 {
            let json = #"{"id":"6C1D7E0A-3C1B-4C0E-9C8E-2B9C6C3F1A10","title":"Night","width":10,"height":20,"regionCount":5,"format":\#(format)}"#
            let artwork = try JSONDecoder().decode(Artwork.self, from: Data(json.utf8))
            #expect(artwork.format == format && artwork.needsNewerApp == (format > 3))
            #expect(artwork.title == "Night" && artwork.regionCount == 5)
        }
        // A meta.json without a format, from before formats, is a plain one, rewritten as 2.
        let bare = try JSONDecoder().decode(Artwork.self, from: Data(#"{"id":"6C1D7E0A-3C1B-4C0E-9C8E-2B9C6C3F1A10","width":10,"height":20,"regionCount":5}"#.utf8))
        #expect(bare.format == Artwork.plainFormat)
    }

    /// ✎ Change's Done keeps the folded base on disk when its refinements fold as many and give
    /// none, writes the one they give, and with neither folds every edit into the painting's
    /// template: whole, only its steps lost. Refinements that fold nothing leave no base behind.
    @Test func adoptingKeepsOrReplacesTheFoldedBase() async throws {
        let library = makeLibrary()
        let (draft, trail) = try foldedDraft()
        let artwork = try await library.create(draft)
        let store = library.store
        let base = try #require(draft.base)

        var same = draft
        same.base = nil
        same.trail = nil
        _ = try await library.adopt(same, into: artwork.id)
        #expect(try store.readRefinements(artwork.id) == draft.refinements && store.readFoldedBase(artwork.id) == base)

        var further = same
        further.refinements.folded += 10
        further.refinements.edits.removeFirst(10)
        _ = try await library.adopt(further, into: artwork.id)
        let all = try store.readRefinements(artwork.id)
        #expect(all == further.refinements.foldingAll() && all.edits.isEmpty)
        #expect(store.readFoldedBase(artwork.id) == trail.template)
        let document = try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        #expect(document.template.encoded() == trail.template.encoded())

        var unfolded = same
        unfolded.refinements = TemplateRefinements()
        unfolded.refinements.start = .blank
        _ = try await library.adopt(unfolded, into: artwork.id)
        #expect(!store.hasFoldedBase(artwork.id))
    }

    /// A folded painting's ✎ Change lays its last edits on the base their folded ones made, the
    /// painting shown as it is with nothing made from the photo; with that base lost, the
    /// painting stands for it, every edit folded.
    @Test func aFoldedPaintingsChangeOpensOnItsBase() async throws {
        let library = makeLibrary()
        let (draft, trail) = try foldedDraft()
        let page = CreateModel()
        page.loadScratch()
        try await waitUntil { page.isFinal }
        let paper = try #require(page.source?.preview)
        page.cancelAll()
        var made = draft
        made.settings = page.settings
        made.photo = paper
        let artwork = try await library.create(made)
        let base = try #require(draft.base)

        let inputs = try await library.changeInputs(for: artwork.id)
        #expect(inputs.base == base)
        let model = CreateModel(previewStyle: .painting)
        model.load(artwork: artwork, photo: inputs.photo, template: trail.template, refinements: inputs.refinements, base: inputs.base)
        try await waitUntil { model.isFinal }
        #expect(model.isBlankStart)
        #expect(model.refinements.edits == draft.refinements.edits && model.refinements.folded == draft.refinements.folded)
        #expect(model.preview?.template == trail.template)
        model.cancelAll()

        let lost = CreateModel(previewStyle: .painting)
        lost.load(artwork: artwork, photo: inputs.photo, template: trail.template, refinements: inputs.refinements)
        try await waitUntil { lost.isFinal }
        #expect(lost.refinements.edits.isEmpty && lost.refinements.folded == draft.refinements.foldingAll().folded)
        #expect(lost.preview?.template == trail.template)
        // Every edit folded, none left: Start From can't choose a base again (Generated would make
        // one from the photo and drop them all).
        #expect(!lost.canChooseStart)
        lost.start(from: .generated)
        await lost.editsLaid()
        await lost.settled()
        #expect(lost.refinements.start == .blank && lost.preview?.template == trail.template)
        lost.cancelAll()
    }

    /// A folded painting whose refinements are damaged is never taken for one made from its
    /// photo: it can't be made again (its base alone isn't its painting), and its ✎ Change opens
    /// on the painting as it is, a blank start with its edits folded.
    @Test func aFoldedPaintingsLostRefinementsKeepItAsItIs() async throws {
        let library = makeLibrary()
        let (draft, trail) = try foldedDraft()
        let page = CreateModel()
        page.loadScratch()
        try await waitUntil { page.isFinal }
        let paper = try #require(page.source?.preview)
        page.cancelAll()
        var made = draft
        made.settings = page.settings
        made.photo = paper
        let artwork = try await library.create(made)
        let store = library.store
        #expect(!store.refinementsAreLost(artwork.id))

        try Data("{ not json".utf8).write(to: store.url(.refinements, of: artwork.id))
        #expect(store.refinementsAreLost(artwork.id))
        let read = try store.readRefinements(artwork.id)
        #expect(read.start == .blank && read.folded > 0 && read.edits.isEmpty)
        #expect(!ArtworkFactory.canRegenerate(artwork, store: store))
        await #expect(throws: ArtworkFactory.FactoryError.sourceUnavailable) {
            try await library.regenerate(artwork: artwork.id, settings: artwork.settings)
        }

        let inputs = try await library.changeInputs(for: artwork.id)
        #expect(inputs.base == nil && inputs.refinements.folded > 0 && inputs.refinements.edits.isEmpty)
        let model = CreateModel(previewStyle: .painting)
        model.load(artwork: artwork, photo: inputs.photo, template: trail.template, refinements: inputs.refinements, base: inputs.base)
        try await waitUntil { model.isFinal }
        #expect(model.isBlankStart && !model.canChooseStart && model.preview?.template == trail.template)
        model.cancelAll()

        // Missing reads the same.
        try FileManager.default.removeItem(at: store.url(.refinements, of: artwork.id))
        #expect(store.refinementsAreLost(artwork.id) && !ArtworkFactory.canRegenerate(artwork, store: store))
    }

    // MARK: Write failures

    private func progress(painting regions: [Int]) -> PaintProgress {
        var progress = PaintProgress(regionCount: 3)
        for region in regions { progress.paint(region) }
        return progress
    }

    private func savedProgress(_ id: UUID) async throws -> PaintProgress {
        try await makeLibrary().loadForPainting(id).progress
    }

    @Test func surfacesWriteFailuresUntilASaveSucceeds() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        await library.flush()
        #expect(library.writeFailures.isEmpty)

        faults.fail(.progress)
        library.saveProgress(progress(painting: [0]), for: artwork.id)
        await library.flush()
        #expect(library.writeFailures[artwork.id] != nil)
        #expect(library.latestWriteFailure?.artwork.id == artwork.id)

        faults.heal(.progress)
        library.retrySaving(artwork.id)
        await library.flush()
        #expect(library.writeFailures.isEmpty)
        #expect(library.latestWriteFailure == nil)
        #expect(try await savedProgress(artwork.id).isPainted(0))

        // A later save that succeeds clears the error too, and its progress is what's kept.
        faults.fail(.progress)
        library.saveProgress(progress(painting: [0, 1]), for: artwork.id)
        await library.flush()
        #expect(library.writeFailures[artwork.id] != nil)
        faults.heal(.progress)
        library.saveProgress(progress(painting: [0, 2]), for: artwork.id)
        await library.flush()
        #expect(library.writeFailures.isEmpty)
        let saved = try await savedProgress(artwork.id)
        #expect(saved.isPainted(2) && !saved.isPainted(1))
    }

    @Test func retryNeverWritesAnOlderSnapshot() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        faults.fail(.progress)
        library.saveProgress(progress(painting: [1]), for: artwork.id)
        await library.flush()
        #expect(library.writeFailures[artwork.id] != nil)

        faults.heal(.progress)
        library.saveProgress(progress(painting: [2]), for: artwork.id)
        library.retrySaving(artwork.id)
        await library.flush()
        #expect(library.writeFailures.isEmpty)
        let saved = try await savedProgress(artwork.id)
        #expect(saved.isPainted(2) && !saved.isPainted(1))
    }

    @Test func metadataWriteFailuresAreRetried() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        faults.fail(.meta)
        library.rename(artwork.id, to: "Sunset")
        await library.flush()
        #expect(library.writeFailures[artwork.id] != nil)

        faults.heal(.meta)
        library.retrySaving(artwork.id)
        await library.flush()
        #expect(library.writeFailures.isEmpty)
        #expect(makeLibrary().artwork(with: artwork.id)?.title == "Sunset")
    }

    @Test func thumbnailWriteFailuresOnlyLog() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        faults.fail(.thumbnail)
        let written = await library.refreshThumbnail(artwork.id, progress: progress(painting: [0]))
        await library.flush()
        #expect(!written)
        #expect(library.writeFailures.isEmpty)
        #expect(library.artwork(with: artwork.id)?.thumbnailVersion == artwork.thumbnailVersion)
    }

    @Test func aDeletionThatFailsLeavesThePaintingInTheGallery() async throws {
        let library = makeLibrary()
        let a = try await library.create(draft(title: "A"))
        // A file where the trash folder should be: the folder can't move there.
        let trash = root.appending(path: ".trash", directoryHint: .isDirectory)
        try FileManager.default.removeItem(at: trash)
        try Data().write(to: trash)

        library.delete(a.id)
        #expect(library.artwork(with: a.id) == nil)
        try await waitUntil(timeout: .seconds(10)) { library.artwork(with: a.id) != nil }
        #expect(library.recentlyDeleted == nil)
        #expect(library.store.exists(a.id))
    }

    @Test func anUndoThatFailsOffersUndoAgain() async throws {
        let library = makeLibrary()
        let a = try await library.create(draft(title: "A"))
        library.delete(a.id)
        await library.flush()
        #expect(library.store.isInTrash(a.id))
        // Something in the folder's place: it can't move back.
        let folder = root.appending(path: a.id.uuidString)
        try Data().write(to: folder)

        library.undoDelete()
        #expect(library.artwork(with: a.id) != nil)
        try await waitUntil(timeout: .seconds(10)) { library.artwork(with: a.id) == nil }
        #expect(library.recentlyDeleted?.id == a.id, "Undo isn't offered again")
        #expect(library.store.isInTrash(a.id))

        try FileManager.default.removeItem(at: folder)
        library.undoDelete()
        await library.flush()
        #expect(library.store.exists(a.id))
        #expect(library.artwork(with: a.id) != nil)
    }

    @Test func failedWriteOfADeletedArtworkIsHiddenThenDropped() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        faults.fail(.progress)
        library.saveProgress(progress(painting: [0]), for: artwork.id)
        await library.flush()
        #expect(library.latestWriteFailure?.artwork.id == artwork.id)

        library.delete(artwork.id)
        #expect(library.latestWriteFailure == nil)
        library.undoDelete()
        #expect(library.latestWriteFailure?.artwork.id == artwork.id)

        library.delete(artwork.id)
        library.finalizeDeletion()
        await library.flush()
        #expect(library.writeFailures.isEmpty)
    }

    @Test func artworkDecodingToleratesMissingFields() throws {
        let id = UUID().uuidString
        let minimal = #"{"id":"\#(id)","width":10,"height":20,"regionCount":5}"#
        let artwork = try JSONDecoder().decode(Artwork.self, from: Data(minimal.utf8))
        #expect(artwork.title.isEmpty)
        #expect(artwork.paintedCount == 0)
        // Saved before line art existed: classic lines, whatever the default style is now.
        #expect(artwork.settings == Artwork.settingsBeforeLineArt && artwork.settings.lineArt.style == .classic)
        let invalid = #"{"id":"\#(id)","width":0,"height":20,"regionCount":5}"#
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Artwork.self, from: Data(invalid.utf8)) }
        #expect(!artwork.needsNewerApp)
        #expect(artwork.pipelineVersion == 0)
        #expect(!artwork.isFavorite)

        // A newer app's metadata always yields a (read-only) gallery entry.
        let newer = #"{"id":"\#(id)","format":3}"#
        let future = try JSONDecoder().decode(Artwork.self, from: Data(newer.utf8))
        #expect(future.needsNewerApp)
        #expect(future.width == 1 && future.height == 1 && future.regionCount == 0)
    }

    /// `meta.json` written before favorites existed has no `isFavorite` key.
    @Test func metaWithoutFavoriteFieldIsNotFavorite() async throws {
        var artwork = try await makeLibrary().create(draft())
        artwork.isFavorite = true
        let encoded = try JSONEncoder().encode(artwork)
        #expect(try JSONDecoder().decode(Artwork.self, from: encoded).isFavorite)

        var fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(fields.removeValue(forKey: "isFavorite") != nil)
        let old = try JSONDecoder().decode(Artwork.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(!old.isFavorite)
        #expect(old.format == Artwork.plainFormat)
    }

    /// Where the settings came from and the painting length are recorded in `meta.json`; files
    /// from before Suggested settings have neither, and a value this app doesn't know is kept.
    @Test func settingsOriginAndPaintingLengthRoundTripThroughMeta() async throws {
        let library = makeLibrary()
        var item = draft()
        item.settingsOrigin = .custom
        item.paintingLength = .quick
        let artwork = try await library.create(item)
        #expect(artwork.settingsOrigin == "custom")
        #expect(artwork.paintingLength == "quick")
        await library.flush()
        let reloaded = try #require(makeLibrary().artwork(with: artwork.id))
        #expect(reloaded.settingsOrigin == "custom" && reloaded.paintingLength == "quick")
        #expect(reloaded.format == Artwork.plainFormat)

        let encoded = try JSONEncoder().encode(artwork)
        var fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(fields.removeValue(forKey: "settingsOrigin") != nil)
        #expect(fields.removeValue(forKey: "paintingLength") != nil)
        let old = try JSONDecoder().decode(Artwork.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(old.settingsOrigin == nil && old.paintingLength == nil)
        #expect(old.settings == artwork.settings && old.format == Artwork.plainFormat)

        fields["settingsOrigin"] = "tuned"
        fields["paintingLength"] = "marathon"
        let newer = try JSONDecoder().decode(Artwork.self, from: JSONSerialization.data(withJSONObject: fields))
        let rewritten = try JSONDecoder().decode(Artwork.self, from: JSONEncoder().encode(newer))
        #expect(rewritten.settingsOrigin == "tuned" && rewritten.paintingLength == "marathon")

        // Paintings made outside the create flow (first-launch samples) record neither.
        let plain = try await library.create(draft(title: "Plain"))
        #expect(plain.settingsOrigin == nil && plain.paintingLength == nil)
    }

    @Test func favoritesPersistAcrossAReload() async throws {
        let library = makeLibrary()
        let a = try await library.create(draft(title: "A"))
        let b = try await library.create(draft(title: "B"))
        #expect(!a.isFavorite && !b.isFavorite)

        library.setFavorite(a.id, true)
        #expect(library.artwork(with: a.id)?.isFavorite == true)
        await library.flush()
        #expect(makeLibrary().artwork(with: a.id)?.isFavorite == true)
        #expect(makeLibrary().artwork(with: b.id)?.isFavorite == false)

        // Painting rewrites the metadata; the mark stays.
        library.saveProgress(progress(painting: [0]), for: a.id)
        await library.flush()
        #expect(makeLibrary().artwork(with: a.id)?.isFavorite == true)
        #expect(makeLibrary().artwork(with: a.id)?.paintedCount == 1)

        library.setFavorite(a.id, false)
        await library.flush()
        #expect(makeLibrary().artwork(with: a.id)?.isFavorite == false)

        // A deletion that is undone brings the mark back with the painting.
        library.setFavorite(b.id, true)
        library.delete(b.id)
        library.undoDelete()
        await library.flush()
        #expect(makeLibrary().artwork(with: b.id)?.isFavorite == true)
    }

    @Test func favoritesComeFirstWithinEachSection() async throws {
        let library = makeLibrary()
        func add(_ title: String, minutesAgo: Double, painted: [Int] = []) async throws -> Artwork {
            var item = draft(title: title, painted: painted)
            item.date = Date(timeIntervalSinceNow: -60 * minutesAgo)
            return try await library.create(item)
        }
        let newest = try await add("Newest", minutesAgo: 1, painted: [0])
        let middle = try await add("Middle", minutesAgo: 2, painted: [0])
        let oldest = try await add("Oldest", minutesAgo: 3, painted: [0])
        let recentlyDone = try await add("Done Recently", minutesAgo: 4, painted: [0, 1, 2])
        let longAgoDone = try await add("Done Long Ago", minutesAgo: 5, painted: [0, 1, 2])
        #expect(library.inProgress.map(\.id) == [newest.id, middle.id, oldest.id])
        #expect(library.finished.map(\.id) == [recentlyDone.id, longAgoDone.id])

        library.setFavorite(oldest.id, true)
        library.setFavorite(longAgoDone.id, true)
        #expect(library.inProgress.map(\.id) == [oldest.id, newest.id, middle.id])
        #expect(library.finished.map(\.id) == [longAgoDone.id, recentlyDone.id])

        // Two favorites keep the section's own order between them.
        library.setFavorite(middle.id, true)
        #expect(library.inProgress.map(\.id) == [middle.id, oldest.id, newest.id])

        library.setFavorite(oldest.id, false)
        library.setFavorite(middle.id, false)
        #expect(library.inProgress.map(\.id) == [newest.id, middle.id, oldest.id])
    }

    @Test func galleryListsRespectTheQuery() async throws {
        let library = makeLibrary()
        let fox = try await library.create(draft(title: "Red Fox in Snow", painted: [0]))
        let fuji = try await library.create(draft(title: "Red Fuji", painted: [0, 1, 2]))
        let wave = try await library.create(draft(title: "The Great Wave", painted: [0]))
        library.setFavorite(fuji.id, true)
        library.setFavorite(wave.id, true)

        #expect(Set(library.inProgress(matching: GalleryQuery()).map(\.id)) == [fox.id, wave.id])
        let favorites = GalleryQuery(filter: .favorites)
        #expect(library.inProgress(matching: favorites).map(\.id) == [wave.id])
        #expect(library.finished(matching: favorites).map(\.id) == [fuji.id])
        let search = GalleryQuery(filter: .all, search: "re")
        #expect(library.inProgress(matching: search).map(\.id) == [fox.id])
        #expect(library.finished(matching: search).map(\.id) == [fuji.id])
        // The search narrows the filter's list.
        let both = GalleryQuery(filter: .favorites, search: "re")
        #expect(library.inProgress(matching: both).isEmpty)
        #expect(library.finished(matching: both).map(\.id) == [fuji.id])
    }

    /// A painting nobody has painted on is ready to paint, never in progress: in the gallery's
    /// sections and in its subtitle's counts. The first paint moves it, finishing moves it on.
    @Test func paintingsNobodyHasPaintedOnAreReadyToPaintNotInProgress() async throws {
        let library = makeLibrary()
        let fresh = try await library.create(draft(title: "Fresh"))
        let favorite = try await library.create(draft(title: "Favorite Fresh"))
        library.setFavorite(favorite.id, true)
        #expect(library.inProgress.isEmpty && library.finished.isEmpty)
        #expect(library.readyToPaint.map(\.id) == [favorite.id, fresh.id], "favorites first, as everywhere")
        let counts = GalleryCounts(
            inProgress: library.inProgress.count, ready: library.readyToPaint.count, finished: library.finished.count)
        #expect(counts.subtitle == "2 ready to paint")

        var progress = PaintProgress(regionCount: 3)
        progress.paint(1)
        library.saveProgress(progress, for: fresh.id)
        #expect(library.inProgress.map(\.id) == [fresh.id])
        #expect(library.readyToPaint.map(\.id) == [favorite.id])

        // The Show filter and the search narrow the section like the others.
        #expect(library.readyToPaint(matching: GalleryQuery(filter: .favorites)).map(\.id) == [favorite.id])
        #expect(library.readyToPaint(matching: GalleryQuery(filter: .all, search: "fre")).map(\.id) == [favorite.id])
        #expect(library.inProgress(matching: GalleryQuery(filter: .all, search: "xyz")).isEmpty)

        progress.paint(0)
        progress.paint(2)
        library.saveProgress(progress, for: fresh.id)
        #expect(library.inProgress.isEmpty)
        #expect(library.finished.map(\.id) == [fresh.id])
        #expect(library.readyToPaint.map(\.id) == [favorite.id])
    }

    @Test func favoriteWriteFailuresAreRetried() async throws {
        let library = makeLibrary()
        let artwork = try await library.create(draft())
        faults.fail(.meta)
        library.setFavorite(artwork.id, true)
        await library.flush()
        #expect(library.artwork(with: artwork.id)?.isFavorite == true)
        #expect(library.writeFailures[artwork.id] != nil)

        faults.heal(.meta)
        library.retrySaving(artwork.id)
        await library.flush()
        #expect(library.writeFailures.isEmpty)
        #expect(makeLibrary().artwork(with: artwork.id)?.isFavorite == true)
    }

    @Test func newerArtworksCannotBeFavorited() async throws {
        let artwork = try await makeLibrary().create(draft())
        let metaURL = ArtworkStore(root: root).url(.meta, of: artwork.id)
        let meta = Data(#"{"id":"\#(artwork.id.uuidString)","format":99,"title":"Future","regionCount":3}"#.utf8)
        try meta.write(to: metaURL)

        let library = makeLibrary()
        library.setFavorite(artwork.id, true)
        await library.flush()
        #expect(library.artwork(with: artwork.id)?.isFavorite == false)
        #expect(try Data(contentsOf: metaURL) == meta)
    }

    // MARK: Helpers

    /// The stripes template as a photo (red, green, blue thirds), for regenerating.
    private func stripesPhoto() throws -> CGImage {
        try #require(TemplateRasterizer.image(Fixtures.stripes(), style: .painting, maxPixelSize: 120))
    }

    /// Regions under the centres of the left, middle and right thirds.
    private func thirds(of t: Template) throws -> [Int] {
        try [1, 3, 5].map { (sixth: Int) throws -> Int in
            let point = SIMD2(Float(t.width) * Float(sixth) / 6, Float(t.height) / 2)
            return try #require(t.region(at: point))
        }
    }

    private func fileNames(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
    }
}
