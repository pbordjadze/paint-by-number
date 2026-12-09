import CoreGraphics
import Foundation
import PaintCore
import os

/// Turns photos into ready-to-save artwork drafts, off the main actor.
nonisolated enum ArtworkFactory {
    enum FactoryError: Error, Equatable {
        case missingSample
        /// Neither the stored photo nor the library picture an artwork was made from is available
        /// (for a page from scratch that folded its first edits, the base they made).
        case sourceUnavailable
        /// A page from scratch that folded its first edits into its base
        /// (`TemplateRefinements.folded`) is made from that base alone: the photo doesn't make it.
        case foldedBaseNeeded
    }

    /// What a painting is made again from: its photo, or the base a page from scratch folded its
    /// first edits into (`TemplateRefinements.folded`).
    enum Source: Sendable {
        case photo(RGBAImage)
        case folded(Template)
    }

    @concurrent
    static func draft(
        sample: Sample, settings: GenerationSettings = GenerationSettings(),
        paintedFraction: Double? = nil, date: Date = .now,
        photoMaxPixelSize: Int = ArtworkStore.sourceMaxPixelSize
    ) async throws -> ArtworkDraft {
        guard let url = sample.url else { throw FactoryError.missingSample }
        let photo = try PhotoLoader.load(url: url, maxPixelSize: photoMaxPixelSize)
        let image = PhotoLoader.cgImage(from: photo)
        #if DEBUG
        let cached = DemoTemplateCache.url(sample: sample.id, photoMaxPixelSize: photoMaxPixelSize, settings: settings)
        let template: Template
        if let cached, let kept = DemoTemplateCache.template(at: cached) {
            template = kept
        } else {
            template = try await self.template(from: photo, image: image, settings: settings, progress: nil)
            if let cached { DemoTemplateCache.store(template, at: cached) }
        }
        #else
        let template = try await self.template(from: photo, image: image, settings: settings, progress: nil)
        #endif
        var progress: PaintProgress?
        if let paintedFraction {
            var painted = self.progress(painting: paintedFraction, of: template)
            #if DEBUG
            // A `-demoPhotos` photo is painted outward from the pet, as its Paint scenarios are.
            if sample.file != nil, paintedFraction < 1 {
                painted = PaintProgress(regionCount: template.regions.count)
                let center = DemoMode.photoCenter(of: sample.title) ?? SIMD2(0.5, 0.5)
                for region in DemoMode.petRegions(of: template, center: center, fraction: paintedFraction).painted { painted.paint(region) }
            }
            #endif
            // Plausible painting time for a demo in progress.
            painted.activeSeconds = Double(painted.paintedCount) * 3
            progress = painted
        }
        return ArtworkDraft(
            title: sample.title, template: template, settings: settings, photo: image,
            sampleName: sample.id, progress: progress, date: date)
    }

    /// The template of `photo`, generated the way the create flow does it: subject importance
    /// from Vision (when available) guides colors and detail, and line art (the coloring book by
    /// default) draws from the photo's `LineArtInputs`: the drawing, the contours, the eyes and
    /// the subjects. The painter's `refinements` come with it: the generator's inputs shape the
    /// template (a blank start makes none: `blank`; a drawing's painting, `settings.drawing`,
    /// reads none: its photo is the cleaned sheet, whose ink the generator traces), and the
    /// edits are laid on it in order (`laying`). Polls task cancellation.
    @concurrent
    static func template(
        from photo: RGBAImage, settings: GenerationSettings, refinements: TemplateRefinements = TemplateRefinements(),
        progress: (@Sendable (Float) -> Void)?
    ) async throws -> Template {
        try await template(
            from: photo, image: PhotoLoader.cgImage(from: photo), settings: settings, refinements: refinements, progress: progress)
    }

    @concurrent
    private static func template(
        from photo: RGBAImage, image: CGImage?, settings: GenerationSettings,
        refinements: TemplateRefinements = TemplateRefinements(), progress: (@Sendable (Float) -> Void)?
    ) async throws -> Template {
        // Folded edits are in a base the photo doesn't make.
        guard refinements.folded == 0 else { throw FactoryError.foldedBaseNeeded }
        // The photo as one area needs neither Vision nor the line-art models.
        if refinements.start == .blank {
            return try laying(refinements, on: blank(from: photo, settings: settings), settings: settings)
        }
        // Nor does a drawing (the cleaned sheet stored as its photo): its own ink is the line art.
        if settings.drawing != nil {
            let base = try TemplateGenerator(settings: settings).generate(from: photo, cancel: .task, progress: progress).template
            return try laying(refinements, on: base, settings: settings)
        }
        // Side by side, so the line art's eyes and subjects share importance's pass of Vision
        // (`SubjectVision`).
        async let importance = Self.importance(of: image)
        // Computed for this one template: the photo needn't take a place in the cache.
        let lineArt = try await LineArtInputs.forGeneration(of: image, settings: settings.lineArt, cached: false)
        return try generated(
            from: photo, settings: settings, refinements: refinements, importance: await importance, lineArt: lineArt,
            progress: progress)
    }

    /// The generator's part of `template`, once Vision's importance and the line art's inputs
    /// are found: the painter's refinements laid on them and on the template made of them.
    private static func generated(
        from photo: RGBAImage, settings: GenerationSettings, refinements: TemplateRefinements,
        importance: PaintCore.Grid<Float>?, lineArt: LineArtInput?, progress: (@Sendable (Float) -> Void)?
    ) throws -> Template {
        let inputs = refinements.refining(
            importance: importance, lineArt: lineArt, aspect: Float(photo.width) / Float(max(photo.height, 1)))
        // A refined painting's base is made of its paints (`TemplateRefinements.pin`): the photo
        // stored is a JPEG of the one its base was made from, whose paints chosen again would
        // not be the ones the painter's color changes were made to.
        let base = try TemplateGenerator(settings: settings)
            .generate(
                from: photo, importance: inputs.importance, lineArt: inputs.lineArt, cancel: .task, progress: progress,
                palette: refinements.pinnedPalette(for: settings))
            .template
        return try laying(refinements, on: base, settings: settings)
    }

    /// The settings Auto suggests for `photo` at `length`, as the create flow chooses them
    /// (`CreateModel`'s suggestion: Vision's importance and hints, the photo's draft, the new
    /// paintings' taste), with `kept`'s line art, paint mix and tuning: the painting's length
    /// chip's re-cut (`Library.recut`). Polls task cancellation.
    @concurrent
    static func suggested(
        for photo: RGBAImage, keeping kept: GenerationSettings, length: PaintingLength, maxCandidates: Int
    ) async throws -> GenerationSettings {
        let subject = await Self.subject(of: PhotoLoader.cgImage(from: photo))
        return try suggested(for: photo, subject: subject, keeping: kept, length: length, maxCandidates: maxCandidates)
    }

    /// `suggested`'s choice, once Vision's findings (nil without an image of the photo) are in.
    private static func suggested(
        for photo: RGBAImage, subject: SubjectImportance.Analysis?, keeping kept: GenerationSettings,
        length: PaintingLength, maxCandidates: Int
    ) throws -> GenerationSettings {
        let importance = subject?.map
        let hints = subject?.hints
        let decision = try AutoSettings.choose(
            image: AutoSettings.draftImage(from: photo), sourceSize: (photo.width, photo.height), importance: importance,
            hints: hints, preference: length, maxCandidates: maxCandidates, lineArt: kept.lineArt, tuning: kept.tuning,
            taste: CreateModel.newTaste, cancel: .task, firstDraft: nil)
        var settings = decision.settings
        settings.lineArt = kept.lineArt
        settings.paintMix = kept.paintMix
        settings.tuning = kept.tuning
        return settings.normalized
    }

    // MARK: Cuts made ahead

    /// What a photo gives every Painting Length's cut alike, found once (`LengthPrecuts`,
    /// painting-company row 361): Vision's findings and the line art's inputs. A cut made of it
    /// (`cut(of:keeping:length:refinements:maxCandidates:progress:)`) is the cut `Library.recut`
    /// makes, which finds them for each length: `suggested` and `template` without the finding.
    struct Analysis: Sendable {
        let photo: RGBAImage
        /// Vision's importance and hints; nil without an image of the photo.
        let subject: SubjectImportance.Analysis?
        /// The line art settings `lineArt` was found for: it serves any that read the same inputs.
        let lineArtSettings: LineArtSettings
        let lineArt: LineArtInput?

        /// Whether `settings` read the inputs found here (`LineArtInputs.forGeneration`: none for
        /// classic lines, else those of the detector).
        func serves(_ settings: LineArtSettings) -> Bool {
            Self.sameInputs(settings, lineArtSettings)
        }

        static func sameInputs(_ a: LineArtSettings, _ b: LineArtSettings) -> Bool {
            a.style.usesEdgeMap == b.style.usesEdgeMap && (!a.style.usesEdgeMap || a.detector == b.detector)
        }
    }

    /// Vision's findings and the line art's inputs of `photo` for `lineArt`, side by side as
    /// `template` finds them. Polls task cancellation.
    @concurrent
    static func analysis(of photo: RGBAImage, lineArt: LineArtSettings) async throws -> Analysis {
        let image = PhotoLoader.cgImage(from: photo)
        async let subject = Self.subject(of: image)
        let inputs = try await LineArtInputs.forGeneration(of: image, settings: lineArt, cached: false)
        return Analysis(photo: photo, subject: await subject, lineArtSettings: lineArt, lineArt: inputs)
    }

    /// The cut `Library.recut` makes at `length` for a painting of `kept` settings and
    /// `refinements`, made of `analysis` and not saved: the settings `suggested` chooses and the
    /// template `template` makes with them, byte for byte. Polls task cancellation.
    @concurrent
    static func cut(
        of analysis: Analysis, keeping kept: GenerationSettings, length: PaintingLength, refinements: TemplateRefinements,
        maxCandidates: Int, progress: (@Sendable (Float) -> Void)?
    ) async throws -> (template: Template, settings: GenerationSettings) {
        let settings = try suggested(
            for: analysis.photo, subject: analysis.subject, keeping: kept, length: length, maxCandidates: maxCandidates)
        try Task.checkCancellation()
        // A blank start and a drawing read neither, and other line art may read other inputs.
        guard refinements.start != .blank, settings.drawing == nil, analysis.serves(settings.lineArt) else {
            return (try await template(from: analysis.photo, settings: settings, refinements: refinements, progress: progress), settings)
        }
        let made = try generated(
            from: analysis.photo, settings: settings, refinements: refinements, importance: analysis.subject?.map,
            lineArt: analysis.lineArt, progress: progress)
        return (made, settings)
    }

    /// A page from scratch's painting made again from the base its folded edits made (`base`,
    /// `ArtworkStore.File.base`): its last edits laid on it, as they were when it was saved.
    @concurrent
    static func template(folded base: Template, refinements: TemplateRefinements) async throws -> Template {
        // No slider moves a blank start's base, so its edits are in its units and paints already.
        try laying(refinements.edits, on: base, editor: refinements.editorVersion)
    }

    private static func subject(of image: CGImage?) async -> SubjectImportance.Analysis? {
        guard let image else { return nil }
        return await SubjectImportance.analyze(image)
    }

    /// `base` with the painter's edits laid, carried onto it first (`TemplateRefinements.rebased`:
    /// where they were made on a canvas of another size, a repaint to the nearest paint chosen anew).
    private static func laying(_ refinements: TemplateRefinements, on base: Template, settings: GenerationSettings) throws -> Template {
        let carried = refinements.rebased(onto: base, colorCount: settings.colorCount).refinements
        return try laying(carried.edits, on: base, editor: carried.editorVersion)
    }

    private static func importance(of image: CGImage?) async -> PaintCore.Grid<Float>? {
        guard let image else { return nil }
        return await SubjectImportance.map(for: image)
    }

    /// The base of a blank start (`TemplateRefinements.Start.blank`): `photo`, the image the
    /// generator would read, as one area (`TemplateEditor.blank`) on the canvas the generator
    /// would make of it for `settings` (`GenerationSettings.workingSize`), in its color space. A
    /// canvas the editor can't take throws, as a failed generation does.
    static func blank(from photo: RGBAImage, settings: GenerationSettings) throws -> Template {
        let size = settings.workingSize(sourceWidth: photo.width, sourceHeight: photo.height)
        return try TemplateEditor.blank(width: size.width, height: size.height, photo: photo, colorSpace: photo.colorSpace)
    }

    /// `base` with the painter's edits laid on it, in order, exactly as the create flow shows
    /// them (`EditTrail`): the same base and edits give the same template. An edit that doesn't
    /// fit the base is left out (and logged), as it is on screen. `editor`: the editor version
    /// the list recorded (`TemplateRefinements.editorVersion`), whose rules lay it.
    static func laying(
        _ edits: [TemplateEditor.Edit], on base: Template, editor: Int = TemplateEditor.version
    ) throws -> Template {
        guard !edits.isEmpty else { return base }
        var trail = EditTrail(base: base, editor: editor)
        let replay = try trail.move(to: edits, cancel: .task, tellingGrazes: false)
        if replay.left > 0 { Log.library.info("\(replay.left) of the painting's edits no longer fit it") }
        return trail.template
    }

    /// The photo an artwork was made from, as the create flow loaded it: the stored
    /// `source.jpg`, else the library picture it came from while the library still offers it
    /// (`Sample.named`).
    static func sourcePhoto(of artwork: Artwork, in store: ArtworkStore) throws -> RGBAImage {
        if store.hasSource(artwork.id) {
            return try PhotoLoader.load(url: store.url(.source, of: artwork.id), maxPixelSize: ArtworkStore.sourceMaxPixelSize)
        }
        guard let url = sampleURL(of: artwork) else { throw FactoryError.sourceUnavailable }
        return try PhotoLoader.load(url: url, maxPixelSize: ArtworkStore.sourceMaxPixelSize)
    }

    /// Whether `sourcePhoto(of:in:)` has a photo to regenerate the artwork from.
    /// A page from scratch that folded its first edits is made again from the base they made, and
    /// only with the edits after them (`ArtworkStore.refinementsAreLost`). Reads files: off the
    /// main actor.
    static func canRegenerate(_ artwork: Artwork, store: ArtworkStore) -> Bool {
        if let refinements = try? store.readRefinements(artwork.id), refinements.folded > 0 {
            return store.hasFoldedBase(artwork.id) && !store.refinementsAreLost(artwork.id)
        }
        return store.hasSource(artwork.id) || sampleURL(of: artwork) != nil
    }

    private static func sampleURL(of artwork: Artwork) -> URL? {
        guard let sample = artwork.sampleName.flatMap(Sample.named) else { return nil }
        #if UNRELEASED
        // A night's thumbnail is no picture to make a painting from.
        if sample.isThumbnailOnly { return nil }
        #endif
        return sample.url
    }

    /// Progress with `fraction` of the regions painted the way people paint: color by
    /// color, in palette order.
    static func progress(painting fraction: Double, of t: Template) -> PaintProgress {
        var progress = PaintProgress(regionCount: t.regions.count)
        let target = Int((Double(t.regions.count) * min(max(fraction, 0), 1)).rounded())
        var byColor = [[Int]](repeating: [], count: t.palette.count)
        for (index, region) in t.regions.enumerated() { byColor[Int(region.colorIndex)].append(index) }
        outer: for regions in byColor {
            for region in regions {
                if progress.paintedCount >= target { break outer }
                progress.paint(region)
            }
        }
        return progress
    }
}
