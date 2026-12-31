import CoreGraphics
import Foundation
import Observation
import os
import PaintCore
import PhotosUI
import SwiftUI

/// Drives the create flow: holds the chosen photo, chooses settings for it (Suggested
/// settings: the first candidate shows as a draft at once, the winner swaps in), and
/// regenerates the template as the settings change — quick reduced-size drafts while a slider
/// is being dragged, the full resolution once it settles — always discarding stale work.
///
/// The template shown at full resolution is the one the generator makes from the photo, the
/// settings and the refinements' generator inputs (the base; for a blank start, the photo as one
/// area), with the painter's manual edits laid on it in order (`EditTrail`, `refinements.edits`).
/// Refine's edits are made to that template alone (`edit(_:)`, `fill(at:color:)`: no
/// regeneration), its text corrections, Start From and the sliders make the base again and the
/// edits are laid on the new one. `MARK: Refine` says how.
@Observable
final class CreateModel {
    /// The id the painting this flow starts will have, chosen up front: its paints' nicknames are
    /// seeded by it (`ColorNickname.seed(for:)`), and Try Painting names them as the painting will
    /// (QA, November 7: with seed 0 it renamed most paints, "Golden Hour" to "Lantern Glow").
    let paintingID = UUID()
    /// The names of the painting a ✎ Change is of (`load(artwork:)`): its own seed, which for a
    /// received painting is its sender's (`Artwork.nicknameSeed`), at the version it records.
    /// Nil in a create flow, whose painting is `paintingID`'s.
    private(set) var changedPaintNames: SharedPainting.Nicknames?
    /// ✎ Change opened on edits an earlier one left unsaved (`Library.keepChange`): they are in
    /// no history, so Refine's Cancel asks before discarding them.
    @ObservationIgnored var opensOnUnsavedEdits = false
    /// What Try Painting names the paints by: as the painting will name them.
    var paintNames: SharedPainting.Nicknames {
        changedPaintNames
            ?? SharedPainting.Nicknames(seed: ColorNickname.seed(for: paintingID), version: ColorNickname.currentVersion)
    }

    struct Source {
        let image: RGBAImage
        let preview: CGImage
        let sampleName: String?
    }

    nonisolated struct Preview: Sendable, Identifiable {
        let id = UUID()
        let template: Template
        let picture: Picture
        /// The template's lines, which Refine draws and erases over whatever the preview shows.
        let drawing: LineArtDrawing
        /// Nil for a suggestion's first draft, shown before the settings are chosen.
        let settings: GenerationSettings?
        /// What it was refined with (none for a suggestion's first draft); a full-resolution
        /// template has these edits laid. The pin taken once it shows joins them (`takePin`).
        var refinements: TemplateRefinements
        /// Generated from the reduced photo while adjusting.
        let isDraft: Bool
    }

    /// What the comparison shows of a template (`previewStyle`).
    nonisolated enum Picture: Sendable {
        /// All regions painted, under a coloring book's drawing (a classic template shows no lines).
        case painting(CGImage)
        /// The lines alone, drawn by the comparison at the size it shows them.
        case lineArt(LineArtDrawing)
    }

    nonisolated struct Stats: Equatable, Sendable {
        var colors: Int
        /// The Colors slider's count it was made with, where that is what its paints were asked
        /// of (not a drawing's set); a template keeps fewer when some go unused.
        var asked: Int?
        var areas: Int
        var estimate: TimeInterval

        init(_ t: Template, settings: GenerationSettings?) {
            colors = t.palette.count
            asked = settings.flatMap { $0.drawing == nil ? $0.colorCount : nil }
            areas = t.regions.count
            estimate = PaintingTime.estimate(regionCount: t.regions.count)
        }

        var summary: String { TemplateCounts.summary(colors: colors, asked: asked, areas: areas, seconds: estimate) }
    }

    enum Phase: Equatable {
        case idle
        case loading
        /// Finding the subject (Vision) before the first generation.
        case analyzing
        /// Choosing settings for the photo; its first candidate shows as a draft meanwhile.
        case suggesting
        case generating
        case ready
        case failed(String)
    }

    nonisolated enum CreateError: LocalizedError {
        case unreadable, renderFailed, cameraCapture

        var errorDescription: String? {
            switch self {
            case .unreadable:
                String(localized: "create.error.unreadable", defaultValue: "This photo couldn’t be opened. Try another one.",
                       comment: "Error when a chosen photo can't be decoded")
            case .renderFailed:
                String(localized: "create.error.renderFailed", defaultValue: "The painting couldn’t be made. Try different settings.",
                       comment: "Error when the painting can't be made from the photo")
            case .cameraCapture:
                String(localized: "create.error.cameraCapture",
                       defaultValue: "The photo from the camera couldn’t be used. Try taking it again.",
                       comment: "Error when the photo just taken with the camera can't be used")
            }
        }
    }

    private(set) var source: Source?
    private(set) var preview: Preview?
    /// Stats of the latest full-resolution template.
    private(set) var stats: Stats?
    private(set) var phase: Phase = .idle
    /// 0…1 progress of the running full-resolution generation.
    private(set) var progress: Double = 0
    private(set) var isAdjusting = false
    /// The settings a full-resolution generation is running for, if one is.
    private(set) var refining: GenerationSettings?
    /// Whether the settings are the suggestion for this photo or the painter's own; nil until
    /// a suggestion exists.
    private(set) var settingsOrigin: SettingsOrigin?
    /// The suggestion for the current photo. Reproducible from the photo and the painting
    /// length, so never saved.
    private(set) var decision: AutoDecision?
    /// The suggestion's settings as the sliders take them (`mixed`): what the chip, the detents
    /// and Reset to Suggested go by. A resumed draft's are the ones it recorded
    /// (`CreateDraft.suggested`): its photo is a JPEG now, whose suggestion can differ.
    private(set) var suggested: GenerationSettings?
    /// What suggestions aim for (Settings › Painting Length).
    let paintingLength: PaintingLength
    /// What the comparison shows beside the photo (Settings › Preview).
    let previewStyle: PreviewStyle
    /// The line art the painting is made with before the Lines slider (the coloring book's
    /// defaults in the app), on top of the suggested or slider settings: every candidate of a
    /// suggestion carries it.
    let baseLineArt: LineArtSettings
    /// The Lines slider: 0.5 is the base line art, toward 1 more lines, toward 0 fewer
    /// (`lineArt(_:lines:)`). Classic line art has no lines to tune.
    var lines = 0.5
    /// The line art the painting is made with: the base with the Lines slider applied.
    var lineArt: LineArtSettings { paintingLineArt ?? Self.lineArt(baseLineArt, lines: lines) }
    /// A painting's own line art, for its ✎ Change (`load(artwork:…)`), which has no Lines slider:
    /// the settings it was made with, whatever slider position made them.
    private var paintingLineArt: LineArtSettings?
    /// What the coloring book draws from, computed once per photo; nil for classic line art.
    @ObservationIgnored private(set) var lineArtInput: LineArtInput?
    /// The same line art as soon as the models have drawn it (before Vision's eyes, subjects and
    /// text, which the graphite has no use for), for the short Making-of's graphite, which draws
    /// the painting's own lines while the rest is still being made (`GraphiteSketch`); nil while
    /// the show is off.
    private(set) var linesFound: LineArtInput?
    /// The photo is a line drawing on paper (Start from a Drawing, painting-company row 190):
    /// its sheet was cleaned on the way in (`DrawingScan.clean`, the cleaned sheet is the
    /// photo the flow holds), nothing is suggested, the sliders are off, and the painting is
    /// made by the generator's drawing path (`GenerationSettings.drawing`: the areas the drawn
    /// lines bound, `drawingPalette`'s paints laid over them).
    private(set) var isDrawing = false
    /// The page is blank paper (From Scratch, painting-company row 231; `loadScratch()`): the
    /// base is Blank from the start (`TemplateRefinements.Start.blank`), nothing is analyzed or
    /// suggested, and Refine opens on it by itself.
    private(set) var isScratch = false
    /// The palette set a drawing's paints come from (`DrawingPalette`).
    var drawingPalette: DrawingPalette.Set = .crayons
    /// The painter's refinements of this photo's template (the optional Refine step): the
    /// generator's inputs apply to every draft and the painting, and the edits are laid on each
    /// full-resolution template. None until refined.
    private(set) var refinements = TemplateRefinements()
    /// What Undo and Redo step through on the Refine screen, and what Cancel puts back.
    private(set) var history = RefineHistory()
    /// The newest edit sent (`edit(_:)`, `fill(at:color:)`) whose result `preview` shows, or that
    /// did nothing: Refine draws the edits sent after it over the template on screen.
    private(set) var settledEdits = 0
    /// What Refine tells the painter: an edit that could not be made, edits that no longer fit.
    private(set) var note: RefineNote?
    /// When "Too small for a number" is said again (`TooSmallNotes`): a painter inking detail
    /// closes slivers line after line. The line stays either way; the note only explains it.
    @ObservationIgnored private var tooSmallNotes = TooSmallNotes()
    /// The edits ✎ Change brought back were said to be back (`beginRefining`).
    @ObservationIgnored private var toldRestored = false
    /// The last line that closed off an area of its own, for Refine's sparkles.
    private(set) var closedShape: ClosedShape?

    /// A line that closed off an area of its own (`closedShape`).
    nonisolated struct ClosedShape: Equatable, Sendable {
        /// The edit's number (`edit(_:)`).
        let serial: Int
        /// Where its ends met (a loop's start, else its last point), canvas units.
        let at: SIMD2<Float>
        /// The line's smaller side across, canvas units: how large the sparkles may be.
        let extent: Float
    }
    /// The painter tapped Refine before the final template was there (`askForRefine()`): it opens
    /// as soon as it is.
    private(set) var refineAsked = false
    /// The painter tapped Start Painting before the painting was made (`askForStart()`): it starts
    /// as soon as it is (`startsNow`). Called off wherever a waiting Refine is, and by Reset to
    /// Suggested: a changed setting (a touch heard or not), a new photo, a failed generation.
    private(set) var startAsked = false
    /// Paint Now (painting-company row 239): a picture picked on the Paint page opens as a
    /// painting, at the painter's Painting Length, with no preview step: the preview shows only
    /// the picture forming and starts by itself (`TemplatePreviewView`). Set by the page for each
    /// pick; a resumed draft, a page from scratch and the demos that open on a preview leave it
    /// off, and so keep the preview and its sliders.
    var paintsNow = false
    /// The painting's name as typed; empty means `defaultTitle`.
    var title = ""
    /// The sample's name, or the date for a photo; a drawing on Blank's own name once the photo
    /// is gone from it (Refine's Start From), as a page from scratch is named (QA, November 3:
    /// a sailboat drawn on Blank was called "Red Fuji").
    var defaultTitle: String {
        if refinements.start == .blank { return blankTitle }
        return photoDefaultTitle
    }
    /// The photo's default name: the sample's, a file's own, or one given (`titleIsGiven`).
    private var photoDefaultTitle = ""
    /// The photo's default name is one the app gave it (the day it was taken, or today:
    /// `PhotoNaming`), not a name it came with: a painting created under it isn't named
    /// yet (`ArtworkDraft.isNamed`).
    private(set) var titleIsGiven = false
    /// Whether the painting is created with a name of its own: typed, or the photo's (a library
    /// picture's, a file's), not one the app gave.
    var isNamed: Bool {
        !titleIsGiven || defaultTitle != photoDefaultTitle
            || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// The default name of a drawing on Blank, fixed for the flow so a draft resumed another day
    /// keeps it.
    private var blankTitle = ""
    /// Names the photo, new with each one chosen and the draft's for a photo resumed from one.
    private(set) var photoID = UUID()

    /// The name the painting is created with: the trimmed title, or the default.
    var resolvedTitle: String { CreateDraft.resolvedTitle(typed: title, default: defaultTitle) }

    /// The trail the edits on screen made, kept with the draft (`Drafts.keep`): nil until every
    /// one of them has been laid on the base of the settings and inputs now (a slider moved or
    /// a text corrected leaves the old base's trail until the new one is laid).
    var keptTrail: EditTrail.Kept? {
        guard let trail, trail.edits == refinements.edits, trailKey == currentKey else { return nil }
        return trail.kept
    }

    /// The trail on screen once it has laid every edit on the base of the settings and inputs now
    /// (as `keptTrail`), for what is saved to work out from (`TemplateRefinements.saving(trail:)`,
    /// `Drafts.keep`): the trail itself, not what it keeps, since a page from scratch folds its
    /// first edits into the template it kept for them. Read at every edit, so it compares only
    /// the counts: `saving(trail:)` compares the edits themselves, off the main actor, and saves
    /// no trail of others (painting-company row 405: tens of thousands of edits).
    var savingTrail: EditTrail? {
        guard let trail, trailKey == currentKey, trail.edits.count == refinements.edits.count else { return nil }
        return trail
    }

    /// The painting is drawn on a blank start (a page from scratch, or Refine's Start From ›
    /// Blank): its base is the photo as one area, which no slider changes, so the preview offers
    /// none (painting-company row 405). So is a generated start frozen past
    /// `TemplateRefinements.maximumEdits` edits (`isFrozen`): its base is the painting itself.
    var isBlankStart: Bool { isScratch || refinements.start == .blank || refinements.isFrozen }

    /// Whether Start From may choose the base: not once edits are folded into it
    /// (`TemplateRefinements.folded`), though none is left to lay (every one folded, or the last
    /// fill tapped away): Generated would make a base from the photo, and drop them all.
    var canChooseStart: Bool { refinements.folded == 0 }

    /// What `Drafts` keeps of this flow: nil until the photo has refinements, and while its
    /// settings are being chosen (the sliders don't hold them yet).
    var draft: CreateDraft? {
        guard let source, !isChoosingSettings, !refinements.isEmpty, !isPractice else { return nil }
        // A blank page with nothing drawn on it is nothing to keep.
        guard !isScratch || refinements.changeCount > 0 else { return nil }
        return CreateDraft(
            photoID: photoID, title: title, defaultTitle: defaultTitle, settings: settings, lines: lines,
            sampleName: source.sampleName, refinements: refinements, scratch: isScratch ? true : nil,
            suggested: suggested, givenTitle: titleIsGiven ? true : nil)
    }

    var colorCount: Double
    var detail: Double
    var smoothness: Double

    /// Settings tried per photo: five where there are cores for them, three on smaller devices
    /// so a suggestion stays within its time budget.
    nonisolated static var maxCandidates: Int { ProcessInfo.processInfo.activeProcessorCount < 6 ? 3 : 5 }

    @ObservationIgnored private var importance: PaintCore.Grid<Float>?
    @ObservationIgnored private var draftImage: RGBAImage?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var fullTask: Task<Void, Never>?
    @ObservationIgnored private var draftTask: Task<Void, Never>?
    @ObservationIgnored private var draftToken = UUID()
    @ObservationIgnored private var draftPending = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refiningID = 0
    /// Identifies the photo being loaded, so a late first draft of an earlier one is dropped.
    @ObservationIgnored private var loadID = 0
    /// The photo's latest full-resolution templates as the generator made them (no edits) and
    /// what they were made with, newest first: stepping back to one (a text correction undone, a slider put
    /// back) lays the edits on it again without generating.
    @ObservationIgnored private var made: [Made] = []
    /// The stage pictures the newest full-resolution base showed as it was made, with The
    /// Making-of on, so that its show plays them rather than making the base again
    /// (`makingOfSource`; painting-company row 361).
    @ObservationIgnored private var shownStages: (key: BaseKey, palette: [PaletteColor]?, snapshots: [PipelineSnapshot])?

    /// How many base templates are kept for stepping back (`made`).
    var rememberedBases: Int { made.count }

    /// A picture's making done before it was picked (Tonight's Picture, `TonightAhead`): what
    /// `begin` would decode, analyze, choose and make of it, which it takes instead.
    nonisolated struct MadeAhead: Sendable {
        let decoded: Decoded
        let prepared: Prepared
        let decision: AutoDecision
        /// The settings the decision puts on the sliders (`settings` once adopted), and the base
        /// template they make of the photo.
        let settings: GenerationSettings
        let template: Template
    }

    /// The picture made ahead that the photo being loaded takes (`load(sample:)`, `begin`).
    @ObservationIgnored private var madeAhead: MadeAhead?
    /// Where Tonight's Picture made ahead is taken from: `TonightAhead.shared` when nil (a test
    /// gives its own).
    @ObservationIgnored var ahead: TonightAhead?

    private struct Made {
        let settings: GenerationSettings
        /// The generator inputs it was made with (`TemplateRefinements.generatorInputs`).
        let refinements: TemplateRefinements
        /// The paints it was made of (`TemplateRefinements.pin`), nil when they were chosen.
        let palette: [PaletteColor]?
        let template: Template
    }

    /// A base made earlier of these settings and inputs, and of the paints a base of them is made
    /// of now: a base made before the pin chose its own paints, which a pinned one wouldn't. A
    /// resumed draft's own base (`homeKey`) stands for its settings and inputs whatever its paints:
    /// it is the base the painter refined.
    private func madeBase(settings: GenerationSettings, inputs: TemplateRefinements) -> Made? {
        let key = BaseKey(settings: settings, inputs: inputs)
        let palette = pinnedPalette(for: settings, inputs: inputs)
        return made.first { $0.settings == settings && $0.refinements == inputs && (key == homeKey || $0.palette == palette) }
    }

    /// The paints a base of `settings` and `inputs` is made of now (`TemplateRefinements.pinnedPalette`),
    /// but for a base the pin's paints were taken from in this flow (`pinOrigins`): made of this
    /// photo again, it is that base, paints chosen and all, so a slider put back gives it back bit
    /// for bit.
    private func pinnedPalette(for settings: GenerationSettings, inputs: TemplateRefinements) -> [PaletteColor]? {
        guard !pinOrigins.contains(BaseKey(settings: settings, inputs: inputs)) else { return nil }
        return refinements.pinnedPalette(for: settings)
    }

    /// The settings and inputs of the bases the pin's paints were taken from that chose their own
    /// paints of this flow's photo (not a resumed draft's kept base, made of the photo before its
    /// JPEG, nor a base made of a pin).
    @ObservationIgnored private var pinOrigins: [BaseKey] = []
    /// Whether the base on screen chose its own paints of this flow's photo (`pinOrigins`).
    @ObservationIgnored private var trailMadeHere = false
    /// A resumed draft's settings and inputs, whose base (the one it kept, made of the photo
    /// itself) `made` keeps for as long as the flow has the photo.
    @ObservationIgnored private var homeKey: BaseKey?

    /// Takes the pin (`TemplateRefinements.Pin`) from the base the edits are laid on, once there
    /// are edits and none was taken: the first edit's, or a draft's from before pins, whose
    /// first base laid is the one its later bases keep the paints of; and a base laid with edits
    /// for another number of paints than any the pin keeps gives that number's (`Pin.others`).
    private func takePin() {
        guard !refinements.edits.isEmpty, let trail, let key = trailKey else { return }
        let count = key.settings.colorCount
        guard refinements.pin?.palette(for: count) == nil else { return }
        let unpinned = refinements
        if refinements.pin == nil {
            // A pin taken again (the edits were undone to none) has origins of its own.
            pinOrigins = []
            refinements.pin = TemplateRefinements.Pin(base: trail.base, colorCount: count)
        } else {
            refinements.pin?.others.append(.init(colorCount: count, palette: trail.base.palette))
        }
        if trailMadeHere, key != homeKey { pinOrigins.append(key) }
        // The template on screen is still these refinements' (Start compares them).
        if var shown = preview, !shown.isDraft, shown.refinements == unpinned {
            shown.refinements = refinements
            preview = shown
        }
    }

    /// The refinements carried onto `base` (`TemplateRefinements.rebased`), made theirs, and the
    /// painter told of repaints sent on to another paint.
    private func rebase(onto base: Template, colorCount: Int) {
        let rebase = refinements.rebased(onto: base, colorCount: colorCount)
        guard rebase.refinements != refinements else { return }
        refinements = rebase.refinements
        if rebase.repainted > 0 { say(.repainted(rebase.repainted)) }
    }

    /// What a base template is made of: the settings and the refinements' generator inputs.
    private struct BaseKey: Equatable {
        let settings: GenerationSettings
        let inputs: TemplateRefinements
    }

    private var currentKey: BaseKey { BaseKey(settings: settings, inputs: refinements.generatorInputs) }

    /// The base template on screen with the edits laid on it, and what it is the base of.
    @ObservationIgnored private var trail: EditTrail? {
        didSet {
            // A trail made after a memory warning (composed again, resumed) keeps fewer too.
            if memoryShort, trail?.isRelieved == false { trail?.relieve() }
            let left = trail?.replayed.left ?? 0
            if left != leftOut { leftOut = left }
        }
    }
    /// How many of the edits the template on screen leaves out (they no longer fit a base made
    /// again): they stay in the refinements, so a correction undone brings them back, but they
    /// aren't changes the painting shows.
    private(set) var leftOut = 0
    /// The painter's changes the template on screen shows: Refine's and the preview's "N changes".
    var shownChangeCount: Int { max(0, refinements.changeCount - leftOut) }
    /// A resumed draft's trail as it kept it (`Drafts.Opened.kept`), and the settings and inputs
    /// its base was made of (the draft's): the first full resolution of those is the kept base
    /// with its edits as laid, nothing made or laid again. The base was made of the photo
    /// itself, the draft keeps a JPEG of it: made again, it would not be the base the painter
    /// refined.
    @ObservationIgnored private var resumeKept: (trail: EditTrail.Kept, key: BaseKey)?
    @ObservationIgnored private var trailKey: BaseKey?
    /// Edits numbered as sent, and the newest whose turn has come (`MARK: Refine`).
    @ObservationIgnored private var sentEdits = 0
    @ObservationIgnored private var handledEdits = 0
    /// The newest edit, by its number, whose turn changed the refinements (`keeping`).
    @ObservationIgnored private var keptEdits = 0
    /// The numbered edit queued last, while nothing has been queued after it: an Undo sent now
    /// answers for it (`undo()`). Any other change queued (`enqueue`) releases it.
    @ObservationIgnored private var lastQueuedEdit: Int?
    /// The system warned that memory is short (`relieveMemory`): every trail the flow shows keeps
    /// fewer templates, those made later too (a warning while there is none included), until
    /// another photo comes (`forgetEdits`).
    @ObservationIgnored private var memoryShort = false
    /// How many edits the newest base left out, as the painter was last told.
    @ObservationIgnored private var leftOutEdits = 0
    /// Refine's changes run one after another (`enqueue`); a new photo makes the ones waiting moot.
    @ObservationIgnored private var refineQueue: Task<Void, Never>?
    @ObservationIgnored private var refineEpoch = 0
    /// Refine was cancelled and hasn't opened again: a color its card or Edit Paint still had
    /// waiting as the screen went (`RefinePendingPick.flush`) isn't laid over what Cancel put back.
    @ObservationIgnored private(set) var refiningCancelled = false
    @ObservationIgnored private var noteTask: Task<Void, Never>?

    /// How many full-resolution templates `made` keeps: a template is 10–20 MB, most of it the
    /// region map; a setting further back is made again.
    static let madeKept = 3

    /// The sliders start at the generator's defaults; a photo moves them to its suggestion.
    init(
        paintingLength: PaintingLength = Preferences().paintingLength, lineArt: LineArtSettings = LineArtSettings(),
        previewStyle: PreviewStyle = .default
    ) {
        self.paintingLength = paintingLength
        self.previewStyle = previewStyle
        self.baseLineArt = lineArt.normalized
        let initial = GenerationSettings()
        colorCount = Double(initial.colorCount)
        detail = Double(initial.detail)
        smoothness = Double(initial.smoothness)
        memoryWarnings = MemoryWarnings { [weak self] in self?.relieveMemory() }
    }

    /// The system's memory warnings, while the flow lives (`relieveMemory`).
    @ObservationIgnored private var memoryWarnings: MemoryWarnings?

    /// Memory is short: in its turn, the edit trail keeps fewer of the templates it laid
    /// (`EditTrail.relieve(to:)`); what shows is the same, and an Undo far back lays a longer stretch.
    /// Whether the trail on screen keeps no more than a memory warning leaves (the tests' view).
    var trailIsRelieved: Bool { trail?.isRelieved ?? false }

    func relieveMemory() {
        memoryShort = true
        // Not a change of the painter's: an Undo waiting for an edit still answers for it.
        let claim = lastQueuedEdit
        enqueue { [self] in trail?.relieve() }
        lastQueuedEdit = claim
    }

    var settings: GenerationSettings {
        GenerationSettings(
            colorCount: Int(colorCount.rounded()), detail: Float(detail), smoothness: Float(smoothness), lineArt: lineArt,
            tuning: isDrawing ? PipelineTuning() : tuning,
            drawing: isDrawing ? DrawingSettings(palette: drawingPalette) : nil, paintMix: isDrawing ? nil : paintMix
        ).normalized
    }

    /// How a new painting's paints are mixed: beauty paint (PaintCore's `PaintMix.beauty`: rich
    /// paint, a kit's paints with their hues spread, `LivelyPaint` on `KitPaint`, and a face
    /// painted with paints of its own, `FacePaints`, so the painting may have a few more paints
    /// than were asked for; then mixed for beauty over likeness, `BeautyPaint`)
    /// in SideStore and Debug builds, until it is chosen for a release (painting-company rows
    /// 191, 326, 344, 360); the regions' own colors in the release. A drawing's paints come from its palette set. The
    /// painting records it, so it regenerates as it was made.
    nonisolated static let newPaintMix: PaintMix? = .beauty

    /// How a new painting's subject is cut and what its suggestion values: in SideStore and
    /// Debug builds, as the paintings are with kit paint (painting-company row 191), the
    /// subject's body in fewer, larger cells, the face kept (`PipelineTuning.subjectCellSize`),
    /// a large face in broad tones, its eyes kept (`faceCellSize`; Auto's drafts have no eyes,
    /// so it scores a face's cells as importance sizes them, a few too many), and Auto scoring the finished painting (`AutoTaste.finished`), so its time band doesn't
    /// buy the detail back; the release's are the defaults. Its paints are at least one and a
    /// half just-noticeable differences apart (`paintSpacing`): a high Colors setting made
    /// paints a painter couldn't tell apart, side by side in the tray. The tuning is recorded
    /// with the painting like the mix, so a painting made before keeps its paints when remade;
    /// the taste is in no painting (decisions are never stored).
    nonisolated static let newTuning = PipelineTuning(subjectCellSize: 2.5, faceCellSize: 3, paintSpacing: 1.5)
    nonisolated static let newTaste = AutoTaste.finished

    /// The mix and tuning of the settings: a new photo's (`newPaintMix`, `newTuning`), or the
    /// ones a resumed draft recorded, so a draft saved before keeps its kept base and paints.
    private(set) var paintMix: PaintMix? = CreateModel.newPaintMix
    private(set) var tuning: PipelineTuning = CreateModel.newTuning

    /// A suggestion's settings with the paints mixed and the subject cut as the sliders' are:
    /// Auto chooses the colours and detail, and a resumed draft's own mix and tuning are laid
    /// on its choice, so the detents still read as the suggestion.
    func mixed(_ suggested: GenerationSettings) -> GenerationSettings {
        var settings = suggested
        if settings.drawing == nil {
            settings.paintMix = paintMix
            settings.tuning = tuning
        }
        return settings
    }

    /// The photo's settings are still being chosen: the sliders wait for them.
    var isChoosingSettings: Bool {
        switch phase {
        case .loading, .analyzing, .suggesting: true
        default: false
        }
    }

    /// Refine can open: it draws on the final template, because its edits are in the canvas units
    /// of the template it is shown and are laid unscaled on whichever template is made next (a
    /// draft's canvas is smaller than the full one's, and a Detail change moves the full one's).
    var canRefine: Bool { !isChoosingSettings && isFinal }

    /// Refine can be tapped: it opens now (`canRefine`), or as soon as the final template is made
    /// (`askForRefine()`), which a full-resolution generation takes tens of seconds to do on a
    /// phone. Not while the photo's settings are chosen, nor after a generation failed (the status
    /// says so): no final template is on its way then.
    var canAskForRefine: Bool {
        if canRefine { return true }
        guard source != nil, !isChoosingSettings else { return false }
        if case .failed = phase { return false }
        return true
    }

    /// Refine was tapped and waits for the final template.
    var isWaitingToRefine: Bool { refineAsked && !canRefine }

    /// Refine, asked for earlier, can open: the final template is made. (A thumb on a slider has
    /// called the wait off already, `setAdjusting`; `isAdjusting` is no part of this, as a drag
    /// whose end never came would keep Refine from opening for good.)
    var opensRefine: Bool { refineAsked && canRefine }

    /// A tap on Refine before the final template is made: Refine opens when it is, unless the
    /// painter goes back to the sliders (`setAdjusting`), starts the painting or changes the photo
    /// first.
    func askForRefine() {
        guard !canRefine, canAskForRefine else { return }
        refineAsked = true
        trace("Refine asked for")
    }

    /// Refine opened, or is not wanted any more.
    func withdrawRefine() {
        refineAsked = false
        trace("Refine opens")
    }

    /// Start Painting, asked for early, can go: the settings are chosen and the full resolution is
    /// there.
    var startsNow: Bool { startAsked && !isChoosingSettings && isFinal }

    /// A tap on Start Painting before the painting is made: it starts once it is
    /// (`TemplatePreviewView.startsEarly`), unless something calls it off first.
    func askForStart() {
        guard source != nil else { return }
        startAsked = true
        trace("Start asked for")
    }

    /// The start asked for goes, or is not wanted any more.
    func withdrawStart() {
        guard startAsked else { return }
        startAsked = false
        trace("Start asked for is withdrawn or goes")
    }

    /// The preview matches the settings and refinements at full resolution.
    var isFinal: Bool {
        guard let preview else { return false }
        return !preview.isDraft && preview.settings == settings && preview.refinements == refinements
    }

    /// The lines of text the app found in the photo, for Refine to show; none for classic line art.
    var foundText: [[SIMD2<Float>]] { lineArtInput?.writing ?? [] }

    /// Whether the template draws from the line-art inputs, where lines can be drawn and erased
    /// and the text corrections apply; or it is a Tool Guide's practice picture, which is drawn
    /// on alike (the evening has no text; Writing's note brings its own input).
    var hasLineArtInput: Bool { lineArtInput != nil || isPractice || isDrawing || isScratch }

    /// The flow is a Tool Guide page's practice (`practice(_:scene:)`).
    private(set) var isPractice = false

    /// Takes refinements as they are: a change to the generator's inputs makes the template again
    /// at full resolution (Refine shows what the painter did over the last full template until the
    /// new one has it, so a draft would only coarsen the lines meanwhile); a change to the edits
    /// alone lays them on the template on screen, without generating (`converge`).
    func refine(_ refinements: TemplateRefinements) {
        if take(refinements) { enqueue { [self] in await converge() } }
    }

    // MARK: Choosing a photo

    func load(sample: Sample) {
        guard let url = sample.url else {
            phase = .failed(CreateError.unreadable.localizedDescription)
            return
        }
        #if UNRELEASED
        if sample.isThumbnailOnly {
            // A night's picture from the museums is painted from its full picture, never its thumbnail.
            let id = sample.id
            begin(defaultTitle: sample.title, sampleName: sample.id) {
                try await Self.decode(url: try await Nights.shared.fullPicture(for: id))
            }
            return
        }
        #endif
        // Tonight's Picture made ahead of its pick, of this very picture, length and line art
        // (`TonightAhead`): what follows takes it in place of making it.
        if let key = TonightAhead.key(for: sample, paintingLength: paintingLength, lineArt: baseLineArt),
           let made = (ahead ?? .shared).take(key) {
            madeAhead = made
            begin(defaultTitle: sample.title, sampleName: sample.id) { made.decoded }
            return
        }
        begin(defaultTitle: sample.title, sampleName: sample.id) { try await Self.decode(url: url) }
    }

    func load(item: PhotosPickerItem) {
        begin(defaultTitle: Self.photoTitle(), sampleName: nil, givenTitle: true) { [self] in
            let data = try await photoData(of: item)
            await nameAfterCaptureDate(of: data)
            return try await Self.decode(data: data)
        }
    }

    /// The photos this flow has read from the library, newest first, by the picker's asset
    /// identifier. `PhotoSourceView` resets the inline picker's selection after each pick so the
    /// same photo can be picked again, and the item the picker then gives for a photo it gave
    /// before carries the identifier and no content types: `loadTransferable` answers nil, however
    /// often it is asked (CI, Oct 17: three content types the first time, none the second). The
    /// copy read the first time stands in. The full system picker (Browse All, iPhone's Choose
    /// Photo) is made without a photo library, so its items carry no identifier: nothing is kept.
    @ObservationIgnored private var pickedPhotos: [PickedPhoto] = []

    private struct PickedPhoto {
        let identifier: String
        let data: Data
    }

    /// How many photos `pickedPhotos` keeps: a photo is a few megabytes.
    private static let pickedPhotosKept = 3

    private func photoData(of item: PhotosPickerItem) async throws -> Data {
        let identifier = item.itemIdentifier
        if let data = try await item.loadTransferable(type: Data.self) {
            if let identifier { keepPickedPhoto(data, identifier: identifier) }
            return data
        }
        guard let identifier, let kept = pickedPhotos.first(where: { $0.identifier == identifier }) else {
            throw CreateError.unreadable
        }
        Log.create.notice("The picker had no data for a photo it gave before: using the copy kept from then")
        return kept.data
    }

    private func keepPickedPhoto(_ data: Data, identifier: String) {
        pickedPhotos.removeAll { $0.identifier == identifier }
        pickedPhotos.insert(PickedPhoto(identifier: identifier, data: data), at: 0)
        if pickedPhotos.count > Self.pickedPhotosKept { pickedPhotos.removeLast(pickedPhotos.count - Self.pickedPhotosKept) }
    }

    /// A photo of a drawing from the library: the sheet is cleaned and its lines become the
    /// painting (`isDrawing`).
    func load(drawing item: PhotosPickerItem) {
        begin(defaultTitle: Self.photoTitle(), sampleName: nil, drawing: true, givenTitle: true) { [self] in
            let data = try await photoData(of: item)
            await nameAfterCaptureDate(of: data)
            return try await Self.decode(data: data)
        }
    }

    /// From Scratch (painting-company row 231): a blank page to draw and paint everything on, with
    /// no photo behind it. The page is plain paper made here, the base Blank from the start, and
    /// Refine opens on it as soon as it is made (`opensRefine`).
    func loadScratch() {
        begin(defaultTitle: Self.scratchTitle(), sampleName: nil, scratch: true) { try await Self.blankPage() }
    }

    /// This flow's page from scratch, drawn on: From Scratch tapped again after Back opens it
    /// again in Refine (`reopenScratch`), where a fresh page would replace its draft at the first
    /// line (QA, November 5: the drawing seemed lost).
    var hasScratchDrawing: Bool { isScratch && refinements.changeCount > 0 && canRefine }

    func reopenScratch() {
        guard hasScratchDrawing else { return }
        refineAsked = true
        trace("The page from scratch again: Refine asked for")
    }

    /// The paper a page from scratch is drawn on: white, square, so it suits a phone and an iPad
    /// either way up, and large enough that the canvas is what a photo's would be
    /// (`GenerationSettings.workingSize`).
    @concurrent
    private static func blankPage() async throws -> Decoded {
        try Decoded(RGBAImage(width: blankPageSide, height: blankPageSide, fill: SIMD4(255, 255, 255, 255)))
    }

    nonisolated static let blankPageSide = 1500

    /// A page from scratch's own name: the date, as a photo's is, after "Drawing".
    static func scratchTitle() -> String {
        let date = Date.now.formatted(.dateTime.month(.wide).day())
        return String(localized: "create.scratch.title", defaultValue: "Drawing, \(date)",
                      comment: "Default name of a painting started From Scratch on a blank page; the argument is today's month and day, e.g. “November 4”")
    }

    /// A photo of a drawing from the camera or a file (`isDrawing`).
    func load(drawingData: Data, title: String? = nil) {
        begin(defaultTitle: title ?? Self.photoTitle(), sampleName: nil, drawing: true, givenTitle: title == nil) { [self] in
            if title == nil { await nameAfterCaptureDate(of: drawingData) }
            return try await Self.decode(data: drawingData)
        }
    }

    /// `title` names the painting when the photo came with a name (an opened file); without
    /// one, the date does.
    func load(imageData: Data, title: String? = nil) {
        begin(defaultTitle: title ?? Self.photoTitle(), sampleName: nil, givenTitle: title == nil) { [self] in
            if title == nil { await nameAfterCaptureDate(of: imageData) }
            return try await Self.decode(data: imageData)
        }
    }

    /// Picks up a draft (`Drafts`): its photo, title and refinements, with the settings the
    /// painter left on the sliders. The suggestion is still made, for Reset to Suggested and the
    /// sliders' detents, but the draft's settings are the ones generated.
    func load(draft: CreateDraft, photo: Data, kept: EditTrail.Kept? = nil) {
        paintingLineArt = nil
        // A drawing's draft keeps the cleaned sheet as its photo: nothing to clean again.
        begin(defaultTitle: draft.defaultTitle, sampleName: draft.sampleName, resuming: draft, kept: kept,
              drawing: draft.settings.drawing != nil, cleaned: true, scratch: draft.scratch == true) {
            try await Self.decode(data: photo)
        }
    }

    /// A painting's ✎ Change (painting-company row 239): its photo, settings and refinements,
    /// ready for the drawing tools (`PaintingChangeView`). With no edits its template is its
    /// base, kept as the trail, so nothing is made again; with edits and `trail`, the base and
    /// what laying them did that its last Done kept (`ArtworkStore.KeptTrail`), the same, the
    /// template standing as the edits laid on it; with edits and no trail (a painting changed
    /// before trails were kept, or one whose trail no longer fits it) the base is made again
    /// from the photo with its pinned paints and the edits laid. Nothing is suggested and no
    /// draft is kept: Done gives the painting its new template (`Library.adopt`).
    /// `saved` is the painting's own refinements when `refinements` are others (edits a ✎ Change
    /// left unsaved): the unsaved edits are laid on the painting's own trail when they were made
    /// on the same generator inputs, not on a base made again from `source.jpg`, which can come
    /// out another (347 areas, then 344).
    /// `base`: a page from scratch's folded base (`TemplateRefinements.folded`,
    /// `ArtworkStore.File.base`), which its edits are laid on when no trail was kept; with none
    /// to read, its painting is its base, every edit folded (`foldingAll`), and the unsaved edits
    /// after its own still come back.
    func load(
        artwork: Artwork, photo: Data, template: Template, refinements given: TemplateRefinements, saved painting: TemplateRefinements? = nil,
        trail: ArtworkStore.KeptTrail? = nil, base folded: Template? = nil
    ) {
        changedPaintNames = SharedPainting.Nicknames(seed: artwork.nicknameSeed, version: artwork.nicknameVersion)
        var refinements = given
        var own = painting ?? given
        func fits(_ base: Template) -> Bool { base.width == template.width && base.height == template.height }
        let trail = trail.flatMap { trail in
            trail.made.count == own.edits.count && TemplateEditor.sameRules(trail.editor, own.editorVersion) && fits(trail.base) ? trail : nil
        }
        let folded = folded.flatMap { fits($0) ? $0 : nil }
        if own.folded > 0 {
            // Unsaved edits are laid on the painting's own folded base, or not at all.
            if refinements.generatorInputs != own.generatorInputs { refinements = own }
            // A folded painting's base lost: the painting stands in for it, every edit of its own
            // folded, and unsaved edits that went on from them are laid after.
            if folded == nil, trail == nil, !own.edits.isEmpty {
                let all = own.foldingAll()
                if refinements.edits.starts(with: own.edits) {
                    refinements.folded = all.folded
                    refinements.edits = Array(refinements.edits.dropFirst(own.edits.count))
                } else {
                    refinements = all
                }
                own = all
            }
        }
        let blank = refinements.start == .blank
        let saved = CreateDraft(
            photoID: UUID(), title: artwork.title, defaultTitle: artwork.title, settings: artwork.settings, lines: 0.5,
            sampleName: artwork.sampleName, refinements: refinements, scratch: blank ? true : nil)
        // The painting's template is its base with its own edits laid: with none, it is the base;
        // with some, the base its last Done kept beside it (`ArtworkStore.KeptTrail`), so neither
        // the base nor the edits are made again.
        let kept: EditTrail.Kept?
        if own.generatorInputs != refinements.generatorInputs {
            kept = nil
        } else if own.edits.isEmpty {
            kept = EditTrail.Kept(base: template, edits: [], made: [], template: template, editor: own.editorVersion)
        } else if let trail {
            kept = EditTrail.Kept(base: trail.base, edits: own.edits, made: trail.made, template: template, editor: trail.editor)
        } else if own.folded > 0, let folded {
            // A page from scratch's edits laid again on the base its folded ones made: nothing
            // makes that base from the photo.
            kept = EditTrail.Kept(base: folded, edits: [], made: [], template: folded, editor: own.editorVersion)
        } else {
            kept = nil
        }
        begin(defaultTitle: artwork.title, sampleName: artwork.sampleName, resuming: saved, kept: kept,
              drawing: artwork.settings.drawing != nil, cleaned: true, scratch: blank, suggests: false,
              lineArt: artwork.settings.lineArt) {
            try await Self.decode(data: photo)
        }
    }

    /// Refine's Tool Guide: a practice picture as the photo, ready to refine. The evening
    /// (PaintCore's `RefinePractice`) is its template of `scene` at once, never generated: its
    /// pages offer neither Start From nor the text corrections, and have no sliders. Writing's
    /// note (`RefinePracticeNote`) is generated as a photo is, from the line-art input it comes
    /// with, so its corrections make it again as they do a painting's. Nothing is saved: the
    /// flow is the page's own, no draft's.
    func practice(_ picture: RefinePracticePicture, scene: RefinePracticeScene) {
        forgetPhoto()
        isPractice = true
        let photo = scene == .note ? picture.note : picture.evening
        source = Source(image: photo.image, preview: photo.preview, sampleName: nil)
        phase = .loading
        guard let evening = scene.evening else {
            lineArtInput = picture.noteLineArt
            startGeneration(draftFirst: false)
            return
        }
        let load = loadID
        let settings = self.settings, inputs = refinements, style = previewStyle
        let base = picture.template(evening)
        loadTask = Task {
            do {
                let shown = try await Self.laid(base, settings: settings, refinements: inputs, style: style)
                guard load == loadID else { return }
                remember(base, settings: settings, refinements: inputs.generatorInputs, palette: nil)
                trailMadeHere = false
                show(shown)
                trailKey = BaseKey(settings: settings, inputs: inputs.generatorInputs)
                phase = .ready
            } catch is CancellationError {
            } catch {
                guard load == loadID else { return }
                Log.create.error("The practice picture failed: \(String(describing: error), privacy: .public)")
                phase = .failed(CreateError.renderFailed.localizedDescription)
            }
        }
    }

    /// A photo that never arrived (the camera's shot couldn't be read): shown in place of the
    /// preview.
    func fail(_ error: CreateError) {
        forgetPhoto()
        phase = .failed(error.localizedDescription)
    }

    /// Lets go of everything the flow held of its photo, as if it had none: the one place a
    /// photo's state is reset (`begin`, `practice`, `fail`), so a field added to it is reset by
    /// all three. Each then sets `phase` and what it knows of the new photo. What holds for every
    /// photo stays: the sliders (`colorCount`, `detail`, `smoothness`, `lines`; a photo's
    /// suggestion or draft moves them), `drawingPalette`, `paintsNow` (the page sets it for each
    /// pick), `changedPaintNames` (a ✎ Change's flow is its painting's alone), and `isAdjusting`
    /// and `refiningCancelled`, which follow the painter's hands on the sliders and in Refine.
    private func forgetPhoto() {
        cancelAll()
        paintingLineArt = nil
        isPractice = false
        isDrawing = false
        isScratch = false
        resumeKept = nil
        homeKey = nil
        pinOrigins = []
        photoDefaultTitle = ""
        titleIsGiven = false
        blankTitle = ""
        title = ""
        photoID = UUID()
        source = nil
        preview = nil
        stats = nil
        importance = nil
        lineArtInput = nil
        linesFound = nil
        draftImage = nil
        decision = nil
        suggested = nil
        settingsOrigin = nil
        paintMix = Self.newPaintMix
        tuning = Self.newTuning
        refinements = TemplateRefinements()
        made = []
        shownStages = nil
        madeAhead = nil
        // A generation still finishing belonged to the photo that is gone.
        loadID += 1
        forgetEdits()
        progress = 0
    }

    /// `drawing`: the photo is a drawing on paper (`isDrawing`), cleaned on the way in unless
    /// `cleaned` already (a draft's photo).
    private func begin(
        defaultTitle: String, sampleName: String?, resuming saved: CreateDraft? = nil, kept: EditTrail.Kept? = nil,
        drawing: Bool = false, cleaned: Bool = false, scratch: Bool = false, suggests: Bool = true,
        lineArt paintings: LineArtSettings? = nil, givenTitle: Bool = false,
        decode: @escaping () async throws -> Decoded
    ) {
        // A picture made ahead of its pick (`load(sample:)`), for this photo alone.
        let early = madeAhead
        // Anything typed for the last photo goes, and a new photo's mix and tuning come, unless it
        // is a draft's (`resume` puts those back).
        forgetPhoto()
        // A painting's own line art (its ✎ Change), read by the inputs prepared below too.
        paintingLineArt = paintings
        isDrawing = drawing
        isScratch = scratch
        if let set = saved?.settings.drawing?.palette { drawingPalette = set }
        resumeKept = saved.flatMap { saved in
            kept.map { ($0, BaseKey(settings: saved.settings, inputs: saved.refinements.generatorInputs)) }
        }
        homeKey = resumeKept?.key
        // A new photo gets a new default name.
        photoDefaultTitle = defaultTitle
        titleIsGiven = saved.map { $0.givenTitle == true } ?? givenTitle
        // A draft on Blank (or a page from scratch) saved its drawing's name as its default.
        blankTitle = scratch || saved?.refinements.start == .blank ? defaultTitle : Self.scratchTitle()
        if let saved {
            title = saved.title
            photoID = saved.photoID
            refinements = saved.refinements
        }
        if scratch { refinements.start = .blank }
        // What the draft's settings made of the photo itself, which the draft's JPEG of it would
        // not make again: kept for coming back to them too.
        if let resumed = resumeKept {
            remember(resumed.trail.base, settings: resumed.key.settings, refinements: resumed.key.inputs, palette: nil)
        }
        phase = .loading
        let load = loadID
        let preference = paintingLength
        let lineArt = paintingLineArt ?? baseLineArt
        // A suggestion's candidates have no edge map: as line art the first would be every edge
        // between its regions, which the painting won't draw, so line art waits for the winner.
        // Nor does a draft show the suggestion: the painter's settings are what it generates.
        let firstDraft: (@Sendable (Preview) -> Void)? =
            previewStyle == .painting && saved == nil ? Self.firstDraftHandler(for: self, load: load) : nil
        trace("Loading")
        loadTask = Task {
            do {
                var decoded = try await decode()
                try Task.checkCancellation()
                trace("Decoded")
                if scratch {
                    // Paper alone: nothing to analyze or suggest, the base the page as one area,
                    // and Refine is where the picture is made.
                    source = Source(image: decoded.image, preview: decoded.preview, sampleName: nil)
                    draftImage = nil
                    refineAsked = true
                    trace("A blank page: Refine asked for")
                    if let saved {
                        // A drawing from scratch kept as a draft: its settings, its edits.
                        resume(saved, suggestion: nil)
                    } else {
                        apply(GenerationSettings())
                        phase = .ready
                        startGeneration(draftFirst: false)
                    }
                    return
                }
                if drawing {
                    // The sheet cleaned is the photo from here on: the painting's own photo, what
                    // the comparison and the photo peek show, and what a regeneration reads.
                    if !cleaned { decoded = try await Self.cleanDrawing(decoded) }
                    try Task.checkCancellation()
                    source = Source(image: decoded.image, preview: decoded.preview, sampleName: sampleName)
                    draftImage = nil
                    if let saved {
                        resume(saved, suggestion: nil)
                    } else {
                        // Nothing is suggested, and the last photo's sliders mean nothing here:
                        // the drawing's canvas and curve fit come from the defaults.
                        apply(GenerationSettings())
                        phase = .ready
                        startGeneration(draftFirst: false)
                    }
                    return
                }
                source = Source(image: decoded.image, preview: decoded.preview, sampleName: sampleName)
                phase = .analyzing
                // Made ahead, it was analyzed and its settings chosen then, as they would be now.
                let prepared: Prepared
                if let early {
                    prepared = early.prepared
                } else {
                    let found = FormingShow.isOn ? Self.linesFoundHandler(for: self, load: load) : nil
                    prepared = try await Self.prepare(decoded, lineArt: lineArt, found: found)
                }
                try Task.checkCancellation()
                trace("Analyzed")
                importance = prepared.importance
                lineArtInput = prepared.lineArt
                if FormingShow.isOn, linesFound == nil { linesFound = prepared.lineArt }
                draftImage = prepared.draft
                if suggests { phase = .suggesting }
                let chosen: AutoDecision?
                do {
                    // A painting's ✎ Change keeps its own settings: nothing to suggest.
                    if let early {
                        chosen = early.decision
                    } else if suggests {
                        chosen = try await Self.suggest(
                            prepared, sourceSize: (decoded.image.width, decoded.image.height), preference: preference,
                            lineArt: lineArt, tuning: Self.newTuning, taste: Self.newTaste, maxCandidates: Self.maxCandidates,
                            firstDraft: firstDraft)
                    } else {
                        chosen = nil
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Without a suggestion the photo still gets a template, on the sliders' settings.
                    Log.create.error("Choosing settings failed: \(String(describing: error), privacy: .public)")
                    chosen = nil
                }
                try Task.checkCancellation()
                if suggests { trace("Suggested") }
                if let saved {
                    resume(saved, suggestion: chosen)
                } else if let chosen {
                    // And its template, which the generation lays rather than makes (`madeBase`).
                    if let early {
                        remember(early.template, settings: early.settings, refinements: refinements.generatorInputs, palette: nil)
                    }
                    adopt(chosen)
                } else {
                    phase = .ready
                    startGeneration(draftFirst: true)
                }
            } catch is CancellationError {
            } catch {
                // A photo given up for another one fails with its own error: it is not news now.
                guard load == loadID else { return }
                Log.create.error("Loading photo failed: \(String(describing: error), privacy: .private)")
                phase = .failed((error as? CreateError ?? .unreadable).localizedDescription)
            }
        }
    }

    // MARK: Adjusting

    /// How long a slider's thumb rests under the finger before the full resolution renders:
    /// the painter sees what they get without letting go.
    static let restDelay: Duration = .milliseconds(350)

    /// Call when the painter changed a setting: the settings become their own, unless they
    /// are back on the suggestion's (the sliders' detents).
    func settingsChanged() {
        guard source != nil, !isChoosingSettings else { return }
        // A Refine tapped before is not wanted now, even when the slider's touch was never heard
        // (`setAdjusting`): its template would be for settings that are gone. So with a Start.
        refineAsked = false
        startAsked = false
        trace("Settings changed to \(settings.colorCount) colors, detail \(settings.detail), lines \(lines)")
        if let suggested { settingsOrigin = settings == suggested ? .suggested : .custom }
        if isAdjusting {
            requestDraft()
            scheduleFull(after: Self.restDelay)
        } else {
            scheduleFull(after: .milliseconds(250))
        }
    }

    /// A slider drag began or ended. A touch cancels nothing: the first setting it changes
    /// (`settingsChanged`) supersedes the full resolution under way, and one that changes none
    /// leaves it be.
    func setAdjusting(_ adjusting: Bool) {
        // Back to the sliders: a Refine tapped while the painting was updating is not wanted now,
        // whether or not the last drag's end was heard.
        if adjusting {
            refineAsked = false
            startAsked = false
        }
        guard adjusting != isAdjusting else { return }
        isAdjusting = adjusting
        trace(adjusting ? "A slider was touched" : "A slider was let go")
        if !adjusting {
            stopDrafts()
            // The resting thumb's full resolution, already under way for these settings, carries on;
            // otherwise the settings let go on get theirs, so the painter is never left with a draft.
            if !isFinal, !(isMakingFull && refining == settings) { scheduleFull(after: .milliseconds(60)) }
        }
    }

    /// A full-resolution generation is under way and not cancelled (`refining` alone also holds
    /// for one cancelled and still unwinding).
    private var isMakingFull: Bool { refining != nil && fullTask?.isCancelled == false }

    /// A line of the app's log (`ci/collect.sh` keeps its category) with the state the generation
    /// is in: what a preview that stays off, or goes off again, is diagnosed from.
    private func trace(_ event: String) {
        #if DEBUG
        TourLog.trace("create", "%@", event)
        #endif
        let phaseName = String(describing: self.phase)
        Log.create.notice(
            "\(event, privacy: .public) [adjusting \(self.isAdjusting, privacy: .public), full under way \(self.refining != nil, privacy: .public), final \(self.isFinal, privacy: .public), phase \(phaseName, privacy: .public)]"
        )
    }

    /// Back to the suggestion's settings, without choosing again.
    func resetToSuggested() {
        guard let suggested else { return }
        // Other settings than the ones Start was tapped on.
        startAsked = false
        apply(suggested)
        settingsOrigin = .suggested
        startGeneration(draftFirst: true)
    }

    func cancelAll() {
        // Kept, cancelled, for `settled()` to wait on.
        loadTask?.cancel()
        fullTask?.cancel()
        refineQueue?.cancel()
        stopDrafts()
        refineAsked = false
        startAsked = false
    }

    /// Waits until the work this model started has ended, cancelled work too (a cancelled
    /// generation unwinds for a while): what is read afterwards is everything that work left, but
    /// for the progress it reports by hopping to the main actor.
    func settled() async {
        var waited = Set<Task<Void, Never>>()
        while let task = [loadTask, fullTask, draftTask, refineQueue].compactMap({ $0 }).first(where: { !waited.contains($0) }) {
            waited.insert(task)
            await task.value
        }
    }

    /// Waits until the changes sent to Refine (`enqueue`) have had their turn, those sent
    /// meanwhile too: `refinements` then hold every edit the painter made (✎ Change's Done
    /// compares and keeps them as Refine's cover goes, while the last stroke may still be laid).
    /// Returns at once with nothing queued.
    func editsLaid() async {
        while let queue = refineQueue {
            await queue.value
            if queue == refineQueue { return }
        }
    }

    /// The full-resolution template for the current settings, generating it if needed.
    func makeDraft() async throws -> ArtworkDraft {
        // Starting the painting leaves no Refine to open over it, and no start to wait for.
        refineAsked = false
        startAsked = false
        // Settings still being chosen are chosen first, and the edits sent are laid.
        _ = await loadTask?.value
        await editsLaid()
        guard let source else { throw CreateError.unreadable }
        let settings = self.settings
        // The full resolution of these very settings under way (a text correction's, in ✎
        // Change) finishes rather than starting over.
        if !isFinal, isMakingFull, refining == settings { _ = await fullTask?.value }
        if !isFinal {
            fullTask?.cancel()
            stopDrafts()
            await generate(draft: false, settings: settings)
        }
        guard let preview, !preview.isDraft, preview.settings == settings, preview.refinements == refinements else {
            throw CreateError.renderFailed
        }
        // A page from scratch is saved as its painting and its last edits, the ones before them
        // folded into its base (`TemplateRefinements.saving(trail:)`): worked out off the main
        // actor, since folding may decode a kept template.
        let saved = await Self.saving(refinements, trail: savingTrail)
        return ArtworkDraft(
            id: paintingID, title: resolvedTitle, template: preview.template, settings: settings, settingsOrigin: settingsOrigin,
            paintingLength: decision?.preference, photo: source.preview, sampleName: source.sampleName,
            refinements: saved.refinements, isNamed: isNamed,
            trail: saved.trail.flatMap { $0.template == preview.template ? $0 : nil }, base: saved.base)
    }

    @concurrent
    private static func saving(_ refinements: TemplateRefinements, trail: EditTrail?) async -> TemplateRefinements.Saved {
        refinements.saving(trail: trail)
    }

    /// What the making-of show of `draft` (the painting Start saved, as `artworkID`) is made from:
    /// this photo and the generator inputs its base was made with, so making the base again with an
    /// observer gives its stage pictures, and the painting's own template. Seeded by the artwork, so
    /// a painting's show is the same each time it is made. None for a blank start: its areas are
    /// the painter's, not the steps the show plays, and the painting opens as it does without one.
    func makingOfSource(for draft: ArtworkDraft, artworkID: UUID) -> MakingOfSource? {
        // A drawing's painting has no steps the show plays either.
        guard let source, draft.refinements.start == .generated, draft.settings.drawing == nil else { return nil }
        let inputs = draft.refinements.generatorInputs
        let palette = pinnedPalette(for: draft.settings, inputs: inputs)
        // The pictures the forming already made of this very base, when it was made here.
        let stages = shownStages.flatMap { kept in
            kept.key == BaseKey(settings: draft.settings, inputs: inputs) && kept.palette == palette ? kept.snapshots : nil
        }
        return MakingOfSource(
            image: source.image, importance: importance, lineArt: lineArtInput, refinements: draft.refinements,
            settings: draft.settings, template: draft.template, photo: source.preview,
            seed: ColorNickname.seed(for: artworkID), palette: palette, stages: stages)
    }

    /// Moves the sliders to the suggestion and generates it: the winner as a draft first unless
    /// it is the candidate already on screen and drawn as it will be (suggestion drafts have no
    /// edge map, so line art other than classic is drafted again), then at full resolution.
    private func adopt(_ decision: AutoDecision) {
        self.decision = decision
        paintMix = Self.newPaintMix
        tuning = decision.settings.tuning
        suggested = mixed(decision.settings)
        apply(decision.settings)
        settingsOrigin = .suggested
        phase = .generating
        let shownAsItWillBe = decision.winner == 0 && preview != nil && lineArt.style == .classic
        // A base made ahead (`TonightAhead`) shows at once: a draft would only hold it up.
        let madeAlready = madeBase(settings: settings, inputs: refinements.generatorInputs) != nil
        startGeneration(draftFirst: !shownAsItWillBe && !madeAlready)
    }

    /// Puts a draft's settings on the sliders and generates them with its refinements at full
    /// resolution. The suggestion the draft recorded is the one the chip goes by, or, in a draft
    /// before it, the one made now (nil if it failed), so the chip says whether the draft's
    /// settings are still it.
    private func resume(_ saved: CreateDraft, suggestion: AutoDecision?) {
        decision = suggestion
        paintMix = saved.settings.paintMix
        tuning = saved.settings.tuning
        suggested = saved.suggested ?? suggestion.map { mixed($0.settings) }
        apply(saved.settings)
        lines = saved.lines
        if let set = saved.settings.drawing?.palette { drawingPalette = set }
        if let suggested { settingsOrigin = settings == suggested ? .suggested : .custom }
        phase = .generating
        startGeneration(draftFirst: false)
    }

    /// A suggestion's settings on the sliders; its candidates carry the base line art, the Lines
    /// slider's middle.
    private func apply(_ settings: GenerationSettings) {
        colorCount = Double(settings.colorCount)
        detail = Double(settings.detail)
        smoothness = Double(settings.smoothness)
        lines = 0.5
    }

    /// Generates the current settings as the cancellable full-resolution job, so setting
    /// changes supersede it; a quick draft first makes something appear at once.
    private func startGeneration(draftFirst: Bool) {
        fullTask?.cancel()
        stopDrafts()
        let settings = self.settings
        fullTask = Task {
            if draftFirst {
                await generate(draft: true, settings: settings)
                guard !Task.isCancelled else { return }
            }
            await generate(draft: false, settings: settings)
        }
    }

    /// A suggestion's first candidate, rendered: shown unless the photo changed, the suggestion
    /// already finished or the flow was closed (`cancelAll()`).
    private func showFirstDraft(_ draft: Preview, load: Int) {
        guard load == loadID, loadTask?.isCancelled == false, phase == .suggesting, preview == nil else { return }
        withAnimation(.easeInOut(duration: 0.18)) { preview = draft }
    }

    /// The line art, found while the photo is still being analyzed (its drawing first, before
    /// the eyes, subjects and text): kept unless the photo changed.
    private func showLinesFound(_ lines: LineArtInput, load: Int) {
        guard load == loadID, loadTask?.isCancelled == false, linesFound == nil else { return }
        linesFound = lines
    }

    private func requestDraft() {
        fullTask?.cancel()
        // A full resolution the thumb's rest started gives way to the drafts again.
        if refining != nil, phase == .generating, preview != nil { phase = .ready }
        draftPending = true
        guard draftTask == nil else { return }
        let token = UUID()
        draftToken = token
        // Coalesce: while a draft renders, further changes only mark it dirty, so the
        // preview keeps up with the finger at the pipeline's own pace.
        draftTask = Task {
            while draftPending && !Task.isCancelled {
                draftPending = false
                await generate(draft: true, settings: settings)
            }
            if draftToken == token { draftTask = nil }
        }
    }

    private func stopDrafts() {
        draftTask?.cancel()
        draftTask = nil
        draftPending = false
        draftToken = UUID()
    }

    private func scheduleFull(after delay: Duration) {
        fullTask?.cancel()
        fullTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await generate(draft: false, settings: settings)
        }
    }

    // MARK: Generation

    private func generate(draft: Bool, settings: GenerationSettings) async {
        guard let source else { return }
        if isFinal && preview?.settings == settings {
            phase = .ready
            return
        }
        generation += 1
        let id = generation
        let load = loadID
        let kind = draft ? "Draft" : "Full"
        trace("\(kind) #\(id) started for \(settings.colorCount) colors, detail \(settings.detail), lines \(lines)")
        let input = draft ? (draftImage ?? source.image) : source.image
        if !draft {
            phase = .generating
            progress = 0
            refining = settings
            refiningID = id
        }
        defer { if !draft, refiningID == id { refining = nil } }
        // Called on pipeline threads; hops to the main actor. Only the full resolution reports, and
        // a draft starting beside it must not stop its progress (`generation` counts drafts too).
        let report: @Sendable (Float) -> Void = { value in
            Task { @MainActor in
                guard self.refiningID == id else { return }
                self.progress = Double(value)
            }
        }
        do {
            #if DEBUG
            if !draft, let delay = DemoMode.fullResolutionDelay { try await Task.sleep(for: delay) }
            #endif
            let refinements = self.refinements
            let inputs = refinements.generatorInputs
            // A refined painting's base keeps its paints (painting-company row 278).
            let palette = pinnedPalette(for: settings, inputs: inputs)
            var shown: Shown
            // Whether the base chose its own paints of this flow's photo (`pinOrigins`).
            var madeHere = palette == nil
            if !draft, let resumed = resumeKept, resumed.key == BaseKey(settings: settings, inputs: inputs) {
                madeHere = false
                shown = try await Self.laid(
                    resumed.trail.base, settings: settings, refinements: refinements, style: previewStyle, kept: resumed.trail)
            } else if !draft, let earlier = madeBase(settings: settings, inputs: inputs) {
                madeHere = earlier.palette == nil && BaseKey(settings: settings, inputs: inputs) != homeKey
                shown = try await Self.laid(earlier.template, settings: settings, refinements: refinements, style: previewStyle)
            } else {
                let used = draft ? Self.draftSettings(settings, draft: input, source: source.image) : settings
                let recorder = !draft && refinements.start != .blank && Preferences().playsMakingOf ? SnapshotRecorder() : nil
                let observer: PipelineSnapshot.Observer? = recorder.map { recorder in { @Sendable snapshot in recorder.receive(snapshot) } }
                shown = try await Self.render(
                    input, importance: importance, lineArt: lineArtInput, refinements: refinements,
                    aspect: Float(source.image.width) / Float(source.image.height), settings: used, recorded: settings,
                    isDraft: draft, style: previewStyle, palette: palette, progress: draft ? nil : report,
                    observer: observer)
                if load == loadID, let recorder, !recorder.snapshots.isEmpty {
                    shownStages = (BaseKey(settings: settings, inputs: inputs), palette, recorder.snapshots)
                }
            }
            // Kept even if cancelled meanwhile: it is what these settings and inputs make of this
            // photo, not of the one that replaced it (`made` was cleared for that one).
            if load == loadID, let base = shown.trail?.base { remember(base, settings: settings, refinements: inputs, palette: palette) }
            try Task.checkCancellation()
            // The first edit, sent while this was being made, pinned the paints of the template
            // it was made on: a base of chosen paints would lose what it did to them.
            if !draft, self.refinements.generatorInputs == inputs, pinnedPalette(for: settings, inputs: inputs) != palette {
                await generate(draft: false, settings: settings)
                return
            }
            // A draft finishing after a newer generation began (the resting thumb's full
            // resolution) would replace it with less, and one finishing after the full resolution
            // of the sliders' settings is shown would take it back: Refine would never open.
            if draft, generation != id || isFinal {
                trace("Draft #\(id) dropped")
                return
            }
            // Edits sent while this was being made are laid before it shows, so it never takes
            // one back.
            // They are carried onto the new base as all of them are (`TemplateRefinements.rebased`).
            var left = shown.replay.left
            while let trail = shown.trail {
                guard self.refinements.generatorInputs == inputs else { return }
                let target = self.refinements.rebased(onto: trail.base, colorCount: settings.colorCount).refinements
                guard target.edits != shown.preview.refinements.edits else { break }
                shown = try await Self.follow(trail, to: target, settings: settings, style: previewStyle)
                left += shown.replay.left
                try Task.checkCancellation()
            }
            // And a first edit sent while they were laid pins too.
            if !draft, self.refinements.generatorInputs == inputs, pinnedPalette(for: settings, inputs: inputs) != palette {
                await generate(draft: false, settings: settings)
                return
            }
            if let base = shown.trail?.base { rebase(onto: base, colorCount: settings.colorCount) }
            // Drafts follow the finger as they come: a crossfade would blur one into the next.
            withAnimation(draft ? nil : .easeInOut(duration: 0.35)) {
                preview = shown.preview
                if !draft { stats = Stats(shown.preview.template, settings: shown.preview.settings) }
            }
            if let current = shown.trail {
                trail = current
                trailMadeHere = madeHere
                let key = BaseKey(settings: settings, inputs: inputs)
                // Only its own settings' trail stands in for it: a slider moved meanwhile leaves it
                // for when they come back.
                if resumeKept?.key == key { resumeKept = nil }
                trailKey = key
                settledEdits = handledEdits
                // Told once: not again while the same edits stay out.
                if left != leftOutEdits, left > 0 { say(.left(left)) }
                leftOutEdits = left
                takePin()
            }
            trace("\(kind) #\(id) shown")
            // Ready with the newest full resolution, or with a draft when none is under way: the
            // status goes on saying "Updating…" while a draft shows beside the full resolution.
            if draft {
                if generation == id, !isMakingFull { phase = .ready }
            } else if refiningID == id {
                phase = .ready
            }
        } catch is CancellationError {
            trace("\(kind) #\(id) cancelled")
        } catch {
            Log.create.error("Generation failed: \(String(describing: error), privacy: .public)")
            // No final template is on its way: a Refine or a Start waiting for it would wait for ever.
            refineAsked = false
            startAsked = false
            phase = .failed(CreateError.renderFailed.localizedDescription)
        }
    }

    /// Keeps a full-resolution base template (made with the generator inputs `refinements`) for
    /// stepping back to it.
    /// A resumed draft's own base is never the one let go (`homeKey`): made again, of the draft's
    /// JPEG, it would not be the base the painter refined.
    private func remember(_ template: Template, settings: GenerationSettings, refinements: TemplateRefinements, palette: [PaletteColor]?) {
        made.removeAll { $0.settings == settings && $0.refinements == refinements && $0.palette == palette }
        made.insert(Made(settings: settings, refinements: refinements, palette: palette, template: template), at: 0)
        while made.count > Self.madeKept, let last = made.lastIndex(where: { BaseKey(settings: $0.settings, inputs: $0.refinements) != homeKey }) {
            made.remove(at: last)
        }
    }

    // MARK: Refine

    // The painter's changes in Refine are made one after another, in the order they were sent
    // (`enqueue`), each from the state the ones before it left:
    //
    // - An edit (`edit(_:)`, `fill(at:color:)`) is laid on the template on screen off the main
    //   actor (`EditTrail`: tens of milliseconds, no regeneration) and shows at once, without a
    //   crossfade. A drawn line first takes the photo's colors for the pieces it cuts
    //   (`TemplateEditor.painted`), which it keeps, so it lays the same way without the photo.
    //   An edit that is declined (`EditTrail.Verdict.declined`) or has nothing to change changes
    //   nothing: it is not kept, takes no step of the history, and a declined one
    //   says so (`note`). A shape a line closed that has no room for a number is cut off by nothing,
    //   but the line stays, and says so. Looks, repaints and Only This Area (`recolor(_:)`,
    //   `paintArea(at:color:)`) are laid so too; one in the place of others (the color picker still
    //   moving, a look starting the colors over) takes it even when it lays nothing itself.
    // - A correction of the text (`change(_:)`), and every Undo, Redo and Cancel that
    //   crosses one, changes the generator's inputs: the base is made again (`startGeneration`) and
    //   the edits are laid on it, those that no longer fit left out and counted (`note`). The
    //   sliders do the same with the settings. A base made before is reused (`made`).
    // - Start From (`start(from:)`, only before the first edit) makes the base again too, through
    //   the refinements (`TemplateRefinements.start`): Blank the photo as one area on the canvas
    //   the generator would make, Generated the generator's template.
    // - While the base is being made again, an edit, a look or a repaint is kept with the others
    //   and the new template has it laid before it shows (`generate`).
    //
    // `settledEdits` says which edits sent the template on screen already shows, so Refine draws
    // only the ones after it.

    /// How long a note stays up.
    static let noteDuration: Duration = .seconds(4)

    /// Lays a manual edit on the template on screen, in its turn. Returns its number: Refine draws
    /// the edit over the template until `settledEdits` reaches it.
    @discardableResult
    func edit(_ edit: TemplateEditor.Edit) -> Int {
        sentEdits += 1
        let serial = sentEdits
        enqueue { [self] in await keeping(serial) { await lay(edit, serial: serial, tapped: false) } }
        lastQueuedEdit = serial
        return serial
    }

    /// A tap of Fill. In an area a fill made it takes that fill out (the area goes back to what the
    /// drawing makes of it), anywhere else it fills the shape under `point` with `color` (OKLab).
    /// Numbered as `edit(_:)` is.
    @discardableResult
    func fill(at point: SIMD2<Float>, color: SIMD3<Float>) -> Int {
        sentEdits += 1
        let serial = sentEdits
        enqueue { [self] in await keeping(serial) { await lay(.fill(at: point, color: color), serial: serial, tapped: true) } }
        lastQueuedEdit = serial
        return serial
    }

    /// Only This Area and the Bucket, in their turn: the area under `point` (canvas units) takes
    /// `color` (OKLab), a paint of its own or the painting's paint of that color
    /// (`TemplateEditor.Edit.paintArea`). With `picking` (the card's color picker) it takes the
    /// last edit's place when that was the same card's (the same point: the picker still moving is
    /// one step of the history); a Bucket tap is always a step of its own, wherever it lands.
    /// Laid and numbered as `edit(_:)` lays an edit.
    @discardableResult
    func paintArea(at point: SIMD2<Float>, color: SIMD3<Float>, picking: Bool = false) -> Int {
        guard !refiningCancelled else { return sentEdits }
        sentEdits += 1
        let serial = sentEdits
        enqueue { [self] in
            var again = false
            if picking, case .paintArea(let last, _)? = refinements.edits.last { again = last == point }
            await keeping(serial) {
                await lay(.paintArea(at: point, color: color), serial: serial, tapped: false, placement: again ? .inPlaceOfLast : .last)
            }
        }
        lastQueuedEdit = serial
        return serial
    }

    /// Refine's Edit Paint, in its turn: the photo's colors again, or one paint repainted (in place
    /// of the last edit when that repainted the same color: the color picker still moving is one
    /// step of the history). Paints made alike become one, which a note says. A repaint is laid as
    /// `edit(_:)` lays an edit: one the editor declines is not kept and says so, and one sent while
    /// the template is being made again is kept and laid on the new one.
    func recolor(_ change: RefineColors) {
        guard !refiningCancelled else { return }
        enqueue { [self] in
            switch change {
            case .photo:
                let before = refinements
                var next = before
                next.edits = RefineColors.withoutColors(before.edits)
                guard next != before else { return }
                history.push(before)
                let paints = trail?.template.palette.count ?? 0
                await settle(on: next)
                if refinements == next, let shown = trail?.template, shown.palette.count < paints { say(.alike) }
            case .repaint(let from, let to, let family):
                let placement: Placement = change.replacesLast(of: refinements.edits) ? .inPlaceOfLast : .last
                await lay(.repaint(from: from, to: to, family: family), serial: nil, tapped: false, placement: placement)
            }
        }
    }

    /// The paints of the template the generator made, before any edit (a base made again chooses
    /// its own).
    var paintsBeforeEdits: [PaletteColor] { trail?.base.palette ?? preview?.template.palette ?? [] }

    /// Refine's Start From, in its turn, a step of the history, and only before the first edit:
    /// with an edit made, or one sent and still on its way, it does nothing (an edit is drawn on the
    /// base on screen). Blank makes the base the photo as one area, Generated the generator's again;
    /// the sliders are left be.
    func start(from start: TemplateRefinements.Start) {
        enqueue { [self] in
            guard refinements.edits.isEmpty, canChooseStart, handledEdits == sentEdits else { return }
            var next = refinements
            next.start = start
            guard next != refinements else { return }
            history.push(refinements)
            await settle(on: next)
        }
    }

    /// A correction of the text, in its turn.
    func change(_ change: RefineChange) {
        enqueue { [self] in
            // A frozen base reads no correction either (`TemplateRefinements.isFrozen`): it is
            // not made again, and a text corrected would be kept for nothing.
            guard !refinements.isFrozen else { return }
            var next = refinements
            change.apply(to: &next)
            guard next != refinements else { return }
            history.push(refinements)
            // A blank start's base reads no text (`generatorInputs`): nothing is made again, and
            // the template on screen follows.
            await settle(on: next)
        }
    }

    /// Runs the turn of the edit numbered `serial`, noting whether it changed the refinements;
    /// not when another photo came meanwhile (`forgetEdits` starts the numbers and history over).
    private func keeping(_ serial: Int, _ turn: () async -> Void) async {
        let epoch = refineEpoch
        let changes = history.changes
        await turn()
        guard epoch == refineEpoch else { return }
        if history.changes != changes { keptEdits = max(keptEdits, serial) }
    }

    /// Takes back the newest change, in its turn. Pressed while an edit is on its way (Refine's
    /// Undo is on for one), it is that edit's Undo: when the edit lands as nothing (a line
    /// declined, a rub that found no line), nothing is taken back, not the change before it. Only
    /// while nothing else is queued after the edit (a repaint, a correction, another Undo).
    func undo() {
        historySteps += 1
        let awaited = lastQueuedEdit.flatMap { handledEdits < $0 ? $0 : nil }
        enqueue { [self] in
            defer { historySteps = max(0, historySteps - 1) }
            if let awaited, keptEdits < awaited { return }
            guard let previous = history.undo.popLast() else { return }
            history.redo.append(refinements)
            await settle(on: previous)
        }
    }

    /// Puts back the change taken back last.
    func redo() {
        historySteps += 1
        enqueue { [self] in
            defer { historySteps = max(0, historySteps - 1) }
            guard let next = history.redo.popLast() else { return }
            history.undo.append(refinements)
            await settle(on: next)
        }
    }

    /// Undo and Redo steps sent and not yet taken: Refine's held fingers step again only once the
    /// last has landed, so they never run on past what the painter saw.
    private(set) var historySteps = 0

    var canUndo: Bool { !history.undo.isEmpty }
    var canRedo: Bool { !history.redo.isEmpty }

    /// Refine opened: Cancel goes back to here, and Undo reaches back past it to the changes of
    /// the times it was open before in this flow, which only Refine makes (a painter back in it
    /// found Undo empty and their last change out of reach, QA, November 7). Another photo starts
    /// the history over (`forgetEdits`).
    func beginRefining() {
        refiningCancelled = false
        enqueue { [self] in
            history.opening = refinements
            openingHistory = history
            // Cancel goes back to the template on screen without laying anything again, however
            // many edits come after it (`EditTrail.markOpening`: it shares the template's
            // memory until the trail moves on).
            if trail?.edits == refinements.edits { trail?.markOpening() }
            dismissNote()
            // ✎ Change opened on edits iOS ended the app on: said once, so they don't come back
            // unannounced.
            if opensOnUnsavedEdits, !toldRestored {
                toldRestored = true
                say(.restored)
            }
        }
    }

    /// The history as Refine opened, which its Cancel puts back with the refinements.
    private var openingHistory = RefineHistory()

    /// Refine's Cancel: back to what it opened with.
    func cancelRefining() {
        refiningCancelled = true
        enqueue { [self] in
            let opening = history.opening
            // The steps of earlier openings stay undoable: the refinements are back where they were.
            history = openingHistory.opening == opening ? openingHistory : RefineHistory(opening: opening)
            await settle(on: opening)
        }
    }

    /// Refine's own note, for what the screen sees and the template never hears of (a drag that
    /// held nothing).
    func tell(_ kind: RefineNote.Kind) { say(kind) }

    func dismissNote() {
        noteTask?.cancel()
        note = nil
    }

    private func say(_ kind: RefineNote.Kind) {
        let next = RefineNote(kind: kind)
        note = next
        Announcer.announce(next.text)
        noteTask?.cancel()
        noteTask = Task {
            try? await Task.sleep(for: Self.noteDuration)
            guard !Task.isCancelled, note?.id == next.id else { return }
            note = nil
        }
    }

    /// Runs `work` after the changes enqueued before it, unless another photo has come since.
    private func enqueue(_ work: @escaping @MainActor @Sendable () async -> Void) {
        lastQueuedEdit = nil
        let previous = refineQueue
        let epoch = refineEpoch
        refineQueue = Task {
            _ = await previous?.value
            guard epoch == refineEpoch else { return }
            await work()
        }
    }

    /// A new photo, or none: nothing of the last one's changes is left.
    private func forgetEdits() {
        refineEpoch += 1
        refineQueue = nil
        trail = nil
        trailKey = nil
        history = RefineHistory()
        openingHistory = RefineHistory()
        historySteps = 0
        tooSmallNotes = TooSmallNotes()
        sentEdits = 0
        handledEdits = 0
        keptEdits = 0
        lastQueuedEdit = nil
        memoryShort = false
        leftOutEdits = 0
        settledEdits = 0
        closedShape = nil
        dismissNote()
    }

    /// Takes `new` as the refinements. True when only the edits differ from the template on
    /// screen's and it should follow them (`converge`); a change to the generator's inputs makes
    /// the base again, and the edits with it.
    @discardableResult
    private func take(_ new: TemplateRefinements) -> Bool {
        guard new != refinements else { return false }
        let remake = new.generatorInputs != refinements.generatorInputs
        refinements = new
        guard source != nil, !isChoosingSettings else { return false }
        if remake {
            startGeneration(draftFirst: false)
            return false
        }
        return true
    }

    private func settle(on target: TemplateRefinements) async {
        if take(target) { await converge() }
    }

    /// The edit numbered `serial` (none for a look or a repaint) has had its turn; `shown` when the
    /// template on screen shows what it did (or it did nothing).
    private func handled(_ serial: Int?, shown: Bool = true) {
        if let serial { handledEdits = serial }
        if shown { settledEdits = handledEdits }
    }

    /// Shows a template with its edits laid. No crossfade: an edit is there the moment it lands.
    private func show(_ shown: Shown) {
        preview = shown.preview
        stats = Stats(shown.preview.template, settings: shown.preview.settings)
        trail = shown.trail
    }

    /// Makes the template on screen the base with the edits of the current refinements laid: from
    /// the templates kept where they part from the ones laid now, so taking an edit back or
    /// putting it back lays nothing.
    private func converge() async {
        guard let current = trail, let key = trailKey, key == currentKey else { return }
        // Refinements put back (Undo, Redo, Cancel) may be in another base's units and paints.
        rebase(onto: current.base, colorCount: key.settings.colorCount)
        let target = refinements
        guard current.edits != target.edits || preview?.refinements != target else { return }
        do {
            let moved = try await Self.follow(current, to: target, settings: key.settings, style: previewStyle)
            // Another change is in line behind this one: it shows then.
            guard refinements == target, trailKey == key else { return }
            show(moved)
            settledEdits = handledEdits
            takePin()
        } catch is CancellationError {
        } catch {
            Log.create.error("Following the edits failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Where an edit goes among the edits before it (`lay`).
    nonisolated private enum Placement {
        /// After them all.
        case last
        /// In place of the last one: the color picker still moving, no step of the history.
        case inPlaceOfLast

        /// The ones of `edits` it goes after.
        func prior(_ edits: [TemplateEditor.Edit]) -> [TemplateEditor.Edit] {
            switch self {
            case .last: edits
            case .inPlaceOfLast: Array(edits.dropLast())
            }
        }

        /// Whether taking it is a step of the history.
        var isStep: Bool { self != .inPlaceOfLast }
    }

    /// Lays `edit` in its turn, after the edits before it or those of them `placement` keeps, and
    /// keeps it when it changed the template (`MARK: Refine`). `serial` is its number
    /// (`edit(_:)`); a look or a repaint has none.
    private func lay(_ edit: TemplateEditor.Edit, serial: Int?, tapped: Bool, placement: Placement = .last) async {
        var edit = edit
        let before = refinements
        let epoch = refineEpoch
        let prior = placement.prior(before.edits)
        // In the place of another, the same edit again (a color picked twice) has nothing to change.
        guard placement == .last || prior + [edit] != before.edits else {
            handled(serial, shown: trailKey == currentKey)
            return
        }
        guard let current = trail, let key = trailKey, key == currentKey else {
            // The template on screen is being made again: it has the edit laid with the others. A
            // split can't be made without its paints, so it takes them from the template on screen.
            var kept = edit
            if case .split = edit, let shown = trail, let photo = source?.image {
                kept = await Self.painting(edit, on: shown.template, photo: photo, editor: shown.editor)
            }
            // A rub with no line under it on screen is nothing, as it is laid there: kept, it would
            // take the line nearest it on the new template (`TemplateEditor.reanchored`).
            if let shown = trail?.template, await !Self.erases(edit, on: shown) {
                handled(serial, shown: false)
                return
            }
            let now = refinements
            let edits = placement.prior(now.edits) + [kept]
            // Refused or kept, it settles with the edits sent before it, once the template is remade.
            if edits.count > now.editLimit {
                say(.full)
            } else {
                history.take(now, step: placement.isStep)
                refinements.edits = edits
                // Made on the template on screen: its base is the one the edit is in the units of.
                takePin()
            }
            handled(serial, shown: false)
            return
        }
        // A tap in an area a fill made takes that fill out, with any other that made it: where it
        // lies, one edit laid after the rest, when it took one area alone (`EditFills.clearing`,
        // editor 12); else out of the list, which lays every edit after it again (minutes,
        // thousands of edits on) and brings back the cells it joined.
        // A clear that then changes nothing or is declined takes them out of the list instead.
        var clearsFills: [Int]?
        if tapped, case .fill(let point, _) = edit {
            let cleared = EditFills.cleared(by: point, edits: before.edits, on: current.template)
            if !cleared.isEmpty, current.edits == before.edits, prior.count < before.editLimit,
               let clearing = EditFills.clearing(by: point, on: current) {
                edit = clearing
                clearsFills = cleared
            } else if !cleared.isEmpty {
                var next = before
                next.edits = before.edits.indices.filter { !cleared.contains($0) }.map { before.edits[$0] }
                history.push(before)
                await settle(on: next)
                handled(serial)
                return
            }
        }
        guard prior.count < before.editLimit else {
            say(.full)
            handled(serial)
            return
        }
        var next = before
        next.edits = prior + [edit]
        // Whether a graze is told from a shape too small decides, as the line lands, whether a
        // shape too small is said (`TooSmallNotes.made(tooSmall:at:told:)`).
        let tells = tooSmallNotes.wouldSay(at: .now)
        do {
            let laid = try await Self.laying(
                edit, on: current, after: prior, photo: source?.image, settings: key.settings, refinements: next,
                style: previewStyle, tellingGrazes: tells)
            next.edits[next.edits.count - 1] = laid.edit
            guard refinements == before, trailKey == key else {
                // The photo it was made on is gone (`forgetEdits`): it has no place among another's.
                guard epoch == refineEpoch else { return }
                if case .declined(let why) = laid.verdict {
                    say(.init(declined: edit, because: why))
                    handled(serial)
                    return
                }
                // Nothing to change at the end, as on the template it was made on: not kept (an
                // eraser's rub kept would take a line nearest it when laid again,
                // `TemplateEditor.reanchored`).
                if case .nothing = laid.verdict, placement == .last {
                    handled(serial)
                    return
                }
                // Something else changed the refinements meanwhile: the edit joins them.
                history.take(refinements, step: placement.isStep)
                refinements.edits = placement.prior(refinements.edits) + [laid.edit]
                takePin()
                await converge()
                handled(serial)
                return
            }
            if let cleared = clearsFills, !laid.verdict.isMade {
                var out = before
                out.edits = before.edits.indices.filter { !cleared.contains($0) }.map { before.edits[$0] }
                history.push(before)
                await settle(on: out)
                handled(serial)
                return
            }
            switch laid.verdict {
            case .made(let tooSmall):
                history.take(before, step: placement.isStep)
                refinements = next
                if let preview = laid.preview { show(Shown(preview: preview, trail: laid.trail)) }
                takePin()
                handled(serial)
                // What a merge joined, for a QA report's log: once, in QA, one took the sky
                // into a hat it never crossed, which replaying its gestures doesn't do
                // (painting-company row 235, November 5).
                if case .merge(let points) = laid.edit {
                    let was = current.template, now = laid.trail.template
                    let from = points.first.map { "\($0)" } ?? "-", to = points.last.map { "\($0)" } ?? "-"
                    let joined = was.regions.count - now.regions.count + 1
                    Log.create.info("""
                        A merge from \(from, privacy: .public) to \(to, privacy: .public) joined \(joined) areas: \
                        \(was.regions.count) areas and \(was.palette.count) paints before, \
                        \(now.regions.count) and \(now.palette.count) after
                        """)
                }
                if tooSmallNotes.made(tooSmall: tooSmall, at: .now, told: tells) { say(.tooSmall) }
                if TemplateEditor.isRecolor(laid.edit), laid.trail.template.palette.count < current.template.palette.count {
                    say(.alike)
                }
                // A line or a cell edge that cut a piece off made an area: they add areas and never
                // join them.
                if let serial, let line = Self.dividing(laid.edit), let end = line.closed ? line.points.first : line.points.last,
                   laid.trail.template.regions.count > current.template.regions.count {
                    closedShape = ClosedShape(serial: serial, at: end, extent: Self.extent(of: line.points))
                }
            case .nothing:
                // In the place of others it takes their place though it lays nothing itself (the
                // picker back on the paint's own color, a look at no strength): it is what the
                // painter chose last, and the picker moving on takes its place in turn.
                if placement != .last {
                    history.take(before, step: placement.isStep)
                    await settle(on: next)
                }
                handled(serial)
            case .declined(let why):
                Log.create.info("An edit was declined: \(why.description, privacy: .public)")
                say(.init(declined: edit, because: why))
                handled(serial)
            }
        } catch {
            if !(error is CancellationError) {
                Log.create.error("Laying an edit failed: \(String(describing: error), privacy: .public)")
            }
            handled(serial)
        }
    }

    /// The points of a drawn line or a cell edge, and whether it closes into a loop.
    nonisolated static func dividing(_ edit: TemplateEditor.Edit) -> (points: [SIMD2<Float>], closed: Bool)? {
        switch edit {
        case .draw(let points, let closed, _, _), .cellEdge(let points, let closed): (points, closed)
        default: nil
        }
    }

    // MARK: Background work

    /// A decoded photo the pipeline can work with: at least 16 px on each side, with a preview.
    nonisolated struct Decoded: Sendable {
        let image: RGBAImage
        let preview: CGImage

        init(_ image: RGBAImage) throws {
            guard image.width >= 16, image.height >= 16, let preview = PhotoLoader.cgImage(from: image) else {
                throw CreateError.unreadable
            }
            self.image = image
            self.preview = preview
        }
    }

    nonisolated struct Prepared: Sendable {
        var importance: PaintCore.Grid<Float>?
        var hints: SubjectHints
        var draft: RGBAImage
        var lineArt: LineArtInput?
    }

    @concurrent
    static func decode(url: URL) async throws -> Decoded {
        try Decoded(PhotoLoader.load(url: url, maxPixelSize: ArtworkStore.sourceMaxPixelSize))
    }

    @concurrent
    private static func decode(data: Data) async throws -> Decoded {
        try Decoded(PhotoLoader.load(data: data, maxPixelSize: ArtworkStore.sourceMaxPixelSize))
    }

    /// The photo of a drawing cleaned: its sheet found and pulled square, the paper white, the
    /// ink alone kept (`DrawingScan.clean`).
    @concurrent
    private static func cleanDrawing(_ decoded: Decoded) async throws -> Decoded {
        let cleaned = try DrawingScan.clean(decoded.image, cancel: .task)
        Log.create.notice("Drawing cleaned: \(cleaned.picture.width)×\(cleaned.picture.height), sheet pulled square \(cleaned.rectified, privacy: .public)")
        return try Decoded(cleaned.picture)
    }

    /// Subject importance and hints, and for a coloring book the edge map and eyes (once per
    /// photo, side by side), and the reduced photo for drafts and suggestions. `found` gets the
    /// line art the moment it is found, before the rest is.
    @concurrent
    private static func prepare(
        _ decoded: Decoded, lineArt: LineArtSettings, found: (@Sendable (LineArtInput) -> Void)? = nil
    ) async throws -> Prepared {
        async let input = Self.findLineArt(of: decoded, settings: lineArt, found: found)
        let subject = await SubjectImportance.analyze(decoded.preview)
        let draft = AutoSettings.draftImage(from: decoded.image)
        return Prepared(importance: subject.map, hints: subject.hints, draft: draft, lineArt: try await input)
    }

    @concurrent
    private static func findLineArt(
        of decoded: Decoded, settings: LineArtSettings, found: (@Sendable (LineArtInput) -> Void)?
    ) async throws -> LineArtInput? {
        // The models' drawing goes to `found` before Vision's finds are in, the whole input after.
        let input = try await LineArtInputs.forGeneration(of: decoded.preview, settings: settings, cached: true, early: found)
        if let input { found?(input) }
        return input
    }

    /// Chooses settings for the photo on its draft. `sourceSize` is the photo's own size: it
    /// sets the canvas the painting time is estimated for. `firstDraft` gets the first candidate,
    /// painted.
    @concurrent
    private static func suggest(
        _ prepared: Prepared, sourceSize: (width: Int, height: Int), preference: PaintingLength,
        lineArt: LineArtSettings, tuning: PipelineTuning, taste: AutoTaste, maxCandidates: Int,
        firstDraft: (@Sendable (Preview) -> Void)?
    ) async throws -> AutoDecision {
        // A task's cancellation shows only on the thread running it; the flag reaches every
        // candidate's thread at once.
        let flag = CancellationFlag()
        return try await withTaskCancellationHandler {
            try AutoSettings.choose(
                image: prepared.draft, sourceSize: sourceSize, importance: prepared.importance, hints: prepared.hints,
                preference: preference, maxCandidates: maxCandidates, lineArt: lineArt, tuning: tuning, taste: taste,
                cancel: CancellationCheck { flag.isSet }
            ) { output in
                // Rendered here, before the other candidates run: it is what the painter waits for.
                guard let firstDraft else { return }
                var template = output.template
                if let mix = Self.newPaintMix {
                    // Its paints as the painting's will be, but for faces' skin, which needs the eyes
                    // a draft has none of (`KitPaint.faces(of:…)`), and beauty paint's focus, which needs
                    // the importance map; the candidate's count bounds how close.
                    template.palette = mix.mixed(
                        template.palette, shares: mix == .kit ? [] : LivelyPaint.shares(of: template), space: template.colorSpace,
                        minDistance: GenerationSettings(colorCount: template.palette.count, tuning: tuning).minPaletteDistance)
                }
                guard let preview = try? Self.makePreview(
                    template, settings: nil, refinements: TemplateRefinements(), isDraft: true, style: .painting)
                else { return }
                firstDraft(preview)
            }
        } onCancel: {
            flag.set()
        }
    }

    /// Hands a first draft from the pipeline thread that rendered it to the main actor. Formed
    /// here, outside the main actor, because it is called on that thread.
    nonisolated private static func firstDraftHandler(for model: CreateModel, load: Int) -> @Sendable (Preview) -> Void {
        { preview in
            Task { @MainActor in model.showFirstDraft(preview, load: load) }
        }
    }

    /// Hands the line art found to the main actor, as `firstDraftHandler` does a draft.
    nonisolated private static func linesFoundHandler(for model: CreateModel, load: Int) -> @Sendable (LineArtInput) -> Void {
        { lines in
            Task { @MainActor in model.showLinesFound(lines, load: load) }
        }
    }

    /// A preview, with the trail its template came from: the base the generator made and the
    /// edits laid on it (none for a draft, which has no edits), and what laying them did.
    nonisolated struct Shown: Sendable {
        var preview: Preview
        var trail: EditTrail?
        var replay = EditTrail.Replay()
    }

    /// The template of `settings` made from the generator inputs of `refinements` (`aspect`: the
    /// photo's width over height), or for a blank start `image` as one area (`ArtworkFactory.blank`),
    /// with its edits laid unless it is a draft, its preview recording `recorded` (the sliders'
    /// settings a draft stands for).
    @concurrent
    private static func render(
        _ image: RGBAImage, importance: PaintCore.Grid<Float>?, lineArt: LineArtInput?, refinements: TemplateRefinements,
        aspect: Float, settings: GenerationSettings, recorded: GenerationSettings, isDraft: Bool, style: PreviewStyle,
        palette: [PaletteColor]?, progress: (@Sendable (Float) -> Void)?, observer: PipelineSnapshot.Observer? = nil
    ) async throws -> Shown {
        // Edits folded into a page from scratch's base are in no base the photo makes: it is kept
        // (`resumeKept`, `made` under `homeKey`), or the flow can't show the painting.
        guard refinements.folded == 0 else { throw CreateError.renderFailed }
        let template: Template
        if refinements.start == .blank {
            template = try ArtworkFactory.blank(from: image, settings: settings)
        } else {
            let inputs = refinements.refining(importance: importance, lineArt: lineArt, aspect: aspect)
            template = try TemplateGenerator(settings: settings)
                .generate(
                    from: image, importance: inputs.importance, lineArt: inputs.lineArt, cancel: .task, progress: progress,
                    observer: observer, palette: palette)
                .template
        }
        try Task.checkCancellation()
        return try composed(template, settings: recorded, refinements: refinements, isDraft: isDraft, style: style)
    }

    /// A base template made earlier, with the edits of `refinements` laid on it and drawn again.
    @concurrent
    private static func laid(
        _ base: Template, settings: GenerationSettings, refinements: TemplateRefinements, style: PreviewStyle,
        kept: EditTrail.Kept? = nil
    ) async throws -> Shown {
        try composed(base, settings: settings, refinements: refinements, isDraft: false, style: style, kept: kept)
    }

    /// `kept`, a resumed draft's trail or the one a painting's ✎ Change saved, stands for the
    /// laying of the edits it laid when it was laid on this base; edits after them are laid on it,
    /// from where the lists part. The edits are carried onto the base first (`TemplateRefinements.rebased`),
    /// and the preview records them so.
    nonisolated private static func composed(
        _ base: Template, settings: GenerationSettings, refinements: TemplateRefinements, isDraft: Bool, style: PreviewStyle,
        kept: EditTrail.Kept? = nil
    ) throws -> Shown {
        let refinements = isDraft ? refinements : refinements.rebased(onto: base, colorCount: settings.colorCount).refinements
        guard !isDraft else {
            return Shown(preview: try makePreview(base, settings: settings, refinements: refinements, isDraft: true, style: style))
        }
        if let kept, var resumed = EditTrail(base: base, resuming: kept, editor: refinements.editorVersion) {
            // Edits the kept trail didn't lay (✎ Change's left unsaved, beyond its painting's) are
            // laid on it from where the lists part; what it reports is the whole list's.
            try resumed.move(to: refinements.edits, cancel: .task, tellingGrazes: false)
            try Task.checkCancellation()
            let preview = try makePreview(resumed.template, settings: settings, refinements: refinements, isDraft: false, style: style)
            return Shown(preview: preview, trail: resumed, replay: resumed.replayed)
        }
        // By the rules of the editor the edits recorded: a painting refined before lays as it was.
        var trail = EditTrail(base: base, editor: refinements.editorVersion)
        let replay = try trail.move(to: refinements.edits, cancel: .task, tellingGrazes: false)
        try Task.checkCancellation()
        let preview = try makePreview(trail.template, settings: settings, refinements: refinements, isDraft: false, style: style)
        return Shown(preview: preview, trail: trail, replay: replay)
    }

    /// `trail` with its edits made those of `refinements` and the result drawn (a list taken back,
    /// put back or changed in the middle; edits sent while a template was being made).
    @concurrent
    private static func follow(
        _ trail: EditTrail, to refinements: TemplateRefinements, settings: GenerationSettings, style: PreviewStyle
    ) async throws -> Shown {
        var trail = trail
        let replay = try trail.move(to: refinements.edits, cancel: .task, tellingGrazes: false)
        try Task.checkCancellation()
        let preview = try makePreview(trail.template, settings: settings, refinements: refinements, isDraft: false, style: style)
        return Shown(preview: preview, trail: trail, replay: replay)
    }

    /// The smaller side of the box around `points`.
    nonisolated static func extent(of points: [SIMD2<Float>]) -> Float {
        guard let first = points.first else { return 0 }
        let low = points.reduce(first) { pointwiseMin($0, $1) }, high = points.reduce(first) { pointwiseMax($0, $1) }
        return min(high.x - low.x, high.y - low.y)
    }

    /// One edit laid on `trail` (`edit`: as laid, a drawn line with its paints), and the result
    /// drawn when it changed the template.
    nonisolated struct Laid: Sendable {
        var edit: TemplateEditor.Edit
        var trail: EditTrail
        var verdict: EditTrail.Verdict
        var preview: Preview?
    }

    /// Whether `edit`, an eraser's rub or a Line Eraser's tap, takes ink out of `template`; true
    /// for any other edit.
    @concurrent
    private static func erases(_ edit: TemplateEditor.Edit, on template: Template) async -> Bool {
        switch edit {
        case .erase, .eraseLine: (try? TemplateEditor.apply(edit, to: template, verify: false).outcome.changed) ?? true
        default: true
        }
    }

    /// `edit` with the colors of `photo` for the pieces it cuts on `template` (`TemplateEditor.painted`),
    /// read by the rules of `editor`, the trail's.
    @concurrent
    private static func painting(
        _ edit: TemplateEditor.Edit, on template: Template, photo: RGBAImage, editor: Int
    ) async -> TemplateEditor.Edit {
        TemplateEditor.painted(edit, on: template, photo: photo, editor: editor)
    }

    /// `edit` laid on `trail` after `edits` (the trail's own, or those of them a repaint or a look
    /// goes after), a drawn line with the colors of `photo` for the pieces it cuts; `refinements`
    /// are the ones the template will have been made with, the edit last among them.
    @concurrent
    private static func laying(
        _ edit: TemplateEditor.Edit, on trail: EditTrail, after edits: [TemplateEditor.Edit], photo: RGBAImage?,
        settings: GenerationSettings, refinements: TemplateRefinements, style: PreviewStyle, tellingGrazes: Bool
    ) async throws -> Laid {
        var trail = trail
        try trail.move(to: edits, cancel: .task, tellingGrazes: false)
        let edit = photo.map { TemplateEditor.painted(edit, on: trail.template, photo: $0, editor: trail.editor) } ?? edit
        let verdict = trail.add(edit, tellingGrazes: tellingGrazes)
        guard verdict.isMade else { return Laid(edit: edit, trail: trail, verdict: verdict, preview: nil) }
        try Task.checkCancellation()
        var refinements = refinements
        if !refinements.edits.isEmpty { refinements.edits[refinements.edits.count - 1] = edit }
        let preview = try makePreview(trail.template, settings: settings, refinements: refinements, isDraft: false, style: style)
        return Laid(edit: edit, trail: trail, verdict: verdict, preview: preview)
    }

    /// A draft's settings: the line art's lengths in canvas pixels (the shortest line, the gaps
    /// closed) scaled from the full resolution's canvas to the draft's, a third of it or less, so
    /// a draft draws the short strokes the final will (an eye, a nostril), which the full lengths
    /// drop at a draft's size.
    nonisolated static func draftSettings(_ settings: GenerationSettings, draft: RGBAImage, source: RGBAImage) -> GenerationSettings {
        let small = settings.workingSize(sourceWidth: draft.width, sourceHeight: draft.height)
        let full = settings.workingSize(sourceWidth: source.width, sourceHeight: source.height)
        let scale = Float(max(small.width, small.height)) / Float(max(full.width, full.height, 1))
        guard scale < 1 else { return settings }
        var made = settings
        made.lineArt.minimumStrokeLength *= scale
        made.lineArt.gapBridging *= scale
        return made
    }

    /// `base` with the Lines slider at `lines`: toward More the thresholds fall by up to 0.2 (weaker
    /// edges drawn, outlines with them) and the shortest line halves, toward Fewer they rise and it
    /// grows half again; the middle is `base` itself.
    nonisolated static func lineArt(_ base: LineArtSettings, lines: Double) -> LineArtSettings {
        let more = Float(min(max(lines, 0), 1) - 0.5) * 2
        guard base.style != .classic, more != 0 else { return base }
        var art = base
        art.detailThreshold = min(max(base.detailThreshold - 0.2 * more, 0.2), 0.95)
        art.outlineThreshold = min(max(base.outlineThreshold - 0.2 * more, 0.2), 0.95)
        art.minimumStrokeLength = base.minimumStrokeLength * (1 - 0.5 * more)
        return art.normalized
    }

    nonisolated private static func makePreview(
        _ template: Template, settings: GenerationSettings?, refinements: TemplateRefinements, isDraft: Bool,
        style: PreviewStyle
    ) throws -> Preview {
        #if DEBUG
        // Debug builds (CI's simulator runs) check every final template's invariants,
        // legible numbers included.
        if !isDraft {
            let report = template.validate(minLabelRadius: LabelSizing.minimumRadius)
            if !report.isValid { assertionFailure("Generated template violates its invariants: \(report)") }
        }
        #endif
        let drawing = LineArtDrawing(template)
        let picture: Picture
        switch style {
        case .painting:
            let long = max(template.width, template.height)
            // In bands: the preview is there sooner after every change of a setting (`TemplateRasterizer.drawInBands`).
            guard let painting = TemplateRasterizer.image(template, style: .painting, maxPixelSize: long, inBands: true) else {
                throw CreateError.renderFailed
            }
            picture = .painting(painting)
        case .lineArt:
            picture = .lineArt(drawing)
        }
        return Preview(
            template: template, picture: picture, drawing: drawing, settings: settings, refinements: refinements,
            isDraft: isDraft)
    }

    private static func photoTitle() -> String {
        PhotoNaming.dateTitle(.now)
    }

    /// A photo the app names is named for the day it was taken, when it says (`PhotoNaming`).
    private func nameAfterCaptureDate(of data: Data) async {
        guard titleIsGiven, !Task.isCancelled, let taken = PhotoNaming.captureDate(ofImageData: data) else { return }
        photoDefaultTitle = PhotoNaming.dateTitle(taken)
    }
}

// MARK: Made ahead

extension CreateModel {
    /// What `begin` makes of the picture at `url` once it is picked, made now (Tonight's Picture
    /// made ahead, `TonightAhead`): the same decoding, analysis and choice of settings, at
    /// `preference` with `lineArt` (a flow's `baseLineArt`), and the base template of the settings
    /// that choice puts on the sliders. No draft: a picked picture shows none.
    @concurrent
    static func makeAhead(
        of url: URL, preference: PaintingLength, lineArt: LineArtSettings, maxCandidates: Int
    ) async throws -> MadeAhead {
        let decoded = try await Self.decode(url: url)
        try Task.checkCancellation()
        let prepared = try await Self.prepare(decoded, lineArt: lineArt)
        try Task.checkCancellation()
        let decision = try await Self.suggest(
            prepared, sourceSize: (decoded.image.width, decoded.image.height), preference: preference, lineArt: lineArt,
            tuning: Self.newTuning, taste: Self.newTaste, maxCandidates: maxCandidates, firstDraft: nil)
        try Task.checkCancellation()
        let settings = aheadSettings(of: decision, lineArt: lineArt)
        // Drawn as lines, which cost next to nothing: only the template is kept.
        let shown = try await Self.render(
            decoded.image, importance: prepared.importance, lineArt: prepared.lineArt, refinements: TemplateRefinements(),
            aspect: Float(decoded.image.width) / Float(decoded.image.height), settings: settings, recorded: settings,
            isDraft: false, style: .lineArt, palette: nil, progress: nil)
        guard let template = shown.trail?.base else { throw CreateError.renderFailed }
        return MadeAhead(decoded: decoded, prepared: prepared, decision: decision, settings: settings, template: template)
    }

    /// The settings a new photo's sliders hold once `decision` is adopted (`adopt`, `settings`):
    /// the decision's colors, detail, smoothness and tuning, a new painting's paint mix, and
    /// `lineArt` at the Lines slider's middle.
    nonisolated static func aheadSettings(of decision: AutoDecision, lineArt: LineArtSettings) -> GenerationSettings {
        let chosen = decision.settings
        return GenerationSettings(
            colorCount: chosen.colorCount, detail: chosen.detail, smoothness: chosen.smoothness,
            lineArt: Self.lineArt(lineArt, lines: 0.5), tuning: chosen.tuning, drawing: nil, paintMix: Self.newPaintMix
        ).normalized
    }
}
