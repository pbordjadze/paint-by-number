import CoreGraphics
import Foundation
import ImageIO
import PaintCore
import os

/// A new painting the painter refined and didn't start: what the create flow needs to pick up
/// where it was left (`Drafts` keeps one on disk, `CreateModel.load(draft:photo:)` resumes it).
/// The template is generated again from the photo, the settings and the refinements' generator
/// inputs, and the painter's edits (`TemplateRefinements.edits`) are laid on it again, in order,
/// as Refine laid them, unless the trail they made is kept beside them (`DraftStore.KeptFile`):
/// then the draft's settings show its base and template as they were, nothing made or laid.
nonisolated struct CreateDraft: Equatable, Codable, Sendable {
    /// Names the photo, so a draft replaces its own earlier saves and the stored photo is
    /// encoded once (`DraftStore.write`).
    var photoID: UUID
    /// As typed; empty means `defaultTitle`.
    var title: String
    /// The sample's name, or the date the photo was chosen.
    var defaultTitle: String
    /// The sliders' settings, as an artwork's `meta.json` records them.
    var settings: GenerationSettings
    /// The Lines slider, which `settings.lineArt` doesn't say how to put back.
    var lines: Double
    var sampleName: String?
    /// Kept beside the draft the way an artwork keeps its own (`refinements.json`).
    var refinements = TemplateRefinements()
    /// A page From Scratch (`CreateModel.loadScratch()`): resumed as one, not as a photo. Absent
    /// (nil) in every draft before it, and in a photo's.
    var scratch: Bool? = nil
    /// The suggestion's settings as the flow showed them (`CreateModel.suggested`), so a resumed
    /// draft's chip, detents and Reset to Suggested measure against the suggestion the painter
    /// saw, not one made again from `source.jpg`, a JPEG that can suggest otherwise. Absent (nil)
    /// in drafts before it, a drawing's and a page from scratch's.
    var suggested: GenerationSettings? = nil
    /// `defaultTitle` is a name the app gave the photo (its subject or a date: `PhotoNaming`),
    /// not one it came with. Absent (nil) in drafts before it, which read as not given.
    var givenTitle: Bool? = nil

    var resolvedTitle: String { Self.resolvedTitle(typed: title, default: defaultTitle) }

    /// The trimmed `typed` title, or `fallback` when it is empty.
    static func resolvedTitle(typed: String, default fallback: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case photoID, title, defaultTitle, settings, lines, sampleName, scratch, suggested, givenTitle
    }
}

/// File layout and IO of the create flow's draft. Synchronous and file-only like `ArtworkStore`,
/// so callers choose where it runs (`Drafts` keeps it off the main actor).
///
///     <root>/Current/draft.json        `CreateDraft` without its refinements
///                    refinements.json  `TemplateRefinements`
///                    source.jpg        the photo (≤ 2048 px), as the create flow holds it
///                    base.pbnt         optional (`KeptFile`): the base the edits were laid on,
///                    laid.pbnt         the template they made (both LZFSE, as an artwork's),
///                    made.json         and which of them changed it
///     <root>/.staging/  a draft is assembled here and swapped into place atomically
///
/// There is one draft: writing another replaces it. Nothing here creates a folder until
/// something is written.
nonisolated struct DraftStore: Sendable {
    nonisolated enum File: String, CaseIterable {
        case draft = "draft.json"
        case refinements = "refinements.json"
        case source = "source.jpg"
    }

    /// The trail the edits made (`EditTrail.Kept`), written with the edits it laid and only
    /// with them, so Continue Refining needn't lay them again. Never what makes the draft:
    /// missing or damaged, the edits are laid again. But for a page from scratch that folded its
    /// first edits (`TemplateRefinements.folded`): its `base.pbnt` is the base they made, written
    /// with every draft of it, which nothing makes again (`foldedBase()`).
    nonisolated enum KeptFile: String, CaseIterable {
        case base = "base.pbnt"
        case laid = "laid.pbnt"
        case made = "made.json"
    }

    enum StoreError: Error, Equatable {
        /// The photo is not in the folder to keep, or not at all.
        case missingPhoto
        /// The photo is there but doesn't decode.
        case undecodablePhoto
        case encodingFailed
        /// A draft that folds edits came with no base they made, and none of as many is on disk.
        case missingBase
    }

    let root: URL

    private var fm: FileManager { .default }
    private var folder: URL { root.appending(path: "Current", directoryHint: .isDirectory) }
    private var staging: URL { root.appending(path: ".staging", directoryHint: .isDirectory) }

    func url(_ file: File) -> URL { folder.appending(path: file.rawValue) }
    func url(_ file: KeptFile) -> URL { folder.appending(path: file.rawValue) }

    /// The draft on disk, nil when there is none. Throws for one that is damaged: its files
    /// missing or unreadable.
    func read() throws -> CreateDraft? {
        guard fm.fileExists(atPath: folder.path) else { return nil }
        let decoder = JSONDecoder()
        var draft = try decoder.decode(CreateDraft.self, from: Data(contentsOf: url(.draft)))
        draft.refinements = try decoder.decode(TemplateRefinements.self, from: Data(contentsOf: url(.refinements)))
        guard fm.fileExists(atPath: url(.source).path) else { throw StoreError.missingPhoto }
        return draft
    }

    /// The photo's bytes, checked to decode. A photo that can't be read just now (an I/O or data
    /// protection error) throws that error: it says nothing about the draft.
    func photoData() throws -> Data {
        let data: Data
        do {
            data = try Data(contentsOf: url(.source))
        } catch let error as CocoaError where !Library.isDamage(error) {
            throw error
        } catch {
            throw StoreError.missingPhoto
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              ImageCodec.image(from: source, maxPixelSize: 32) != nil
        else { throw StoreError.undecodablePhoto }
        return data
    }

    /// The trail kept beside the draft's `refinements`, nil when there is none or it can't be
    /// read. It was laid by the rules of the editor version they record (`write` keeps none laid by
    /// other rules, `TemplateEditor.Rules`), so a draft begun with an earlier editor is taken up again as it was, not laid again.
    func kept(refinements: TemplateRefinements) -> EditTrail.Kept? {
        let edits = refinements.edits
        guard fm.fileExists(atPath: url(KeptFile.made).path) else { return nil }
        do {
            let made = try JSONDecoder().decode([Bool].self, from: Data(contentsOf: url(KeptFile.made)))
            guard made.count == edits.count else { return nil }
            return EditTrail.Kept(
                base: try template(.base), edits: edits, made: made, template: try template(.laid), editor: refinements.editorVersion)
        } catch {
            Log.create.error("The draft's kept trail can't be read; its edits will be laid again: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// The base the draft's folded edits made (`KeptFile.base`), nil when it can't be read.
    func foldedBase() -> Template? { try? template(.base) }

    /// The template the draft's edits made (`KeptFile.laid`), nil when there is none or it can't
    /// be read: a folded draft whose base is lost is that template, every edit folded.
    func laid() -> Template? { try? template(.laid) }

    private func template(_ file: KeptFile) throws -> Template {
        let compressed = try Data(contentsOf: url(file), options: .mappedIfSafe)
        return try Template(encoded: ArtworkStore.lzfseDecoded(compressed, maximumBytes: ArtworkStore.maximumTemplateBytes))
    }

    /// Whether the draft on disk has a trail beside it.
    var hasKept: Bool { fm.fileExists(atPath: url(KeptFile.made).path) }

    /// Replaces the draft with `draft` and `photo` (encoded as an artwork's `source.jpg` is); a
    /// nil `photo` keeps the one already stored. `kept` goes beside it when it laid the draft's
    /// edits; the result says whether it did. A draft that folds edits
    /// (`TemplateRefinements.folded`) always has its base beside it: `kept`'s, else `base`, else
    /// the one on disk when the draft there folds as many; with none of them it throws
    /// `missingBase`, leaving the disk as it was.
    @discardableResult
    func write(_ draft: CreateDraft, photo: CGImage?, kept: EditTrail.Kept? = nil, base: Template? = nil) throws -> Bool {
        var keptWritten = false
        let assembly = staging.appending(path: "Current", directoryHint: .isDirectory)
        try? fm.removeItem(at: assembly)
        try fm.createDirectory(at: assembly, withIntermediateDirectories: true)
        do {
            let encoder = JSONEncoder()
            try encoder.encode(draft).write(to: assembly.appending(path: File.draft.rawValue), options: .atomic)
            try encoder.encode(draft.refinements).write(to: assembly.appending(path: File.refinements.rawValue), options: .atomic)
            let stored = assembly.appending(path: File.source.rawValue)
            if let photo {
                guard let jpeg = ImageCodec.jpegData(
                    ImageCodec.downscaled(photo, maxPixelSize: ArtworkStore.sourceMaxPixelSize), quality: 0.88)
                else { throw StoreError.encodingFailed }
                try jpeg.write(to: stored, options: .atomic)
            } else {
                guard fm.fileExists(atPath: url(.source).path) else { throw StoreError.missingPhoto }
                try fm.copyItem(at: url(.source), to: stored)
            }
            if let kept, kept.edits == draft.refinements.edits,
               TemplateEditor.sameRules(kept.editor, draft.refinements.editorVersion) {
                do {
                    for (file, template) in [(KeptFile.base, kept.base), (.laid, kept.template)] {
                        let compressed = try (template.encoded() as NSData).compressed(using: .lzfse) as Data
                        try compressed.write(to: assembly.appending(path: file.rawValue), options: .atomic)
                    }
                    try JSONEncoder().encode(kept.made).write(to: assembly.appending(path: KeptFile.made.rawValue), options: .atomic)
                    keptWritten = true
                } catch {
                    // The draft is whole without it: its edits are laid again.
                    for file in KeptFile.allCases { try? fm.removeItem(at: assembly.appending(path: file.rawValue)) }
                    Log.create.error("Keeping the draft's trail failed: \(String(describing: error), privacy: .public)")
                }
            }
            let baseFile = assembly.appending(path: KeptFile.base.rawValue)
            if draft.refinements.folded > 0, !keptWritten {
                if let base {
                    let compressed = try (base.encoded() as NSData).compressed(using: .lzfse) as Data
                    try compressed.write(to: baseFile, options: .atomic)
                } else if fm.fileExists(atPath: url(KeptFile.base).path),
                          let onDisk = try? JSONDecoder().decode(TemplateRefinements.self, from: Data(contentsOf: url(.refinements))),
                          onDisk.folded == draft.refinements.folded {
                    try fm.copyItem(at: url(KeptFile.base), to: baseFile)
                } else {
                    throw StoreError.missingBase
                }
            }
            if fm.fileExists(atPath: folder.path) {
                _ = try fm.replaceItemAt(folder, withItemAt: assembly)
            } else {
                try fm.moveItem(at: assembly, to: folder)
            }
        } catch {
            try? fm.removeItem(at: assembly)
            throw error
        }
        return keptWritten
    }

    func remove() {
        guard fm.fileExists(atPath: folder.path) else { return }
        do {
            try fm.removeItem(at: folder)
        } catch {
            Log.create.error("Removing the draft failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Removes the leftovers of a write interrupted by a crash.
    func purgeStaging() {
        try? fm.removeItem(at: staging)
    }
}
