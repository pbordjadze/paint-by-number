import CoreGraphics
import Foundation
import Observation
import os
import PaintCore

/// Keeps the create flow's draft (`CreateDraft`) on disk: the one unfinished new painting the
/// painter refined, which the gallery offers to continue in builds with Refine (not the release,
/// for now: `init`). The create flow hands it every
/// change (`keep`), written about a second after the last one and at once when the flow closes
/// or the scene leaves the foreground (`saveNow`); starting the painting (`drop`) or the
/// painter's Discard removes it. File work runs off the main actor, one job after another, so
/// writes land in the order they were made.
///
/// A flow keeps a draft only once it has refinements, and never removes another photo's: a new
/// painting replaces the draft when its photo is refined, and not before. A damaged draft is
/// no draft: it is logged and removed. A write that fails keeps its draft waiting, written again by
/// the next save, the painter's Retry (`retry`) or the flow's close, and the flow says so
/// (`saveFailed`), as a painting's progress does (`Library.writeFailures`). A newer draft handed
/// over meanwhile takes its place.
@Observable
final class Drafts {
    /// The draft as it is on disk (what the gallery lists): nil when there is none, or its
    /// file hasn't landed yet.
    private(set) var current: CreateDraft?
    /// The photo whose draft's last write failed, so its latest draft isn't on disk: cleared once
    /// a save lands, the painter retries, or the draft is let go.
    private(set) var saveFailed: UUID?

    /// A draft read back, with its photo, ready for the create flow.
    nonisolated struct Opened: Sendable {
        let draft: CreateDraft
        let photo: Data
        /// The trail its edits made, when the draft kept it (`DraftStore.KeptFile`); for a draft
        /// that folds edits (`TemplateRefinements.folded`), at least the base they made, which
        /// its edits are laid on.
        var kept: EditTrail.Kept?
    }

    @ObservationIgnored let store: DraftStore
    @ObservationIgnored private var pending: (draft: CreateDraft, photo: CGImage, trail: EditTrail?)?
    /// The draft handed over (`keep`) that `current` was written from: a page from scratch is
    /// written folded (`TemplateRefinements.saving(trail:)`), so the flow's own draft is not what
    /// is on disk.
    @ObservationIgnored private var written: CreateDraft?
    /// Whether the draft on disk has the trail its edits made beside it.
    @ObservationIgnored private var keptOnDisk = false
    /// Counts the drops of each photo's draft and the discards, so a write that fails after its
    /// draft was let go doesn't bring it back.
    @ObservationIgnored private var drops: [UUID: Int] = [:]
    @ObservationIgnored private var discards = 0
    /// Counts the drafts handed over (`keep`), so a write that fails puts its draft back only when
    /// none newer came since.
    @ObservationIgnored private var keeps = 0
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var tail: Task<Void, Never>?

    static let delay: Duration = .seconds(1)

    /// Reads the draft on disk, the launch-time scan of the drafts (builds with Refine).
    init(store: DraftStore) {
        self.store = store
        store.purgeStaging()
        // A draft is Refine's (from 1.1 in every build).
        do {
            current = try store.read()
            written = current
            keptOnDisk = current != nil && store.hasKept
        } catch let error as CocoaError where !Library.isDamage(error) {
            // Can't be read just now (an I/O or data protection error), which says nothing
            // about the draft: kept for a later launch, as the library keeps such a painting.
            Log.create.error("The draft can't be read now: \(String(describing: error), privacy: .public)")
        } catch {
            Log.create.error("Removing a damaged draft: \(String(describing: error), privacy: .public)")
            store.remove()
        }
    }

    /// Takes the flow's latest draft, and the trail on screen when it has laid its edits
    /// (`CreateModel.savingTrail`); it is written once the flow has been quiet for `delay`, with
    /// the trail kept beside it, and a page from scratch's edits but its last few hundred folded
    /// into its base (`TemplateRefinements.saving(trail:)`, worked out off the main actor). A
    /// trail of other edits is not kept: `saving` compares them there, not here at every edit.
    func keep(_ draft: CreateDraft, photo: CGImage, trail: EditTrail? = nil) {
        pending = (draft, photo, trail)
        keeps += 1
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes what `keep` was last given without waiting.
    func saveNow() {
        debounce?.cancel()
        debounce = nil
        guard let (draft, photo, trail) = pending else { return }
        pending = nil
        let handedOver = (drops[draft.photoID], discards, keeps)
        enqueue { [self] in
            // Judged here, behind the writes before it: a draft that came back to what is on
            // disk needs none (unless the trail its edits made has been laid since), and the
            // photo is encoded once, with its first draft.
            // Compared off the main actor: a page from scratch's edits run to tens of thousands.
            // A trail of other edits (handed over mid-edit) is not kept.
            let onDisk = written
            let (unchanged, laid) = await Background.run {
                (draft == onDisk, trail.flatMap { $0.edits == draft.refinements.edits ? $0 : nil })
            }
            guard !unchanged || (laid != nil && !keptOnDisk) else {
                saveFailed = nil
                return
            }
            let reusesPhoto = current?.photoID == draft.photoID
            let store = store
            do {
                let (stored, kept) = try await Background.run { () throws -> (CreateDraft, Bool) in
                    let saved = draft.refinements.saving(trail: laid)
                    var stored = draft
                    stored.refinements = saved.refinements
                    let kept = try store.write(stored, photo: reusesPhoto ? nil : photo, kept: saved.trail, base: saved.base)
                    return (stored, kept)
                }
                keptOnDisk = kept
                current = stored
                written = draft
                saveFailed = nil
                Breadcrumbs.trace(
                    "draft saved \(draft.photoID.uuidString), \(stored.refinements.edits.count) edits, \(stored.refinements.folded) folded")
            } catch {
                Log.create.error("Saving the draft failed: \(String(describing: error), privacy: .public)")
                Breadcrumbs.trace("draft save failed \(draft.photoID.uuidString): \(error)")
                // The write leaves the disk as it was (`DraftStore.write`). The draft waits for
                // the next save, unless it was let go meanwhile or a newer one was handed over
                // (waiting or already queued behind this write).
                guard handedOver == (drops[draft.photoID], discards, keeps) else { return }
                pending = (draft, photo, trail)
                saveFailed = draft.photoID
            }
        }
    }

    /// The painter's Retry after a failed write: writes the waiting draft now. A new failure
    /// shows up again in `saveFailed`.
    func retry() {
        saveFailed = nil
        saveNow()
    }

    /// The flow no longer has refinements to keep (they were all undone) or started the painting:
    /// removes the draft if it is this photo's, and any write still waiting for it.
    func drop(photoID: UUID) {
        if pending?.draft.photoID == photoID { forgetPending() }
        drops[photoID, default: 0] += 1
        if saveFailed == photoID { saveFailed = nil }
        enqueue { [self] in
            guard current?.photoID == photoID else { return }
            await removeStored()
        }
    }

    /// The painter's Discard.
    func discard() {
        forgetPending()
        discards += 1
        saveFailed = nil
        enqueue { [self] in await removeStored() }
    }

    /// The draft and its photo as they are on disk, once the writes before are done. Nil when
    /// there is no draft, or it can't be read: a damaged one is removed, one that can't be read
    /// just now (an I/O or data protection error) is kept, as at launch.
    func open() async -> Opened? {
        await flush()
        guard current != nil else { return nil }
        let store = store
        do {
            let opened = try await Background.run { () throws -> Opened in
                guard var draft = try store.read() else { throw DraftStore.StoreError.missingPhoto }
                var kept = store.kept(refinements: draft.refinements)
                let refinements = draft.refinements
                if refinements.folded > 0, kept == nil {
                    // Its edits are laid on the base its folded ones made; with that lost, the
                    // template they all made is its base, every edit folded: only steps are lost.
                    if let base = store.foldedBase() {
                        kept = EditTrail.Kept(base: base, edits: [], made: [], template: base, editor: refinements.editorVersion)
                    } else if let laid = store.laid() {
                        Log.create.error("The draft's folded base is lost: its edits are folded into its template")
                        draft.refinements = refinements.foldingAll()
                        kept = EditTrail.Kept(base: laid, edits: [], made: [], template: laid, editor: refinements.editorVersion)
                    } else {
                        throw DraftStore.StoreError.missingBase
                    }
                }
                return Opened(draft: draft, photo: try store.photoData(), kept: kept)
            }
            // A trail on disk that can't be taken up is written again once the edits are laid.
            if opened.kept?.edits != opened.draft.refinements.edits { keptOnDisk = false }
            // What the flow resumes is what is on disk.
            written = current
            return opened
        } catch let error as CocoaError where !Library.isDamage(error) {
            Log.create.error("The draft can't be opened now: \(String(describing: error), privacy: .public)")
            return nil
        } catch {
            Log.create.error("Removing a draft that can't be opened: \(String(describing: error), privacy: .public)")
            discard()
            await flush()
            return nil
        }
    }

    /// Writes what is pending now and waits until every write and removal asked for so far is done.
    func flush() async {
        saveNow()
        _ = await tail?.value
    }

    private func forgetPending() {
        pending = nil
        debounce?.cancel()
        debounce = nil
    }

    private func removeStored() async {
        let store = store
        await Background.run { store.remove() }
        current = nil
        written = nil
        keptOnDisk = false
    }

    /// Queues file work behind the earlier jobs.
    private func enqueue(_ work: @escaping @MainActor @Sendable () async -> Void) {
        let previous = tail
        tail = Task {
            _ = await previous?.value
            await work()
        }
    }
}
