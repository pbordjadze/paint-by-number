import CoreGraphics
import Foundation
import CryptoKit
import Observation
import os
import PaintCore

/// A template and its saved progress, loaded for painting.
nonisolated struct PaintingDocument: Sendable {
    var template: Template
    var progress: PaintProgress
    /// Something the painter should be told once the painting is on screen.
    var notice: OpenNotice? = nil
    /// Whether the painting keeps a photo to peek at: one sent without its photo has none.
    var hasPhoto = true
    /// Whether the painting was drawn on a blank start (`TemplateRefinements.Start.blank`): Blank
    /// Page, whose photo is its white paper, so Photo shows no original and no tip says it does
    /// (`TipMoments.photoIsWorthAPeek`). A photo refined with Start From › Blank reads the same,
    /// though its photo is an original: nothing a painting stores tells the two apart (a page
    /// from scratch is known only to its draft, `CreateDraft.scratch`), so it gets no such tip
    /// either; its Photo button is there all the same.
    var startsBlank = false
    /// Whether its base is the painting itself, its edits folded into it
    /// (`TemplateRefinements.folded`): no Painting Length cuts it again from the photo.
    var isFolded = false
}

/// What happened to a painting on its way to the screen.
nonisolated enum OpenNotice: Equatable, Sendable {
    /// The saved progress couldn't be used (damaged, or for another template); it starts fresh.
    case progressReset
    /// The template was regenerated from the photo; `keptProgress` if painted areas carried over.
    case regenerated(keptProgress: Bool)
}

/// The user's artworks. Metadata lives in memory (loaded at launch, it is small); templates
/// are loaded on demand. File work runs off the main actor (`Background.run`), serialized per
/// artwork so writes land in the order they were made; only the launch-time scan in `init`
/// runs on it.
@Observable
final class Library {
    /// An artwork still being generated in the background (first-launch samples).
    struct Placeholder: Identifiable, Hashable {
        let sample: Sample
        var id: String { sample.id }
    }

    private(set) var artworks: [Artwork] = []
    private(set) var placeholders: [Placeholder] = []
    /// The most recently deleted artwork, restorable until the undo window closes.
    private(set) var recentlyDeleted: Artwork?
    /// Artworks being regenerated (`regenerate(artwork:settings:)`) and their 0…1 progress.
    private(set) var regenerating: [UUID: Double] = [:]
    /// Artworks whose progress or details didn't reach the disk; cleared by the next
    /// successful save of them.
    private(set) var writeFailures: [UUID: WriteFailure] = [:]

    struct WriteFailure: Equatable {
        var message: String
        var date: Date
    }

    /// Why an artwork can't be opened for painting.
    nonisolated enum OpenError: Error, Equatable {
        /// Written by a newer app (metadata, template or progress); kept untouched.
        case needsNewerApp
        /// The template is unreadable; `canRegenerate` if the photo it came from is available.
        case damaged(canRegenerate: Bool)
        /// A file couldn't be read this time (an I/O or protection error, not damage); nothing
        /// was changed, so opening it again may work.
        case unreadable
    }

    nonisolated enum RegenerationError: Error, Equatable {
        case inProgress
        case saveFailed
    }

    /// Why a painting someone sent (`receive`) couldn't be added.
    nonisolated enum ReceiveError: LocalizedError, Equatable {
        /// Sent from a newer app, in a format this one can't read.
        case needsNewerApp
        /// Not a painting, or a damaged one.
        case damaged
        case saveFailed

        var errorDescription: String? {
            switch self {
            case .needsNewerApp:
                String(localized: "library.receive.needsNewerApp",
                       defaultValue: "This painting was sent from a newer version of Paint by Moonlight. Update the app to open it.",
                       comment: "Alert message when a painting someone sent was made by a newer version of the app")
            case .damaged:
                String(localized: "library.receive.damaged",
                       defaultValue: "This file may be damaged, or it isn’t a painting. Ask whoever sent it to send it again.",
                       comment: "Alert message when a file opened as a painting someone sent can't be read")
            case .saveFailed:
                String(localized: "library.receive.saveFailed",
                       defaultValue: "The painting couldn’t be saved on this device. Free up some space and open it again.",
                       comment: "Alert message when a painting someone sent can't be written to the library")
            }
        }
    }

    @ObservationIgnored let store: ArtworkStore
    /// The create flow's unfinished painting, kept in a folder of the store's root.
    @ObservationIgnored let drafts: Drafts
    @ObservationIgnored private var writes: [UUID: Task<Bool, Never>] = [:]
    @ObservationIgnored private var purge: Task<Void, Never>?
    /// The newest progress submitted per artwork, kept until a write of exactly that
    /// submission succeeds. Retrying saves it, so a retry never puts an older snapshot over
    /// a newer queued one.
    @ObservationIgnored private var unsavedProgress: [UUID: (progress: PaintProgress, token: Int)] = [:]
    /// Artworks whose metadata write failed and hasn't been superseded by a successful one.
    @ObservationIgnored private var unsavedMeta: Set<UUID> = []
    @ObservationIgnored private var nextToken = 0

    /// What a queued write saves, for failure bookkeeping.
    private enum Saves {
        /// Thumbnails, trash: cosmetic or redone later, so failures are only logged.
        case other
        case meta
        case progress(token: Int)
    }

    static let undoWindow: Duration = .seconds(6)
    static let seededKey = "library.seededStarterSamples"
    /// Launches whose seeding produced nothing; seeding is retried until `maxSeedAttempts`.
    static let seedFailuresKey = "library.starterSampleFailures"
    static let maxSeedAttempts = 3

    init(store: ArtworkStore) {
        self.store = store
        drafts = Drafts(store: DraftStore(root: store.root.appending(path: "Drafts", directoryHint: .isDirectory)))
        store.purgeStaging()
        store.purgeTrash()
        artworks = store.loadAll().sorted(by: Self.newestFirst)
    }

    /// The library used by the running app: the real one (Debug builds: or a throwaway one
    /// for demos and the test host, so they never touch real paintings).
    static func forLaunch() -> Library {
        // Shared files left over from earlier runs. The cutoff spares exports started right
        // after launch; the sweep runs off the main actor so it never delays launch.
        let launch = Date.now
        Task { await Background.run { ArtworkExporter.purgeExports(createdBefore: launch) } }
        #if DEBUG
        if DemoMode.isActive || DemoMode.isTestHost {
            let root = FileManager.default.temporaryDirectory.appending(path: "DemoLibrary", directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: root)
            let library = Library(store: ArtworkStore(root: root))
            ShellDemo.current?.prepare(library)
            return library
        }
        #endif
        let library = Library(store: ArtworkStore(root: ArtworkStore.defaultRoot))
        library.seedIfNeeded()
        Task {
            await library.refreshStaleThumbnails()
            await library.refreshThumbnailsForTheirLook()
        }
        return library
    }

    // MARK: Queries

    /// Painted on and not finished: favorites first, then newest change first.
    var inProgress: [Artwork] { Self.favoritesFirst(artworks.filter { $0.isStarted && !$0.isComplete }) }
    /// Nobody has painted on them yet: in no way in progress. Favorites first, then newest change first.
    var readyToPaint: [Artwork] { Self.favoritesFirst(artworks.filter { !$0.isStarted && !$0.isComplete }) }
    /// Favorites first, then most recently finished first.
    var finished: [Artwork] {
        Self.favoritesFirst(
            artworks.filter(\.isComplete).sorted { ($0.completedAt ?? $0.modifiedAt) > ($1.completedAt ?? $1.modifiedAt) })
    }
    func inProgress(matching query: GalleryQuery) -> [Artwork] { inProgress.filter(query.includes) }
    func readyToPaint(matching query: GalleryQuery) -> [Artwork] { readyToPaint.filter(query.includes) }
    func finished(matching query: GalleryQuery) -> [Artwork] { finished.filter(query.includes) }
    var isEmpty: Bool { artworks.isEmpty && placeholders.isEmpty }
    /// No painting and no draft: the gallery is its empty state, with its own New Painting.
    var isBare: Bool { isEmpty && drafts.current == nil }

    func artwork(with id: UUID) -> Artwork? { artworks.first { $0.id == id } }

    /// The newest failed save of an artwork still in the library (a pending deletion hides it).
    var latestWriteFailure: (artwork: Artwork, failure: WriteFailure)? {
        writeFailures
            .compactMap { entry in artwork(with: entry.key).map { (artwork: $0, failure: entry.value) } }
            .max { $0.failure.date < $1.failure.date }
    }

    // MARK: Creating

    @discardableResult
    func create(_ draft: ArtworkDraft) async throws -> Artwork {
        var made = Artwork(
            id: draft.id, title: draft.title, createdAt: draft.date, template: draft.template, settings: draft.settings,
            settingsOrigin: draft.settingsOrigin, paintingLength: draft.paintingLength,
            progress: draft.progress, sampleName: draft.sampleName)
        made.receivedDigest = draft.receivedDigest
        made.format = Artwork.format(for: draft.refinements)
        if !draft.isNamed {
            made.title = PhotoNaming.distinct(draft.title, among: Set(artworks.map(\.title)))
            made.titled = false
        }
        if let names = draft.nicknames {
            made.sentNicknameSeed = names.seed
            // A version beyond this build's is no sender's this build could name by, and kept it
            // would rename the paints once a newer vocabulary ships.
            made.nicknameVersion = min(names.version, ColorNickname.currentVersion)
        }
        let artwork = made
        let store = self.store
        try await Background.run {
            let progress = draft.progress ?? PaintProgress(regionCount: draft.template.regions.count)
            let thumbnail = Library.thumbnailPNG(draft.template, painted: progress.painted, withoutLines: false)
            let source = draft.photo.flatMap {
                ImageCodec.jpegData(ImageCodec.downscaled($0, maxPixelSize: ArtworkStore.sourceMaxPixelSize), quality: 0.88)
            }
            try store.create(
                artwork, template: draft.template, progress: progress, sourceJPEG: source, thumbnailPNG: thumbnail,
                refinements: draft.refinements, trail: draft.trail, base: draft.base)
        }
        insert(artwork)
        return artwork
    }

    /// A painting someone sent (`SharedPainting`, a `.moonlight` file) as a new painting, blank and
    /// with its sender's title (else `fallbackTitle`, the file's name), and its colors' nicknames
    /// the sender's (`SharedPainting.nicknames`; a file without them, its own). With the sender's photo (or library picture) it has the photo peek, and a damaged
    /// template is made again from it, without the sender's edits, which never travel; without,
    /// neither. A photo that doesn't decode is left out. The same file opened again (tapped twice
    /// in Messages, say) opens the painting it made, painted or not, rather than adding a copy.
    func receive(_ data: Data, fallbackTitle: String?) async throws -> Artwork {
        let digest = await Background.run { Library.digest(of: data) }
        // The same file opened twice in quick succession: the second waits for the first's painting.
        while receiving.contains(digest) { try? await Task.sleep(for: .milliseconds(50)) }
        if let received = artworks.first(where: { $0.receivedDigest == digest && !$0.needsNewerApp }) {
            return received
        }
        receiving.insert(digest)
        defer { receiving.remove(digest) }
        let decoded: (SharedPainting, CGImage?)
        do {
            decoded = try await Background.run {
                let shared = try SharedPaintingCodec.decode(data)
                return (shared, shared.photo.flatMap { ImageCodec.image(data: $0, maxPixelSize: ArtworkStore.sourceMaxPixelSize) })
            }
        } catch let error as Template.CodingError where error.requiresNewerReader {
            throw ReceiveError.needsNewerApp
        } catch {
            Log.library.error("A received painting couldn't be read: \(String(describing: error), privacy: .public)")
            throw ReceiveError.damaged
        }
        let (shared, photo) = decoded
        if shared.photo != nil, photo == nil { Log.library.error("A received painting's photo couldn't be decoded") }
        let title = shared.title.isEmpty ? fallbackTitle ?? String(localized: "Painting") : shared.title
        let settings = shared.settings ?? (shared.template.lineArt == nil ? Artwork.settingsBeforeLineArt : GenerationSettings())
        do {
            return try await create(ArtworkDraft(
                title: title, template: shared.template, settings: settings, photo: photo,
                // A library picture's name only beside its photo: alone it could name any picture,
                // which a damaged template would then be made again from.
                sampleName: photo == nil ? nil : shared.sampleName, receivedDigest: digest, nicknames: shared.nicknames,
                isNamed: !shared.title.isEmpty || fallbackTitle != nil))
        } catch {
            Log.library.error("Saving a received painting failed: \(String(describing: error), privacy: .public)")
            throw ReceiveError.saveFailed
        }
    }

    /// The digests of the files `receive` is adding now.
    @ObservationIgnored private var receiving: Set<String> = []

    /// The SHA-256 of a received file, in hex (`Artwork.receivedDigest`).
    nonisolated static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// First launch: prepares a couple of ready-to-paint samples in the background (shown
    /// as placeholders meanwhile), so the gallery is never empty on day one.
    @discardableResult
    func seedIfNeeded(_ samples: [Sample] = Sample.starters, defaults: UserDefaults = .standard) -> Task<Void, Never>? {
        guard !defaults.bool(forKey: Self.seededKey) else { return nil }
        guard artworks.isEmpty else {
            defaults.set(true, forKey: Self.seededKey)
            defaults.removeObject(forKey: Self.seedFailuresKey)
            return nil
        }
        // Nothing made (say, the device was out of space): try again on later launches, but not
        // forever. The attempt is counted before seeding, not after: a launch that ends while
        // seeding (the system ending the app for memory) counts too, or it would end every launch.
        let attempt = defaults.integer(forKey: Self.seedFailuresKey) + 1
        guard attempt <= Self.maxSeedAttempts else {
            defaults.set(true, forKey: Self.seededKey)
            defaults.removeObject(forKey: Self.seedFailuresKey)
            return nil
        }
        defaults.set(attempt, forKey: Self.seedFailuresKey)
        return seed(samples.map { SeedItem(sample: $0) }) { created in
            guard created > 0 || attempt >= Self.maxSeedAttempts else { return }
            defaults.set(true, forKey: Self.seededKey)
            defaults.removeObject(forKey: Self.seedFailuresKey)
        }
    }

    #if DEBUG
    /// `gallery-preparing`: `samples` as the first launch's placeholders, held there with nothing
    /// made, for the screenshot of the wait.
    func holdPlaceholders(_ samples: [Sample]) {
        placeholders = samples.map { Placeholder(sample: $0) }
    }
    #endif

    struct SeedItem {
        var sample: Sample
        /// Fraction already painted (demos).
        var painted: Double?
        /// How long ago it was last painted; orders the gallery.
        var age: TimeInterval = 0
        /// Demos use smaller photos so they are ready quickly even in Debug builds.
        var photoMaxPixelSize = ArtworkStore.sourceMaxPixelSize
        /// The Painting Length it is recorded as cut for, as a picture picked on the Paint page is
        /// (`gallery-open-new`: its length chip); nil as the starters have none.
        var paintingLength: PaintingLength? = nil
    }

    /// Generates artworks from bundled samples, one after another, showing placeholders
    /// until each is ready. `completion` gets the number of artworks created.
    ///
    /// At utility priority: nobody waits on a seed (its placeholder shows meanwhile), and the
    /// line-art models and the pipeline take every core, which at the caller's priority starved
    /// the main thread on CI's iPad simulator until UI tests timed out querying the app.
    @discardableResult
    func seed(_ items: [SeedItem], completion: ((_ created: Int) -> Void)? = nil) -> Task<Void, Never> {
        let now = Date.now
        placeholders = items.map { Placeholder(sample: $0.sample) }
        return Task(priority: .utility) {
            var created = 0
            for (index, item) in items.enumerated() {
                // Earlier items sort first when ages tie.
                let date = now.addingTimeInterval(-item.age - Double(index))
                let clock = ContinuousClock.now
                do {
                    var draft = try await ArtworkFactory.draft(
                        sample: item.sample, paintedFraction: item.painted, date: date,
                        photoMaxPixelSize: item.photoMaxPixelSize)
                    if let length = item.paintingLength {
                        draft.paintingLength = length
                        draft.settingsOrigin = .suggested
                    }
                    try await create(draft)
                    created += 1
                    Log.library.notice("Seeded \(item.sample.id, privacy: .public) in \(String(describing: ContinuousClock.now - clock), privacy: .public)")
                } catch {
                    Log.library.error("Seeding \(item.sample.id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                }
                placeholders.removeAll { $0.id == item.sample.id }
            }
            completion?(created)
        }
    }

    // MARK: Editing

    /// Names the painting; kept as it is, the name it was given becomes its own all the same.
    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var artwork = artwork(with: id), !artwork.needsNewerApp,
              artwork.title != trimmed || !artwork.isNamed
        else { return }
        artwork.title = trimmed
        if artwork.titled != nil { artwork.titled = true }
        replace(artwork, resort: false)
        persistMeta(artwork)
    }

    func setFavorite(_ id: UUID, _ favorite: Bool) {
        guard var artwork = artwork(with: id), !artwork.needsNewerApp, artwork.isFavorite != favorite else { return }
        artwork.isFavorite = favorite
        replace(artwork, resort: false)
        persistMeta(artwork)
    }

    /// The painter's choice to see this painting, finished, with its lines or as paint alone
    /// (`Artwork.hidesLines`; painting-company row 295). A finished painting's thumbnail is
    /// drawn again to match, from `progress` (the open painting's, which its file may lag).
    func setHidesLines(_ id: UUID, _ hides: Bool, template: Template? = nil, progress: PaintProgress) async {
        guard var artwork = artwork(with: id), !artwork.needsNewerApp, (artwork.hidesLines ?? false) != hides else { return }
        artwork.hidesLines = hides
        replace(artwork, resort: false)
        persistMeta(artwork)
        if progress.isComplete { await refreshThumbnail(id, template: template, progress: progress) }
    }

    /// Starts a painting over. False when it can't be: written by a newer app, gone, or its
    /// template can't be read just now; nothing changes then.
    @discardableResult
    func restart(_ id: UUID) async -> Bool {
        guard artwork(with: id)?.needsNewerApp == false else { return false }
        // The fresh progress is sized from the template: metadata can be stale, and progress
        // that doesn't fit would be discarded on the next open with a "couldn't be read" notice.
        _ = await writes[id]?.value
        let store = self.store
        // Nil when damaged: opening offers to regenerate, which sizes progress itself.
        let template: Template?
        do {
            template = try await Background.run { try Library.readTemplate(id, from: store) }
        } catch {
            return false  // written by a newer app, or unreadable just now: nothing changes
        }
        guard var artwork = artwork(with: id), !artwork.needsNewerApp else { return false }
        if let template { artwork.adopt(template, settings: artwork.settings) }
        let fresh = PaintProgress(regionCount: artwork.regionCount)
        artwork.record(fresh)
        replace(artwork)
        persistProgress(fresh, of: artwork)
        await refreshThumbnail(id, template: template, progress: fresh)
        return true
    }

    /// Saves painting progress (called debounced while painting).
    /// `recording` false: only the paint in hand changed, so the details (the painting's date,
    /// and its place in the gallery) stay as they are.
    func saveProgress(_ progress: PaintProgress, for id: UUID, recording: Bool = true) {
        guard var artwork = artwork(with: id), !artwork.needsNewerApp else { return }
        guard artwork.regionCount == progress.regionCount else {
            Log.library.error("Not saving progress of \(id.uuidString, privacy: .public): \(progress.regionCount) regions, artwork has \(artwork.regionCount)")
            return
        }
        if recording {
            artwork.record(progress)
            replace(artwork)
        }
        persistProgress(progress, of: artwork)
    }

    /// Saves again what a failed write left unsaved: the newest progress submitted, or else
    /// the details. A new failure shows up again in `writeFailures`.
    func retrySaving(_ id: UUID) {
        clearWriteFailure(id)
        guard let artwork = artwork(with: id) else { return }
        if let unsaved = unsavedProgress[id], unsaved.progress.regionCount == artwork.regionCount {
            persistProgress(unsaved.progress, of: artwork)
        } else if unsavedMeta.contains(id) {
            persistMeta(artwork)
        }
    }

    /// Re-renders the thumbnail, then publishes its new version to the gallery. False when it
    /// didn't reach the disk, so the caller can try again.
    @discardableResult
    func refreshThumbnail(_ id: UUID, template: Template? = nil, progress: PaintProgress) async -> Bool {
        // A painting deleted meanwhile (closing the screen it was deleted from) has no thumbnail to make.
        guard let existing = artwork(with: id), !existing.needsNewerApp else { return false }
        let withoutLines = existing.paintsWithoutLines
        let written = await enqueue(id) { store in
            let t = try template ?? store.readTemplate(id)
            guard let png = Library.thumbnailPNG(t, painted: progress.painted, withoutLines: withoutLines) else { return }
            try store.writeThumbnail(png, for: id)
        }.value
        guard written, var artwork = artwork(with: id) else { return written }
        artwork.thumbnailVersion += 1
        replace(artwork, resort: false)
        persistMeta(artwork)
        return true
    }

    /// Makes again the thumbnails their paintings' saved progress has outrun: a painting the app
    /// ended in (a crash) kept every fill, and its gallery tile showed none of them beside its
    /// percentage until the next fill (QA, November 6). Returns the paintings it made them for.
    @discardableResult
    func refreshStaleThumbnails() async -> [UUID] {
        let store = self.store
        let started = artworks.filter { $0.isStarted && !$0.needsNewerApp }.map { ($0.id, $0.regionCount) }
        let stale = await Background.run { started.filter { store.thumbnailIsBehindProgress($0.0) } }
        var refreshed: [UUID] = []
        for (id, regionCount) in stale {
            guard artwork(with: id) != nil else { continue }
            guard let saved = try? await Background.run({ try store.readProgress(id, regionCount: regionCount) }),
                  saved.problem == nil else { continue }
            if await refreshThumbnail(id, progress: saved.progress) { refreshed.append(id) }
        }
        return refreshed
    }

    /// The look the gallery's stored thumbnails are drawn in: 2, unpainted areas a wash of their
    /// paint (`TemplateRasterizer.sketchColor`); before, 1, a grey sketch (absent means 1).
    static let thumbnailLook = 2
    static let thumbnailLookKey = "thumbnailLook"

    /// Draws every thumbnail again, once, when `thumbnailLook` is newer than the one they were
    /// drawn in, so a gallery never shows the two looks side by side. A launch where one couldn't
    /// be drawn (a full disk, files locked) leaves the look unrecorded, and the next tries again.
    func refreshThumbnailsForTheirLook(defaults: UserDefaults = .standard) async {
        guard defaults.integer(forKey: Self.thumbnailLookKey) < Self.thumbnailLook else { return }
        let started = ContinuousClock.now
        var everyOneDrawn = true
        var drawnCount = 0
        for (id, regionCount) in artworks.filter({ !$0.needsNewerApp }).map({ ($0.id, $0.regionCount) }) {
            guard let withoutLines = artwork(with: id)?.paintsWithoutLines else { continue }
            // Progress is read in the painting's own queue, after any save of it waiting there
            // (the painting reopened at launch, closed meanwhile), so the thumbnail never shows
            // less than was saved.
            let drawn = await enqueue(id) { store in
                let saved: ArtworkStore.SavedProgress
                do {
                    saved = try store.readProgress(id, regionCount: regionCount)
                } catch PaintProgress.CodingError.newerVersion(_) {
                    return
                }
                // Damaged progress keeps its thumbnail: opening the painting starts it over and draws one.
                guard saved.problem == nil || saved.problem == .missing,
                      let png = try Library.thumbnailPNG(
                          store.readTemplate(id), painted: saved.progress.painted, withoutLines: withoutLines)
                else { return }
                try store.writeThumbnail(png, for: id)
            }.value
            guard drawn else {
                everyOneDrawn = false
                continue
            }
            guard var artwork = artwork(with: id) else { continue }
            artwork.thumbnailVersion += 1
            replace(artwork, resort: false)
            persistMeta(artwork)
            drawnCount += 1
        }
        if everyOneDrawn { defaults.set(Self.thumbnailLook, forKey: Self.thumbnailLookKey) }
        Log.library.notice("Drew \(drawnCount, privacy: .public) thumbnails again in their new look in \(String(describing: ContinuousClock.now - started), privacy: .public), every one: \(everyOneDrawn, privacy: .public)")
    }

    // MARK: Deleting (undoable)

    func delete(_ id: UUID) {
        guard let artwork = artwork(with: id) else { return }
        finalizeDeletion()
        artworks.removeAll { $0.id == id }
        offerUndo(artwork)
        let moved = enqueue(id) { store in try store.moveToTrash(id) }
        Task { [weak self] in
            // The folder never left: the painting is still there, at this launch as at the next.
            guard await !moved.value, let self, self.artwork(with: id) == nil else { return }
            if recentlyDeleted?.id == id {
                purge?.cancel()
                recentlyDeleted = nil
            }
            insert(artwork)
        }
    }

    func undoDelete() {
        guard let artwork = recentlyDeleted else { return }
        purge?.cancel()
        recentlyDeleted = nil
        let id = artwork.id
        // A delete whose move to the trash failed left the folder where it was: nothing to restore.
        let restored = enqueue(id) { store in if store.isInTrash(id) { try store.restoreFromTrash(id) } }
        insert(artwork)
        Task { [weak self] in
            // Still in the trash, which the next launch empties: shown as deleted, with Undo again
            // (a deletion pending meanwhile is made final, as a new delete makes it).
            guard await !restored.value, let self, self.artwork(with: id) != nil else { return }
            artworks.removeAll { $0.id == id }
            finalizeDeletion()
            offerUndo(artwork)
        }
    }

    /// Holds `artwork` for Undo until `undoWindow` has passed.
    private func offerUndo(_ artwork: Artwork) {
        recentlyDeleted = artwork
        purge = Task { [weak self] in
            try? await Task.sleep(for: Self.undoWindow)
            guard !Task.isCancelled else { return }
            self?.finalizeDeletion()
        }
    }

    /// Makes the pending deletion permanent (the undo window closed).
    func finalizeDeletion() {
        guard let artwork = recentlyDeleted else { return }
        purge?.cancel()
        recentlyDeleted = nil
        let id = artwork.id
        clearWriteFailure(id)
        unsavedProgress[id] = nil
        unsavedMeta.remove(id)
        enqueue(id) { store in store.purgeTrash(id) }
    }

    // MARK: Loading

    /// Loads an artwork's template and progress. Throws `OpenError` when it can't be painted;
    /// progress that can't be used is replaced by fresh progress (`OpenNotice.progressReset`,
    /// reported once: the fresh progress is saved) and stale metadata is repaired.
    func loadForPainting(_ id: UUID) async throws -> PaintingDocument {
        guard let artwork = artwork(with: id) else { throw OpenError.damaged(canRegenerate: false) }
        guard !artwork.needsNewerApp else { throw OpenError.needsNewerApp }
        _ = await writes[id]?.value
        let store = self.store
        let (template, saved, hasPhoto, startsBlank, isFolded) = try await Background.run {
            () throws -> (Template, ArtworkStore.SavedProgress, Bool, Bool, Bool) in
            guard let template = try Library.readTemplate(id, from: store) else {
                throw OpenError.damaged(canRegenerate: ArtworkFactory.canRegenerate(artwork, store: store))
            }
            // Refinements that can't be read just now only leave a tip to chance: never a failed
            // open; a folded base on disk says the painting is folded even then.
            let refinements = try? store.readRefinements(id)
            let isFolded = refinements.map { $0.folded > 0 } ?? store.hasFoldedBase(id)
            return (
                template, try Library.readProgress(id, regionCount: template.regions.count, from: store), store.hasSource(id),
                refinements?.start == .blank, isFolded)
        }

        let reset: Bool
        switch saved.problem {
        case .damaged?, .mismatched?: reset = true
        // A painting that had progress lost its file; say so rather than silently start over.
        case .missing?: reset = artwork.paintedCount > 0
        case nil: reset = false
        }
        // Keep the metadata true to what is on disk (the gallery and saveProgress rely on it),
        // without moving the painting in the gallery's order.
        if let current = self.artwork(with: id) {
            var updated = current
            updated.adopt(template, settings: current.settings)
            if reset || updated.paintedCount != saved.progress.paintedCount {
                updated.record(saved.progress, at: updated.modifiedAt)
            }
            if updated != current {
                replace(updated, resort: false)
                let snapshot = updated, progress = saved.progress
                enqueue(id) { store in
                    if reset { try store.writeProgress(progress, for: id) }
                    try store.writeMeta(snapshot)
                }
            }
        }
        return PaintingDocument(
            template: template, progress: saved.progress, notice: reset ? .progressReset : nil, hasPhoto: hasPhoto,
            startsBlank: startsBlank, isFolded: isFolded)
    }

    /// Generates an artwork's template again from its photo (`ArtworkFactory.sourcePhoto`:
    /// `source.jpg`, or the library picture it was made from) with `settings`, off the main
    /// actor, and swaps it in atomically; without either it throws
    /// `ArtworkFactory.FactoryError.sourceUnavailable` and changes nothing. Progress carries
    /// over by painted area when the old template is still readable; otherwise the painting
    /// starts fresh. Recovers damaged paintings (`PaintingRecoveryView`, with the artwork's own
    /// `settings`). `regenerating[id]` reports progress meanwhile.
    func regenerate(artwork id: UUID, settings: GenerationSettings) async throws -> PaintingDocument {
        guard let artwork = artwork(with: id) else { throw ArtworkStore.StoreError.notFound }
        guard !artwork.needsNewerApp else { throw OpenError.needsNewerApp }
        guard regenerating[id] == nil else { throw RegenerationError.inProgress }
        regenerating[id] = 0
        defer { regenerating[id] = nil }
        _ = await writes[id]?.value

        // Called on pipeline threads; hops to the main actor. The last 5 % are for saving.
        let report: @Sendable (Float) -> Void = { value in
            Task { @MainActor in
                guard self.regenerating[id] != nil else { return }
                self.regenerating[id] = 0.95 * Double(value)
            }
        }
        let store = self.store
        let (old, savedProgress, source, refinements) = try await Background.run {
            () throws -> (Template?, ArtworkStore.SavedProgress, ArtworkFactory.Source, TemplateRefinements) in
            let old = try Library.readTemplate(id, from: store)
            // Progress from a newer app is never overwritten, even when the template is damaged.
            let saved = try Library.readProgress(id, regionCount: old?.regions.count ?? 0, from: store)
            let refinements: TemplateRefinements
            do {
                refinements = try store.readRefinements(id)
            } catch {
                Log.library.error("Refinements of \(id.uuidString, privacy: .public) can't be read: \(String(describing: error), privacy: .public)")
                throw OpenError.unreadable
            }
            // A page drawn from scratch that folded its first edits is made from the base they
            // made, never from the photo (`TemplateRefinements.folded`).
            if refinements.folded > 0 {
                guard !store.refinementsAreLost(id), let base = store.readFoldedBase(id) else {
                    throw ArtworkFactory.FactoryError.sourceUnavailable
                }
                return (old, saved, .folded(base), refinements)
            }
            return (old, saved, .photo(try ArtworkFactory.sourcePhoto(of: artwork, in: store)), refinements)
        }
        let template: Template
        switch source {
        case .photo(let photo):
            template = try await ArtworkFactory.template(from: photo, settings: settings, refinements: refinements, progress: report)
        case .folded(let base):
            template = try await ArtworkFactory.template(folded: base, refinements: refinements)
        }
        let withoutLines = artwork.paintsWithoutLines
        let (progress, thumbnail, hasPhoto) = await Background.run { () -> (PaintProgress, Data?, Bool) in
            let progress = old.map { savedProgress.progress.remapped(from: $0, to: template) }
                ?? PaintProgress(regionCount: template.regions.count)
            return (progress, Library.thumbnailPNG(template, painted: progress.painted, withoutLines: withoutLines), store.hasSource(id))
        }
        try Task.checkCancellation()

        var updated = self.artwork(with: id) ?? artwork
        updated.adopt(template, settings: settings)
        updated.format = Artwork.format(for: refinements)
        updated.record(progress)
        updated.thumbnailVersion += 1
        let snapshot = updated
        let saved = await enqueue(id) { store in
            try store.replaceContents(of: snapshot, template: template, progress: progress, thumbnailPNG: thumbnail)
        }.value
        guard saved else { throw RegenerationError.saveFailed }
        // The new contents include the newest progress and details: nothing older is left to retry.
        unsavedProgress[id] = nil
        unsavedMeta.remove(id)
        clearWriteFailure(id)
        replace(updated)
        return PaintingDocument(
            template: template, progress: progress, notice: .regenerated(keptProgress: progress.paintedCount > 0),
            hasPhoto: hasPhoto, startsBlank: refinements.start == .blank, isFolded: refinements.folded > 0)
    }

    /// What the painting's ✎ Change opens on (`CreateModel.load(artwork:…)`): the photo it was
    /// made from as stored (`source.jpg`, else its library picture's file) and its refinements,
    /// read off the main actor, and the edits an earlier ✎ Change left unsaved (`keepChange`), if
    /// any, and the trail its last Done kept (`ArtworkStore.KeptTrail`), if it fits the painting.
    /// Throws `ArtworkFactory.FactoryError.sourceUnavailable` without a photo.
    /// A page drawn from scratch that folded its first edits comes with the base they made
    /// (`base`, `ArtworkStore.File.base`), nil when it has none it can read.
    func changeInputs(for id: UUID) async throws -> (
        photo: Data, refinements: TemplateRefinements, unsaved: TemplateRefinements?, trail: ArtworkStore.KeptTrail?, base: Template?
    ) {
        guard let artwork = artwork(with: id) else { throw ArtworkStore.StoreError.notFound }
        _ = await writes[id]?.value
        let store = self.store
        return try await Background.run { () throws -> (
            photo: Data, refinements: TemplateRefinements, unsaved: TemplateRefinements?, trail: ArtworkStore.KeptTrail?, base: Template?
        ) in
            let photo: Data
            if store.hasSource(id) {
                photo = try Data(contentsOf: store.url(.source, of: id))
            } else if let sample = artwork.sampleName.flatMap(Sample.named), let url = sample.url, !sample.isThumbnailOnly {
                photo = try Data(contentsOf: url)
            } else {
                throw ArtworkFactory.FactoryError.sourceUnavailable
            }
            let refinements = try store.readRefinements(id)
            // Edits a newer app made may not all have been read: Done would write them away.
            guard refinements.editorVersion <= TemplateEditor.version else { throw OpenError.needsNewerApp }
            let unsaved = store.readChange(id).flatMap { $0.editorVersion <= TemplateEditor.version ? $0 : nil }
            Breadcrumbs.trace(
                "change vault \(id.uuidString): saves \(store.vaulted(id, kind: ArtworkStore.Vault.save).map(\.lastPathComponent)), "
                    + "let go \(store.vaulted(id, kind: ArtworkStore.Vault.letGo).map(\.lastPathComponent))")
            let trail = store.readKeptTrail(id, refinements: refinements)
            // Lost refinements (`refinementsAreLost`) open on the painting itself, not on the base
            // the edits after it were laid on.
            let base = refinements.folded > 0 && !store.refinementsAreLost(id) ? store.readFoldedBase(id) : nil
            return (photo, refinements, unsaved, trail, base)
        }
    }

    /// Keeps ✎ Change's edits not yet kept by Done (nil: none), in the painting's queue of writes,
    /// so iOS ending the app while the drawing tools are open loses nothing: the next ✎ Change
    /// opens on them (`changeInputs`). Done (`adopt`) and every other new template remove them.
    func keepChange(_ refinements: TemplateRefinements?, for id: UUID) {
        Breadcrumbs.trace("change kept \(id.uuidString), edits: \(refinements?.edits.count ?? -1) (-1: let go)")
        _ = enqueue(id) { store in try store.writeChange(refinements, of: id) }
    }

    /// Takes the painting's ✎ Change (painting-company row 239): `draft`, the drawing tools'
    /// template with its settings and refinements, becomes the painting's, its painted areas
    /// carried over (`PaintProgress.remapped`, as `regenerate` does: an area a new line split is
    /// painted on both sides), swapped in atomically with its `refinements.json`.
    func adopt(_ draft: ArtworkDraft, into id: UUID) async throws -> PaintingDocument {
        guard let artwork = artwork(with: id) else { throw ArtworkStore.StoreError.notFound }
        guard !artwork.needsNewerApp else { throw OpenError.needsNewerApp }
        guard regenerating[id] == nil else { throw RegenerationError.inProgress }
        regenerating[id] = 0
        defer { regenerating[id] = nil }
        _ = await writes[id]?.value
        let store = self.store, template = draft.template
        let (old, savedProgress) = try await Background.run { () throws -> (Template?, ArtworkStore.SavedProgress) in
            let old = try Library.readTemplate(id, from: store)
            return (old, try Library.readProgress(id, regionCount: old?.regions.count ?? 0, from: store))
        }
        let withoutLines = artwork.paintsWithoutLines
        let (progress, thumbnail, hasPhoto) = await Background.run { () -> (PaintProgress, Data?, Bool) in
            let progress = old.map { savedProgress.progress.remapped(from: $0, to: template) }
                ?? PaintProgress(regionCount: template.regions.count)
            return (progress, Library.thumbnailPNG(template, painted: progress.painted, withoutLines: withoutLines), store.hasSource(id))
        }
        try Task.checkCancellation()
        var updated = self.artwork(with: id) ?? artwork
        updated.adopt(template, settings: draft.settings)
        updated.format = Artwork.format(for: draft.refinements)
        updated.record(progress)
        updated.thumbnailVersion += 1
        let snapshot = updated, refinements = draft.refinements, trail = draft.trail, base = draft.base
        let saved = await enqueue(id) { store in
            try store.replaceContents(
                of: snapshot, template: template, progress: progress, thumbnailPNG: thumbnail, refinements: refinements, trail: trail,
                base: base)
        }.value
        guard saved else { throw RegenerationError.saveFailed }
        unsavedProgress[id] = nil
        unsavedMeta.remove(id)
        clearWriteFailure(id)
        replace(updated)
        return PaintingDocument(
            template: template, progress: progress, hasPhoto: hasPhoto, startsBlank: draft.refinements.start == .blank,
            isFolded: draft.refinements.folded > 0 || draft.refinements.isFrozen)
    }

    /// Cuts a painting not begun again at another Painting Length (the painting's length chip,
    /// painting-company row 239): Auto chooses settings for its photo at `length`, as the Paint
    /// page's pick did at the painter's own (`ArtworkFactory.suggested`), keeping its line art,
    /// mix and tuning; then `regenerate` makes and saves it, and the artwork records the length.
    /// A cut the painting had before at that length is put back instead (`restoreCut`).
    func recut(artwork id: UUID, length: PaintingLength) async throws -> PaintingDocument {
        guard let artwork = artwork(with: id) else { throw ArtworkStore.StoreError.notFound }
        let store = self.store
        let photo = try await Background.run { try ArtworkFactory.sourcePhoto(of: artwork, in: store) }
        let settings = try await ArtworkFactory.suggested(
            for: photo, keeping: artwork.settings, length: length, maxCandidates: CreateModel.maxCandidates)
        try Task.checkCancellation()
        var document = try await regenerate(artwork: id, settings: settings)
        if var updated = self.artwork(with: id) {
            updated.paintingLength = length.rawValue
            updated.settingsOrigin = SettingsOrigin.suggested.rawValue
            replace(updated, resort: false)
            let snapshot = updated
            enqueue(id) { store in try store.writeMeta(snapshot) }
        }
        // Nothing was painted, so nothing to tell: the painting is simply the new cut.
        document.notice = nil
        return document
    }

    /// What a Painting Length's cut made ahead is made of (`LengthPrecuts`): the photo `recut`
    /// cuts and the refinements `regenerate` lays, read off the main actor once the painting's
    /// queued writes are in. Nothing is written.
    func cutInputs(for id: UUID) async throws -> (photo: RGBAImage, refinements: TemplateRefinements) {
        guard let artwork = artwork(with: id) else { throw ArtworkStore.StoreError.notFound }
        _ = await writes[id]?.value
        let store = self.store
        return try await Background.run { () throws -> (photo: RGBAImage, refinements: TemplateRefinements) in
            (try ArtworkFactory.sourcePhoto(of: artwork, in: store), try store.readRefinements(id))
        }
    }

    /// Cuts the painting again with the painter's own `settings`, from the length chip's
    /// Fine-Tune (painting-company row 352): what the create flow's sliders did before a picked
    /// picture opened straight as a painting. The settings are the painter's, so the painting
    /// records them as custom and keeps the length it was cut for.
    func retune(artwork id: UUID, settings: GenerationSettings) async throws -> PaintingDocument {
        var document = try await regenerate(artwork: id, settings: settings.normalized)
        if var updated = self.artwork(with: id) {
            updated.settingsOrigin = SettingsOrigin.custom.rawValue
            replace(updated, resort: false)
            let snapshot = updated
            enqueue(id) { store in try store.writeMeta(snapshot) }
        }
        document.notice = nil
        return document
    }

    /// Puts back a cut the painting had while open, or one cut ahead (`LengthPrecuts`: `recut`'s
    /// cut, not saved till picked), `template`, made with `settings` at `length`, as it was: never made again, which from `source.jpg` came out a few areas
    /// different from the cut made from the photo itself (the Mac's QA, 347 areas then 344). The
    /// painting's refinements stay as they are.
    func restoreCut(artwork id: UUID, length: PaintingLength, template: Template, settings: GenerationSettings) async throws -> PaintingDocument {
        guard let artwork = artwork(with: id) else { throw ArtworkStore.StoreError.notFound }
        let store = self.store
        var draft = ArtworkDraft(title: artwork.title, template: template, settings: settings)
        draft.refinements = (try? await Background.run { try store.readRefinements(id) }) ?? TemplateRefinements()
        var document = try await adopt(draft, into: id)
        if var updated = self.artwork(with: id) {
            updated.paintingLength = length.rawValue
            updated.settingsOrigin = SettingsOrigin.suggested.rawValue
            replace(updated, resort: false)
            let snapshot = updated
            enqueue(id) { store in try store.writeMeta(snapshot) }
        }
        document.notice = nil
        return document
    }

    /// The photo an artwork was made from (the painting screen's photo peek), decoded off the main actor.
    func sourcePhoto(for id: UUID, maxPixelSize: Int? = nil) async -> CGImage? {
        let store = self.store
        return await Background.run { store.source(id, maxPixelSize: maxPixelSize) }
    }

    /// Whether making the painting again may give it other paints than it has: a painting
    /// refined by hand whose refinements keep no paints for its settings
    /// (`TemplateRefinements.pinnedPalette(for:)`, painting-company row 278; one refined before
    /// they kept any), whose base is made again of its stored JPEG and chooses its paints anew,
    /// so its color changes may land elsewhere. Read off the main actor; a file that can't be
    /// read says nothing.
    func regenerationMayRepaint(_ id: UUID) async -> Bool {
        guard let artwork = artwork(with: id) else { return false }
        let store = self.store, settings = artwork.settings
        return await Background.run {
            guard let refinements = try? store.readRefinements(id) else { return false }
            return !refinements.edits.isEmpty && refinements.start == .generated && settings.drawing == nil
                && refinements.pinnedPalette(for: settings) == nil
        }
    }

    /// Waits until every queued write has reached the disk.
    func flush() async {
        for task in Array(writes.values) { _ = await task.value }
    }

    // MARK: Internals

    /// An artwork's template, or nil when it is damaged. A template from a newer app throws
    /// `OpenError.needsNewerApp` and one that can't be read now (an I/O or protection error,
    /// not a missing or corrupt file) `OpenError.unreadable`: both are kept, never replaced.
    private nonisolated static func readTemplate(_ id: UUID, from store: ArtworkStore) throws -> Template? {
        do {
            return try store.readTemplate(id)
        } catch let error as Template.CodingError where error.requiresNewerReader {
            throw OpenError.needsNewerApp
        } catch let error as CocoaError where !Self.isDamage(error) {
            Log.library.error("Template of \(id.uuidString, privacy: .public) can't be read: \(String(describing: error), privacy: .public)")
            throw OpenError.unreadable
        } catch {
            Log.library.error("Template of \(id.uuidString, privacy: .public) is unreadable: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// A file that is gone or whose content is bad, as opposed to one that failed to be read.
    nonisolated static func isDamage(_ error: CocoaError) -> Bool {
        switch error.code {
        case .fileNoSuchFile, .fileReadNoSuchFile, .fileReadCorruptFile: true
        default: false
        }
    }

    /// An artwork's saved progress for a template of `regionCount` regions. Progress from a
    /// newer app throws `OpenError.needsNewerApp` and a file that can't be read now
    /// `OpenError.unreadable`: both are kept, never replaced with fresh progress.
    private nonisolated static func readProgress(
        _ id: UUID, regionCount: Int, from store: ArtworkStore
    ) throws -> ArtworkStore.SavedProgress {
        do {
            return try store.readProgress(id, regionCount: regionCount)
        } catch is PaintProgress.CodingError {
            throw OpenError.needsNewerApp
        } catch {
            Log.library.error("Progress of \(id.uuidString, privacy: .public) can't be read: \(String(describing: error), privacy: .public)")
            throw OpenError.unreadable
        }
    }

    /// The gallery's picture of a painting; `withoutLines` (`Artwork.paintsWithoutLines`), a
    /// finished one is drawn as paint alone.
    private nonisolated static func thumbnailPNG(_ template: Template, painted: [Bool], withoutLines: Bool) -> Data? {
        TemplateRasterizer.pngData(
            template, painted: painted, style: .thumbnail.hidingLines(withoutLines, painted: painted),
            maxPixelSize: ArtworkStore.thumbnailMaxPixelSize)
    }

    /// A stable partition: each group keeps the order it came in.
    private static func favoritesFirst(_ list: [Artwork]) -> [Artwork] {
        list.filter(\.isFavorite) + list.filter { !$0.isFavorite }
    }

    private static func newestFirst(_ a: Artwork, _ b: Artwork) -> Bool { a.modifiedAt > b.modifiedAt }

    private func insert(_ artwork: Artwork) {
        artworks.removeAll { $0.id == artwork.id }
        artworks.append(artwork)
        artworks.sort(by: Self.newestFirst)
    }

    private func replace(_ artwork: Artwork, resort: Bool = true) {
        guard let index = artworks.firstIndex(where: { $0.id == artwork.id }) else { return }
        artworks[index] = artwork
        if resort { artworks.sort(by: Self.newestFirst) }
    }

    private func persistMeta(_ artwork: Artwork) {
        enqueue(artwork.id, saves: .meta) { store in try store.writeMeta(artwork) }
    }

    /// Writes progress and the details recording it, remembering the progress until it is
    /// on disk.
    private func persistProgress(_ progress: PaintProgress, of artwork: Artwork) {
        let id = artwork.id
        nextToken += 1
        let token = nextToken
        unsavedProgress[id] = (progress, token)
        enqueue(id, saves: .progress(token: token)) { store in
            try store.writeProgress(progress, for: id)
            try store.writeMeta(artwork)
        }
    }

    /// Queues file work for one artwork behind its earlier writes; resolves to success.
    @discardableResult
    private func enqueue(
        _ id: UUID, saves: Saves = .other, _ work: @escaping @Sendable (ArtworkStore) throws -> Void
    ) -> Task<Bool, Never> {
        let previous = writes[id]
        let store = self.store
        let task = Task<Bool, Never> {
            _ = await previous?.value
            do {
                try await Background.run { try work(store) }
                recordWrite(id, saves, error: nil)
                return true
            } catch {
                Log.library.error("Write failed for \(id.uuidString, privacy: .public): \(String(describing: error), privacy: .public)")
                Breadcrumbs.trace("write failed \(id.uuidString): \(error)")
                recordWrite(id, saves, error: error)
                return false
            }
        }
        writes[id] = task
        return task
    }

    private func recordWrite(_ id: UUID, _ saves: Saves, error: (any Error)?) {
        if let error {
            // Nothing to retry for an artwork deleted meanwhile.
            guard artwork(with: id) != nil || recentlyDeleted?.id == id else {
                unsavedProgress[id] = nil
                unsavedMeta.remove(id)
                return
            }
            switch saves {
            case .other: return
            case .meta, .progress: unsavedMeta.insert(id)
            }
            writeFailures[id] = WriteFailure(message: error.localizedDescription, date: .now)
            return
        }
        switch saves {
        case .other: return
        case .meta:
            unsavedMeta.remove(id)
        case .progress(let token):
            if unsavedProgress[id]?.token == token { unsavedProgress[id] = nil }
            // Writes of one artwork land in order, so these details include every earlier change.
            unsavedMeta.remove(id)
        }
        if unsavedProgress[id] == nil, !unsavedMeta.contains(id) { clearWriteFailure(id) }
    }

    /// Only when there is one: every save lands here, and views observe the failures.
    private func clearWriteFailure(_ id: UUID) {
        if writeFailures[id] != nil { writeFailures[id] = nil }
    }
}
