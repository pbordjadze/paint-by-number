import CoreGraphics
import Foundation
import PaintCore
import SwiftUI
import UIKit

/// Second step of the create flow: the generated template, compared with the photo,
/// tuned live with a few simple controls, and the painting's name. In compact windows (iPhone)
/// the card shows the slider of one setting at a time, chosen above it, and the preview can be
/// enlarged: the comparison then fills the page above that slider, Lines first, to look closely
/// while tuning the lines.
struct TemplatePreviewView: View {
    @Bindable var model: CreateModel
    var onStart: () async throws -> Void
    /// Closes the flow, where the preview is its first page (a sample or a photo opened from
    /// elsewhere); the enlarged preview hides it.
    var onClose: (() -> Void)?
    /// Told where the comparison's picture is on screen, for Start Painting's hand-off to move it
    /// from (`StartHandoff`).
    var pictureProbe: PreviewPictureProbe?

    @State private var size: CGSize = .zero
    /// Where a half-open iPhone Duo's fold lies across the preview (`FoldPlace`): the picture keeps
    /// to one side of it.
    @State private var foldPlace: FoldPlace?
    @Environment(\.layoutDirection) private var layoutDirection
    /// `size` with the keyboard's room given back: what the layout is chosen for.
    @State private var roomSize: CGSize = .zero
    /// The layout chosen when title editing began, for that window width: kept until it ends.
    @State private var editingLayout: (width: CGFloat, sideBySide: Bool)?
    @State private var isStarting = false
    #if DEBUG
    /// `-demoStart` has tapped Start Painting.
    @State private var demoStarted = false
    #endif
    @State private var startError: String?
    /// Start Painting found no free painting left for the painter's own photo.
    @State private var offersUnlock = false
    @State private var isTuning = false
    @State private var isRefining = false
    /// The preview's push has landed: Refine asked for before then waits for it.
    @State private var hasSettled = false
    /// Refine has opened over this preview once.
    @State private var hasRefined = false
    /// Refine was asked for before Unlimited Paintings, which it comes with, was bought.
    @State private var offersRefineUnlock = false
    /// The setting the one slider of a compact window tunes; nil until the painter picks one.
    @State private var tunedSetting: Setting?
    /// The painter opened Fine-Tune, and the card shows its settings from then on (`foldsSettings`).
    @AppStorage(SettingsKey.previewShowsSettings) private var opensSettings = SettingsDefault.previewShowsSettings
    /// With the show on, the picture forming brings no lines: the show takes the photo.
    @AppStorage(SettingsKey.playsMakingOf) private var playsMakingOf = SettingsDefault.playsMakingOf
    /// VoiceOver has heard the picture forming's one status.
    @State private var hasAnnouncedForming = false
    /// The short Making-of over the picture forming (`FormingShow`): the photo's graphite
    /// drawing and when it began to spread, when the lines' fuse is lit, and where a tap sent it.
    @State private var graphite: GraphiteSketch.Drawing?
    @State private var graphiteBegan: Date?
    /// Counts the waits the graphite was let go after: a template made again draws it anew.
    @State private var graphiteRound = 0
    /// The making has outlasted the show's `patience`: the forming's status shows over it.
    @State private var formingTookLong = false
    /// The photo the graphite began over: another paper redraws it without starting it again.
    @State private var graphitePhoto: UUID?
    /// The graphite's drawing has been tried for these lines, whether or not it could be made.
    @State private var graphiteTried = false
    @State private var fuseLit: Date?
    @State private var fuseDone: Date?
    @State private var formingSkip: FormingShow.Skip?
    @AppStorage(SettingsKey.paperAppearance) private var paperAppearance = PaperAppearance.default
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var titleFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(UnlimitedPaintings.self) private var paintings

    // In two parts, which the compiler type-checks apart: as one chain it ran out of time.
    var body: some View {
        observingTheModel(playingTheShow(screen))
            .modifier(UnlockOffer(isPresented: $offersUnlock, start: start, declined: leaveIfPaintingNow))
            .alert("Couldn’t Create Painting", isPresented: isShowingStartError) {
                Button("Try Again", action: start)
                Button("Cancel", role: .cancel, action: leaveIfPaintingNow)
            } message: {
                Text(startError ?? "")
            }
    }

    /// The preview, its bar and its covers.
    private var screen: some View {
        Group {
            if isWaitOnly {
                // Paint Now: the picture forming is a wait, not a step; nothing here asks anything.
                canvas
                    .padding(sidePadding)
            } else if let fold, fold.isUpright {
                pages(beside: fold.frame)
            } else if let fold {
                halves(across: fold.frame)
            } else if isSideBySide {
                HStack(spacing: 24) {
                    canvas
                    sidePanel
                        .frame(width: panelWidth)
                }
                .padding(.horizontal, sidePadding)
                .padding(.vertical, sidePadding - 12)
            } else {
                VStack(spacing: 16) {
                    canvas
                        .padding(.horizontal, sidePadding)
                        .padding(.top, 4)
                    // One card for both, so it changes height rather than being replaced.
                    Group {
                        if isEnlarged {
                            tuningTray
                                .transition(.opacity)
                        } else {
                            controls
                                .transition(.opacity)
                        }
                    }
                    // Not scrollable here, unlike the side panel: past this size the
                    // controls would squeeze the preview away on a phone.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .background {
                        UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                            .fill(Theme.surface)
                            .shadow(color: .black.opacity(0.06), radius: 16, x: 0, y: -4)
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
            }
        }
        .opacity(waitsForRefine ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .background {
            // The room the keyboard doesn't take, where the fold is read too: a keyboard reaching
            // the fold would take it away and switch layouts under the title being edited.
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { roomSize = $0 }
                .readsTheFold { foldPlace = $0 }
        }
        .onChange(of: titleFocused) { _, focused in
            editingLayout = focused ? (size.width, chosenLayout) : nil
        }
        // Side by side, the preview is as large as it gets already.
        .onChange(of: isSideBySide) { _, beside in
            if beside { isTuning = false }
        }
        // The title field names the painting; the bar says which step this is.
        .navigationTitle("Paint")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        // Refine's button goes while the preview is enlarged, and its tip with it.
        .barTips(.newPaintingRefine, active: !isEnlarged && !isWaitOnly)
        // Shrink Preview is the way back from the enlarged preview. There is none while Start
        // Painting saves: leaving then would open the painting from whichever flow closes next.
        .navigationBarBackButtonHidden(isEnlarged || isStarting)
        .toolbarVisibility(waitsForRefine ? .hidden : .automatic, for: .navigationBar)
        .background { ContentSwipeBackOff().frame(width: 0, height: 0) }
        // Modal: the system's ⌘. dismissed the cover itself, keeping the changes with no "Discard
        // Your Changes?" and skipping Done's last curve; Refine's own Cancel and Done take its keys.
        .fullScreenCover(isPresented: $isRefining) { RefineView(model: model).interactiveDismissDisabled() }
        .modifier(RefineUnlockOffer(isPresented: $offersRefineUnlock) { openRefine() })
        // A tap on Refine made while the painting was updating: it opens once it is made.
        .onChange(of: model.opensRefine) { _, opens in
            if opens && hasSettled { openRefine() }
        }
        // A page from scratch asks for Refine as it loads and may be made before this shows: it
        // opens once the push has landed (a cover presented mid-push can be dropped).
        .task {
            guard (try? await Task.sleep(for: model.isScratch ? Self.scratchSettles : Self.pushSettles)) != nil else { return }
            hasSettled = true
            if model.opensRefine { openRefine() }
        }
    }

    /// What the preview does as the model changes: its tips' moments, Refine and a start asked
    /// for early.
    private func observingTheModel(_ content: some View) -> some View {
        content
            // The preview's tips: a template that is final is a moment, a slider let go another.
            .onAppear {
                PaintTips.desk.enter(.preview)
                if model.paintsNow {
                    startPickedPicture()
                } else if model.isFinal {
                    previewFinal()
                }
            }
            .onDisappear {
                PaintTips.desk.leave(.preview)
                model.withdrawStart()
                PaintScreenWarmup.letGo()
            }
            .onChange(of: model.isFinal) { _, isFinal in
                if isFinal { previewFinal() }
            }
            // A picture picked on the Paint page starts once its photo is there to start from.
            .onChange(of: model.source == nil) { _, isMissing in
                if !isMissing && model.paintsNow { startPickedPicture() }
            }
            // A start asked for early goes once the painting is made, unless something called it off.
            .onChange(of: model.startsNow) { _, now in
                if now {
                    model.withdrawStart()
                    start()
                }
            }
            .onChange(of: model.isAdjusting) { _, adjusting in
                if !adjusting { PaintTips.sliderReleased(isCustom: model.settingsOrigin == .custom) }
            }
            .onChange(of: model.settingsOrigin) { old, origin in
                if old == .custom, origin == .suggested { PaintTips.resetUsed() }
            }
            .onChange(of: isRefining) { _, refining in
                if refining {
                    PaintScreenWarmup.letGo()
                    PaintTips.refineOpened()
                    hasRefined = true
                } else if !model.isScratch {
                    warmPaintScreen()
                } else {
                    // A blank page has no preview (painting-company row 239): Done on a page drawn
                    // on goes straight into the painting, Cancel or a page left blank back to Paint.
                    if !model.refiningCancelled && model.refinements.changeCount > 0 {
                        start()
                    } else if let onClose {
                        onClose()
                    } else {
                        dismiss()
                    }
                }
            }
            // Start Painting saves the painting, and The Making-of may play: the preview says no more.
            .onChange(of: isStarting) { _, starting in
                if starting { PaintTips.desk.leave(.preview) }
            }
            #if DEBUG
            // `create-refine` shows the Refine screen once its painting is refined.
            .onChange(of: model.refinements.isEmpty) { _, isEmpty in
                if ShellDemo.current?.refines == true, !isEmpty { isRefining = true }
            }
            // A `-demoPhotos` photo is refined with nothing (`ShellDemo.refinements`): Refine opens on it as made.
            .onChange(of: model.isFinal, initial: true) { _, isFinal in
                if ShellDemo.current?.refines == true, isFinal, !DemoMode.photos.isEmpty { isRefining = true }
            }
            #endif
    }

    /// Canvas beside the controls when that shows the photo larger than stacking them: landscape
    /// windows, and portrait photos on iPad. The controls' size is estimated rather than measured
    /// because measuring it would feed back into the choice of layout. The choice ignores the
    /// keyboard (`roomSize`) and holds while the title is edited: switching layouts then would
    /// rebuild the title field and drop its focus, and the keyboard with it.
    private var fold: ActiveFold? { foldPlace?.active(rightToLeft: layoutDirection == .rightToLeft) }

    private var isSideBySide: Bool {
        // Half open, the fold decides: the picture beside the card like a book's two pages, or
        // above it like a laptop's screen over its keys.
        if let fold { return fold.isUpright }
        if let editingLayout, editingLayout.width == size.width { return editingLayout.sideBySide }
        return chosenLayout
    }

    private var chosenLayout: Bool {
        let room = roomSize.width > 0 && roomSize.height > 0 ? roomSize : size
        guard room.width.isFinite, room.height.isFinite, room.width > 0, room.height > 0 else { return false }
        // The stacked controls card: title row, settings chip, the sliders (one and its chooser in
        // a compact window), summary, Start and the free paintings under it.
        // With its settings shown, folded or not: Fine-Tune then never moves the card from under the finger.
        let card: CGFloat = (room.width < Self.compactWidth ? 364 : (hasLines ? 512 : 460)) + (showsFreeCount ? 30 : 0)
        let stacked = Self.fittedArea(
            width: room.width - 2 * sidePadding, height: room.height - card, aspect: photoAspect)
        let beside = Self.fittedArea(
            width: room.width - 2 * sidePadding - panelWidth - 24, height: room.height - 2 * sidePadding, aspect: photoAspect)
        return beside > stacked
    }

    private var sidePadding: CGFloat { size.width > 900 ? 32 : 16 }
    private var panelWidth: CGFloat { size.width > 900 ? 360 : 320 }
    /// The card's rows sit closer stacked on a phone, where the card and the comparison share
    /// the screen's height: with four sliders, 18 pt between rows left the comparison 125 pt tall
    /// on an iPhone 17 Pro.
    private var rowSpacing: CGFloat { !isSideBySide && isCompact ? 12 : 18 }
    /// A phone's width (or a narrow iPad window), where the stacked comparison is small.
    private var isCompact: Bool { size.width < Self.compactWidth }
    private static let compactWidth: CGFloat = 600

    /// The comparison can fill the page: stacked in a compact window, where the controls leave
    /// it a fraction of the screen.
    private var offersEnlarging: Bool { isCompact && !isSideBySide && !model.isDrawing }
    /// Enlarged, but never beside a half-open Duo's fold, where the picture has its own half.
    private var isEnlarged: Bool { isTuning && !isSideBySide && fold == nil }

    /// A page from scratch on its way to Refine: plain paper, with no bar, until Refine has opened
    /// over it, so the photo step gives way to Refine with no preview between them (it showed for
    /// half a second). One that couldn't be made says so, and one Refine won't open on before the
    /// unlock (a draft resumed) shows its preview.
    private var waitsForRefine: Bool {
        guard model.isScratch, !hasRefined, !paintings.locksRefine else { return false }
        if case .failed = model.phase { return false }
        return true
    }

    /// How long the preview's push takes to land before Refine, already made, is opened over it.
    private static let pushSettles: Duration = .milliseconds(450)
    /// The same for a page from scratch, whose preview is there with no push.
    private static let scratchSettles: Duration = .milliseconds(100)

    /// Refine on the final template, or, while it is being made, as soon as it is.
    private func openRefine() {
        titleFocused = false
        guard !isStarting else { return }
        model.withdrawStart()
        guard !paintings.locksRefine else {
            if model.isWaitingToRefine || model.opensRefine { model.withdrawRefine() }
            offersRefineUnlock = true
            return
        }
        if model.canRefine {
            model.withdrawRefine()
            isRefining = true
        } else {
            model.askForRefine()
        }
    }

    private func setEnlarged(_ enlarged: Bool) {
        titleFocused = false
        withAnimation(reduceMotion ? nil : .settle) { isTuning = enlarged }
    }

    /// Whether Close answers Esc: not while Refine covers the preview.
    private var closeTakesEsc: Bool {
        !isRefining
    }

    /// The drawing tools' button: Edit under 1.3's names (painting-company row 331), Refine in
    /// the release.
    private var refineName: Text {
        Text("Edit")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let onClose, !isEnlarged {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark", action: onClose)
                    // Not under Refine: keys reach a covered screen, and Esc in Refine's full
                    // screen or Try Painting would close the flow under it (Refine gives its own
                    // Cancel up there for the same reason).
                    .keyboardShortcut(closeTakesEsc ? .cancelAction : nil)
                    .disabled(isStarting)
            }
        }
        if isEnlarged {
            // Where Enlarge Preview was, its mirror: a checkmark there read as accepting the
            // painting.
            ToolbarItem(placement: .primaryAction) {
                Button("Shrink Preview", systemImage: "arrow.down.right.and.arrow.up.left") { setEnlarged(false) }
            }
        }
        // A picture Paint Now starts at once has no Refine step: the painting's ✎ Change is its
        // way to the drawing tools.
        if !isEnlarged && !isWaitOnly {
            // The optional Refine step: a text button, so it reads as a step and not a view.
            ToolbarItem(placement: .primaryAction) {
                Button(action: openRefine) {
                    if model.isWaitingToRefine {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Preparing…")
                        }
                    } else {
                        refineName
                    }
                }
                // Without line art there is nothing to draw on. Else it is on while the painting
                // updates: Refine draws on the final template alone (its edits are made in that
                // template's canvas units), so a tap before it is made waits for it
                // (`CreateModel.askForRefine`) and opens by itself.
                .disabled(!model.canAskForRefine || isStarting || !model.hasLineArtInput)
                .accessibilityLabel(refineName)
                .accessibilityValue(
                    model.isWaitingToRefine ? String(localized: "Preparing…") : RefineView.changes(model.shownChangeCount))
                .accessibilityIdentifier("refine")
            }
        }
        if offersEnlarging && !isEnlarged && !isWaitOnly {
            ToolbarItem(placement: .primaryAction) {
                Button("Enlarge Preview", systemImage: "arrow.up.left.and.arrow.down.right") { setEnlarged(true) }
                    .disabled(model.preview == nil)
            }
        }
    }

    private var photoAspect: CGFloat {
        guard let image = model.source?.image, image.width > 0, image.height > 0 else { return 4 / 3 }
        return CGFloat(image.width) / CGFloat(image.height)
    }

    private static func fittedArea(width: CGFloat, height: CGFloat, aspect: CGFloat) -> CGFloat {
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return 0 }
        let fittedWidth = min(width, height * aspect)
        return fittedWidth * fittedWidth / aspect
    }

    /// The colors slider runs on a squared scale: the first half of the track covers 6–42,
    /// where each color matters, the rest reaches up to 150.
    private static let colorBounds = (
        Double(GenerationSettings.colorCountRange.lowerBound), Double(GenerationSettings.colorCountRange.upperBound))

    static func colorCount(at position: Double) -> Double {
        (colorBounds.0 + (colorBounds.1 - colorBounds.0) * position * position).rounded()
    }

    static func colorPosition(_ count: Double) -> Double {
        min(max((count - colorBounds.0) / (colorBounds.1 - colorBounds.0), 0), 1).squareRoot()
    }

    /// Updates a setting the painter moved, ignoring unchanged values: a slider re-asserting
    /// its value would otherwise invalidate the model on every update.
    private func update(_ keyPath: ReferenceWritableKeyPath<CreateModel, Double>, _ value: Double) {
        guard abs(model[keyPath: keyPath] - value) > 1e-9 else { return }
        model[keyPath: keyPath] = value
        model.settingsChanged()
        PaintTips.sliderMoved(colorsOrDetail: keyPath == \CreateModel.colorCount || keyPath == \CreateModel.detail)
    }

    /// The painting screen built once out of sight while the preview is still, so that Start
    /// Painting doesn't wait for its first build (`PaintScreenWarmup`). Not under Refine, nor for a
    /// page from scratch, which has no preview to rest on: its window and its hitch would come
    /// under the painter's finger, in the drawing tools. Asked again as Refine closes on a preview.
    private func warmPaintScreen() {
        guard let template = model.preview?.template, model.isFinal, !model.isScratch, !isRefining else { return }
        PaintScreenWarmup.warm(template) { [model, refining = $isRefining] in
            model.isFinal && !model.startAsked && !refining.wrappedValue
        }
    }

    /// The template is final: the moment of the preview's tips. The suggestion's is only while the
    /// settings are still the suggested ones.
    private func previewFinal() {
        let canRefine = model.canRefine
        PaintTips.previewFinal(isSuggested: model.settingsOrigin == .suggested, canRefine: canRefine)
        warmPaintScreen()
        #if DEBUG
        // `create-unlock` taps Start Painting once its painting is made, with no free painting left.
        if ShellDemo.current == .createUnlock { start() }
        // `create-refine-unlock` taps Refine, which waits for the unlock.
        if ShellDemo.current == .createRefineUnlock { openRefine() }
        // `-demoStart YES` taps Start Painting, once, when the painting has been still a moment.
        if DemoMode.startsWhenMade, !demoStarted {
            demoStarted = true
            Task {
                try? await Task.sleep(for: .seconds(3))
                TourLog.trace("mark", "start begin")
                start()
            }
        }
        #endif
    }

    // MARK: Canvas

    /// The card beside the picture: its natural height, centred, scrolling only when the window
    /// is too short for it (iPhone in landscape).
    private var sidePanel: some View {
        ScrollView {
            controls
                .background(Theme.surface, in: .rect(cornerRadius: 30, style: .continuous))
                .shadow(color: .black.opacity(0.06), radius: 20, x: 0, y: 8)
                .padding(.vertical, 12)
                .frame(minHeight: max(0, size.height - 2 * sidePadding), alignment: .center)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }

    /// Half open like a book: the picture on the leading page, the card on the trailing one,
    /// nothing on the fold (`fold`, in this view's coordinates).
    private func pages(beside fold: CGRect) -> some View {
        HStack(spacing: 0) {
            canvas
                .padding(.leading, sidePadding)
                .padding(.trailing, 16)
                .frame(width: max(0, fold.minX))
            Color.clear
                .frame(width: fold.width)
            sidePanel
                .padding(.leading, 16)
                .padding(.trailing, sidePadding)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, sidePadding - 12)
    }

    /// Half open like a laptop: the picture stands above the fold, the card lies below it,
    /// scrolling should it be taller than the half.
    private func halves(across fold: CGRect) -> some View {
        VStack(spacing: 0) {
            canvas
                .padding(.horizontal, sidePadding)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .frame(height: max(0, fold.minY))
            Color.clear
                .frame(height: fold.height)
            ScrollView {
                controls
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                    .fill(Theme.surface)
                    .shadow(color: .black.opacity(0.06), radius: 16, x: 0, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private var canvas: some View {
        VStack {
            if let source = model.source {
                comparison(of: source)
                    .background {
                        if let pictureProbe { PreviewPictureAnchor(probe: pictureProbe, aspect: photoAspect, canvas: size) }
                    }
                    .overlay(alignment: .bottom) {
                        status.padding(14)
                    }
                    // What Refine had to say once the sliders made the template again, and a
                    // draft that couldn't be saved.
                    .overlay(alignment: .top) {
                        VStack(spacing: 8) {
                            RefineNoteToast(note: model.note)
                            DraftSaveToast(photoID: model.photoID)
                        }
                        .padding(.top, 8)
                    }
                    .animation(reduceMotion ? nil : .snappy, value: model.note)
            } else if case .failed(let message) = model.phase {
                ContentUnavailableView("Couldn’t Open Photo", systemImage: "photo.badge.exclamationmark", description: Text(message))
                    .frame(maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.large)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .duoProbe("preview-picture")
    }

    /// The photo beside the template's picture; while the picture forms (`FormingPlan`,
    /// SideStore and Debug builds), the photo alone, and the template's lines over it once it
    /// is made: no draft and no painted picture ever shows there.
    private func comparison(of source: CreateModel.Source) -> CompareView {
        if isForming {
            return CompareView(
                photo: source.preview, after: nil, afterID: "none", afterLabel: model.previewStyle.name,
                compares: false, aspectRatio: photoAspect, canvasSize: size, fillsSpace: isEnlarged,
                lines: forming.lines ? model.preview?.drawing : nil, linesHeld: heldDraw,
                // The hand-off's lift waits for the lines to be drawn (`FormingPlan.liftWait`).
                linesBegan: { [pictureProbe] in pictureProbe?.formingDone = ContinuousClock.now + .seconds(FormingPlan.drawIn) },
                formingShow: playsTheShow && !hasFailed ? formingMoments : nil,
                tapped: playsTheShow && formingSkip == nil && !hasFailed ? { skipForming() } : nil)
        }
        return CompareView(
            photo: source.preview, after: model.preview?.picture, afterID: model.preview?.id.uuidString ?? "none",
            afterLabel: model.previewStyle.name,
            beforeLabel: beforeLabel(of: source),
            compares: !model.isScratch && !isWaitOnly, aspectRatio: photoAspect, canvasSize: size, fillsSpace: isEnlarged)
    }

    /// The comparison's name for the picture the painting is made from. A library picture is a
    /// painting or a print, not a photo, in SideStore builds (the UI pass of Nov 18, 2026).
    private func beforeLabel(of source: CreateModel.Source) -> String {
        if model.isDrawing { return String(localized: "Drawing") }
        if source.sampleName != nil { return String(localized: "Original") }
        return String(localized: "Photo")
    }

    /// Whether the wait is the picture forming (`FormingPlan`).
    private var isForming: Bool {
        FormingPlan.forms(paintsNow: model.paintsNow, isScratch: model.isScratch, isDrawing: model.isDrawing)
    }

    // MARK: The short Making-of

    /// Whether the picture forming plays the short Making-of (`FormingShow`).
    private var playsTheShow: Bool {
        FormingShow.plays(forms: isForming, reduceMotion: reduceMotion, playsMakingOf: playsMakingOf, skipped: formingSkip)
    }

    private var formingMoments: FormingMoments {
        FormingMoments(
            graphite: graphite, graphiteBegan: graphiteBegan, fuseLit: fuseLit, fuseDone: fuseDone,
            heldGraphite: heldGraphite, heldFuse: heldDraw.map { Double($0) })
    }

    /// What the graphite drawing is made for: this photo's lines on this paper, while the show
    /// plays. Until its lines are found the photo shows as it is.
    private struct GraphiteKey: Equatable {
        var photo: UUID
        var sheet: FormingPlan.Sheet
        var round: Int
    }

    private var graphiteKey: GraphiteKey? {
        guard playsTheShow, model.linesFound != nil else { return nil }
        return GraphiteKey(
            photo: model.photoID, sheet: FormingPlan.sheet(paperAppearance, interfaceIsDark: colorScheme == .dark), round: graphiteRound)
    }

    /// The show's graphite as the photo shows, and its fuse once the template is made.
    private func playingTheShow(_ content: some View) -> some View {
        content
            .onAppear {
                if FormingShow.isOn { pictureProbe?.skipsForming = { skipForming() } }
            }
            // The probe outlives the preview: what it holds of the preview goes with it.
            .onDisappear {
                pictureProbe?.skipsForming = nil
                pictureProbe?.formingDone = nil
                pictureProbe?.formingShowed = false
                graphite = nil
            }
            .task(id: graphiteKey) {
                graphiteTried = false
                guard let key = graphiteKey, let lines = model.linesFound else { return }
                async let drawn = GraphiteSketch.draw(lines, sheet: key.sheet)
                await FrontMasks.prepare()
                await GraphiteShader.prepare()
                let sketch = await drawn
                guard !Task.isCancelled else { return }
                graphiteTried = true
                guard let sketch else { return }
                // Made meanwhile: the fuse burns over the photo itself.
                guard playsTheShow, !forming.lines, fuseLit == nil else { return }
                graphite = sketch
                // Another paper for the same photo carries on where the graphite was.
                if graphiteBegan == nil || graphitePhoto != key.photo { graphiteBegan = .now }
                graphitePhoto = key.photo
            }
            .onChange(of: forming.lines, initial: true) { _, lines in lightFuse(lines) }
            // Once the lines have burned in, nothing shows the graphite again: its images go (a
            // demo holding the fuse part way keeps them).
            .task(id: fuseDone) {
                guard let fuseDone, heldDraw == nil else { return }
                let wait = fuseDone.timeIntervalSinceNow
                if wait > 0 {
                    guard (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
                }
                graphite = nil
            }
            // The show stands for the forming's status, which VoiceOver hears all the same, and
            // brings it back for a making slower than its patience (a demo's held wait never is).
            .onChange(of: showsTheWait, initial: true) { _, shows in
                guard shows, !hasAnnouncedForming else { return }
                hasAnnouncedForming = true
                Announcer.announce(String(localized: "Making the painting…"))
            }
            .task(id: showsTheWait) {
                formingTookLong = false
                guard showsTheWait, heldGraphite == nil else { return }
                guard (try? await Task.sleep(for: .seconds(FormingShow.patience))) != nil else { return }
                formingTookLong = true
            }
            #if DEBUG
            // `create-forming` and `-graphite` are ready once the graphite is over the photo.
            .onChange(of: demoGraphiteReady, initial: true) { _, ready in
                if ready { DemoMode.markReady() }
            }
            #endif
    }

    #if DEBUG
    /// The `create-forming` and `-graphite` demos' moment: the template made, and the graphite
    /// drawn over the photo (where the show plays and the photo has lines to draw).
    private var demoGraphiteReady: Bool {
        guard ShellDemo.current?.formingHold?.readyOnGraphite == true else { return false }
        return model.isFinal && (graphite != nil || graphiteTried || !playsTheShow || model.linesFound == nil)
    }
    #endif

    /// The show plays over a template still being made.
    private var showsTheWait: Bool {
        playsTheShow && forming.status && !hasFailed
    }

    /// The template is made (`lines`): its lines' fuse is lit, once the graphite has shown a
    /// moment (`FormingShow.fuseLit`), and the hand-off told when they will have burned in.
    private func lightFuse(_ lines: Bool) {
        guard playsTheShow else { return }
        guard lines else {
            // Made again (its lines gone for now): the fuse waits for the new template, and a
            // graphite already let go is drawn anew.
            fuseLit = nil
            fuseDone = nil
            if formingSkip == .toPainting { formingSkip = nil }
            if graphite == nil, graphiteBegan != nil {
                graphiteBegan = nil
                graphiteRound += 1
            }
            return
        }
        guard fuseLit == nil else { return }
        let now = Date.now
        if formingSkip == .toPainting {
            fuseLit = now
            fuseDone = now
            pictureProbe?.formingDone = ContinuousClock.now
        } else {
            let made = now.timeIntervalSinceReferenceDate
            let lit = FormingShow.fuseLit(madeAt: made, graphiteBegan: graphiteBegan?.timeIntervalSinceReferenceDate)
            fuseLit = Date(timeIntervalSinceReferenceDate: lit)
            fuseDone = Date(timeIntervalSinceReferenceDate: FormingShow.done(madeAt: made))
            pictureProbe?.formingDone = ContinuousClock.now + .seconds(FormingShow.longestTail)
        }
        pictureProbe?.formingShowed = true
    }

    /// A tap on the show (`FormingShow.skip`): once the template is made, its lines are all there
    /// and the hand-off lifts at once; before, the graphite goes and the plain forming waits.
    private func skipForming() {
        guard playsTheShow, formingSkip == nil, !hasFailed else { return }
        let skip = FormingShow.skip(isMade: forming.lines)
        switch skip {
        case .toPainting:
            formingSkip = skip
            fuseLit = Date.now
            fuseDone = Date.now
            pictureProbe?.formingDone = ContinuousClock.now
        case .toPlainLines:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { formingSkip = skip }
            graphite = nil
            graphiteBegan = nil
        }
    }

    private var hasFailed: Bool {
        if case .failed = model.phase { return true }
        return false
    }

    /// The `create-forming` and `-graphite` demos hold the wait: the template is made and never shows.
    private var holdsTheWait: Bool {
        #if DEBUG
        ShellDemo.current?.formingHold == .waiting || ShellDemo.current?.formingHold == .graphite
        #else
        false
        #endif
    }

    /// How far the graphite has raced in the `create-forming-graphite` demo.
    private var heldGraphite: Double? {
        #if DEBUG
        if ShellDemo.current?.formingHold == .graphite { return 0.38 }
        if ShellDemo.current?.formingHold == .waiting { return 0.7 }
        #endif
        return nil
    }

    /// How much of the lines the `create-forming-lines` and `-drawing` demos hold drawn (or
    /// burned in, by the short Making-of's fuse).
    private var heldDraw: CGFloat? {
        #if DEBUG
        if ShellDemo.current?.formingHold == .lines { return 1 }
        if ShellDemo.current?.formingHold == .drawing { return 0.5 }
        #endif
        return nil
    }

    /// What the picture forming shows over the photo.
    private var forming: FormingPlan.Shown {
        FormingPlan.shown(
            isMade: model.isFinal && !model.isChoosingSettings && !holdsTheWait, hasFailed: hasFailed,
            reduceMotion: reduceMotion, playsShow: playsMakingOf)
    }

    /// The picture forming's one status: the same words from the photo's opening until the
    /// template is made, whatever stage the making is at, and told to VoiceOver once.
    private var formingStatus: some View {
        let shows = forming.status && (!showsTheWait || formingTookLong)
        return Group {
            if shows {
                StatusCapsule {
                    ProgressView().controlSize(.small)
                    Text("Making the painting…")
                }
                .onAppear {
                    guard !hasAnnouncedForming else { return }
                    hasAnnouncedForming = true
                    Announcer.announce(String(localized: "Making the painting…"))
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: shows)
    }

    @ViewBuilder
    private var status: some View {
        if isForming && !hasFailed {
            formingStatus
        } else {
            stagedStatus
        }
    }

    /// The status of each stage of the making, and of a change's.
    @ViewBuilder
    private var stagedStatus: some View {
        Group {
            switch model.phase {
            case .loading, .analyzing, .suggesting:
                StatusCapsule {
                    ProgressView().controlSize(.small)
                    if model.phase == .loading {
                        Text("Opening photo…")
                    } else if model.phase == .analyzing {
                        Text("Finding the subject…")
                    } else {
                        Text("Choosing settings…")
                    }
                }
            case .generating where !model.isAdjusting || model.refining != nil:
                StatusCapsule {
                    ProgressView(value: model.progress)
                        .frame(width: 64)
                    if model.preview == nil {
                        Text("Making the painting…")
                    } else {
                        Text("Updating…")
                    }
                }
            case .failed(let message):
                StatusCapsule {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(message).lineLimit(2)
                }
            default:
                EmptyView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.phase)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            titleField
            #if UNRELEASED
            if model.isDrawing {
                // A drawing has no settings to suggest or tune: its paints come from a set.
                palettePicker
            } else if !model.isBlankStart {
                // Nor has a page from scratch, or a picture refined on Blank: Refine is where it is
                // made, and no setting changes its base (painting-company row 405).
                originRow
            }
            #else
            if !model.isBlankStart { originRow }
            #endif
            if showsSettings && !model.isDrawing && !model.isBlankStart {
                if isCompact && !isSideBySide {
                    // One slider at a time on a phone (Paul's calmer menus, October 18): the card keeps
                    // the comparison large and asks one thing at once.
                    settingChooser
                    slider(shownSetting)
                        .id(shownSetting)
                } else {
                    slider(.colors)
                    slider(.detail)
                    slider(.smoothness)
                    if hasLines { slider(.lines) }
                }
            }
            summary

            Button(action: start) {
                HStack(spacing: 10) {
                    if isStarting { ProgressView().tint(.white) }
                    if isPreparingStart {
                        Text("Preparing…")
                    } else {
                        Text("Start Painting")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.signature)
            .controlSize(.large)
            .disabled(model.preview == nil || (model.isChoosingSettings && !Self.startsEarly) || isStarting || model.startAsked)
            .accessibilityLabel("Start Painting")
            .accessibilityValue(isPreparingStart ? String(localized: "Preparing…") : "")

            if showsFreeCount { freeCount }
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, isSideBySide ? 22 : 8)
        .duoProbe("preview-card")
    }

    /// The settings' origin, and in SideStore and Debug builds Fine-Tune beside it (`foldsSettings`).
    @ViewBuilder
    private var originRow: some View {
        if Self.foldsSettings {
            HStack(spacing: 12) {
                originChip
                adjustButton
            }
        } else {
            originChip
        }
    }

    #if UNRELEASED
    /// Start from a Drawing: the palette set the drawing's paints come from (`DrawingPalette`),
    /// its twelve paints shown as a row of dots, in the sliders' place.
    private var palettePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Palette", selection: $model.drawingPalette) {
                ForEach(DrawingPalette.Set.allCases, id: \.self) { set in
                    Text(Self.paletteName(set)).tag(set)
                }
            }
            .pickerStyle(.menu)
            .disabled(isStarting)
            .accessibilityIdentifier("drawing-palette")
            .onChange(of: model.drawingPalette) { model.settingsChanged() }
            HStack(spacing: 6) {
                ForEach(Array(DrawingPalette.colors(of: model.drawingPalette).enumerated()), id: \.offset) { _, paint in
                    Circle()
                        .fill(Color(red: Double(paint.rgb.x), green: Double(paint.rgb.y), blue: Double(paint.rgb.z)))
                        .overlay { Circle().strokeBorder(Theme.hairline, lineWidth: 0.5) }
                        .frame(width: 16, height: 16)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A palette set's name.
    private static func paletteName(_ set: DrawingPalette.Set) -> String {
        switch set {
        case .crayons: String(localized: "drawing.palette.crayons", defaultValue: "Crayons", comment: "A palette set for a painting from a drawing: bright primaries")
        case .pastels: String(localized: "drawing.palette.pastels", defaultValue: "Pastels", comment: "A palette set for a painting from a drawing: soft and pale")
        case .earth: String(localized: "drawing.palette.earth", defaultValue: "Earth", comment: "A palette set for a painting from a drawing: ochres, umbers and olive")
        case .sea: String(localized: "drawing.palette.sea", defaultValue: "Sea", comment: "A palette set for a painting from a drawing: blues, teals and sand")
        case .garden: String(localized: "drawing.palette.garden", defaultValue: "Garden", comment: "A palette set for a painting from a drawing: pinks, greens and lilac")
        }
    }
    #endif

    /// The enlarged preview's controls: the slider of one setting, chosen above it, and the
    /// template's summary. Lines comes first, the lines being what a large preview is for.
    private var tuningTray: some View {
        VStack(alignment: .leading, spacing: 16) {
            // A blank start has no settings to tune (`CreateModel.isBlankStart`).
            if !model.isBlankStart {
                settingChooser
                slider(shownSetting)
                    // Another setting's slider, not this one's thumb sliding to its value.
                    .id(shownSetting)
            }
            summary
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    /// In SideStore and Debug builds (`UNRELEASED`, until a Lamplit Table round and Paul choose it for
    /// the release) the card folds its settings away: the title, the suggestion, the summary and
    /// Start Painting, and Fine-Tune, which shows the sliders as they are and keeps them shown for
    /// whoever opened it (`SettingsKey.previewShowsSettings`). The first-five-minutes walk, October
    /// 23: four questions a newcomer can't answer, while Already Chosen for You says to just tap
    /// Start Painting; Paul: "let's build them all". Fine-Tune alone shows or folds them: settings of
    /// the painter's own (from the enlarged preview) fold too, the chip saying Custom with its Reset
    /// to Suggested, so no slider goes from under a finger as its drag comes back to its detent.
    #if UNRELEASED
    private static let foldsSettings = true
    #else
    private static let foldsSettings = false
    #endif

    private var showsSettings: Bool { !Self.foldsSettings || opensSettings }

    /// Shows the settings, or folds them away again. Fewer or More Areas points here while they are
    /// folded.
    private var adjustButton: some View {
        Button {
            titleFocused = false
            withAnimation(reduceMotion ? nil : .settle) { opensSettings.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text("Fine-Tune")
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(opensSettings ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(isStarting)
        .accessibilityValue(opensSettings ? Text("Settings shown") : Text("Settings hidden"))
        .accessibilityIdentifier("preview-adjust")
        .gentleTip(.newPaintingSliders, active: !showsSettings, arrowEdge: .bottom)
    }

    /// Which setting the one slider tunes: the painter's choice, else Colors in the card and
    /// Lines in the enlarged preview; a choice made in either holds in both.
    private var shownSetting: Setting {
        if let tunedSetting, tunedSetting != .lines || hasLines { return tunedSetting }
        if isEnlarged { return hasLines ? .lines : .detail }
        return .colors
    }

    /// The segmented control over the one slider of a compact window and the enlarged preview.
    private var settingChooser: some View {
        Picker("Setting", selection: Binding(get: { shownSetting }, set: { tunedSetting = $0 })) {
            Text("Colors").tag(Setting.colors)
            Text("Detail").tag(Setting.detail)
            Text("Smoothness").tag(Setting.smoothness)
            if hasLines { Text("Lines").tag(Setting.lines) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("tuned-setting")
    }

    /// The settings a slider tunes.
    private enum Setting: Hashable { case colors, detail, smoothness, lines }

    /// Locked while Start Painting makes the painting: a change then would make the template again
    /// under it.
    @ViewBuilder
    private func slider(_ setting: Setting) -> some View {
        sliderBody(setting).disabled(isStarting)
    }

    @ViewBuilder
    private func sliderBody(_ setting: Setting) -> some View {
        switch setting {
        case .colors:
            SettingSlider(
                title: "Colors", value: Self.colorPosition(model.colorCount),
                onChange: { update(\.colorCount, Self.colorCount(at: $0)) },
                valueText: Int(model.colorCount.rounded()).formatted(), isPending: model.isChoosingSettings,
                detent: suggested.map { Self.colorPosition(Double($0.colorCount)) }, onEditing: model.setAdjusting)
                // Fewer or More Areas: over the slider, clear of the preview's picture.
                .gentleTip(.newPaintingSliders, active: showsSettings, arrowEdge: .bottom)
        case .detail:
            SettingSlider(
                title: "Detail", value: model.detail, onChange: { update(\.detail, $0) },
                valueText: Self.detailWord(model.detail), isPending: model.isChoosingSettings,
                detent: suggested.map { Double($0.detail) }, onEditing: model.setAdjusting)
        case .smoothness:
            SettingSlider(
                title: "Smoothness", value: model.smoothness, onChange: { update(\.smoothness, $0) },
                valueText: Self.smoothnessWord(model.smoothness), isPending: model.isChoosingSettings,
                detent: suggested.map { Double($0.smoothness) }, onEditing: model.setAdjusting)
        case .lines:
            SettingSlider(
                title: "Lines", value: model.lines, onChange: { update(\.lines, $0) },
                valueText: Self.linesWord(model.lines), isPending: model.isChoosingSettings,
                detent: 0.5, onEditing: model.setAdjusting)
        }
    }

    /// Colors, areas and painting time of the latest full-resolution template.
    private var summary: some View {
        Text(model.stats?.summary ?? " ")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary.opacity(0.7))
            .monospacedDigit()
            .contentTransition(.numericText())
            .opacity(model.isFinal ? 1 : 0.7)
            .animation(.easeInOut(duration: 0.25), value: model.stats)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    /// The suggestion's settings, where each slider has a detent.
    private var suggested: GenerationSettings? { model.suggested }

    /// Classic line art has no lines to tune.
    private var hasLines: Bool { model.baseLineArt.style != .classic }

    /// Where the settings came from: the suggestion for this photo, or the painter's own with
    /// a way back to it. Its room is kept, empty, until there is a suggestion.
    private var originChip: some View {
        Group {
            if model.settingsOrigin == .custom {
                Button { model.resetToSuggested() } label: {
                    HStack(spacing: 6) {
                        Text("Custom")
                            .foregroundStyle(.secondary)
                        Text(verbatim: "·")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        SwiftUI.Label("Reset to Suggested", systemImage: "arrow.counterclockwise")
                            .foregroundStyle(Theme.accent)
                    }
                    .chipBackground(Theme.paper)
                }
                .buttonStyle(.plain)
                .disabled(isStarting)
                .accessibilityLabel("Reset to Suggested")
                .accessibilityValue("Custom")
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.accent)
                    Text("Suggested for this picture")
                }
                .chipBackground(Theme.accent.opacity(0.14))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(
                    localized: "create.settingsOrigin.label", defaultValue: "Settings",
                    comment: "VoiceOver label of the chip above the create sliders; its value says whether they are suggested for the picture or custom")))
                .accessibilityValue("Suggested for this picture")
            }
        }
        .accessibilityIdentifier("settings-origin")
        // Already Chosen for You hangs above the chip; You Can Always Go Back where it has room,
        // below while it fits, leaving the preview in view to watch: held below, its long words
        // ran past the screen's foot over Start Painting (QA, November 7, doubled strings on
        // iPhone). Before the frame: they point at the chip, not the row.
        .gentleTip(.newPaintingSuggested, active: model.settingsOrigin != .custom, arrowEdge: .bottom)
        // On a phone You Can Always Go Back draws wide (`TipForm.besideWideWidth`): a line or two
        // shorter, between the comparison and the chip it reaches the title field, not the picture.
        .gentleTip(.newPaintingReset, active: model.settingsOrigin == .custom, wideBeside: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(model.settingsOrigin == nil ? 0 : 1)
        .accessibilityHidden(model.settingsOrigin == nil)
        .animation(.snappy, value: model.settingsOrigin)
    }

    /// Empty shows the default (the sample's name or the date) as the prompt, and the
    /// painting takes that name.
    private var titleField: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Title", text: $model.title, prompt: Text(model.defaultTitle))
                .font(.display(.title3, weight: .semibold))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($titleFocused)
                .onSubmit { titleFocused = false }
                .accessibilityIdentifier("painting-title")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.paper, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private var isShowingStartError: Binding<Bool> {
        Binding(get: { startError != nil }, set: { if !$0 { startError = nil } })
    }

    /// A photo of the painter's own, not a library picture: its painting may take a free painting.
    private var isOwnPhoto: Bool { model.source != nil && model.source?.sampleName == nil }

    /// The free paintings left show under Start Painting while it would take one (`UnlimitedPaintings`).
    private var showsFreeCount: Bool {
        (isOwnPhoto || UnlimitedPaintings.countsEveryPainting) && paintings.isSold && !paintings.isUnlocked
    }

    private var freeCount: some View {
        Group {
            let left = paintings.freeLeft
            if left > 0 {
                Text(String(localized: "unlock.freeLeft", defaultValue: "\(left) free paintings left",
                            comment: "Under the create flow's Start Painting, for a painting that takes a free painting before Unlimited Paintings is bought; the argument is how many free paintings are left (at most 5)"))
            } else {
                Text("Your next free painting comes tomorrow.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("free-paintings")
    }

    /// Start Painting works from the first draft on screen, while the settings are still being
    /// chosen and the painting made: tapped before the painting is final, it says Preparing… and
    /// starts by itself once it is (`CreateModel.askForStart`, `startsNow`), as Refine's button
    /// opens Refine. The free paintings are asked at the tap, so the unlock sheet comes then, never
    /// later on a screen the painter stopped watching. Meanwhile the flow stays live: a changed
    /// setting (a touch, VoiceOver's adjust or a key), Reset to Suggested, Refine, a failed
    /// generation or the preview going calls the start off, and Close and Back leave.
    /// In SideStore and Debug builds only for now (`UNRELEASED`, until a Lamplit Table round and
    /// Paul choose it for the release): the first-five-minutes walk, October 23 ("Choosing
    /// settings…" takes tens of seconds on a phone, with Start off); Paul: "let's build them all".
    #if UNRELEASED
    private static let startsEarly = true
    #else
    private static let startsEarly = false
    #endif

    /// Paint Now: the free paintings are asked at once and the start goes once the painting is
    /// made; asked only once the photo has loaded, since a start asked for before has nothing to
    /// start (`CreateModel.askForStart`).
    private func startPickedPicture() {
        guard model.source != nil else { return }
        #if DEBUG
        // `create-forming`, `-graphite`, `-drawing` and `-lines` hold the picture forming: nothing starts.
        if let hold = ShellDemo.current?.formingHold, !hold.starts { return }
        #endif
        start()
    }

    /// The preview is only a wait on the way to the painting: a picture picked on the Paint page
    /// (`CreateModel.paintsNow`), or a blank page, whose drawing tools' Done starts it.
    private var isWaitOnly: Bool { model.paintsNow || model.isScratch }

    /// Paint Now's way back when the painting won't start (the unlock declined, an error
    /// cancelled): the Shelf, where the picture was picked.
    private func leaveIfPaintingNow() {
        guard isWaitOnly, !isStarting, !model.startAsked else { return }
        if let onClose { onClose() } else { dismiss() }
    }

    /// Start Painting was tapped and waits for the painting to be made.
    private var isPreparingStart: Bool { model.startAsked }

    /// Starts the painting, once a painting of the painter's own photo may (`UnlimitedPaintings`):
    /// without the unlock and a free painting left, the unlock's sheet instead.
    private func start() {
        guard !isStarting, !model.startAsked else { return }
        // The painting screen built out of sight goes before the real one is built.
        PaintScreenWarmup.letGo()
        titleFocused = false
        let ownPhoto = isOwnPhoto
        if (Self.startsEarly || model.paintsNow) && !(model.isFinal && !model.isChoosingSettings) {
            // Early: the free paintings now, the start once the painting is made.
            model.askForStart()
            Task {
                guard await paintings.mayStart(ownPhoto: ownPhoto) else {
                    // Unless called off, or started meanwhile (which asks again).
                    if model.startAsked {
                        model.withdrawStart()
                        offersUnlock = true
                    }
                    return
                }
                // Made while the App Store answered.
                if model.startsNow {
                    model.withdrawStart()
                    start()
                }
            }
            return
        }
        isStarting = true
        Task {
            do {
                guard await paintings.mayStart(ownPhoto: ownPhoto) else {
                    isStarting = false
                    offersUnlock = true
                    return
                }
                try await onStart()
                paintings.started(ownPhoto: ownPhoto)
            } catch {
                startError = error.localizedDescription
                isStarting = false
            }
            // Started: the flow closes, and this stays set until it has, so a second tap during
            // the dismissal can't save the painting again.
        }
    }

    /// Which of `count` equal steps of 0…1 `value` falls in.
    private static func step(_ value: Double, of count: Int) -> Int {
        min(count - 1, max(0, Int(value * Double(count))))
    }

    static func detailWord(_ value: Double) -> String {
        switch step(value, of: 4) {
        case 0: String(localized: "create.detail.simple", defaultValue: "Simple",
                       comment: "Detail slider value: the fewest, largest areas")
        case 1: String(localized: "create.detail.moderate", defaultValue: "Moderate",
                       comment: "Detail slider value: second step")
        case 2: String(localized: "create.detail.detailed", defaultValue: "Detailed",
                       comment: "Detail slider value: third step")
        default: String(localized: "create.detail.intricate", defaultValue: "Intricate",
                        comment: "Detail slider value: the most, smallest areas")
        }
    }

    static func linesWord(_ value: Double) -> String {
        switch step(value, of: 5) {
        case 0: String(localized: "create.lines.fewest", defaultValue: "Fewest",
                       comment: "Lines slider value: only the strongest edges are drawn")
        case 1: String(localized: "create.lines.fewer", defaultValue: "Fewer",
                       comment: "Lines slider value: second step")
        case 2: String(localized: "create.lines.balanced", defaultValue: "Balanced",
                       comment: "Lines slider value: the middle, the lines as a painting is drawn by default")
        case 3: String(localized: "create.lines.more", defaultValue: "More",
                       comment: "Lines slider value: fourth step")
        default: String(localized: "create.lines.most", defaultValue: "Most",
                        comment: "Lines slider value: the faintest edges drawn too")
        }
    }

    private static func smoothnessWord(_ value: Double) -> String {
        switch step(value, of: 4) {
        case 0: String(localized: "create.smoothness.crisp", defaultValue: "Crisp",
                       comment: "Smoothness slider value: sharp, angular outlines")
        case 1: String(localized: "create.smoothness.clean", defaultValue: "Clean",
                       comment: "Smoothness slider value: second step")
        case 2: String(localized: "create.smoothness.smooth", defaultValue: "Smooth",
                       comment: "Smoothness slider value: third step")
        default: String(localized: "create.smoothness.flowing", defaultValue: "Flowing",
                        comment: "Smoothness slider value: soft, flowing outlines")
        }
    }
}

private struct StatusCapsule<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // One row where it fits, else the words above the bar: a tall photo on a phone leaves the
        // preview too narrow for both, and the row squeezed the words into a column of letters.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { content }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
            VStack(spacing: 7) { content }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
        }
        .font(.footnote.weight(.medium))
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }
}

/// A setting's slider with its value in words: the preview card's, and the painting's Fine-Tune
/// (`FineTuneSheet`).
struct SettingSlider: View {
    let title: LocalizedStringKey
    let value: Double
    var onChange: (Double) -> Void
    let valueText: String
    /// The value is not chosen yet (Suggested settings are being chosen): shown as a
    /// placeholder, and the slider waits.
    var isPending = false
    /// The suggested value: the thumb settles on it within `detentReach`, with a tick.
    var detent: Double?
    var onEditing: (Bool) -> Void

    static let detentReach = 0.02

    var body: some View {
        let value = Binding(get: { self.value }, set: { set($0) })
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(valueText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: valueText)
                    .redacted(reason: isPending ? .placeholder : [])
            }
            Slider(value: value, in: 0...1, onEditingChanged: onEditing)
                .disabled(isPending)
                .accessibilityLabel(title)
                .accessibilityValue(isPending ? Text("Choosing settings…") : Text(valueText))
        }
    }

    private func set(_ newValue: Double) {
        guard let detent, abs(newValue - detent) < Self.detentReach else {
            onChange(newValue)
            return
        }
        if value != detent { FeedbackEngine.shared.selectionChanged() }
        onChange(detent)
    }
}

private extension View {
    /// The origin chip's shape: a capsule on one line, a rounded card when long text wraps.
    func chipBackground(_ style: some ShapeStyle) -> some View {
        font(.footnote.weight(.semibold))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(style, in: .rect(cornerRadius: 15, style: .continuous))
            // A comfortable target without making the chip itself taller.
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
}

/// Where the preview's picture is on screen: the create flow asks when Start Painting is tapped,
/// to move the picture from there (`StartHandoff`). A view laid out behind the comparison
/// (`PreviewPictureAnchor`) answers in the window's coordinates, as UIKit has it at that moment:
/// SwiftUI's global frame, read as the preview was laid out, could be stale by then. A reference,
/// so that neither invalidates the other.
final class PreviewPictureProbe {
    private weak var view: UIView?
    private var aspect: CGFloat = 0
    private var canvas: CGSize = .zero
    /// When the picture forming's lines will have been drawn over the picture, or burned in by
    /// the short Making-of (`FormingShow`): the hand-off's lift waits until then
    /// (`formingDrawn`). A tap that skips the show makes it now.
    var formingDone: ContinuousClock.Instant?
    /// The lift's wait, which a skip cuts short.
    private var waiting: Task<Void, Never>?
    /// The short Making-of played on the preview: the photo has dried under its lines there,
    /// and the page's numbers come out like stars on the way to the painting.
    var formingShowed = false
    /// Skips the short Making-of (`TemplatePreviewView`'s), from a tap anywhere on the flow.
    var skipsForming: (() -> Void)?

    /// A tap during the short Making-of: the preview skips it (`FormingShow.skip`).
    func skipForming() {
        guard let skipsForming else { return }
        skipsForming()
        // Only a skip the preview took (it says the lines are done now) cuts the wait short.
        if let formingDone, formingDone <= ContinuousClock.now { waiting?.cancel() }
    }

    /// Returns once the lines are drawn (`formingDone`), at most `FormingPlan.liftWait` from
    /// now, or as a skip cuts it short.
    func formingDrawn() async {
        let wait = FormingPlan.liftWait(remaining: formingDone.map { Self.seconds($0 - ContinuousClock.now) })
        guard wait > 0 else { return }
        let sleep = Task { _ = try? await Task.sleep(for: .seconds(wait)) }
        waiting = sleep
        // The hand-off cancelled stops the wait with it.
        await withTaskCancellationHandler {
            await sleep.value
        } onCancel: {
            sleep.cancel()
        }
        waiting = nil
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) * 1e-18
    }

    /// `view` has the comparison's frame, and the photo the `aspect`; `canvas` is the space the
    /// comparison sizes its lines by (`CompareView.canvasSize`).
    func anchor(_ view: UIView, aspect: CGFloat, canvas: CGSize = .zero) {
        self.view = view
        self.aspect = aspect
        self.canvas = canvas
    }

    /// How heavy the comparison draws lines over the picture where it is (`CompareView.canvasScale`):
    /// the picture forming's lines leave for the painting as heavy as they were (`FormingPlan`).
    var lineScale: CGFloat? {
        guard let picture else { return nil }
        return CompareView.canvasScale(of: picture.size, aspect: aspect, canvas: canvas)
    }

    /// The window the preview is in: the screen the painting will have.
    var window: UIWindow? { view?.window }

    /// The picture: the photo's shape fitted in the comparison's frame (the enlarged preview's
    /// frame is the whole page), in the window's coordinates; nil before it has been laid out.
    var picture: CGRect? {
        guard aspect > 0, let view, view.window != nil else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        guard frame.isPlace else { return nil }
        let size = CompareView.fitted(aspect, in: frame.size)
        return CGRect(
            x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    }
}

/// The comparison's frame for `PreviewPictureProbe`: an empty view behind it, its size.
private struct PreviewPictureAnchor: UIViewRepresentable {
    let probe: PreviewPictureProbe
    let aspect: CGFloat
    /// The preview's size, which the comparison sizes its lines by.
    var canvas: CGSize = .zero

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        probe.anchor(view, aspect: aspect, canvas: canvas)
    }
}

/// iOS 26 lets a swipe right from anywhere on a pushed screen go back. On the preview that took
/// the drags meant for the sliders (one that missed the thumb, or met a slider waiting for the
/// suggestion) and for the comparison, and left for the photo step. SwiftUI has no switch for
/// it, so this turns that content-area recognizer off while the preview shows; the edge swipe
/// and Back keep working (`CreateFlowTests.testSwipeAcrossSettingsStaysOnPreview`). The Tool
/// Guide's pages have it too, on iPhone, where a stroke to the right on a practice canvas went
/// back to the list (`RefineUITests.testToolGuidePracticesAndResets`).
struct ContentSwipeBackOff: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        /// The screens holding each recognizer off, and whether it was on before the first did:
        /// a guide page replacing another may appear before the one it replaces goes.
        private static var holds: [ObjectIdentifier: (count: Int, wasEnabled: Bool)] = [:]
        private weak var held: UIGestureRecognizer?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard held == nil, let recognizer = navigationController?.interactiveContentPopGestureRecognizer else { return }
            let key = ObjectIdentifier(recognizer)
            let hold = Self.holds[key] ?? (0, recognizer.isEnabled)
            Self.holds[key] = (hold.count + 1, hold.wasEnabled)
            recognizer.isEnabled = false
            held = recognizer
        }

        // On again as the last screen holding it goes; an edge swipe called off halfway appears
        // it again.
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let recognizer = held else { return }
            held = nil
            let key = ObjectIdentifier(recognizer)
            guard let hold = Self.holds[key] else { return }
            if hold.count > 1 {
                Self.holds[key] = (hold.count - 1, hold.wasEnabled)
            } else {
                Self.holds[key] = nil
                recognizer.isEnabled = hold.wasEnabled
            }
        }
    }
}

/// Unlimited Paintings' sheet over the preview (`UnlockSheet`): Start Painting opens it when no
/// free painting is left for the painter's own photo, and once the unlock is bought the painting
/// starts.
private struct UnlockOffer: ViewModifier {
    @Binding var isPresented: Bool
    let start: () -> Void
    /// The sheet went without the unlock.
    let declined: () -> Void
    @Environment(UnlimitedPaintings.self) private var paintings

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: { if paintings.isUnlocked { start() } else { declined() } }) {
            UnlockSheet(fromStart: true)
        }
    }
}
