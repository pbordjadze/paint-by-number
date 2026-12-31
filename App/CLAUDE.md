# App notes

The `PaintByNumber` app target. The root `CLAUDE.md`'s App rules apply (platform and isolation,
identity, localization, demo mode, done means); this file is the app's map and gotchas, and a type's
doc comment is the reference for its feature. It sits outside `App/PaintByNumber/`, whose
synchronized folder would bundle it into the app.

## Gotchas

- SideStore and Debug builds carry row 351's quieter touches (`App/Quirks.swift`, the mock
  `factory/pieces/quirks/` in painting-company): `.settle`, the house curve, for the app's own
  panels and toasts (`.snappy` in the release); a gallery card's progress as a waxing moon
  (`ProgressMoon`, `MoonPhase`); the gallery's first cards after a launch coming out one by one
  (`StarsComeOut`, never in demo or test launches); a card set down with a small tilt as its
  painting closes onto it (`SetDown`, `AppShellView`'s `settledCards`); Show Photo opening as a lantern
  (`CanvasView.photoIsLantern`: `CanvasFrame.photoReveal`, the photo shader's `photo.y`); the
  current color's name rolling up (`CurrentColorLabel`, `EraSeam.rollsLabels`, never in Paint by
  Mosaic). Reduce Motion fades or shows each at once. The doors after Finished are plain cards
  (row 351 took their arches, and the arch opening from the gallery, out).
- SideStore and Debug builds use 1.3's names (row 331): Edit for Refine and ✎
  Change, Art for the Paint page's paintings, Colors for Refine's Paint group and layer (the Tool
  Guide's words through `RefineGuidePage.named`); UI tests see these names.
- `ArtworkPaintingView` is pushed with a zoom transition whose swipe-down and pinch dismissal it
  turns off: they stole canvas gestures (`PaintingNavigationTests` guards this). It shows the
  painting only once the push has landed: the transition lays the screen out every frame, and
  the painting screen rendered at each frame (hundreds of renders) stopped CI's simulator
  answering UI tests for up to half a minute. Until then the thumbnail stands exactly where the canvas will open the page, laid out by `PaintView`'s own recipe (`PaintingLayout.screen`, `ArtworkPaintingView.waitingPage`, in the safe area the painting has without its status bar; `OpeningPlaceTests` holds it on every screen size), the status bar goes once the zoom has landed (earlier, an iPad's gallery moved up under the card) and the painting is built once the safe area has followed, so it never moves as it takes the thumbnail's place (painting-company row 364); a finished painting's doors panel is laid out to a height counted before the screen is built, never measured (`CompletionBar.panelHeight`, `DoorMetrics.labelRoom`, `PaintingLayout.doorMetrics`), which `OpeningPlaceTests` measures in English and German. The painting Start Painting makes is pushed the
  usual way, its zoom unseen under the create flow's cover (with no animation at all the edge
  swipe back never worked), and shows without fading (`StartHandoff`); it is built at once there,
  not after the push (`isBuilt`, `builtUnderCover`: the unseen zoom cost Start 0.8 s on an iPad,
  painting-company row 361).
- What SwiftUI can't hand Core Animation as a layer of its own (a picture clipped to a rounded
  shape under a shadow, as a gallery card's is) it draws with CoreGraphics on the main thread, and
  draws again at every frame of an animation that moves or fades it, seen or not. While Start
  Painting hands over (`StartHandoff.shelfIsOutOfSight`, the create flow opaque over it) the shelf
  therefore animates nothing (`shelfIsOutOfSight`, from `AppShellView`): the card of the painting
  just made moved in there, unseen, for half a second, and the flow's picture, gliding to its page
  above it, got 15 to 20 frames a second (painting-company row 292). Only then: as the flow's
  cover rises or falls the shelf is in view. Before animating anything that holds pictures, ask
  what else is animating beneath it; `-tourLog`'s `hitch` lines say when the main thread missed a
  frame.
- The create flow's preview turns off iOS 26's swipe back from anywhere on a pushed screen
  (`ContentSwipeBackOff` in `TemplatePreviewView`): it took the sliders' and the comparison's
  drags and left for the photo step. The edge swipe and Back still go back.
- A presentation's content only sees state its presenter's body read: `AppShellView.body` reads the
  create flow's photo, title and identity up front, or the flow opens without its photo.
- The create flow's cover has a clear background (`.presentationBackground(.clear)` in
  `AppShellView`) and `CreateFlowView` draws its own paper behind its screens: Start Painting pushes
  the painting under the cover and the flow dissolves into it (Create flow › Start Painting into
  the painting). Anything new that sits in that cover needs a background of its own, or the
  gallery shows through it.
- A `.confirmationDialog` is a popover (iPhone too) anchored to the view that carries the modifier:
  on a screen or a grid it points at the container's middle, not at what asked. Attach it to the
  card, button or menu that asks, keeping one state for what is pending: each gallery card carries
  its Delete and Restart (`GalleryView.isPending`), `DraftRow` its Discard, `PaintView.moreMenu`
  its Restart, `FeedbackBar` its Cancel's, `PaintingRecoveryView` its Delete Painting (what both
  Deletes say: `DeleteConfirmation`). `checkDialog` (`UITestSupport`) measures a dialog
  against its source in `GalleryActionsTests`, `DraftUITests`, `PaintingNavigationTests`,
  `FeedbackUITests` and `RecoveryTests`. Alerts (`.alert`) are centered and need none of this.
- A `.popover` on anything in a toolbar is the bar button's, and iOS 26 grows it out of the
  button over the bar (a view under the button, or an arrow edge, changes nothing); SwiftUI's
  frames of a bar item's content aren't where it shows. Refine's Layers panel hangs from the
  screen under the bar, at the bar button item's `frame(in:)` (`RefineLayersAnchor`).
- `CanvasUniforms`, `RegionState` and `GlyphInstance` are mirrored by hand in `Shaders.metal`:
  change both in the same order, 16-byte vectors only
  (`CanvasRenderTests.shaderStructLayoutsMatchMetal` pins the strides). A frame's constants are
  packed in one place, `CanvasUniforms(_:)` from a `CanvasFrame` (no defaults), for the canvas
  and `CanvasSnapshot` alike: a new uniform is a `CanvasFrame` field, set by both. No shader reads
  `CanvasUniforms.background`: it carries the backdrop to `TimelapseFrameRenderer`'s clear.
- The shaders hold no paper, ink or accent literals (the brush and the paint sheen keep theirs): the
  chrome colors are uniforms (`CanvasUniforms.setChrome`, `select`; `lightInk` is the tone writing
  over dark paint turns to).
- Exhaustive switches: `PaintTips.signal(for:isStroking:)` and `FeedbackEngine.handle` over
  `PaintEvent`.
- Strokes report paint many times a second, so each tip is invalidated at most once per launch and
  donations are capped per event and launch (`PaintTips.donate`).
- The modifiers that point a tip (`.gentleTip`, `.barTips`, `.cardTip`'s popover) hold their ids
  as a `TipSet` (bits), never an array: they are plain data, which SwiftUI compares bit for bit,
  skipping their bodies when their screen renders again unchanged.
- TipKit's `popoverTip` parses a Regex on every call, with a tip or nil (TipKitCore's
  `String(type:)` of its `AnyTip`), so a `.gentleTip` runs one at each render of its view: keep it
  off views that come in numbers. The palette's two tips hang from places laid over the bar at
  the selected swatch (`PaletteBar.TipAnchors`), not from each swatch: `popoverTip` ignored a
  `.rect(.rect(_:))` attachment anchor and pointed at the bar's middle. `tools/tip_regex_count.py`
  counts the parses in a simulator.
- iOS 27's TipKit leaves a presented popover tip on screen, its text and all, when the tip handed
  to `popoverTip` turns nil (CI, November 4): `.gentleTip`'s modifier keeps handing it the tip it
  pointed last and closes the popover by its binding alone.
- `AboutTests` and `LocalizationTests` read repository files through `Fixtures.repositoryRoot`
  (`#filePath`): `ACKNOWLEDGEMENTS.md`, the string catalogs, `tools/models/convert_*.py`,
  `Sources/PaintCore`; moving those breaks them.
- Nicknames reach the UI as variables shown verbatim, never as literals, so the string checker needs
  no exceptions; they are English data, shown only when the app runs in English
  (`ColorNameText.nicknamesAvailable`).
- Core ML models run `.cpuOnly` (the Neural Engine and GPU round differently per chip); the target
  has `COREML_CODEGEN_LANGUAGE = None` and loads the `.mlmodelc`s by URL.
- Every template the app makes (new paintings, the first-launch starters, the gallery demos' seeds)
  is a coloring book, so `ArtworkFactory.template` runs the edge detector for each; only the classic
  `paint*` demos ask for classic lines.
- Synchronous file IO, decoding and rendering go through `Background.run`, off the main actor.
- Vision finds no subjects or eyes on CI's simulators: `ObjectFinderTests` and `EyeFinderTests` bite
  only on a device.

## Shared with Paint by Mosaic (`App/Shared/`)

`App/Shared` is compiled into both modules, the app and `Ravenna` (the project syncs the folder
into both targets), so a change there reaches both eras; Swift sources only (painting-company
row 336). `App/Ravenna` still holds its own copy of the rest (`tools/era_twins.py` lists the
pairs and how far each has drifted): fix a bug in a file with a twin there in both, or share
the file (`tools/era_share.py`, whose header is the method).

- **Seams.** A shared file never names `Bundle.main`, `UserDefaults.standard`, the app or an era:
  it asks the module, and each answers in its `App/SharedSeams.swift` (`Bundle.era`,
  `UserDefaults.era`, `EraSeam`'s few constants; Paint by Mosaic's also has the no-ops for what it
  lacks, like the fold's sheet placement). A new difference between the eras is a new answer in
  both files, not an `#if` or a check in the shared one.
- **Words.** `String(localized:)` in a shared file passes `bundle: .era`, and its key is in both
  catalogs. A SwiftUI literal is looked up in the app's catalog in both eras, which is right when
  the words are the same; where Paint by Mosaic says something else (a painting is a mosaic), the
  shared file writes `Text("…", bundle: .era)` with the app's words as the key and Paint by
  Mosaic's catalog gives its own (`tools/era_words.py "<key>" "<its words>"`).
  `tools/strings_check.py` holds shared files to all of this.
- **Checks** walk both folders: the strings check, `ci/check_release.sh`, `AboutTests`'
  required-reason APIs, `tools/frozen.py`, the demo caches' key.

## Layout (`App/PaintByNumber/`, and `App/Shared/` for what Paint by Mosaic uses too)

A file under `App/Shared/` is in the place it would have under `App/PaintByNumber/`, and the lists
below name both alike.


- `App/`: `PaintByNumberApp`, `RootView`, `Preferences`/`SettingsKey`, `Theme`, `Quirks`, `LineWeight`,
  `PreviewStyle`, `Sky`; DEBUG `DemoMode`, `ShellDemo`, `MainThreadWatchdog`, `Previews` (Xcode
  previews, mostly of demo scenarios, for the Mac to render: painting-company row 365).
- `Model/`: `Library` (@Observable, in the environment), `ArtworkStore` (file IO), `Artwork`,
  `ArtworkFactory` (photo → template), `CreateDraft` (with `DraftStore`) and `Drafts` (`library.drafts`,
  see Create flow), `PaintingSession`, `PaintProgress`, `PaintingAutosaver`,
  `Sample`, `GalleryQuery`, `GalleryCounts`, `IncomingFile`, `SharedPaintingCodec`, `ColorNameText`, `PaintingTimeText`, `TemplateCounts`,
  `Background`, `Log` (every logger; CI's `*-app.log`), `UnlimitedPaintings` and `FreePaintings`
  (see Unlimited Paintings); DEBUG `DemoTemplateCache`, `UnlockStoreStub`.
- `Generation/`: `PhotoLoader`, `SubjectVision` (one Vision pass a photo, shared by the three after
  it while it runs), `SubjectImportance`, `EdgeDetector`, `EyeFinder`,
  `ObjectFinder`, `TextFinder`, `LineArtInputs`, `TemplateRefinements`; DEBUG `LineArtMapsCache`.
- `Canvas/`: `CanvasView`, `CanvasRenderer`, `CanvasScene`, `RenderContext`, `Shaders.metal`,
  `CanvasTypes.swift`, `LineStyle.swift` (`ClassicLook`, `ColoringBookLook`, `DrawableLineArt`),
  `CanvasSnapshot`, `TimelapseFrameRenderer`, `CanvasAccessibility`, `DigitAtlas`; DEBUG
  `SyntheticTemplate`.
- `Export/`: `TemplateRasterizer`, `PDFExporter`, `TimelapseExporter`, `ArtworkExporter`
  (`ArtworkExports.swift`), `ImageCodec`.
- `Features/`: `Create/`; `Refine/` (`RefineView`, the screen's layout and bars, over `RefineModel`, its state and what its gestures do; its panels `RefinePicture`, `RefineToolRail`, `RefineToolOptions`, `RefineTopControls`; `RefineTool`, the tools and their names, hints and keys; `RefineCanvas`, `RefineEdits`, `RefineColorsPanel`, the Toolbox's `RefineStudio` and `RefineToolbox`; its gestures and
  geometry are PaintCore's `Refine/`, which `pbn refine` replays on Linux, `RefineGeometry+Drawing`
  the app's part); `Gallery/` (`AppShellView` the shell, `GalleryView`, `EmptyGalleryView` (its sketch paints
  itself once a launch in SideStore and Debug builds: `SelfPaintingSketch`), `DraftRow`, `ArtworkPaintingView`
  the painting host, `PaintingRecoveryView`, `ImageCaches.swift`, `Toast`); `Paint/` (`PaintView`,
  `PaletteBar`, `PaintChromeState`, `PaintCommands`, `PaintTips`, `PaintSpeech`, `PhotoPeek`,
  `CompletionBar`, `FinishedDoors` (its `DoorMetrics` shared with Paint by Mosaic) and `AboutPainting` (SideStore and Debug builds), DEBUG `PaintDemoView`); `Feedback/` (the painter's feedback on a painting, see
  Giving feedback); `Settings/`; `Share/`; `Tips/`
  (the gentle tips, see Tips); `Unlock/` (`UnlockSheet`, see Unlimited Paintings).
  The Marginarium, the storybook that was `Features/Marginarium/`, is in no build: Paul's decision
  (October 23): the Marginarium is private for now; it leaves every build and this repository. Its
  archive is in the private painting-company repository. `Preferences.retiredKeys` clears its
  Settings switch at launch.
- `Features/MakingOf/`: the making-of show in the app (F32; the show itself is `Sources/MakingOf`,
  linked as the package's `MakingOf` product). It has no crew: the app plays `FieldShow`, each step
  growing from seeds over the picture itself, and draws no sprites (it ships in Release;
  `ci/check_release.sh` checks that `making-of.json` is bundled and that no `SpriteAtlas` or
  `MakingOfSprites` is). It stays behind
  Settings › The Making-of (`SettingsKey.playsMakingOf`, off by default; the switch and the screen
  have no `#if`, only `MakingOfDemoView` is DEBUG). With the switch on, `CreateFlowView.start` saves
  the painting as ever, then lays `MakingOfView` over the flow, its picture coming from where the
  preview's was to where the painting's page will be, and playing there (`MakingOfLayout`: the card
  in the roomiest band beside the page, under it on most screens); the painting opens beneath, and
  Skip, a tap or the show's end hands over to it once its picture has become the page (Create flow
  › Start Painting into the painting), and so does a show that can't be made. `MakingOfPlayer`
  makes the show off the main actor (`MakingOfShow.build`: the base generated again with a
  `PipelineSnapshot` observer from `CreateModel.makingOfSource`, the saved template, the bundled
  `making-of.json`, seeded by the artwork id), composites the picture on the CPU with
  `FieldShow.composite` at most 30 times a second on a background task, and announces each card to
  VoiceOver; `MakingOfCanvas` draws the rest of each `ShowFrame` (the real template, numbers, seed
  rings, then the field show's sparks at the burning tips of the ink step and its stars round the
  numbers coming out, in ink at the picture-to-view scale the rings use), `MakingOfCardView` the
  card in New York (captions in the catalog, which `MakingOfShowTests` keeps the spec's; credits
  from `Acknowledgements.methods` letter for letter). Reduce Motion plays stills, one per step
  with its card, cross-faded, with no rings, sparks or stars. No replay from the painting yet.
- `Feedback/` (haptics and sound, not the painter's feedback): `FeedbackEngine`, `ToneSynth`,
  `PaintingMelody`, `HapticsPlayer`, `SoundPlayer`; the sky they play in is `App/Sky.swift`.
- `Resources/`: asset catalog, `Localizable.xcstrings`, `InfoPlist.xcstrings`, `Models/` (the two
  `.mlpackage`s), `Samples/` (`library.json` and the pictures), `PrivacyInfo.xcprivacy`.
- `Outside/` (ships from 1.3): the app's side of its widgets and stickers (Outside the app, below).
- `Together/` (ships from 1.3; painting-company row 350, design `factory/pieces/shareplay/`):
  Paint Together over SharePlay. `TogetherLink` starts and joins sessions and sends the painting
  through the journal (the guest's arrives as a received painting); `TogetherEngine` syncs one
  `PaintingSession` through PaintCore's `Together/` (ledger, messages, batcher), painting the
  friend's fills with `PaintingSession.applyFriend` (no undo, advance, Zen or haptic of theirs);
  undo takes back the painter's own areas (`PaintingSession.unpaint`). The App Store's build
  carries the group-session entitlement (`Config/AppStore.entitlements`, signed in by
  `testflight.yml`; SideStore's doesn't) and `NSSupportsGroupActivities`; `PaintTogetherTests`.
  What it carries besides the fills is SideStore's and Debug's (`#if UNRELEASED`, until Paul has
  tried it): `TogetherChannel`, one per `PaintingSession` (`session.together`), sends the
  painter's finger and the paint in it (presence, at most every 50 ms), the hand's ripples and
  stars, and knows who painted what (`friendsAreas`, from the engine's ledger); the canvas shows
  the friend through `TogetherCanvas` with `FriendPresence` (Core Animation layers in the
  scroll view's zooming view, so nothing costs the main thread a frame: their light in their
  paint, the edge glow toward them out of view, a button VoiceOver offers, ripples, stars, the
  finale's lights). The palette shows the hand first and the friend's paint glowing
  (`PaletteTogether`, plain values from `PaintView`); the hand puts the paint down
  (`select(color: nil)`), so a tap or stroke paints nothing and becomes a ripple or a star. The
  last area painted together plays the shared finale instead of the finish
  (`CanvasView.startsTogetherFinale`: the replay with a light per painter, then the usual
  finish). GroupActivities gives no names, so no name shows. `paint-together` (with `-dark`),
  `-edge`, `-hand` and `-finale` are its screenshots.
- `App/Config/Info.plist` holds what the generated plist can't express: the image document type, the
  scene manifest, ProMotion on iPhone, and the launch screen's `Paper` color (a white launch screen
  flashed before the gallery's paper; `ci/check_release.sh` checks it).

## Tests and demos

- `PaintByNumberTests`: Swift Testing, hosted in the app, which keeps a throwaway library
  (`DemoMode.isTestHost`). Shared helpers in `Fixtures.swift` (`waitUntil`, `record`, `mosaic`,
  `rasterize`, `PixelReader`, `repositoryRoot`, `sample`: a template of a library picture).
- `PaintByNumberUITests`: XCTest launching demo scenarios (`-demo`) with `-demoFixedPictures`,
  `-tracePaper`, `-tracePhotoPeek`, `-openFile` (with `-openFileOnQuestion`: once the gallery asks a question), `-slowFullResolution <seconds>` (each
  full-resolution generation of the create flow waits: a phone's tens of seconds, on a simulator),
  `-NSDoubleLocalizedStrings`,
  `-UIPreferredContentSizeCategoryName`; shared helpers in `UITestSupport.swift`. iPad-only tests
  (menu-bar keys, landscape) skip on iPhone, and the system-picker tests skip where synthesized taps
  can't reach the picker. `LongTextTests` keeps each screen's controls, the color name and the toast
  on screen under doubled strings; `DynamicTypeUITests` audits the finished bar, the gallery, New
  Painting's samples and Refine at the largest text size for text cut short (no `textClipped`).
  At accessibility sizes the gallery's large title is a wrapping `.largeTitle` toolbar item with
  the count under it (the bar, scrolled, shows the title alone), New
  Painting's title leaves the bar for the page, sample captions go under their pictures and
  Refine's options stack in a column; `tools/screenshot_diff.swift` shows a default-size
  screenshot unchanged.
- On CI's iPad simulator the screenshots take about 8 minutes, the unit and Settings UI tests about
  8 (job `ipad`), the other UI tests about 22 (job `ipad-ui`: a slow new UI test lengthens every
  push's wait). Demo and test launches seed their pictures from templates kept on disk (DEBUG
  `DemoTemplateCache`, beside `LineArtMapsCache`'s maps; CI keeps both between runs, so a test
  that needs a photo no cache has seen makes one, as `LineArtInputsTests` does): the line-art
  models take 10 to 40 s a picture there, and a UI test waits for its seed.
- Measuring (painting-company row 292): `-tourLog YES` (`TourLog`, DEBUG) writes
  `tmp/tour-log-<pid>.tsv`: every canvas tick, camera flight, sound and haptic, the create flow's
  generations, a `hitch` line for each screen refresh the main thread came to late (its pulse),
  `mark` lines (the line-art maps' `maps begin`/`end`, the start of a painting's `start begin`,
  `handoff begin`, `handoff drew`, `start end`, a demo's own) and the device's state with the
  memory footprint and its peak; with `-tourStacks YES` (`HitchStacks`, `run.sh -s`) a `stacks` line
  after each hitch says what the main thread ran in it (`tools/perf-tour/hitchstacks.py`).
  `-demoStart YES` has a create scenario tap Start Painting by
  itself, `-demoColdMaps YES` turns `LineArtMapsCache` off for a launch (the models and Vision run,
  as for a painter's own photo), `paint-zen-30` paints thirty Zen fills and `paint-colors-10` ten that each finish a color: with them
  `tools/perf-tour/run.sh` measures with no UI test, whose accessibility queries cost frames
  themselves (`PerformanceTour`, the UI test, is for what only a touch reaches).
- What no simulator has is checked through seams: `HapticsPlayer(isSupported: true)` and
  `SoundPlayer(playsAloud: false)` say what they were asked to play (`patterns()`, `played()`:
  `HapticPatternTests`, `SoundPlayerTests`; `FeedbackEngine(haptics:sounds:defaults:)` for which
  moment gets which: `FeedbackEngineTests`), and `PencilTests` hand the canvas's own handlers
  recognizers that say where a Pencil is (`CanvasView.prefersPencilOnlyDrawing` answers for the
  system's setting; `PencilAction.perform` is its double tap and squeeze).
  `KeyboardShortcutTests` press the Paint menu's and the gallery's keys; an Esc typed by XCUITest
  never reaches the app, so the cancel key is pressed as ⌘.
- Demo launches (screenshots, UI tests) run `MainThreadWatchdog`: a main thread that stops
  answering for 2 s has its stack logged every 5 s until it answers (category `demo`, in
  `test-app.log` and the screenshots' `*-app.log`), and STATUS.md lists each stall's length.
- Demo scenarios (catalogs: `ShellDemo`, `PaintDemoView`, `RootView`): names containing `dark` are
  captured in dark appearance, `long-text` ones with doubled strings, `+de` and `+ja` ones in
  that language; failure states have scenarios
  (`gallery-damaged`, `gallery-timelapse`, `paint-unavailable`), `gallery-send` (with `-dark`,
  `-long-text`) is Send Template's sheet, `gallery-received` (with `-dark`) opens a refined painting
  sent with its photo as a `.moonlight` file (`ShellDemo.sentPaintingFile`), and `gallery-first-run` is the
  gallery as the first launch leaves it (the two starters, none painted on); `gallery-preparing` holds
  it before they are made, their placeholders showing the sample sharp in SideStore and Debug builds
  (`PlaceholderCard.showsPicture`; a placeholder takes no tap). Demo launches and the test host
  reset TipKit and hide every tip except in the tip scenarios (Tips). The scenarios a viewer judges the app by
  show the library by position; the rest use `ShellDemo.fixedPictures`.
  `making-of`, `-ink`, `-stars`, `-dark`, `-long-text`, `-end` and `-reduce-motion` (DEBUG
  `MakingOfDemoView`) make the show of a portrait photograph and hold it at a moment (the paints
  step's rings, the ink step's sparks, the template step's stars); `MakingOfUITests` turns the
  setting on with `-playsMakingOf YES`, starts a painting, and skips the show into it.
  `paint-nightfall` (with `-dark`) is `paint-finish` by Moon, ready at the night's fullest; with
  `gallery-empty` (ready once its sketch has painted itself) it is in `NightfallUITests`, whose
  frames (stretched by Debug's `-introSlowdown <factor>`) are the two animations to look at; the
  sketch waits there for a tap (`-introWaitsForTap YES`), since it paints by the clock from when
  it appears and a slow simulator let it finish before the test's first frame.

## Painting screen

- `PaintingSession` (@Observable: painting rules, tap tolerance, drag painting, undo, per-color
  progress, events) drives the canvas through `PaintingCanvas`; `PaintProgress` is what is saved.
  The app is single window: one live session per painting.
- Every fill changes `progress` and `remainingByColor`, so `PaintView`'s body reads neither: it
  reads `isComplete`, `isStarted`, `completedColors` and `hasSelectedColor`, written only when
  they flip, and the per-fill views read the rest themselves (the badge's `ProgressGroup`,
  `PaletteBar`, whose swatches are views compared by their values, `SwatchButton`: a fill
  renders its own color's alone). The
  canvas draws on the main thread too: keep per-fill work in small views or off it.
- The canvas is first responder (⌘Z, three-finger undo). A menu opened over it (More, the length
  chip, the Finished bar's Share) raised the software keyboard for it, with nothing to type into:
  while a context menu is presented its `inputView` is an empty view (`CanvasView.inputView`,
  which is what keeps the keyboard down), it won't take first responder anew, and a keyboard
  coming anyway makes it resign, `regainFocus` taking it back once nothing is presented. DEBUG
  `KeyboardWatch` logs every keyboard's owner; `focus`/`releaseFocus` say when the canvas wants
  it. `PaintingNavigationTests`' `testMoreRaisesNoKeyboard` and `testLengthChipRaisesNoKeyboard`.
- Events: `PaintingSession.onEvent` has three observers registered when the screen appears:
  `FeedbackEngine.attach` (haptics, sound), `CanvasView` (the shines, the finish) and
  `PaintChromeState.observe` (undo registration, swatch shake, tips, VoiceOver announcements); the
  canvas also gets direct `PaintingCanvas` calls.
- Finishing: the last fill lingers; once it has landed (and the stroke that painted it has
  ended), `CanvasView.finish` eases the camera out to the whole painting, which shines as the
  camera lands (Reduce Motion: a cut after a pause, no shine). In SideStore and Debug builds
  (`#if UNRELEASED`, until Paul has seen it) night then falls over the painting, about 3 s once
  the shine has swept (`Nightfall`, `CanvasView.finale`; the Lamplit Table's round
  `pieces/intro-animation` on `claude/vibe-factory`, which put it here rather than at launch): dusk
  settles, a gold crescent is inked into its top corner and two stars come out, then it lifts; by
  Sun only a warm evening light; no sound; Reduce Motion fades one still; VoiceOver hears "The moon
  rises over your painting." Its layers follow the camera and go with an undo or a replay. A flight to fit follows layout
  changes on the way (`CanvasView.layoutSubviews`): the completion bar taking the palette's place
  changes the canvas insets as the painting finishes. The color that fill finished gets no sound,
  haptic or announcement of its own. The completion bar slides in (`PaintView`'s animation on
  `isComplete`; built once a launch out of sight as the first painting screen opens, `FinishWarmup`,
  so the last fill doesn't meet its views, symbols and bounce for the first time) and its seal bounces once it is up, for a painting finished on screen. From the painter's second
  painting finished on screen, once per app version, Apple's rating prompt is asked for after the finale
  (`RatingPrompt`, row 341; never in demo or test launches). The
  progress badge then names no color (nothing is on the brush), the top bar has no Hint, and the
  completion bar names the painting only when the badge doesn't (`badgeShowsTitle`, from the top
  bar's row that fits). In SideStore and Debug builds (`#if UNRELEASED`, painting-company row 332)
  the bar grows into a panel with the doors after Finished under its row (`FinishedDoors`: Another
  One paints the next night's library picture the gallery doesn't hold through the shell's
  `\.paintPicture`, On Paper opens Print's preview (`PaintView.printTemplate`; where
  the device can't print, it shares the template's PDF) and Send It shares the painting's
  time-lapse, `PaintView.shareTimelapse`; the panel's row has no Share, the gallery's card shares
  the picture), laid by `DoorMetrics` in at most `PaintingLayout.doorsShare`
  of the screen; the canvas makes room for the panel at the height `CompletionBar.panelHeight`
  counts (`PaintingLayout.Inputs.completionHeight`, never measured). `paint-complete` (with `-dark`) is its screenshot.
  A painting made from a library picture (`Artwork.sampleName`, handed on as
  `PaintView.libraryPicture`; a painter's own photo never) has a last door, The Original
  (painting-company row 120), four doors standing two over two on a phone upright and in one
  row on an iPad (a fifth would widen the panel by a door: `CompletionBar.widestPanel(doors:)`;
  `doorsWidth` keeps the panel and `PaintingLayout.doorMetrics` in step). It opens
  `AboutPainting`, a sheet of the same name, the wall label the door draws (`OriginalWork`,
  read from `library.json` alone): the picture, and under it one small placard, its title,
  maker and date, medium and, last, where it hangs (a record without a place has no such
  line), the credit one faint line under the placard; on an iPad the sheet is page-sized, so
  the links stay in view. The catalog entry is
  the page's one tinted control and Wikipedia's article, where the record names one, a plain
  link in the words' color (the accent is gold in dark appearance); both open in the browser,
  and the app sends nothing. `about-painting` (with `-dark`)
  and `about-photograph` are its screenshots, `AboutPaintingTests` its tests. During a replay
  the release's ring and percentage follow the canvas, not the finished painting
  (`CanvasView.replay` tells the session how many areas are on screen, `PaintingSession.replayed`,
  by `ReplayProgress`; `isComplete` and the saved progress stay whole); SideStore builds keep them
  at 100% under Finished! (`badgePaintedCount`), and leave Replay and Print… to ▶ and On Paper
  once the Finished panel shows. While it plays (`PaintingSession.isReplaying`) Undo is off (the
  canvas offers no `undoManager`, so ⌘Z and three-finger undo wait too) and Replay's slot, in the
  bar and More, holds Stop (`CanvasView.stopReplay`).
- Palette (iPad first): `PaintingLayout.Palette` lies along the bottom, or the trailing edge of
  wide windows, in one line by default (Auto, on an iPad too since painting-company row 378;
  a Duo's controls page shows every color), wrapping into rows or columns when the painter asks,
  filling across the bar before along it (`PaletteBar.lanes`: rows read 1 4 7 / 2 5 8); More ›
  Palette chooses its lines (`PaletteRows`) and order (`PaletteOrder`), which the selection follows
  (`PaintingSession.colorOrder`): a painting opens on the paint in hand when it was last saved
  (`PaintProgress.inHand`, a trailing field; `PaintingAutosaver` saves a change of paint alone
  on leaving), else a begun one on the palette's first swatch
  (`firstIncompleteColor`; a fresh one, in SideStore and Debug builds, on its largest area's color:
  `OpeningColor`), finishing the selected color selects the next color left after it
  (`nextIncompleteColor`, coming round; the finished swatch leaves, and the first swatch left
  sent a painter in the middle of a long palette back to 1), but the first swatch left in an
  order by areas left, which re-sorts as the painting goes (Nearly Done, Most Left:
  `PaletteOrder.followsProgress`, `PaintingSession.advancesToFirstLeft`), and the Pencil's
  double tap and the Paint menu's `]`/`[` step along it. A tap on an
  area of another color selects nothing and shakes that color's swatch, which the bar scrolls into
  view as little as it can (`PaletteBar.shaken`, `reveal`), so the shake is seen; the next fill
  or undo of the color in hand brings its swatch back (`selectedRemaining`). The palette's
  lines are counted from the painting's colors, not those left (`PaintingLayout.Inputs.colors`),
  so they never change as colors finish. A finished color leaves the palette once it is out of
  hand: Advance to Next Color picks the next, and without it the finished color is put down,
  nothing selected, until the painter picks one or an undo takes it up again (painting-company row 293).
- `PaintCommands` is the Paint menu (iPadOS menu bar, single-key shortcuts: `]` `[` H N P Z for
  Zen Mode, R for Replay or Stop on a finished painting; ⌘[ is Back) fed by the focused
  `PaintingFocus`; fills are registered with the window's `UndoManager` (⌘Z/⇧⌘Z, Edit menu,
  three-finger undo); the Pencil paints while fingers navigate (and only navigates them under "Only
  Draw with Apple Pencil").
- Photo peek (`PhotoPeek`: hold to peek, tap to latch, `p` in the Paint menu) drives
  `CanvasView.showsPhoto`; the canvas draws the photo in its own pass, so it tracks zoom and pan;
  canvas touches hide a latched photo instead of painting.
- Paper: Settings › Paper (Page in SideStore builds; `PaperAppearance`) reaches `CanvasView.paperAppearance`, which resolves a
  `CanvasPalette` from it and the trait collection every frame. `CanvasPalette.accent(for:)` is the
  selected paint lifted until it reads on the paper. Dark paper makes the bars, their popovers
  and the painting's toasts dark on a light system too (`PaintView.chromeScheme`: light glass
  slabs sat on it); the canvas, outside them, keeps its own trait collection.
  `paint-book-night-paper` (and its `--tip-benchFind`) is that case's screenshot: a scenario
  named `dark` is captured in dark appearance.
- Quiet painting (`QuietPainting`, Debug and SideStore builds only: `#if UNRELEASED`): once an
  area is painted (`PaintChromeState.wantsQuiet`) the top bar fades to Back, the progress ring
  and Hint; a tap on the ring (`quiet-ring`) brings the rest back until the next fill. The canvas
  insets don't change, so the painting never moves. A painting not begun or finished, feedback
  mode, VoiceOver, Switch Control and a tip at Photo or More keep the whole bar. On regular widths
  the bar's buttons (`glassButtonDiameter`) and the swatches (`PaletteMetrics.scaled`) are a
  quarter bigger, always. `paint-quiet` (with `-dark`) is its screenshot.
- Tips: the bench's moments are in `PaintChromeState` (see Tips below). Zoom, Drag and Pencil
  lie on the page as a card with no arrow, just inside its top as it first fits
  (`TipDesk.pageTip`, `PaintView.pageTipInset`; Paul, October 18: "No arrow"); on a phone, in
  SideStore and Debug builds, in the margin under the bar (`TipForm.margin`, Tips).
- Zen Mode (More menu, `SettingsKey.zenMode`): `PaintingSession.flowsToNextArea` sends the
  canvas to the next area of the selected color `zenPause` after each fill or stroke, as the
  hint does, and `zenShinePause` after one that finished a color, whose shine shows first
  (the usual pause under Reduce Motion, `PaintingSession.reduceMotion`: nothing shines). A tap during
  any camera flight lands it and paints; only a tap on a fling just stops it. In SideStore and
  Debug builds (`#if UNRELEASED`, painting-company row 394) Zen has a daily temperament shown
  only in how it moves, never in words: each day leans calm (lingering, slow flights, broad
  areas) or lively (quick, small areas, wandering across the painting) around the release's
  motion (PaintCore's `ZenTemperament`, from the date: the pause before it flies, the flight's
  length, how close it frames the next area and which area it likes, `score`; `PaintingSession.zenHasMoods`,
  `ZenTemperament.today`, Debug's `-zenDate YYYY-MM-DD` pins a day). The hint button's flight
  keeps the balanced middle.
- Drag painting scans the capsule the brush sweeps (`PaintingSession.drag`, radius capped at
  `PaintingSession.maxBrushRadius`); a stroke keeps the color it began with, though finishing
  it moves the selection on.
- Feedback: sounds are synthesized (`ToneSynth`, no audio assets) on the ambient session, one
  `PaintingMelody` note per fill, in the sky of the moment (`Sky`, Settings › Sound's Music,
  one row like Paper's: Sun, Moon, or Auto, the default, Sun from 6 a.m. to 7 p.m. by the device's clock and
  time zone and Moon the rest; Paul's calls; a theme, never tied to the dark appearance or the
  paper; decided with the Lamplit Table, root `CLAUDE.md` › App rules): by Sun a brighter kalimba, by
  Moon a celesta-like bell on the same five notes, lower and minor, twinkling where a phrase
  rests, each sky with its own flourish and finale. The sky turns only where a phrase begins,
  and the fill's stars with it: `FeedbackEngine` keeps the tune on the main actor (its
  `skyOfComingFill` is what `CanvasView.popSparkles` asks, before the sounds hear of the fill)
  and hands `SoundPlayer` each note. `paint-book-moon-dark` holds two stars for a screenshot.
  Core Haptics patterns, none on iPad. `SoundPlayer` and `HapticsPlayer` each work on a queue of
  their own (starting either engine blocks its caller). Settings' Sounds, Haptics and Music are read
  live (`SettingsKey.sounds`, `SettingsKey.haptics`, `SettingsKey.sky`); Haptics shows only on
  hardware with haptics (not iPad, not the simulator).
- The hidden modes' sounds (SideStore and Debug builds, `#if UNRELEASED`; painting-company row
  381): `EraSounds` (when each plays) and `EraSynth` (what it is: the same kalimba and celesta on
  the same scales, a music box's tine, a glass tessera, and water made of bubbles after van den
  Doel's liquid sounds), played by `SoundPlayer` as `Cue.Voice.era`, each passage one buffer timed
  to its drawing (`EraSynth.Times`, which `EraSoundsTests` holds to `EraPassage` and
  `EraWayBack`). The year wheel steps and clicks into place (`EraClock.Sound`, the environment's
  `eraClockSound`, set at `RootView` and taken away by each Settings' own Sounds switch), every
  passage sounds (`EraPassage`'s appearing), and Watercolor's taps, drying and finish sound
  (`WatercolorPainting.tap`, `WatercolorCanvas`'s `onActivity`). `tools/sounds/render.sh` renders
  them on Linux with this synthesis, `tools/sounds/sheet.py` draws them; main painting and Paint by
  Mosaic's sounds are untouched.
- Color names: each paint goes by a nickname from `ColorNickname.assign`, seeded by the artwork id
  (`ColorNickname.seed(for:)`; a received painting by its sender's: `Artwork.nicknameSeed`), using the vocabulary version recorded in `Artwork.nicknameVersion`,
  so a painting's names are the same on every open (derived, never
  stored: root Saved data). `PaintingSession.colorNicknames`/`nickname(of:)` (nil outside English)
  feed the palette caption, current color, VoiceOver, the swatch's long-press popover and the PDF
  key; `pbn names` prints a template's.

## Tips

The gentle tips are the app's design panel's design of October 17 (its words, ids, triggers, pacing
and Never list are the spec; its notes are the record, not UI): 22 tips, and Refine's Draw Your
Own Lines (`RefineDrawTip`, the line that sat under Refine's tools until Paul's calmer menus,
October 18; like Tap to Paint it waits for neither the gap nor something done, `TipID.isHowTo`;
beside the Pen in the iPad's rail, on iPhone from the top of the tools, over the picture, or
beside their column on its side),
each said once, on for everyone from the first launch. Paul's change (October 17): no invitation and no Show Tips or No Thanks,
and no Turn Off Tips on a tip: Settings › Tips is the only way to turn them off. The shelf is the
gallery, the bench the painting screen, the drawer Settings; `TipID` names the tips and `TipPlace`
where they live (the Tool Guide is a place with no tips, in front of all, so what it covers keeps
quiet; a screen entering in front calls off the covered screen's moment and tip).

- **Where they live.** `Features/Tips/`: `GentleTips` (18 of the tips as TipKit tips, `nonisolated`,
  in the design's words; the other five, the bench's first, are in `Features/Paint/PaintTips.swift`
  with the ids of the first version, so what was closed stays closed), `TipDesk` (turns), `TipPacing`
  (limits, with `TipHistory` and `TipStore`), `TipMoments` (`TipPreference`, the switch's value, and
  `TipMoments`, which tips a moment may offer) and `PaintTips+Moments`. `PaintTips` is the facade
  (configure, the switch, donations, `used`), set up in `PaintByNumberApp.init`; the bench's moments
  are `PaintChromeState`'s. Counts the rules need are TipKit events (`TipEvents`:
  `donations.count`); every tip's rules also read `TipSwitch.tipsOn`. A tip has no button but TipKit's
  close button, which closes just that tip for good.
- **Turns, not TipKit's say-so.** A view points a tip only while `TipDesk.turn` is its id
  (`.gentleTip(…)`, a popover tip; `GentleTipView`, inline, for Ready to Paint; `TipDesk.pageTip`,
  a card on the page, for Zoom, Drag and Pencil; a card with no arrow for the three about the
  bar's buttons (a popover from the button covered it on iOS 26; Paul, October 18: a card, as on
  the page): Refine's at the top of the preview, under the bar (`.barTips(…)`), the gear's and
  the +'s atop the gallery's pages, which make room (`GentleTipView`, anchored by
  `.barTipsInline(…)` while that top is in view: laid over the pages, the card hid the first
  section's title); and
  `.cardTip(…)` for the two on the shelf's cards, Hold and the time-lapse, where TipKit's popover
  tip found nothing to anchor to on CI: SwiftUI's own popover with the tip's `TipView` inside;
  these, the bar's and the page's have no
  TipKit display limit, which would retire a tip from under its view: `TipDesk` says it once, when
  it is closed, used, left 45 s or its screen goes (`TipID.isDrawnByTheApp`); a card
  anchors its tip only while it is mostly in view). No tip where its thing isn't
  (painting-company row 240): a tip whose view may be away has its turn only while one is on
  screen (`TipDesk.needsAnchor`: the cards', the bar's, and Make Cell's, whose button on iPhone
  shows only in Cells, `TipID.hidesWithItsTab`, asked for again as Cells comes up,
  `PaintTips.refineCellsShown`), and Peek at the Photo is never offered on a painting drawn on
  a blank start, whose photo is its page (`TipMoments.photoIsWorthAPeek`,
  `PaintingDocument.startsBlank`; a photo refined with Start From › Blank gets none either,
  since a painting stores the blank start and nothing that tells it from a Blank Page; its
  Photo button stays). A moment is waited out only while its task runs (`TipDesk.offering`
  clears when it ends, with a turn or without). `.cardTip`'s popover keeps
  `.presentationCompactAdaptation(.popover)` on its content outside any condition: inside one, a
  phone got a blank sheet. A screen reports the
  moment its tips may come at (`TipDesk.offer`: the shelf appeared, the preview is final, the painter
  stopped for a minute); the desk waits for TipKit to find one eligible (`TipID.progress`, polled) and
  for the painter's hand to rest, then asks `TipPacing`, which a refusal leaves untouched: a refused
  hint is not queued, it waits for its moment to come again. A tip's turn ends when it is closed (TipKit
  invalidates it), used (`PaintTips.used` → `invalidate(reason: .actionPerformed)`), its screen goes
  (`TipDesk.leave`) or 45 s pass. `TipPacing`: one at a time, 3 minutes and something done between
  hints (a fill, a slider, a screen), 3 a session (a stretch without a 30-minute break), 5 a day, 3 on
  the first painting (counted from its opening, in place of the session's), silence while a finger or
  the Pencil is on the page, a fill lands, The Making-of, Replay, the shine, Zen drifts or Give
  Feedback is on, and after a finish only Replay Painting, which waits for none of the limits. Tap to Paint and Draw Your Own Lines alone wait for
  neither the gap nor something done (`TipID.isHowTo`). State: UserDefaults, `TipStore` (`tipsPacing`, `tipsHistory`);
  `TipPacingTests` and `TipMomentsTests` run on Linux too (the files are Foundation-only).
- **Which form where** (`TipForm`, `App/Shared/Features/Tips/TipForm.swift`; painting-company
  row 240): `TipForm.of(id, isCompact:isAccessibilitySize:)` is the one rule, and `TipFormTests`
  pins it for every tip. `usual` is the form above, the release's everywhere and every build's
  on a regular width. In SideStore and Debug builds (`EraSeam.tipsKeepOffTheirSubject`, a seam,
  so Paint by Mosaic's tips stay as they are) a compact width keeps every tip off what it
  explains: TipKit's popover, as wide as a phone and of clear glass, lay over the comparison,
  the Pen's options, the picture. A popover tip becomes `.beside`: SwiftUI's own popover from the
  same view and edge, the tip drawn by the app (`TipCard`: no wider than `TipForm.besideWidth`,
  on `Theme.surface`, opaque over a picture; `.gentleTip` keeps both popovers attached and
  presents one, so its view is one view whatever the width, and `TipPassthrough` serves both;
  TipKit counts no display of it, so the desk says it once, `TipDesk.drewBeside`). A card over
  the screen becomes `.margin`: the same card on the opaque surface, the page's three just under
  the bar, in the margin over the page, instead of on it. The gallery's inline cards stay, and
  Settings' Worth a Look Here becomes one, among the rows, a section of its own over New Paintings (in a form
  every side of a row is another row's label). Compare
  Photo and Page has a place for each form (`.gentleTip(…, only:)`): the handle for TipKit's, the
  picture's foot for the small one (`CompareView.DividerTipFoot`, under the divider), which
  hangs under the picture. No small tip lies over a picture: where its usual side would, it
  takes another (`.gentleTip(…, besideEdge:)`, `.cardTip(…, besideEdge:)`: Watch It Again under
  the finished row, over the doors; the first card's tips above it, but Hold's, atop the pages as the gear's is on a phone, `GalleryView.holdLiesAtop`) or draws wider and shorter
  (`wideBeside`, `TipForm.besideWideWidth`: the create flow's, between the comparison and the
  chip), and Can't Find It hangs from its lane, above the caption naming the color. The gate is the compact width, not the phone: an iPad's window in Split View or
  Slide Over gets these forms too. A tip whose view reads an accessibility text size keeps its
  usual form; a view inside a subtree that clamps Dynamic Type (the painting's top bar,
  `CompletionBar`, Refine's tool rows, at `.xxLarge`) never reads one, so its tips are beside
  their subjects at every text size, the card inheriting the clamp. A beside tip is retired
  when its turn lapses even if its popover never came up, as the card tips are. A popover of the
  app's own keeps `.presentationCompactAdaptation(.popover)` outside any condition.
- **The switch.** `SettingsKey.tipsEnabled` is Settings › Tips' switch and the one thing that turns
  tips off: unset means on (`TipPreference`), so whoever updates from an earlier build has tips too.
  The first shelf visit, once the starter pages show, gives A Page Is Waiting with no question asked
  (`TipMoments.shelf`). Show Tips Again turns tips on, bumps the generation (`PaintTips.scoped` ids and
  events) and starts the pacing and history over. Day one is the first launch with tips on
  (`TipHistory.tipsOnSince`, set when the desk is made).
- **Tests keep them hidden.** Demo launches and the test host clear TipKit and the pacing, put the
  switch back to on, hide every tip (`Tips.hideAllTipsForTesting`) and mute the desk, except in the
  scenarios `PaintTips.demoScenarios` lists (each says which tip it waits for and
  `DemoMode.markReady()` follows it, `PaintTips.awaitDemoTip`): `paint-tip`, `paint-tip-fill` (UI
  tests), `gallery-tip` (with `-dark`, `-long-text`), `gallery-tip-gear` (the tip about a navigation
  bar button, atop the pages), `gallery-tips-off` (UI tests: the switch off and the desk not muted, so the real gate
  is tested), `create-tip`, `settings-tips`, `settings-tip`. A UI test that needs a tip names one of
  them; `GentleTipsUITests` and `PaintingTipsTests` do. Any scenario's name with `--tip-<id>` after it
  (`paint-dark--tip-benchZen`) is that scenario with the tip forced onto its view once its screen
  is in view, whatever the moment and the pacing (`DemoMode.forcedTip`, `TipDesk.force`; every
  rule's count donated), ready once it is up: `ci/scenarios.txt` screenshots each tip so.

## Giving feedback

- Give Feedback (`PaintView`: More, never the top bar; the Paint menu) captures the
  painting (`FeedbackCapture`: progress, selection, what is on screen, app and device; where it
  came from is `feedbackSource`, put in the environment by `ArtworkPaintingView`) into a
  `FeedbackDraft` and switches to feedback mode: painting, the Paint menu and the Pencil's double
  tap and squeeze are off, `CanvasView` lets go of first responder (no undoing fills), the palette
  gives way to `FeedbackTools` and `FeedbackBar` replaces the top bar.
- `MarkupCanvas` is a PencilKit canvas over `CanvasView` that takes every touch. Its scroll view
  leads the camera (started from `CanvasView.ScrollCamera`, mirrored by `CanvasController.follow`),
  so drawing units are canvas units and the Metal canvas stays sharp at every zoom; its delegate is
  a separate object (a `PKCanvasView` subclass must not stand in for PencilKit's own scroll view
  callbacks). Marks have their own `UndoManager` (never the window's, which holds the fills), ink
  is drawn in the light style so it keeps its colors, and a finger draws unless "Only Draw with
  Apple Pencil" is on (its `drawingPolicy`). The tools are the app's own (`FeedbackTools`: the pen
  in red, blue or green, the highlighter, the vector eraser), never PencilKit's tool picker: the
  picker needs the canvas as first responder, and moving first responder to or from the canvas
  while the review sheet came or went, just after a finger stroke, hung the app on CI's simulators
  (iOS 26.5). `CanvasView.isAnnotating` hides the areas VoiceOver would offer to paint.
- `FeedbackSheet` (Next) groups the ink into marks (`FeedbackMarks.group`: strokes within 36 points
  on screen at the zoom they were drawn at), gives each a comment beside its close-up (anything
  written on the painting reads there; there is no handwriting recognition: Vision's text
  recognition was tried and dropped, unproven on finger writing over a painting), and lists what
  goes along; the painter's own photo only when they switch Original Photo on (a library picture
  is named instead).
- The bundle carries the app's diary (`Breadcrumbs`, `Application Support/breadcrumbs.log`, its
  newest 512 KB: launches, the scene's comings and goings, saves that failed, drafts and ✎ Change's
  edits kept, brought back or let go; ids and counts only), so work a tester lost can be traced.
- Send writes the bundle (`FeedbackPackage`; its contents are `FeedbackReport`'s doc comment: the
  painting-with-marks PNG, the zip and `feedback.md` beside it) and `FeedbackUploader` posts the
  three to the relay (`feedback-relay/`, root `CLAUDE.md` › Map; `FeedbackUploader.endpoint` is the
  one place its address is written). Sent, the export folder goes and feedback ends with a toast
  that says it was sent. A failed send (offline, a timeout, any non-2xx) shows an alert: Try Again
  sends the same files, Share Instead hands the PNG and the zip to `ActivityShareSheet` (the old
  path: the painter picks Mail, Messages, AirDrop or Files; sharing ends feedback with the plain
  thank-you), Cancel keeps the draft. The review sheet says Send goes straight to the people who
  make the app; `PRIVACY.md` and the privacy manifest say what is uploaded (`AboutTests` pins it).
- Tests and CI never upload: `FeedbackUploads.current` is the real uploader only in Release builds;
  in Debug it is `FeedbackUploadStub` unless the launch says `-feedback-upload live`
  (`fail` and `fail-once` make the stub fail, for `FeedbackUITests`' alert and Try Again). The stub
  sits in `#if DEBUG` and `ci/check_release.sh` looks for its name and the argument in the Release
  binary.

## Canvas

`CanvasView` is a `CAMetalLayer` under an invisible `UIScrollView` overlay (the system's pan, pinch
and deceleration), rendering through a display link only while something changes.
`RenderContext.shared` holds the device, queue and a pipeline per pass built from `Shaders.metal`
functions looked up by name; nil means no Metal (`CanvasView.isRenderable` false, the
`paint-unavailable` stand-in). `CanvasScene` holds a template's GPU buffers, `CanvasRenderer` the
region states and three frame slots. `RenderContext.encode` is the one frame recipe (outline
coverage, an RG16F target: the ink's opacity and the share of it in the light tone, then one MSAA
pass), shared by the canvas, `CanvasSnapshot` and `TimelapseFrameRenderer`;
colors are linear Display P3 into sRGB-curved targets; fills animate on the GPU from timestamps.
Render tests compare pixels (`CanvasRenderTests`). Canvas units are the template's (root
Conventions).

A mode (painting-company row 366: the canvas hosts every mode) draws the painting its own way
through `CanvasMode` (`Canvas/CanvasMode.swift`, its doc comment the contract): `CanvasView.mode`
and `RenderContext.Content.mode`, nil for the painting itself, which then draws exactly as
before. A mode may prepare (a compute pass), draw the paint in place of the fills (from the
region states, whose `RegionState.mode` carries its own value per region, set with
`CanvasView.showMode`, which pours as a fill does; or a layer of its own), leave out the outlines
and numbers, draw light over the picture and keep frames coming (`isAnimating`); its pipelines
come from `RenderContext.makePipeline`. A mode that paints by its own rules takes the canvas's
taps and strokes (`CanvasView.touches`, `CanvasTouches`) while pinch, pan and zoom stay the
canvas's; one that draws with the finger (`strokesWithOneFinger`, Stained Glass's lead) gets a
stroke at once, a flick too, and the picture moves with two fingers. Stained Glass is the first (`GlassMode`, `GlassModeTests`).

## Line art rendering

- A template with line art draws as a coloring book, alike everywhere (`ColoringBookLook`;
  `docs/coloring-book.md`), whatever its `lineArt.style` (a template of the retired layered style
  too): every drawn layer in the paper's full ink, color edges never, the drawing never dissolving
  under paint and nothing outlined for being selected (the fill's hatch shows the selected color's
  cells). Renderers read line data through `DrawableLineArt` (bad strokes are dropped, counts that
  don't match the edges draw as classic) and `OutlineGeometry`. `CanvasSnapshot` and the
  time-lapse draw the drawing even with outlines off, and `TemplateRasterizer` draws it in every
  style (`drawBookOutlines`, after dotted color-edge guides in `.print`, since paper has no hatch).
  Classic templates draw every edge alike (`ClassicLook` on the canvas), the selected color's
  unpainted cells outlined.
- Writing (`TemplateLineArt.writingStrokes`) over a paint under `Template.darkPaintLightness` draws
  in the paper's light tone once its region is painted, so it reads instead of vanishing
  (`docs/writing.md` › Ink on dark paint): `DrawableLineArt.lightWriting` says which strokes,
  `OutlineGeometry.lightWritingMark` rides on their layer to the shader, which crossfades by
  `paintedAmount` (`CanvasUniforms.lightInk`: the lighter of the paper and the ink, so the dark
  sheet's writing stays in its light ink); `TemplateRasterizer.drawBookOutlines` switches where
  the region is painted (never in `.print`) and `LineArtDrawing.paths(within:overPaint:)` splits
  it out over the painting (Refine's). Unpainted and every other line stay in the ink.
- A finished book as paint alone (SideStore and Debug builds, `#if UNRELEASED`; painting-company
  row 295): More › Show Lines, offered on a finished coloring book, turned off takes the
  drawing's ink from the picture. Only a finished painting's: an undo, a restart or a replay has
  its lines, and finishing again loses them with the finale's shine (`CanvasView.hidesLines`,
  `inkChanged`: an ease of `inkFadeDuration`, a cut under Reduce Motion and for a painting opened
  so). The writing stays, since no paint draws it: the canvas's scene marks every writing stroke
  (`OutlineGeometry(_:marksWriting:)`, `writingMark` beside `lightWritingMark`) and the shader
  fades the rest by `CanvasFrame.inkHidden` (`lineMode.y`); pictures draw the writing alone
  under `TemplateRasterizer.Style.withoutInk` (`hidingLines`), `CanvasSnapshot.Options.withoutInk`.
  The painting keeps the choice (`Artwork.hidesLines`, an optional field of `meta.json` every
  build round-trips; only `paintsWithoutLines`, false in the release, draws by it), and its
  gallery thumbnail (`Library.setHidesLines`), Share Painting and the Finished bar's Share
  Picture (`CompletionShare.withoutLines`) and the doors' glimpse of Send It follow it. The time-lapse
  and feedback's captures keep the lines, and so does the canvas while feedback marks it up. `paint-book-complete` and
  `paint-book-complete-no-lines` are the pair to look at; `FinishedWithoutLinesTests`.
- Settings › Line Weight (`LineWeight`: Fine, Regular, Bold) is the one thing about a book's lines
  the painter sets: an open canvas follows a change at once (`PaintView`'s `@AppStorage`), and
  pictures, the time-lapse and print read it (`LineWeight.stored`). Constants live in
  `ClassicLook`, `ColoringBookLook` and `Shaders.metal`.

## Line art inputs

- `EdgeDetector` runs the two bundled models (provenance in its doc comment and
  `tools/models/convert_*.py`): `edgeMap` the HED contours, `lineDrawing` the drawing;
  `EdgeDetector.maps(for:)` returns both (the drawing resampled to the contours' size). The loaded models are kept
  (`ModelPool`, emptied on a memory warning) and warmed 2 s after launch (`warmUp`), so a cold
  pick waits no longer than a warm one (painting-company row 361). `EyeFinder`
  (Vision face landmarks of `SubjectVision`'s faces → eye contours and irises) and `ObjectFinder`
  (its foreground instance mask traced by PaintCore's `MaskContours`) find the eyes and subjects, `TextFinder` (Vision's text
  recognition, down to 1/128 of the photo's height; none on the simulator) the lines of text PaintCore's `Writing` keeps
  legible (`docs/writing.md`).
- `LineArtInputs.Maps.input(for:)` builds the generator's `LineArtInput` by the rule pbn uses too
  (`LineArtInput(drawing:contours:detector:)`): by default the drawing over the contours
  (`EdgeMap.combined`), the contours deciding the outlines; `LineArtSettings.detector` picks one map
  alone.
- Entry point: `LineArtInputs.forGeneration(of:settings:cached:)`: nil for classic settings, and on
  a model failure, so the template comes out classic. Cached per `CGImage` instance (two photos; a
  computation shared by its waiters, cancelled when all are); `CreateModel` computes the inputs once
  per photo beside Vision, `ArtworkFactory.template` (regeneration, starters) uncached; both share
  the Vision pass (`SubjectVision`) with the importance map they compute alongside. Demo and
  test launches keep each photo's maps on disk (DEBUG `LineArtMapsCache`).
- Tests compare each model with a PyTorch-made map (`HEDFixture.ppm` → `HEDFixture.pgm`,
  `LineArtFixture.pgm`, written by the conversion scripts; at most 2 levels apart), eyes on
  `FaceFixture.jpg`.

## iPhone Duo

The foldable (painting-company row 212): an outer display (466 × 678 pt upright, compact width,
compact both ways on its side) and, opened, an inner one (951 × 669 pt held like a book, 669 × 951
turned; regular both ways, as an iPad), its status bar, Dynamic Island and the system's bars down
the right side but for the inner display upright. The app moves between them in place: one scene,
resized, as a rotation. Only the iOS 27.1 SDK runs edge to edge there (root `CLAUDE.md` › App rules).

- Layout follows size classes and the window, never the device: the three idiom checks left
  (`embedsPicker`, `pageSizedOnPad`, `statusBarSetsTheTop`) are about what an iPhone's or an iPad's
  system does, and hold for the Duo as an iPhone. Safe areas are uneven there: lay out each edge
  by its own inset.
- Half open, the fold is an active reserved region (`.division`, iOS 27.1; inactive and zero-wide
  while flat): 40 pt with its margins down the middle at x 456 held like a book, across at y 456
  like a laptop. A view learns where it is from UIKit (`.readsTheFold`, a `FoldReader` behind it:
  `UIView.reservedRegions` in its own coordinates, `FoldPlace`), read again as the window's fold
  changes (`FoldWatch`, refreshed from the root by `.watchesTheFold()`): inside a navigation stack
  with the Duo's vertical bar, SwiftUI's geometry proxies and its global space both put it 42 pt
  off, half the bar (CI, November 4); the layout probe measures in UIKit's window too. Until its
  reader has, a screen that fills the window lays out by the window's fold
  (`FoldWatch.windowFold`), so one opened half open isn't laid out across the fold first; a view
  the keyboard shrinks reads it where the keyboard doesn't reach (the create flow's preview), or a
  keyboard up to the fold would take it away.
- The painting screen shares the screen out by the fold (`PaintingLayout.Mode`): like a laptop
  (`easel`), the painting stands on the upper half and the bar and the whole palette lie on the
  lower; like a book (`book`), the painting has the leading page and the controls the trailing, a
  phone's width, so a phone's bar and swatches (`regularChrome` false), the two together in the
  page's middle (the Lamplit Table's `factory/pieces/iphone-duo`); like a laptop, the palette in
  the middle of the room under the bar; on the canvas's backdrop (`CanvasPalette.backdropSRGB`).
  The painting's toasts keep to the painting's page or half, at its top: the bar stands wherever
  the palette leaves it on the controls'. The create flow's hand-off and the making-of show read
  the same layout (`PaintingLayout.fold`, from a `FoldPlace` or the window); its preview puts the
  picture and the card either side of the fold. The gallery keeps an even number of columns while
  a fold runs down it, flat or not, its middle gutter on the fold (`GalleryView.Fold`). The app's
  sheets keep to the trailing page while the Duo is half open like a book (`.besideTheFold()`,
  `presentationPlacement`): the system left them centred on the fold. System containers, alerts
  and menus keep off the fold by themselves; scrolling content needn't.
- The canvas keeps the painter's place through the change of room (`CanvasView.layoutSubviews`): a
  painting within 5% of its fit (the band `finish` leaves it in) fits again, a zoomed one keeps its
  scale and centre; on every device, a rotation too.
- `ci/duo.sh` (`[duo]`, root `CLAUDE.md` › CI) carries each of `ci/duo-scenarios.txt` through every
  pose and checks the layout the app reports (DEBUG `DuoLayoutProbe`, `.duoProbe(_:)` on the
  painting screen's bars) against the fold; `DuoLayoutTests` pin the layouts and the camera.

## Library and saving

- `Library` (@Observable) keeps `Artwork` metadata in memory; `ArtworkStore` does the file IO
  (`Application Support/Artworks/<uuid>/`: `meta.json`, LZFSE `template.pbnt`, `progress.bin`,
  `source.jpg`, `thumbnail.png`, and `refinements.json` for a refined painting, `base.pbnt` for a
  page from scratch that folded its first edits (From Scratch, below); atomic writes,
  staging and trash folders). Writes are queued per
  artwork off the main actor; deletes are undoable. The create flow's draft lives in
  `Artworks/Drafts/` (not an artwork: `loadAll` skips it).
- `Library.loadForPainting` classifies failures (`Library.OpenError`: `needsNewerApp`,
  `damaged(canRegenerate:)`, or `unreadable`: a passing I/O error that changes nothing and offers no
  regeneration), resets unusable progress with a one-time `OpenNotice` and repairs stale metadata.
  `Library.regenerate(artwork:settings:)` re-runs the pipeline on the stored photo (or the library
  picture its `sampleName` names; for a refined painting with its `refinements.json`: the base,
  then its edits laid on it, as Refine showed them), carries progress over by region overlap
  (`PaintProgress.remapped`) and swaps the folder in atomically (`ArtworkStore.replaceContents`);
  without either photo it can't regenerate (`ArtworkFactory.canRegenerate`). Artworks written by a
  newer app (`Artwork.needsNewerApp`) are listed read-only: delete only.
- `ArtworkPaintingView` hosts `PaintView` and autosaves (`PaintingAutosaver`: debounced, at
  most 10 s apart while painting goes on, on background, on close). Leaving the foreground, it and
  the create flow hold a background task until their writes are on disk (`BackgroundSaving`). `Library.writeFailures` records failed progress or metadata writes (the
  newest unsaved progress is kept for `retrySaving`); the painting screen and the gallery show a
  Retry toast; thumbnail and trash writes only log. Tests make writes fail through
  `ArtworkStore.writeFaults`.
- Names: a painting of the painter's own photo that they haven't named is named by the app
  (`PhotoNaming`: the day the photo was taken, else today), made distinct from the paintings'
  names (", No. 2"), and records `Artwork.titled` false: finished, its bar's second line is that
  name with a pencil, no label (`CompletionBar.onName`), and a tap opens Name Your Painting
  (`ArtworkPaintingView`; its field empty, the name as placeholder); Rename or Save names it for
  good. Named, the bar's title stays a plain way to Rename Painting. Absent, `titled` reads as named.
  A received painting keeps its sender's paint names (`Artwork.sentNicknameSeed`).
- Favorites and search: `Artwork.isFavorite` (tolerant decoding); the gallery's Show menu
  (`GalleryFilter`, `@SceneStorage("galleryFilter")`; there once a favorite exists, or while it
  filters) and `.searchable` make a `GalleryQuery`
  (`Library.inProgress`/`readyToPaint`/`finished` list favorites first; the gallery's sections are
  these three, a painting nobody has painted on being ready to paint, not in progress, and
  `GalleryCounts` is the subtitle that counts them); `TitleSearch.matches` needs every query
  word to start a title word, ignoring case, diacritics and width. `AppShellView` keeps the open
  painting's id in `@SceneStorage("openArtwork")` and reopens it once on appear (not in demo
  launches, nor while a file is being opened); a launch whose reopen never settled (the app ended
  opening it) shows the gallery at the next one instead (`ReopenGuard`).
- Image caches (`ImageCache`, `ImageCaches.swift`): LRU by decoded bytes, emptied on memory
  warnings; gallery tiles decode thumbnails at their own pixel size. A thumbnail's unpainted areas
  are a pale wash of their paint (`TemplateRasterizer.sketchColor`; a grey until 1.1, so a
  newcomer's first gallery was grey on grey), and a launch draws every stored thumbnail again once
  when `Library.thumbnailLook` is newer than the one they were drawn in.
- Rendering without Metal: `TemplateRasterizer` (CoreGraphics; vector geometry, falls back to the
  region map) backs thumbnails, share PNGs, create-flow previews and `PDFExporter`, on its own white
  paper.

## Create flow

- **Paint Now** (painting-company row 239, "Paint Now, through the Shelf's door"; ships in 1.1, its
  drawing tools too): New Painting is **Paint**, one shelf
  (`PhotoSourceView`): Tonight's Picture (`Sample.tonight`, a library painting a calendar day),
  Your Own (A Photo, the system picker; Take Photo; Blank Page; under `UNRELEASED` A Drawing on
  Paper), The Library. No inline picker, segmented control or Browse All any more. A picture
  picked (or a photo dropped or opened, outside demos) sets `CreateModel.paintsNow`: the pushed
  preview is only the picture forming (`TemplatePreviewView.isWaitOnly`: no card, no Refine or
  Enlarge) and starts by itself as it appears (the early start, free paintings asked at once;
  declined, or an error cancelled, it goes back to Paint), at the painter's Painting Length.
  Blank Page's drawing tools' Done goes straight into the painting, Cancel or a page left blank
  back to Paint. A painting not begun shows the **length chip** under its bar (`LengthChip`,
  "~20 min · 406 areas"), whose Painting Lengths cut it again in place (`Library.recut`:
  `ArtworkFactory.suggested`, Auto at that length with its line art, mix and tuning, then
  `regenerate`; the canvas takes no touches meanwhile; the menu gives each length's time, a band narrowed
by the cuts made so far for one not cut yet, `LengthChip.expectedTimes`, and
a length already cut while the painting is open is made again as it was, `cuts`). From 1.5
  (painting-company row 361) the other lengths are cut ahead once the
  painting has settled (`LengthPrecuts`: nearest first, one at a time at utility priority, the photo's
  analysis found once, `ArtworkFactory.cut`, byte for byte `recut`'s; kept in memory into `cuts`, so
  the menu gives their own times and a pick is put in by `restoreCut`), stopping when the painter
  begins, a re-cut starts or the screen goes; a length picked while its cut is under way waits for it
  (`claim`). In SideStore and
  Debug builds (`#if UNRELEASED`, painting-company row 352) the chip's menu ends in **Fine-Tune…**
  (`FineTuneSheet`, the preview's `SettingSlider`s): Colors, Detail and Lines, opening on what the
  painting was cut with, and Remake makes it again with them in place (`Library.retune`, recorded
  as custom, at its length); the menu then checks no length, and a length picked is cut afresh.
  `gallery-fine-tune` (with `-dark`, `-long-text`) is its screenshot, `FineTuneTests`. **✎ Change** (from 1.1, with the
  drawing tools; `PaintView.onChange`, `change-painting`, beside Undo and in the quiet bar) opens `RefineView` over
  the painting, any time (`PaintingChangeView`, a `CreateModel` of its own loaded by
  `load(artwork:photo:template:refinements:)`: no suggestion, the painting's line art, an
  unedited template kept as the trail so nothing is made again); Done saves the template and
  refinements into the painting with its painted areas carried over (`Library.adopt`,
  `PaintProgress.remapped`; once the edits still being laid have landed, `CreateModel.editsLaid`, the painting saying Updating… meanwhile), Cancel changes nothing. Edits not yet kept wait on disk
  (`change.json`, `Library.keepChange`: a second after the last, and at once as the app leaves
  the foreground) until Done or Cancel, so iOS ending the app loses none: the next ✎ Change
  opens on them, on the painting's own template where its saved refinements have no edits, and says so (`RefineNote.Kind.restored`) (a tester lost a refine in progress, November 26). Nothing deletes them: each save is
  copied into the painting's `vault/` (its last 8), and Cancel, Done, a failed reopen or a remade
  painting moves them there (the last 12 let go; `ArtworkStore.Vault`); an unreadable `change.json`
  opens on the newest readable save. Cut for 1.1, on purpose: the iPad drawer
  with the palette staying (the tools are full screen), one undo across paint and edits, the
  preview's sliders on this path. A refined painting keeps the trail its edits were laid on
  beside its template (`ArtworkStore.KeptTrail`: `trail-base.pbnt`, `trail.json`, written by
  Start and by Done, left behind by any other new template, checked against the template's
  digest, the editor, and rules the same as those of the editor version its refinements record, `TemplateEditor.sameRules`, as a draft's kept trail is), so its ✎ Change opens on its own base with nothing made or laid
  again; without one (a painting refined before, or a trail that no longer fits) the base is
  made again and the edits laid. Demos opening on a preview, drafts and drawings resumed keep the preview.
  `PaintNowTests`. From 1.5 (painting-company row 361) Tonight's
  Picture is made before it is picked (`TonightAhead`): 3 s after the app settles with no painting open
  (`TonightAhead.Preparing` on `AppShellView`; never in demo or test launches), at background priority,
  `CreateModel.makeAhead` decodes, analyzes, suggests and makes its base as the pick would, kept in
  memory under its `Key` (picture and file, Painting Length, line art, tuning, mix, candidates, pipeline
  version); `load(sample:)` takes it on an exact match (`begin` uses it, `adopt` lays the base with no
  draft first, so the forming lines draw at once) and otherwise makes it as ever, stopping the making
  ahead. A painting opened stops it, a memory warning lets it go. `TonightAheadTests`.
- **The picture forming** (from 1.3; painting-company row 293;
  `FormingPlan`, `Features/Create/Forming.swift`): a picture picked on the Paint page waits as its
  photo alone, with no draft, painted picture or divider over it (`CompareView` with no `after`),
  under one status that keeps its words whatever stage the making is at ("Making the painting…",
  announced to VoiceOver once). Once the template to be painted is made (no earlier: a draft is
  another template, of a smaller canvas) its lines are drawn in across the photo, left to right
  (`CompareView.lines`: stroked once, a soft-edged mask travelling over them, `drawIn` 0.7 s,
  eased), while the photo calms 45% toward the paper under them (`wash`), so the ink reads on a
  dark or busy picture; paper and ink are the page's own, dark paper's too (`FormingPlan.sheet`,
  `FormingPaper`, `FormingLines`). The hand-off's lift waits for the rest of the drawing (`liftWait`, until
  `PreviewPictureProbe.formingDone`, one sleep a skip cuts short; the save runs meanwhile, so at most 0.7 s more), and its
  picture is the washed photo under those lines
  (`PictureDeparture.Content.forming`: photo, wash, lines and page laid out once at the page's
  place, `lay(at:)`, and carried there by one transform, `FormingPlan.carry`, since a page
  coming in on the way under an animating frame stood at the frame's end ahead of the rest;
  the lines as heavy as the preview drew them until then, `PreviewPictureProbe.lineScale`,
  and for the move stroked as the canvas's own), which dries the rest of the way
  into the page as the canvas draws it (`HandoffPage`, whose numbers come with it) during the
  glide, in the hand-off's own `settle`, the wash going on to plain paper under the lines
  (`paperOpacity`) so no row of photo shows at the page's foot and the ink never fades: from the
  lift on, the release's durations and marks. Reduce Motion: no lines or wash, and
  the photo stays where it was (`staying`) and fades as the page fades in at its place. With The
  Making-of on: the wait is the same photo under the one status, no lines, and the show takes the photo as ever. A page from scratch, a drawing and the
  settings' preview keep what they showed. **The short Making-of** (from 1.5,
  `FormingShow.isOn`; row 361, "graphite and fuse") plays over it
  as everyone's wait, with no status over it until the making has taken `FormingShow.patience` (4 s;
  VoiceOver hears it at once): once the making has found the painting's own line drawing
  (`CreateModel.linesFound`, the `LineArtInput` the template is traced from, handed over the moment
  the models have drawn it, before Vision's eyes, subjects and text: `LineArtInputs.Early`; no
  filter of the photo, which stands as it is while the models run), thin pencil strokes travel
  along it from the middle, a warm point at their fresh tip, the photo's color draining only close
  around the strokes drawn (`GraphiteSketch`: the drawing map's strokes and the contours' cores, a
  halo around them, the race their shortest ways from a seed, equalized by ink; made once off the
  main actor as one image a shader reads at the progress, `FormingGraphite.metal`;
  `tools/graphite_sim.py` makes and lays out the same off the device from `tools/baseline/lines/`,
  light or dark paper). The race nears its end without reaching it while the template is
  made (`FormingShow.graphiteProgress`), never still once it has begun, and finishes under the fuse; then its lines burn in behind a gold front (`FormingShow.glow`, stroked once off
  the main actor, its glow in it; `FormingShow.Front`, a wavering blot drawn as one image scaled about
  its centre, `FrontMasks`, which the numbers share) with the page's paper, done `FormingShow.fuse` (1.1 s, eased) after the making, the drawing then
  resting `rest` (0.3 s) before it lifts (a graphite shown less than `graphiteAtLeast`, 0.15 s, takes that from the fuse; the
  pace, glow and stars softened after Paul found 1.5's "a little abrasive"); and during
  the glide the page's numbers come out behind the same front, up to `Stars.limit` of them with a soft twinkle (`FormingPageStars`,
  in the hand-off's own `settle`). A single tap on the picture skips (`CompareView.tapped`, `FormingShow.skip`;
  a double tap still zooms): made, to the painting; not yet, to the plain forming. A failed making hides
  it; Reduce Motion and The Making-of on bring none of it (`hasLines`). `FormingTests`, `FormingShowTests`; the scenarios
  `create-forming`, `-drawing`, `-lines` and `-page` hold it at a moment each (`ShellDemo.formingHold`; with
  the short Making-of: the race at 70%, ready once the graphite is made, the fuse half burned, the lines burned in), `-graphite` the
  race at 38% and `-stars` the numbers half out at the painting's place, and
  `StartHandoffUITests.testSlowedPickedPictureFormsIntoThePainting` attaches its frames.
- `PhotoSourceView` (the Paint page, above): one scroll view; Tonight's Picture held to about 45%
  of the window's height, Your Own a grid (never a row that scrolls: its last ways in went unseen),
  the library's tiles `library-picture`, labelled by title and creator. The inline photo picker is
  gone (it scrolls out of process, which no scroll view around it arbitrates, and on iPhone its
  grid never took a tap); A Photo presents the full system picker.
- Samples: Paintings then Photographs (`Sample.all(of:)`), in `library.json`'s order, titled from
  the catalog (`sample.<id>`); `Sample.starters` (a painting and a photograph) are prepared on first
  launch. Adding a picture: `docs/picture-library.md`.
- Suggested settings (`CreateModel`): every photo (picker, camera, sample, drop, opened file) goes
  loading → analyzing (`SubjectImportance.analyze`: importance map plus `SubjectHints`, faces and
  animals, from `SubjectVision`'s pass, which the line-art inputs' eyes and subjects share) → suggesting (`AutoSettings.choose` on
  the draft, `CreateModel.maxCandidates`; its first candidate shows as a draft at once, unless the
  preview is line art, sliders and Start wait; in SideStore and Debug builds Start is on from that draft,
  and tapped before the painting is made waits for it, `CreateModel.askForStart`, called off as a
  waiting Refine is) → the winner's draft (unless it is that candidate
  and the line art is classic) and its full resolution. A new photo or closing the flow cancels it
  (a `withTaskCancellationHandler` flag reaches every candidate's thread).
- Beauty paint (SideStore and Debug builds, `#if UNRELEASED`; painting-company rows 191, 326, 344, 360): a
  photo's new painting records `paintMix: .beauty` (`CreateModel.newPaintMix`, PaintCore's
  `BeautyPaint` on rich paint: `LivelyPaint` on `KitPaint`, with `FacePaints`: a face's own paints, up to six more than the
  count asked for, which the draft preview doesn't show; `.kit` until row 326, `.lively` until
  344 and `.rich` until 360, and a painting that recorded one keeps it), so
  its paints are a kit's, bolder than the regions' means, skin lifted toward peach, a family's
  lights turned warm and its shadows cool, its greys mixed from color (no mud), and the
  tuning `subjectCellSize` 2.5 and `faceCellSize` 3 (`CreateModel.newTuning`: the subject's
  body in fewer, larger cells, the face kept; a large face in broad tones, its eyes kept, which
  Auto's drafts, having no eyes, don't see; `paintSpacing` 1.5, paints never nearer than 0.03 (but for a face's own, `FacePaints`, kept a jnd apart),
  so a high Colors count makes no paints a painter can't tell apart); Auto chooses with that tuning and `AutoTaste.finished` (`newTaste`),
  and the mix is laid on its choice (`CreateModel.mixed`, the first draft too). A resumed draft
  keeps the mix and tuning it recorded. The release, starters and regenerated paintings keep
  what their settings record.
- `settingsOrigin` is `.suggested` until the painter moves a slider (`.custom`, reported through
  `settingsChanged()`; back on every suggested value, the sliders' detents, it is `.suggested`
  again); `TemplatePreviewView`'s chip offers Reset to Suggested, which restores the kept
  `AutoDecision` without choosing again. Decisions are never stored: `meta.json` records only
  `settingsOrigin` and `paintingLength`, and regeneration reuses an artwork's recorded settings.
- Tuning: a drag renders drafts from the reduced photo, their line lengths scaled to the draft's
  canvas (`CreateModel.draftSettings`) so short strokes like eyes show as they will; a thumb
  resting `CreateModel.restDelay` renders the full resolution under the finger, and letting go
  makes the settings' unless it is under way or there (`setAdjusting`: a touch on a slider cancels
  nothing, only a setting that changes does; a draft never replaces a final preview). The Lines slider
  moves the book's thresholds and shortest line (`CreateModel.lineArt(_:lines:)`; the middle is
  the book's defaults), the line art recorded with the painting like any setting. `CompareView` zooms both layers alike (pinch, double tap, VoiceOver), the zoom held
  across slider changes.
- `PreviewStyle` is the comparison's other layer (`CreateModel.Picture`; no longer a setting since
  November 17, 2026, as a picked picture skips the preview: the Tool Guide and demos pick it):
  the painting (`TemplateRasterizer`'s `.painting`), or its line art: `LineArtDrawing`, the lines
  `TemplateRasterizer` draws for a book (a classic template's every edge), which `CompareView`
  strokes as vectors on the sheet's paper, crisp at every zoom and as heavy as the canvas draws
  them for the picture's size against the window's. A suggestion's first candidate has no
  drawing, so with line art the photo waits for the winner's draft.
- Refine ships from 1.1 (painting-company row 236): left out of 1.0 (Paul, October 21), its gates,
  and From Scratch's, ✎ Change's and the era door's, came out on the release branch
  `claude/pbm-1.1-candidate` (`docs/refine-release-gates.md` lists them; Release's
  `EXCLUDED_SOURCE_FILE_NAMES` is gone).
- Refine (optional, from the preview's toolbar; `RefineView`; it draws on the final template alone,
  which a full resolution takes tens of seconds to make again on a phone after a slider moved, so
  the button stays on meanwhile: a tap shows Preparing… and Refine opens by itself once the
  template is made, `CreateModel.askForRefine` / `opensRefine`, called off by touching a slider,
  Start or another photo; it is off only without line art, while the settings
  are chosen and after a failed generation, the status saying why): the drawing large, on its paper,
  over the photo, or over the painting finished (Painting: every area in its paint,
  `TemplateRasterizer.Style.paintedAreas`, rendered with each template that comes); one finger
  draws lines and takes them out, and the painting has exactly the line drawn: the Pen draws as
  drawn (with Snap, an end heading at a line within a fingertip of it, 10 points on screen, or
  beside it within half that, moves onto it, a loop's own start and the picture's edge included,
  a line passing within half that of a line's free tip is bent through it (`PenAssist.throughTips`),
  and an end that ran on past a crossing or round past that start is
  cut back to where it met the line, unless it went on to land on another, so the cell closes as the painter meant, never bent back
  into a hook: `PenAssist`, `RefineGestures.snapReach`, `SnapLines`; until October 29 the reach
  was the ink's width and Snap on or off was the same, painting-company row 175; until November 3
  a free tip, a corner, the picture's edge or a stroke past a wall's corner kept many a newcomer's
  shape open, `tools/refine_from_scratch.py`, which also replays that QA with `--qa`; and the
  editor closes a shape drawn in pieces however they lie, `TemplateEditor.version` 3, and a strip between two lines drawn from one shape to another, 4, and leaves a sliver that ink there before bounds in part uncut, 5 (9 alone also left an open line's band with room only for a detail area's number uncut, its line a stroke inside the area, where a fill flooded the area: 10 cuts the band as a detail area again; a list keeps its editor's rules, `TemplateEditor.Rules`); never onto writing, which the editor never
  joins a line to: `RefineGestures.drawingLines(of:writing:)`, `LineArtDrawing.Line.isWriting`), Shapes draws a straight line, a rectangle, an oval, a curve (two
  drags: its ends, then its bend), a hexagon or a star (`RefineShape`, `ShapePath`); the Eraser
  rubs out what it touches (a tap, a dab), the Line Eraser rubs too and a tap takes a line from
  junction to junction (no line under the tools says how they work: each button's
  VoiceOver hint does, and a tip once, `RefineDrawTip`; only a curve waiting to be bent says
  what comes next); Make Cell's tap (`RefineTool.fill`) makes the closed shape under it an area of its own in the photo's color
  there (a detail area, its number down to half size), and a tap in a filled area takes that fill
  out (`EditFills`: where it lies, `.clearFill`, editor 12, when the fill took that area
  alone, the area taking back the paint it had, `EditTrail.paintBefore(fill:)`; else, or where
  that clear would change nothing or is declined, out of the list, laying every edit after it
  again; a clear that fails says so, `RefineNote.Kind.notCleared`). Edit Paint (backlog row 38) shows the painting and `RefineColorsPanel`: the paints, one picked
  there or by a tap on its area taking a new color from the system `ColorPicker` (its family
  along while Similar Colors Too is on; laid once the picker rests, or as the panel or the
  area's card goes, `RefinePendingPick`, but never over what Cancel put back,
  `CreateModel.refiningCancelled`); the picked paint's areas glow (`RefinePaintGlow`); once any
  paint has changed, Photo’s Colors puts the photo's own back. Looks, its row of moods over every
  paint, left on November 17, 2026 (painting-company process/design-budget.md); a painting's look
  laid before then stays, `TemplateEditor.Look` and its edit decode as ever, and Photo’s Colors
  takes it out. `CreateModel.recolor(_:)` makes them edits
  (`RefineColors`): Photo takes every look and repaint out;
  a repaint of the color the last one repainted replaces it (the picker still moving is one step
  of the history); paints made alike merge and a note says so. They are laid as an edit is
  (`CreateModel.lay`): one the editor declines is not kept (below). New colors cross-fade in (none
  under Reduce Motion). `create-refine-colors` (with `-dark`) is its screenshot. Refine zooms to
  12× (`RefineSurfaceView.maximumZoom`). Its gestures are iPad drawing apps' (painting-company
  row 143, Paul's choices of October 28: familiar to people coming from Procreate;
  `RefineTouchSurface`, an invisible scroll view, the canvas's way): two fingers zoom and move,
  a tap of two undoes and of three redoes, two or three held keep going (`repeatDelay`), a quick
  pinch in fits the picture and one out right after goes back (`quickPinch`), a tap of four shows
  the picture alone (the tools, bars, palette and status bar hidden; a corner button and ⌃⌘F
  bring them back; a zoomed picture keeps its part on screen through the resize), a touch held
  still (`pressDuration`) is the Eyedropper with any tool (`RefineLoupe` shows the color under
  the finger over the current paint; lifting picks it, the tool unchanged), and a palette swatch
  dragged onto a cell pours its paint (`RefinePaletteBar.color(of:in:)`, the canvas's
  `UIDropInteraction`, the cell outlined as it goes). Fingers draw unless iPadOS's Only Draw with
  Apple Pencil is on (read again whenever the app comes back), when the Pencil draws and one
  finger moves the picture; a Pencil's stroke holds the picture still. The Pencil's double tap and
  squeeze do what iPadOS's Apple Pencil settings ask (`RefinePencilAction`: the Pen's Eraser and
  back, the last tool, or the tools and palette beside the Pencil), and its hover shows the
  Eraser's and Brush's reach or the cell a tap would take (`RefineHoverMark`). Keys: P U E ⇧E V M
  G B I N for tools, [ and ] for a size, ⌘0 fits, Return is Done, Escape Cancel, which asks
  before discarding changes.
  - **The Toolbox** (Paul, October 21: "a drawing app
    with the tools to make a paint by number", the design claude.ai/artifact/1RuRF7GYbjagg8AJHrVhUH,
    grown from the Studio, claude.ai/artifact/X2d1aeYEUYHHRxdMQZFXPE, `factory/pieces/refine-studio`):
    each tool does one visible thing, and ink, cells and paint are separate. The tools are in groups
    (`RefineGroup`: Ink, Cells, Paint, Numbers, See; each `RefineTool` names its `group`, and a group
    lists its tools in the order `RefineTool` declares them): on iPad a rail along the leading edge holds every tool
    in labelled sections (`RefineToolRail`; where the screen is too short for them, an iPad
    on its side, it scrolls, its indicator flashing as it comes and its foot fading while there
    is more below), on iPhone the groups are tabs over a row of the
    group's tools. A phone on its side (compact height, every iPhone in landscape, the Pro Max
    too; `RefineView.usesSide`) has no top bar: its controls head one column along the trailing
    edge (`sideTools`, `sideBar`), with Start From, the badge, the tool's options, the palette,
    the groups (each name at its own width, `sideGroups`) and the tools at its foot, scrolling
    under a fixed head where they are taller than the screen, and the picture beside it at the
    screen's full height; an area's card takes the room of all but Select's band there. The tools along the bottom keep the room of the tallest they have been, and a
    taller one (Select's band, a card, Edit Paint's panel) rises over the paper under the picture where
    that holds it, so the picture moves only where it would be covered (`reservedTools`); an
    option row's switches each keep their own width. Ink: the Pen (ink alone, `RefineView.inked`: a draw with no paints to give; its
    options Snap, `PenAssist`'s end join, on by default, Color from Photo, off, and Smoothing,
    Procreate's StreamLine, off, `PaintCore`'s `RefineGestures.steadied` on a string of
    `steadyString` points at full, 48 since October 29 (at 20 a painter saw nothing);
    `SettingsKey.refineSnaps`/`refinePenColors`/`refinePenSmoothing`), Shapes (its figures, Snap
    and Color from Photo, the Pen's switch, which a figure's pieces take as a line's do, above the
    tools), the Eraser and the Line Eraser (their Size, `refineEraserSize`), Bend Line (`.reshape`, target `.ink`: a drag bends the drawn line under it near
    the grab, across the paint under it, which follows the line, as far as it can go (`EditWork.bendInk`), previewed as it will lie, `TemplateEditor.reshapedChain`; `RefineBendPreview`). Cells: Select (a tap selects a cell, outlined, its paint and area count in
    `RefineSelectionBar`, one band with the palette, whose Change Color opens its card), Cell Edge
    (PaintCore's `.cellEdge`: an undrawn boundary, both sides keeping the paint), Merge (`.merge`: a
    drag joins the cells it crosses into the first, boundaries and ink between them gone; the cells
    it will join glow while the finger is down, found off the main actor as the editor finds them,
    `TemplateEditor.MergeProbe`; one that stays in one area says it is one area already), Move Edge
    (`.reshape` on a cell's boundary, inked or not), Make Cell; while
    a Cells tool is picked the undrawn edges show dashed (`RefineCellEdges`). Paint: the palette
    (`RefinePaletteBar`, in Cells and Paint but for Make Cell, which takes the photo's color) holds the current paint (`RefinePalette`: a color as on
    screen, following its paint through edits; the system color picker at its end picks any color,
    which the first Bucket tap adds as a paint; every color it picks that no paint has waits
    after the paints with a plus, in the order picked, until poured, `RefineModel.newColors`,
    `RefinePaletteBar.unpoured`), the Bucket (`.paintArea` with the current paint,
    each tap a step of its own; only the card's picker takes its last pick's place), the
    Paint Brush (`.brush`: the stroke's footprint in the current paint, joining that paint's cells
    it meets; a tap a dab; its Size, `SettingsKey.refineBrushSize`, a radius on screen),
    the Eyedropper (a cell's paint, or where the photo shows more than the paint the photo's color,
    `RefineLayers.photoReads`; a touch held does the same with any tool) and Edit Paint
    (`RefineColorsPanel`; a swatch dragged onto another becomes it, a
    repaint whose paints made alike merge). Numbers: Move Number (`.moveLabel`, the number held under
    the finger, `RefineHeldNumber`). See: Writing (the Text tool) and Try Painting (the painting
    screen on the template as it stands, `RefineTrial`, saving nothing, its paints named as the
    painting's will be: `CreateModel.paintNames`, in ✎ Change the painting's own). The Layers button in the
    top bar opens the Layers panel (`RefineLayers`, `RefineLayersPanel`; Paul's choice of October
    28, in place of the views; hung under the bar, `RefineLayersAnchor`; at night it and an area's
    card lie on the card's surface, `RefinePopoverBacking`, as the glass alone took on the paint
    behind): the stack from the top, Numbers, Ink, Paint, Photo, over the paper, each with its
    switch, the paint and the photo with an opacity, opening on Ink and Paint;
    the picked tool's layer is marked (`RefineTool.layer`), and a tool that changes a hidden layer
    shows it again. `create-refine-layers` (with `-dark`) opens it, tracing. Until the first edit a
    Start From control at the canvas's top, trailing end (the leading one is where the first tip
    opens on iPad), picks the base (`CreateModel.start(from:)`,
    `TemplateRefinements.start`: Generated, or Blank, the photo as one area on the generator's
    canvas, `ArtworkFactory.blank`, to draw and paint everything on; a refinement kept in drafts and
    `refinements.json`, a step of the history, and no making-of show; on Blank the painting's
    default name is a drawing's, `CreateModel.defaultTitle`, as From Scratch's is). Select's Change Color opens
    an area's card (`RefineAreaCard`, a popover beside it; on iPhone in Select's band, in the
    palette's place, so nothing covers the picture, the Lamplit Table's `factory/pieces/refine-phase3`;
    a long press opened it until October 28, when the hold became the Eyedropper): its paint and how many areas
    share it, glowing; Only This Area (`CreateModel.paintArea(at:color:)`, PaintCore's
    `.paintArea`, the picker still moving one step; the whole row opens the system picker,
    `RefineColorPickerPresenter`: a popover from its well on iPad, on iPhone a sheet at half
    height with the picture above it undimmed) or another paint for it; its other areas in
    Edit Paint. A line or a cell edge that cuts off an area pops two gold sparkles where its ends
    met (`CreateModel.closedShape`, `RefineSparkles`; stars by Moon, a soft tap, none under Reduce
    Motion), and a badge counts the numbers near their floor (`RefineTinyAreas`), zooming to
    each (`RefineFocus`) and marking it: the area glows and the numbers show, whatever Layers
    says, until the next touch, tool or template (`RefineModel.tinyMarked`). The badge and Start
    From lie in the canvas's top trailing corner, or just inside the picture's where it reaches
    the top (`topControlsInsets`; on a phone on its side, in the tools' column), on the card's surface under their glass. `create-refine-card` (with `-dark`, `-long-text`) selects the largest
    area and opens its card, `create-refine-select` (with `-dark`) selects it, `create-refine-long-text`
    is the screen with doubled strings. With VoiceOver or Switch Control (and in demo launches, for
    the UI tests) a cell tool's cells in view are elements over the picture (`RefineCellElements`,
    `refine-cell-<region>`, PaintCore's `RefineCells`): activating one is the tool's tap, Merge
    offers Merge with each neighbour, Move Number moves its number a step four ways. Refine's files compile only where
    `UNRELEASED` is (above), so nothing in them is gated again: the first release's one row of
    buttons went on October 23, with the Color Splitter's button and Tool Guide page (Paul's yes,
    backlog row 100).
  - **The Tool Guide** (`RefineGuide.swift`; Paul, October 21:
    "each tool with a scenario that you can play with and reset easily", built for painters who
    will use Refine seriously, with tweaks, new tools and retired ones to come). Refine's toolbar
    opens it (`refine-guide`) on the tool in hand: The Basics (ink, cells, paint; the gestures
    every tool shares) and Layers, then a page per tool the Toolbox offers, listed from
    `RefineGroup`, so a tool the Toolbox stops offering leaves the guide with it. A page is
    `RefineGuidePage.of(_:)`, one exhaustive switch over `RefineTool` (a new tool doesn't compile
    without its page): a list line (iPhone), its words, and its practice. The words are one free
    piece of prose per page (`RefineGuideText`: paragraphs, `## ` headings in the reader's words,
    `- ` lists, inline Markdown, `[Merge](guide:merge)` links that open another page), with no
    fixed sections: each page opens with what a newcomer most needs and most often gets wrong, is
    as long as its tool needs, quotes Refine's own notes and labels, names places on its practice
    picture, and mentions Procreate only where that helps someone who knows it (the Pen, the
    Bucket; the trademark line ends The Basics). Every fact was checked against the code that
    handles the gesture (painting-company row 230, which replaced the slotted pages and the
    Coming from Procreate page): a change to a tool's behaviour, defaults or notes changes its
    page too. `RefineGuideTests` checks every listed tool has a page with words and a practice,
    and every link opens a listed page. Beside the words (above them on narrow widths) is the
    practice canvas: `RefineView` in practice mode
    (`RefinePracticeSetup`: the tool alone, its options and palette, Undo, Redo, the layers and
    Reset; no rail, no Start From, no tips, nothing saved; the tool stays the page's, and Snap,
    Color from Photo and Size live in `RefinePracticeSetup.settings`, seeded from the painter's as
    the guide opens, so a page leaves Refine's as they were) on a `CreateModel` of its own
    (`CreateModel.practice(_:scene:)`). Two pictures (`RefinePracticePicture`, made once a launch
    off the main actor): PaintCore's `RefinePractice`, a drawn moonlit evening made a template by
    the editor's own draws, final at once and never generated (`painted`: every shape in the
    photo's colors, every page's but three; `inked`: outlines over the hills' paints, the moon in
    the sky's and the cottage in the hill's, for Make Cell and the Bucket, whose pages say to tap
    inside the moon and pour into the roof; the Pen's page used it until October 29, and painters
    took its colors for a fault, painting-company row 175); and for Writing PaintCore's
    `RefinePracticeNote`, a note on a table ("Back at six", "Soup is hot" in ink, "feed the cat"
    in faint pencil) beside a jar labelled HONEY, generated as a photo is from the line-art input
    it brings (an edge map of its outlines, and as found text the inked lines and the label, not
    the pencil), so Writing's taps and drags make it again as they do a painting
    (`pbn practice note` writes it for `pbn generate`). The canvas shows once a template is on it
    and stays while the note is made again. Reset is Cancel's way back (`cancelRefining`) and the
    canvas made again (`.id`). `create-refine-guide` (with `-dark`, `-long-text`) opens it on
    Merge, `create-refine-guide-writing` (with `-dark`) on Writing;
    `RefineUITests.testToolGuidePracticesAndResets` merges, resets and follows Merge's link to
    Cell Edge.
  - **Manual edits, no image processing.** A gesture ends as one PaintCore `TemplateEditor.Edit` in
    canvas units (the Pen's stroke after its smoothing and end assist: `.draw`, its segments no
    longer than `RefineGestures.longestSegment`, which keeps checking a big Blank in budget; a rectangle or an
    oval: `.draw` closed; an eraser rub: `.erase` with the radius it has on screen; a Line Eraser
    tap: `.eraseLine`; a Fill tap: `.fill` with `LineEdit.photoColor`; the retired Color Splitter's
    stroke was `.split`, the Pen's line as an undrawn boundary whose sides end with different
    paints, `docs/coloring-book.md` › Split, and splits made before still lay), which
    `CreateModel.edit(_:)` / `fill(at:color:)` lays on the template on screen off the main actor
    (`EditTrail`: tens of milliseconds): no generation, no draft, no crossfade. A drawn line
    first takes the photo's colors for the pieces it cuts (`TemplateEditor.painted` on the
    template shown and `source.image`, kept in the edit's `paints`; `docs/coloring-book.md` › A
    drawn line's colors), and so does a split; a line sent while the base is being made again is
    kept as drawn, a split with the paints of the template on screen (it can't be made without). The
    shown template is a function of the base (what the generator makes from the photo, the
    settings and the refinements' generator inputs, `TemplateRefinements.generatorInputs`) and
    `refinements.edits`,
    laid in order, so the same pair is the same template on every device and in every build of one
    `pipelineVersion`; what an edit doesn't reach is bit for bit what it was (`CreateModelTests`).
    Until an edit lands (`CreateModel.settledEdits` reaches its number) it shows over the template
    in the drawing's own ink (`RefineInkLayer`; a fill as a swatch, `RefineFillLayer`, which then
    tints the area in its paint), and `RefineModel.land` swaps the new drawing, the painting
    beneath it and the end of the pending ink in together, so nothing flickers.
  - **One queue.** Every change Refine makes (an edit, a text correction, Undo, Redo,
    Cancel) runs in its turn on `CreateModel`'s queue, from the state the ones before it left, and
    the Undo and Redo stacks live there too (`RefineHistory`, 300 steps; kept while the flow keeps
    its photo, so Refine opened again undoes what it did before; Cancel goes back to where it
    opened). Undo, Redo and Cancel cost little editing at any length: `EditTrail` keeps templates
    along the list, the nearest decoded and the rest as pieces shared between them (`SharedTemplate`:
    a stop costs what changed since the one beside it), each one near the template shown and
    sparser to the edge of the 300 steps, within 128 MB (`spacing(at:)`, `keptBytes`), with the
    ones the last moves left and the one Refine opened on (`markOpening`), and lays a changed
    list only from the kept template that shares the most of it (`move(to:)`); the history's
    steps share their edits in runs (`RefineHistory.Steps`). On a memory warning the trail keeps
    a quarter of that and one decoded (`CreateModel.relieveMemory`, `MemoryWarnings`,
    `EditTrail.relieve(to:)`), and so does every trail made after it until another photo comes. An
    Undo pressed while an edit is on its way, with nothing queued after it, is that edit's: if it
    lands as nothing, nothing is taken back (`CreateModel.undo`). A tap in a filled area takes
    that fill out where it lies, one `.clearFill` laid last (editor 12, `EditFills.clearing`,
    `EditTrail.clearsInPlace`: a fill that took one area alone, on a list of editor 11's or 12's
    rules), or else removes that fill's edit and lays the edits after it again.
  - **What still regenerates, and why.** The text corrections (the Text tool, always offered:
    a tap turning a found line off or on, a drag marking one it missed), and the sliders, are image settings: they make the base again (`startGeneration`,
    reusing a base made before, `made`) and the edits are laid on the new one, those that no
    longer fit left out of what shows and counted in a toast ("N edits no longer fit the new
    drawing") and out of the "N changes" (`CreateModel.shownChangeCount`); they stay in the
    list, so a correction undone brings them back. An Eraser rub or a Line Eraser tap that
    finds no line on the new base follows its line the few units the base moved it
    (`TemplateEditor.reanchored`, painting-company row 322), and is left out only where the line
    is gone. Once there are edits, a base made again
    keeps the paints of the base they were made on (`TemplateRefinements.pin`, PaintCore's
    `TemplateGenerator.generate(…palette:)`; painting-company row 278), unless the Colors
    count changed, and the edits are carried onto it (`TemplateRefinements.rebased`): scaled to
    a canvas Detail made another size, and on paints chosen anew each repaint sent to the
    nearest one, which a toast says (`Pin.moved`: the pin stays the first base's, so the Colors
    count put back puts each repaint back exactly; the first base laid with edits at another
    count gives that count's paints, `Pin.others`, so a painting finished there keeps them). A
    damaged painting refined before pins
    says on its recovery screen that its colors may come out different
    (`Library.regenerationMayRepaint`). The pin is taken from the first edit's base (or a draft's
    from before pins, from its first base laid), kept in drafts and `refinements.json`, so
    Continue Refining without a kept trail and `Library.regenerate` keep the paints too; in the
    flow that took it, its own settings make the base it was taken from again, unpinned, and a
    resumed draft's kept base is never let go of `made` (`homeKey`). Refine's detail
    brushes are gone (Paul, October 18, for the Color Splitter, itself retired October 23); areas a build
    with them brushed stay in `TemplateRefinements.strokes` and still shape the base, so those
    paintings and drafts regenerate as they were. A draft (a slider being
    dragged) shows the photo's own drawing, without edits. An edit sent while the base is being
    made again (a look or a repaint too, a look read on the template on screen) is kept and laid
    before the new template shows (`generate`).
  - **An edit that can't be made** (`EditTrail.Verdict.declined`: a line that doubles back on
    itself, lines closer than the lattice can tell apart, a fill with no room for its number, a
    look, a repaint or Only This Area the template can't take)
    changes nothing, is not kept and takes no step of the history; a toast says so
    (`RefineNote`, `RefineNoteToast`, announced to VoiceOver by `CreateModel.say`, gone after
    `CreateModel.noteDuration`). A shape a line closed with no room for a number is not cut off but
    its line stays, and the toast says that, only when the line cut nothing off (the slivers a
    line closes crossing ink beside a junction are silent: `EditTrail.Verdict.made`), the first
    time and again only after a quiet spell (`TooSmallNotes`; in the spell a line is laid once, a graze not told from a shape too small, `wouldSay`, `EditTrail.add(_:tellingGrazes:)`). An edit
    with nothing to change (an eraser over bare paper) is silent.
  - `TemplateRefinements` are the painter's changes: the `edits`, and the generator's inputs
    (importance, the edge maps' gain, `LineArtInput.writing`, and `lines`, the lines drawn and
    erased by builds that refined through the generator, `LineArtInput.edits`: paintings and
    drafts refined that way regenerate that way, what they mean never changes, and nothing refines
    by it any more; a fill such a build made is part of the base, and a tap there fills again).
    A `refinements.json` without `edits` decodes as it did; an edit it can't read
    is left out; at most `maximumBlankEdits` are kept, which a blank start, and a generated
    one past `maximumEdits`, folds as it is saved (From Scratch, below). Edits are written with the editor's version
    (`editorVersion`, PaintCore's `TemplateEditor.version`; edits saved before it read 0).
    Drafts, Start (which saves the template on screen, no regeneration) and a refined painting's
    `refinements.json` carry the edits, and
    `Library.regenerate` makes the base and lays them (`ArtworkFactory.laying`). PaintCore's
    `LineEdits` (root `CLAUDE.md` › Line art) stays the way the generator reads `lines`.
- Draft (`CreateDraft`, kept by `Drafts`, `library.drafts`): the one new painting the painter
  refined and didn't start, so closing the flow, or iOS ending the app, loses nothing. A flow has
  a draft (`CreateModel.draft`) once its photo has refinements, and not while its settings are
  being chosen; `CreateFlowView` hands every change of it (refinements, title, sliders) to
  `Drafts.keep`, which writes it `Drafts.delay` (1 s) after the last, and at once when the flow
  disappears or the scene leaves the foreground, off the main actor and one job after another.
  `Artworks/Drafts/Current/` holds `draft.json` (photo id, titles, settings, the Lines slider,
  sample name), `refinements.json` (an artwork's encoding) and `source.jpg` (the photo as the
  flow holds it, encoded with a photo's first draft and copied after, never encoded twice), and,
  once the edits are all laid, the trail they made (`DraftStore.KeptFile`: `base.pbnt`,
  `laid.pbnt`, `made.json`; `EditTrail.Kept`), built in `Drafts/.staging` and swapped in
  atomically (`DraftStore.write`), so the trail is always that of the `refinements.json` beside it. It goes when the painting
  starts (`CreateFlowView.start`) or the refinements are undone to nothing (`Drafts.drop`, which
  removes only its own photo's draft) and by Discard on the gallery's `DraftRow` (confirmation).
  A different new painting leaves the draft alone and replaces it only once its own photo is
  refined; so does choosing another photo in the flow. The row tops the gallery (hidden while a
  filter or a search narrows it, like placeholders); Continue Refining reads the draft off the
  main actor (`Drafts.open`) and opens the create flow on its preview (`CreateFlowView.resuming`,
  `CreateModel.load(draft:photo:)`): the photo goes through the usual steps including the
  suggestion, but the chip, the detents and Reset to Suggested go by the suggestion the draft
  recorded (`CreateDraft.suggested`; the suggestion made now from its JPEG in a draft before it),
  and the draft's settings are what is generated,
  with its refinements, at full resolution: the base, then its `edits` laid on it in order
  (`DraftTests.resumingADraftLaysItsEditsAgain`), unless the draft kept the trail they made
  (`CreateModel.keptTrail`, `DraftStore.KeptFile`): then the draft's own settings show its kept
  base and template, nothing made or laid (`EditTrail(base:edits:resuming:)`), since the draft
  keeps a JPEG of the photo, which would make another base; other settings make theirs from it.
  A kept trail missing or damaged is laid again, never the draft's loss. Refine's undo and
  redo stacks are not kept. A draft
  with any file missing or damaged, or a photo that won't decode, is no draft: logged and
  removed, never a failure of the gallery; one that can't be read just now (an I/O or data
  protection error) is kept, at launch and on Continue (`DraftTests`; `gallery-draft` is its
  screenshot).
- Start Painting into the painting (`StartHandoff`, `StartHandoffPlan`,
  `Features/Create/StartHandoff.swift`; backlog row 142, Paul's "one move, then still"): the
  journey from the settings to the canvas is one picture moving once. On Start the picture comes in
  over the preview's (`lift`: the show's photo, or the preview's picture whole, `DepartingPicture`;
  first, or the paper would show through both), the flow's controls fade around it (`clear`), the
  status bar goes (the painting has none, and an iPad's safe area changes with it), and the
  picture glides once (`glide`, no bounce) to where the painting's page will be:
  `PaintingLayout.page` from the window's own bounds and safe area, the painting screen's own
  layout (palette, bars, `CanvasView.fittedPage`), which `PaintView` lays itself out by, so the two
  can't drift (`PaintingLayoutTests` pins the places CI's canvases put the page). The making-of
  show plays there (its `place`; the 2.5 s fallback runs meanwhile, and a report after it still
  counts while the cover is up); the preview's picture becomes the page as the canvas draws it on the way (`HandoffPage`:
  the canvas's `CanvasLook`, nothing selected), the show's once it is over (`settle`). Once the
  picture is still, the shell `begin`s the hand-off and pushes the painting *under* the cover
  (`startPainting`: the usual push and its zoom, unseen behind the opaque cover; a push with
  animations off left the edge swipe back dead), and `ArtworkPaintingView` mounts without its fades
  (`isUnderCover`). The canvas notes when its first frame is on screen
  (`CanvasView.hasShownFirstFrame`: as its drawable is shown, at the latest a tenth of a second
  after the GPU finished it), and
  `PaintView.reportTemplate` then tells the hand-off where the page is, in the window's coordinates
  as UIKit has the canvas (`CanvasController.templateFrameInWindow`; SwiftUI's global frame of the
  pushed canvas put it a safe area's height too low, October 25), and again should it move (a
  rotation). The preview's picture is measured the same way (`PreviewPictureProbe`). The flow then
  fades its paper away around the picture (`reveal`), which stays over the canvas's identical page,
  and `complete`s; the shell takes the cover away with animations off (`endCreateFlow`), and the
  canvas, which opened with the selected color hidden (`watchesFirstFrame`, hatch strength 0 draws
  as no selection), eases its hatch and its numbers' emphasis in (`revealSelection`). A page more
  than a point from where it was expected is moved to first (`StartHandoffPlan.correction`, logged
  as an error: it means the layouts drifted). A painting that has not drawn in
  `StartHandoffPlan.fallback` (2.5 s: a slow open, the recovery screen) `timeOut`s: the cover fades
  out alone and the painting stays pushed. Reduce Motion moves nothing: the picture fades in at the
  page's place. The painting's tips wait for the cover to go (a popover can't present under it).
  `StartHandoffLogic` holds the rules for `StartHandoffTests`; `StartHandoffUITests` attach the
  frames of the screen around the hand-off (`ScreenFrames.swift`), `-handoffSlowdown N` (Debug)
  stretches every duration N times for their `Slowed` runs, and `-handoffFallback S` sets the
  seconds a painting has to draw: CI's simulators take several to open one, and stall their main
  thread for seconds meanwhile, so a motion of half a second is a frame or two there.
- The Museum (SideStore and Debug builds, `#if UNRELEASED`; painting-company row 369;
  `Features/Museum/`, in `App/Shared` with the frame): Your Own's Museum tile opens `MuseumView` over the Paint page, the
  open-access works of museums (`MuseumCatalog`: one JSON that `tools/museum/catalog.py` writes
  and the `museum` branch serves, kept in the caches folder and fetched again after a day) by
  movement, kind, search and order (`MuseumQuery`, `MuseumQueryTests`; Most Colorful first).
  A work's page (`MuseumWorkView`) fetches its full image (about 3,000 px) as it opens; Paint
  This closes the Museum and loads it as a picked photo named after the work
  (`CreateModel.load(imageData:title:)`, `paintsNow`). A work with a finished painting of it
  hangs in a little frame on the wall, and one with a painting under way says Resume on its
  page, which closes the flow and opens that painting (`MuseumPainted`: by the painting's name,
  and the ids Paint This records; the shell's `resumePainting`). Every mode's + menu opens it
  too (`ModeShell`, The frame every mode shares). Pictures go through `MuseumImages`, a
  URL cache of their own on disk. Its scenarios are `museum` (with `-dark`), `museum-art-nouveau`
  and `museum-work` (with `-dark`), which need the network; `-demoMuseumPaint YES` paints the
  opened work once it is fetched.
- Start from a Drawing (SideStore and Debug builds, `#if UNRELEASED`; painting-company row 190;
  PaintCore's `docs/start-from-a-drawing.md`): its way in, the Paint page's A Drawing on Paper
  tile, is hidden since November 13, 2026 (the mode's generated colors; removal undecided), so
  nothing calls `CreateModel.load(drawing:)` now and only the Debug demo `load(drawingData:)`; the paintings
  already made this way still open, remake and show the palette picker. Those loads clean the
  sheet off the main actor (`DrawingScan.clean`: found, pulled square, the paper white) and make
  the cleaned sheet the flow's photo, so the
  comparison, the photo peek, Refine's photo layer and `source.jpg` all hold it; nothing is
  analyzed or suggested (`isDrawing`, `settingsOrigin` nil, no drafts), and the card shows the
  palette set's picker (`drawingPalette`, `TemplatePreviewView.palettePicker`) in the sliders'
  place, a change making the painting again. The painting's settings record `drawing`
  (`GenerationSettings.drawing`), which `ArtworkFactory.template` reads to skip Vision and the
  line-art models and generate from the cleaned sheet, so regeneration and a resumed draft
  (`load(draft:)`, cleaned already) come out the same; no making-of show (`makingOfSource`).
  Refine works as on any book (`hasLineArtInput`); Color from Photo and Make Cell read the
  cleaned sheet, so they give paper white. `create-drawing` (with `-dark`) is its screenshot
  (`ShellDemo.drawingPhoto`, a page drawn at launch and photographed askew); `DrawingFlowTests`
  covers the flow and regeneration.
- From Scratch (from 1.1, as Refine; painting-company row 231): the Paint page's Blank Page (`from-scratch`) calls
  `CreateModel.loadScratch()` (the drawing tools' Done then starts the painting, row 239): a white square page (`blankPageSide`) is the flow's photo, the
  base is Blank from the start (`TemplateRefinements.Start.blank`, so `ArtworkFactory.blank`
  makes it and regenerates it from `source.jpg`), nothing is analyzed or suggested, and Refine
  is asked for at once (`opensRefine`; the preview opens it once its push has landed, `pushSettles`). `isScratch`
  hides Refine's Start From and the preview's suggestion chip and sliders; the name is
  "Drawing, <date>" (`scratchTitle`); From Scratch again, back from a page drawn on, opens that
  page in Refine (`hasScratchDrawing`, `reopenScratch`); a page with nothing drawn is no draft, and a draft records
  `scratch` (`CreateDraft`, absent in older ones), so it resumes as a page from scratch. The
  preview is there with no push and stays plain paper, with no bar, until Refine has slid up over
  it (`TemplatePreviewView.waitsForRefine`, `scratchSettles`), and shows the drawing alone, with no comparison
  (`CompareView.compares`). `ScratchFlowTests`, `ScratchUITests`.
  A blank start (this, or Start From › Blank: `CreateModel.isBlankStart`; painting-company row
  405) is the painting itself, not a recipe: no slider, suggestion or length chip changes its
  base, Refine lays edits past `maximumEdits` (`TemplateRefinements.editLimit`), and the drafts,
  Start and ✎ Change's Done save it folded (`TemplateRefinements.saving(trail:)`, PaintCore's
  `EditTrail.foldPoint`/`kept(foldedAt:)`): all but its last `editsKept` edits or so folded into
  the template the trail kept for them (`folded` counts them), which is kept beside them (the
  draft's `base.pbnt`, `DraftStore.write`; the painting's, `ArtworkStore.File.base`) and which
  nothing makes again from the photo (`ArtworkFactory.FactoryError.foldedBaseNeeded`): reopening,
  Continue Refining, ✎ Change and `Library.regenerate` lay only the edits kept, on that base
  (`ArtworkFactory.template(folded:refinements:)`). A session folds nothing in memory, so its Undo
  and Cancel are as they were. A folded base lost is never the painting's loss: the template the
  edits made stands for it, every edit folded (`foldingAll`; a draft's `laid.pbnt`, a painting's
  own template), and only the steps are gone. `TemplateRefinementsTests`, `DraftTests`,
  `LibraryTests` (`aFoldedPainting…`). A painting of a photo past `maximumEdits` (3,000) edits is
  frozen (`TemplateRefinements.isFrozen`, `foldsEdits`): saved folded the same way, its
  sliders, suggestion and length chip gone (`isBlankStart`, `PaintingDocument.isFolded`), text
  corrections ignored, never made again from the photo, but still a painting of its photo (its
  title, Peek at the Photo); undone back to 3,000 before a save folded it, it is a recipe again
  (`aFrozenPainting…`). A painting whose refinements fold or freeze is written as
  `Artwork` format 3 (`Artwork.format(for:)`), which every app before it lists read-only, as they
  would make it again from the photo with only its kept edits; every other painting stays 2
  (`aFoldedPaintingIsWrittenForAppsThatKnowFolds`).
- Compact windows (iPhone) show one slider at a time in the card, Colors first, under a
  segmented chooser (`TemplatePreviewView.settingChooser`; Paul's calmer menus, October 18); the
  iPad's card shows all four. In SideStore and Debug builds (`#if UNRELEASED`) the card folds them away until
  Fine-Tune shows them, and keeps them shown for whoever opened it (`TemplatePreviewView.foldsSettings`,
  `SettingsKey.previewShowsSettings`; Fine-Tune alone folds them, the chip keeping Reset to Suggested);
  UI tests open them with `openPreviewSettings`, and find them as an earlier test left them. They enlarge the preview from the toolbar (Shrink Preview, in Enlarge
  Preview's place, goes back; a checkmark there read as accepting the painting): the comparison
  fills the page (`CompareView.fillsSpace`: the picture fitted in the space, and zoomed in, all
  of it) above the slider of one setting at a time, Lines first (`TemplatePreviewView`'s
  `tuningTray`). Side by side, the preview is as large as it gets already.
- Open in Paint by Moonlight: images from the share sheet and Files arrive through an image document
  type (`CFBundleDocumentTypes` in `Config/Info.plist`, Alternate rank, copied into
  `Documents/Inbox`) and `.onOpenURL` → `AppShellView.openFile`. `IncomingFile` reads the file off
  the main actor (deleting it only from the app's inbox) and titles the painting after its name; the
  create flow opens like a drop (`droppedPhoto`, which the gallery's
  `.dropDestination(for: DroppedPhoto.self)` also sets) once the first-launch samples are done and
  any sheet or open painting is closed; the gaps are on `AppShellView.presentIncomingImage`. No
  Share Extension (a hand-written `.appex` target that can't open its app). A painting someone
  sent (a `.moonlight` file, the type `Config/Info.plist` exports, Owner rank) is told from a photo
  by its first bytes (`SharedPaintingCodec.isSharedPainting`): `Library.receive` adds it as a new,
  blank painting with the sender's title and paint names (`Artwork.sentNicknameSeed`), and with
  the sender's photo (decoded like any opened image, stored as `source.jpg`) and library picture
  when they came, so it has the photo peek and a damaged template is made again from the photo, without the sender's
  edits, which never travel. It opens in place of any painting or create flow; one that can't be
  read adds nothing and says why in an alert (`Library.ReceiveError`).

## Ravenna (the secret door)

Ravenna, the mosaic era (painting-company row 234; it was the separate SideStore app
pbordjadze/ravenna), ships from 1.1, behind the secret door (row 236; it was SideStore's and
Debug's only). The `Ravenna` target defines `UNRELEASED` in Debug alone, as the app does, so its
`UnlimitedPaintings.forLaunch` sells in the release and nothing in SideStore's build. Its app is the static framework
`App/Ravenna` (module `Ravenna`, the project's `Ravenna` target) with its resources in
`App/RavennaResources` (the `RavennaResources` bundle target: asset catalog, string catalog,
`RavennaShaders.metal`, `Mosaics/` and `Samples/library.json`), on the package's `MosaicKit`,
`MosaicEngine` and `MosaicCore`. It is Paint by Moonlight's app as copied at f1024441 with
Ravenna's seams (`docs/ravenna/app-notes.md`): the same type names, compiled in a module of its
own. What the two have in common is moving to `App/Shared` (Shared with Paint by Mosaic, above);
the files still under `App/Ravenna` follow none of this app's later changes unless they are carried over (row 263's
polish sweep was, for the tips, the palette, toasts, the gallery and large text: painting-company
row 330) and needs none of its gates.
The painter sees it as **Paint by Mosaic** (painting-company row 281: its gallery's title, the PDF
footer, Settings, Feedback, its credits); code, module, target, files and the name of the city
in its texts (the Ground and Sinopia captions) stay Ravenna.

- **The door** (`App/EraDoor.swift`, in every build from 1.1): Settings › About has a plain Year row
  (the present year, or the year its wheel rests on, `EraClock.Reading`, until the row closes it); tapped, Ravenna's `EraClock` comes out under it, one wheel of years whose
  first is 0547 (then the centuries, the decades and the last seven years: `EraClock.years`; 0001 in
  SideStore and Debug builds, Stained Glass below); its
  numerals warm toward gold and its steps back weigh more the further back the year. Rolled to
  0547 and left (`EraClock.rest`; with VoiceOver, which steps it a year a swipe, nothing is drawn
  on to a lit year and a year counts after `EraClock.spokenRest`), Settings closes and `EraDoor.go(to: .byzantium)` starts `EraPassage`
  (tiles set over the screen in an apse's courses, the era swapped under them once their bed is
  whole, `EraPassage.bedded`, the tiles lifted;
  Reduce Motion dims); `RootView` shows `RavennaEra` while `EraDoor.shown` is `.byzantium`.
  Ravenna's Settings › About has the same Year row (0547) whose wheel, rolled to the present or later,
  calls the environment's `leaveRavenna`. The era outlives the launch (UserDefaults `era`, absent
  while the door is shut). In SideStore and Debug builds (`#if UNRELEASED`, painting-company row
  281) the way back is its own, in the way in's 2.95 s (`EraWayBack`, the times and states;
  `EraPassage.drawWayBack`): the tiles come over quickly on a bed of night, the era is swapped
  once that bed is whole (0.86 s, the last courses still being set), they let go from the top courses down, the crescent rising as its
  courses go and five stars coming out (`Theme.gold`), the night stands a moment and clears
  over the gallery, the gold last. Reduce Motion, and the release both ways, keep the one
  passage (`EraPassage.isWayBack`, `moments`). `EraDoorTests`, `EraWayBackTests` and
  `SettingsTests.testTheClockSetBack…` (through the door and back); `settings-clock` screenshots
  the wheel, `era-passage` (`RootView`) the passage held two thirds laid, `era-passage-back`
  the way back with its tiles half fallen and `era-passage-night` its still night
  (`tools/ravenna/way_back_preview.py` draws either off the device).
- **Kept apart in one process:** resources through `Bundle.ravenna` (never `Bundle.main`, but for
  the HED model, which is the app's own file), settings in `UserDefaults.ravenna` (every
  `@AppStorage` through `.defaultAppStorage`; launch arguments are still read from `.standard`),
  mosaics in `Application Support/Ravenna/Artworks`, exports in `tmp/RavennaExports`, scene
  storage, tip ids and log categories under `ravenna.`. SwiftUI looks a literal up in the main
  bundle, so Ravenna's words are its source literals (its catalog keys them so) and every
  `String(localized:)` passes `bundle: .ravenna` (`bundle: .era` in a shared file): keep both when
  adding a string there. `strings_check.py` reads `App/PaintByNumber` and `App/Shared`, never
  `App/Ravenna`.
- **Shared on purpose:** TipKit (configured once, by `PaintTips.configure` at launch), the
  navigation titles' New York, the free paintings' count (1.1's `freePaintings.v2`, in `.standard`: Unlimited Paintings; every
  new mosaic takes one, a library picture's too, and each era's `UnlimitedPaintings` reads the
  count again before it starts one; the money rule is Paul's,
  painting-company rows 234 and 235), the feedback relay and the
  `.moonlight` file type (a mosaic sent opens as a painting of tiles).
- **Release:** the door ships (painting-company row 236): Release leaves out no source (the
  extensions ship from 1.3), and `ci/check_release.sh` requires
  `RavennaResources.bundle`, `RavennaEra` and `EraClock` in the Release app. The `Ravenna` target defines `UNRELEASED` in
  Debug alone, as the app does (above).
- **Demos:** `-demo ravenna-<name>` opens the era on Ravenna's own scenario `<name>` (its
  `ShellDemo`, `PaintDemoView`, `MakingOfDemoView`); `ci/scenarios.txt` takes a few. No tests of
  its own in the app's targets: its engine's are the package's (Linux), the rest is screenshots.
- **Set in Stone** (painting-company row 367; SideStore and Debug builds): a mosaic's Share ›
  Set in Stone… (in Print Template…'s place; a mosaic without its tiles on disk has none) opens
  `SetInStoneSheet` (`Export/SetInStone.swift`): the book `MosaicCore`'s `StoneBook` lays out, drawn
  by `StoneBookRenderer` to the preview's pages and the PDF that prints and shares; `-demo
  ravenna-gallery-set-in-stone` screenshots it.
- **The doors after Finished** (painting-company row 330; SideStore and Debug builds,
  `FinishedDoor.isOffered`): the Finished bar grows into Paint by Moonlight's panel
  (`Features/Paint/FinishedDoors.swift`, laid by the shared `DoorMetrics` and counted, never
  measured: `CompletionBar.panelHeight`, `PaintView.doorMetrics`, which `openingPage` counts too).
  Another One opens the create flow on the library's first work the gallery doesn't hold (on its
  photos once it holds every one; `\.paintAnother`, `AppShellView.paintAnother`); In Stone, for a
  mosaic with its tiles, opens Set in Stone (a mosaic's On Paper); Send It shares the time-lapse;
  The Original, for a library work, opens `SampleAboutView`. A mosaic still under the name the app
  gave it (a photo's date: `Artwork.titled`, Paint by Moonlight's key) has that name with a pencil
  on the bar, which names it (`ArtworkPaintingView`'s Name Your Mosaic); named, it renames.
  `-demo ravenna-paint-complete-doors` (a library work, named, four doors) and
  `ravenna-paint-complete-unnamed` (as from the painter's own photo: the date with its pencil,
  three doors) screenshot it.
- **Print… and Show Lines** (painting-company row 330; SideStore and Debug builds, the release
  keeping Share › Print Template…): Print… sits where the app has it, beside Share in a card's
  menu and in More, and opens the app's own Print's preview (`App/Shared`'s
  `Export/PrintPreview.swift` and `Export/TemplatePrint.swift`) on the mosaic's sheet, its tiles as
  areas to paint, as `PDFExporter` lays any template. More › Show Lines on a finished mosaic is the
  app's turned round: a finished mosaic has no ink to take away (its joints are grout, the mosaic
  itself), so it brings back the sheet's lines over the tiles (`CanvasView.showsLines`,
  `CanvasUniforms.keepLinesWhole`), off at first, for as long as the screen is up. `-demo
  ravenna-print-preview` (and `-painted`; `MosaicPrintDemo`) and `ravenna-paint-complete-lines`
  screenshot them.
- **The App Review note** for the version that ships it (Guideline 2.3.1):
  `docs/ravenna/app-review-note.md`.

## The frame every mode shares (`App/Shared/Shell/`)

SideStore and Debug builds (`#if UNRELEASED`; painting-company row 379). Every mode behind the
year wheel is a `ModeShell` around what is its own; `ModeShell`'s doc comment is the rules, with no
exceptions: a year (opened from the wheel, left from its Settings' Year row, `ModeSettingsView`);
a gallery under the mode's name on its backdrop (`ModeGallery`: In Progress then Finished, search, and the card menu's Rename, Share, Print… and Delete, each shelf's `rename` and `picture(of:)`; the Cave, with no template, prints nothing); Settings top left; New top right, with the frame's
three ways in, which every mode offers and none replaces: A Photo, The Library
(`ModeLibraryPicker`) and The Museum (`MuseumView` with no `onResume`: no frames or Resume there,
a mode's paintings being its own; a work painted names the painting, `ModePicture.title`; part
of the frame, not a mode: no year, era or gallery of its own) and nothing else; one accent and the dark; the painting
screen pushed on the gallery, its name inline, the same words while it opens or can't
(`ModePaintingFrame`, `ModeOpening`). Every mode also guarantees, inside the frame: it starts from the painter's
picture and makes the painting from it; the picture is divided into numbered regions, each number
one paint (how a region gets done is the medium's, never whether it is numbered); every painting
can reach Finished by doing what the numbers say; and before it reaches a TestFlight or SideStore
build, one painting is painted from a photo to Finished end to end, its frames attached to the
branch's report (rules 7 to 10); and a mode's Making Of shows off its medium's process and
simulation, never the finished painting of the painter's picture, which is the painter's to
uncover (rule 11; the main app's Making Of and Paint by Mosaic's are settled and keep what they
show). A mode supplies its `ModeLook`, its gallery's content (its
cards and its empty page, handed the ways in as `ModeWaysIn`), its painting screen and what a
picked picture becomes (`make`, a `ModePicture`). Stained Glass, Watercolor and Woodblock are built on it; a
new mode starts from it, and something every mode needs goes into the frame, not into one mode.
Paint by Mosaic is the bar for how far a mode may go: a mode may be as different as Mosaic (a
library of its own look, a build book, its own doors and words) and still be in the frame, which
widens with optional parts until Mosaic fits; where Mosaic has what every mode should, that becomes
the frame instead. Until it is moved in, Paint by Mosaic is a copy of the app, not a mode, and
keeps its own. The frame and the Museum are in `App/Shared` so it can move in: each module answers
`ModeSettingsView` in its own `Shell/` (the app's, About's Year row; Paint by Mosaic's, its whole
Settings), and the frame's words pass `bundle: .era`. **The Frame** (`FrameEra`,
year 1000, `Era.frame`) is the frame with nothing of a mode's in it: its gallery, canvas and paints
are empty places, named (`ModeSlot`), and a picture picked opens on a painting screen and is kept
nowhere; its passages are the plain tiles both ways. Demos: `frame-gallery`, `frame-settings`,
`frame-painting`. Moving onto the frame changed two things: Watercolor's + shows with its gallery
empty too (rule 4), and Stained Glass's library picker is the shared one (square tiles, no
captions; VoiceOver reads each title).

## Stained Glass (1248)

SideStore and Debug builds only (`#if UNRELEASED`; painting-company row 366): the first mode built
on the app's own code rather than a copy of it, as Paint by Mosaic is. `Glass/`: `GlassEra` (the
era's root, in the shared frame: its gallery `GlassGalleryView` and what a picked picture
becomes, its window), `GlassShelf` (an `ArtworkStore` of its own,
`Application Support/StainedGlass/Windows/`, each window a painting's folder plus `glazing.bin`,
PaintCore's `Glazing`; New Window cuts the picked photo as it suggests,
`GlassWindow.Leading.suggested`, and opens it numbered, every piece bare), `GlassGlaze`
(leading and glazing by number on the painting screen's own `CanvasView` in `GlassMode`, Canvas
above: each piece cut, thinly outlined and numbered for its glass, the mode's own ink; a stroke
from the leaded part round bare pieces and back frames them, `GlassFraming`, kept in
`glazing.bin`; a tap in a framed piece pours the bead of its number from the finger over the
glass before it, pieces the lead covers whole glazed as the window opens
(`GlassGlazeModel.hidden`, so none is left unfindable), the sun passing once when
it is whole, drawn by `glassFillFragment` and `glassLightFragment`: Liquid Glass misused as the
window's glass, each piece a clear lens over the window's photo, its rim bending the photo and
catching the light, a poured glass tinting it, the lead heavy came (`GlassMode`; the shelf's
pictures are drawn by it too, `GlassShelf.picture`); VoiceOver has a piece element each; saves queued
in order, `GlassShelf.enqueue`), `GlassPicture` (lead and glass colors, and the shelf's
pictures). PaintCore's `GlassTexture` holds `fields()`, the lead's distance, shade, depth and
grain, which the canvas's shader paints from (its own painted glass is the pictures' look where a
device has no Metal), and the glasses a window suggests are `GlassPalette`'s jewel glasses
(never olive, khaki or brown; never near unlit's dark). A window with a taken title gets a number
(`GlassShelf.title(on:)`). The door: the year wheel (`EraClock`) reaches back to 15,000 BC in these
builds, lights the eras' years (`EraYear.modes`) and draws a wheel resting beside one on to it
(`EraClock.pulled`); 1248 opens `Era.glass` (`Era.opened(by:)`), whose passage is a nave's dark
with a rose window's light (`EraPassage.drawNave`); Paint by Mosaic's wheel reaches it too
(`LeaveRavenna(for:)`). Demos: `glass-empty`, `glass-gallery`, `glass-fresh`, `glass-glaze`,
`glass-finished`, `glass-real-panes-<n>` (`GlassDemo`, on the mockup's monarch and lines, `GlassDemoLines`) and
`era-passage-glass`; `EraDoorTests`, `SettingsTests.testTheClockOpensWoodblockWatercolorAndStainedGlass`.

## Watercolor (1502)

SideStore and Debug builds only (`#if UNRELEASED`; painting-company row 373): paint by number
where every tap is real water. PaintCore's `Watercolor/` simulates the sheet (`WatercolorSheet`:
the template at 800 cells on its long side, the paper, the watercolor key `density(of:area:)`,
wash groups; `WatercolorSim`: water, suspended and deposited pigment and granulation stepped at
1/60 s over the wet box only, each area's wash solved toward its paint so every result is
beautiful; `WatercolorLog`, the taps, read as hostile input). It plays as the main painting
screen does (row 373, Paul, November 26): a tap of the paint in hand floods its area from where it
lands (or the nearest small one within a fingertip, `WatercolorCanvasView.fingertip`); a tap on
another paint's area lays nothing and shakes its pan; a laid area tapped again blooms; its areas not
yet laid carry a pencil hatch (`sheet.z` of the shader's uniforms); one finger dragged lays the
paint in hand's areas it crosses, two move the sheet; Hint flies to the largest area left, Zen Mode
(More, the main switch) to the nearest after each wash (`WatercolorCanvasView.fly(to:)`); Undo puts
the sheet back exactly as before the last tap, wet water and all (`WatercolorSim.Checkpoint`, the
last `WatercolorPainting.undoDepth` kept in memory, the log cut back with it). `Watercolor/` here: `WatercolorEra` (in the shared frame: its gallery, and a picked picture
made a painting with its Making Of), `WatercolorShelf` (an `ArtworkStore` at
`Application Support/Watercolor/Paintings/`, each painting's folder plus `watercolor.json`, the
tap log, and `watercolor.sheet`, the sim's LZFSE snapshot, so a painting opens without replaying),
`WatercolorPainting` (the observable model), `WatercolorRenderer` + `Watercolor.metal` (the sheet
drawn in linear Display P3: Beer–Lambert pigment, granulation, paper, wet sheen, pencil and numbers
that fade as a wash covers them; past the canvas the sheet's paper margins, deckled, and its
shadow on a slate desk, `watercolor_surround`, apart from the pigment; logs step times to
`Log.canvas`), `WatercolorCanvas` (an MTKView under a zooming scroll view, paused when nothing is
wet; the sheet with its margins, `WatercolorRenderer.margins`, fitted above the paint box; a
finished painting signed in pencil in its bottom margin, its title and 1502), `WatercolorPaintView`
(canvas and paint box, `WatercolorPaintBox`: a tin of half pans lying over the desk, the pan in
hand lifted, a used-up one scooped to its white, put away when the painting is finished, the
sheet settling into its room; Reduce Motion settles each wash at once and moves nothing), `WatercolorMakingOfView` (the Making Of: the
painting's paints tried on a study sheet, never the painting itself, which is the painter's to
find (PaintCore's `WatercolorStudy`: a chart of its paints, a band laid wet in wet, a granulating
stripe, discs that bloom, ruled and numbered with the painting's numbers); painted once by a
simulation of its own stepped off the main actor, PaintCore's `WatercolorMakingOf` its plan and
clock, drawn with the same shader by `WatercolorFilmRenderer`, over the painting screen opening
beneath; a few seconds, then set aside onto the painting's bare sheet, and a tap sets it aside at
once; Reduce Motion crossfades the dried study in and out; VoiceOver skips it). The era
is dark (`preferredColorScheme`, as Stained Glass), its gallery sheets on the slate
(`WatercolorCard`, `DeckleEdge`), empty a blank sheet with its two ways in. 1502 opens `Era.watercolor`, whose passage is a
wash flooding the screen (`EraPassage.drawWash`). `pbn watercolor` paints a template off the
device. Demos: `watercolor-empty`, `watercolor-paint`, `watercolor-painted`, `watercolor-making-of`
(held mid-flood) (`WatercolorDemo`) and
`era-passage-watercolor`.

## The Cave (15,000 BC)

SideStore and Debug builds only (`#if UNRELEASED`; painting-company row 371), in the frame every
mode shares (`ModeShell`, row 379). `Cave/`: `CaveEra` (the root in `ModeShell`: `CaveGalleryView`,
each painting a card of its bay lit by a torch, `CaveCard`, drawn on the CPU by `CavePicture` and
kept as `picture-<fingerprint>.jpg`; with none, the gallery is the cave's mouth itself, alive, whose
charcoal on the bare rock asks for the first photo; a picked picture drawn through `CaveVision`
and PaintCore's `CavePlan`, its areas numbered by dots of their pigment; `CavePaintingScreen`,
pushed, in `ModePaintingFrame`), `CaveWallView` (a `CAMetalLayer` on a display link; each bay's
maps made off the main thread as the camera nears it; VoiceOver's one element with its custom
actions), `CaveScene` (the torch, the blow, the hand of four or five fingers; `isSingle`, the
painting screen's one bay between plain rock, the camera still and no daylight, where the
empty gallery's mouth walks), `CaveRenderer` and `CaveShader` (compiled at runtime from source,
so nothing reaches the app's metallib; a soft shadow marched toward the torch through the relief),
`CaveSound` (synthesized fire, breath and drips in an `AVAudioEnvironmentNode`'s hall; Core
Haptics; Settings' Sounds and Haptics) and `CaveShelf` (`Application Support/Cave/Wall/`, the
paintings oldest first, each with its name). Demos: `cave-mouth` (the empty gallery),
`cave-blowing`, `cave-hand` (a painting's screen), `cave-wall` (the gallery) (`CaveDemo`;
`-caveAutoPaint YES` has a painting's screen blow itself to Finished); `CaveAppTests`, and
`CaveUITests`, which paints a library picture to Finished. `CaveFossils`: Liquid Glass misused on
purpose, the system's controls found as glass in the rock (a cracked "more" pill over a
painting, the mouth as a back button, the year wheel carved under the mouth), drawn by the
shader and lit only by the torch and the daylight; none of it is a control. 15,000 BC is the year
wheel's far end in SideStore and Debug builds (`EraYear.cave`), lit as every era's year is; a
wheel rested there opens the Cave.

## Woodblock (1765)

SideStore and Debug builds only (`#if UNRELEASED`; painting-company row 375): your photos,
printed by numbers, a mode built on the canvas's mode hook as Stained Glass is. `Woodblock/`:
`WoodblockEra` (the era's root, in the shared frame: its gallery of prints, `WoodblockGalleryView`,
what a picked picture becomes, its blocks cut, and the print screen in `ModePaintingFrame`), `WoodblockShelf` (an `ArtworkStore` of its
own, `Application Support/Woodblock/Prints/`, each print a painting's folder plus
`woodblock.bench`, PaintCore's `WoodblockBench`, LZFSE; a print's template is the app's own made
with `WoodblockPlan.paints` paints; a Portrait photo's depth, `ModePicture.depth`, kept as
`depth.bin`, whose sky the bokashi shades, `WoodblockPlan(template:depth:)`; a depth unreadable is
the plan without it, whose signature refuses the bench), `WoodblockBenchView` (the bench on the painting screen's own
`CanvasView`: carve, ink, the sheet, rub, peel, the print so far, block after block; one line of
words a step and one button for what a finger can't do; VoiceOver gets a button to finish each
step), `WoodblockMode` (the `CanvasMode`: five textures on the bench's grid, the bench's arrays
staged and only their changed cells blitted each frame; the canvas draws the colour blocks'
numbers, the regions other blocks print set painted; on the print so far the mode draws them,
faint and mirrored as the print is, over the areas blocks still to come print, so every area is
numbered until it is printed, the frame's rule 8, Paul's pick of November 22) and `Woodblock.metal` (`woodblockFragment`:
the block lit by the lamp, the grooves the tool left, the kyōgō, wet ink, the damp sheet's back,
the peel's fold, the print the right way round). How a print is cut, carved and printed is
PaintCore's (`Sources/PaintCore/Woodblock`: `WoodblockPlan`, `WoodblockField`, `WoodblockBench`,
`Template.mirrored`; `pbn woodblock` prints one off the device). The door: 1765 on the year wheel
(`EraYear.woodblock`, `Era.woodblock`); the passage is the tiles'. Demos: `woodblock-empty`,
`-carve`, `-kyogo`, `-ink`, `-rub`, `-peel`, `-print`, `-finished`, `-gallery` (`WoodblockDemo`, on
the library's wood duck); `EraDoorTests`, `WoodblockTests`, and `WoodblockUITests`, which plays a
library picture to Finished (the frame's rule 10: the key block by strokes, the rest by the step
buttons VoiceOver has, which `-woodblock-steps` shows in Debug) and attaches each block's print.

## Outside the app: widgets and stickers

SideStore and Debug builds only (painting-company rows 348 and 349). Two extensions, each a
synchronized folder and a target of its own: `App/MoonlightWidgets` (WidgetKit: Painting in
Progress, with its Paint One Area button, on the Home Screen and the Lock Screen; Finished
Paintings, the frame, a painting a day, which StandBy shows too) and `App/MoonlightStickers`
(Messages: the finished paintings as stickers). Neither links PaintCore or reads a painting.

- **The shelf.** `App/Outside/OutsideShelf.swift` (Foundation only, compiled into the app and
  both extensions; its doc comment is the reference) is a folder of the app group,
  `Outside/`: pictures the app drew and three lists. The paintings stay in the app's own folder,
  with one writer.
- **The app's side** (`App/PaintByNumber/Outside/`, `#if UNRELEASED`): `OutsideDesk` lays the
  shelf out when a painting is closed and whenever the app leaves the foreground (`OutsideComings` on the shell;
  `ArtworkPaintingView` for an open painting, after its save) and holds the app awake for it
  (`BackgroundSaving`): the painting in progress as it stands and after each of the next areas
  (`OutsideFills.plan`: the largest areas left, of any paint, so a tap shows, drawn fainter unpainted, `TemplateRasterizer.Style.widget`; at most `OutsideFills.most`, never the last area,
  whose finish is the app's), the finished paintings' pictures, and their stickers
  (`StickerMaker`: a print with a white edge, and where Vision finds a subject in the photo, the
  subject cut out of the finished painting, each on a clear square of Messages' sizes, its white
  edge casting a soft shadow so it reads on Messages' white; Vision runs for a few paintings at a time, and only
  with the app in front, `OutsideDesk.cutOutStickers`: leaving, the app has seconds).
- **Paint One Area** writes one number (`OutsideShelf.addTap`) and the widget shows the next
  picture. The app paints those areas for real when it next comes forward (`OutsideDesk.comeBack`
  into the saved painting, `absorb(into:artwork:)` into the one on screen, as taps of the
  painter's own), then lays the shelf out again. Always absorb, then lay out: laying out starts
  the count over, and leaves the pictures alone while taps wait that still fit the painting.
  Taps that no longer fit it (it changed since) are dropped. The desk does one job at a time
  (`inTurn`): a widget tapped brings the shell and a painting's screen there together.
- **A widget's tap** opens its painting: `OutsideShelf.link`, read in `AppShellView.openFile`.
- **Its percentage** is the gallery card's (`OutsideShelf.percent`, `PaintSpeech.percent`
  written again for the extensions; `OutsideShelfTests` holds them to one answer).
- **In the App Store's build from 1.3.** The app embeds both extensions in every configuration
  (`ci/check_release.sh` fails on a Release app without them). The extensions sign only in Debug,
  where the three targets carry the app group (`Config/Outside.entitlements`); `testflight.yml`
  signs the archive's extensions with it and the app with `Config/AppStore.entitlements` (the
  group and SharePlay) before the export, whose cloud signing makes the profiles. The `ipa` job
  signs the SideStore build ad hoc with the group alone, so SideStore, which signs again under
  the installer's team, gives the three a group of that team; `OutsideShelf.groups(of:)` finds its
  name (`ALTAppGroups`).
- **Demo and test launches lay nothing out** (`OutsideDesk.shelf` is nil); `OutsideTests` hand
  the desk, the plan and the sticker maker a shelf in a temporary folder.
- **Words** are each extension's own `Localizable.xcstrings` (its literals are looked up in its
  own bundle), written by hand as the app's and translated into the same ten languages through
  `tools/l10n.py` (catalogs `widgets` and `stickers`); `tools/strings_check.py` doesn't read them.
- Paint by Mosaic's mosaics aren't on the shelf.

## Sharing and exports

The time-lapse renders under `TimelapseExportSheet`/`TimelapseExportModel` (progress, Cancel, Try
Again; `TimelapseSchedule` eases the strokes in and out) and goes to `ActivityShareSheet`, which
reports when the share sheet closes so the movie is deleted. In SideStore and Debug builds (`#if UNRELEASED`) the time-lapse's
share sheet also offers Save as Live Photo (`LivePhotoActivity`, `TimelapseRequest.shareActivities`,
Paint by Mosaic's none): `LivePhoto` makes its own three seconds of replay
(`TimelapseFrameRenderer.Pace.livePhoto`), pairs it with the finished painting as the key photo by
one content identifier, and adds both to Photos (`LivePhotoSaveSheet`; `LivePhotoTests`). Every export lives in
`tmp/Exports/<uuid>/` (`ArtworkExporter`). A gallery card's Share Progress and Share Painting
write their file first and open `ActivityShareSheet` on it, which deletes it
when it closes: the sheet's tile is a ready file's own thumbnail, and a `ShareLink`'s file,
written when the sheet asks, left the tile to `SharePreview`'s image, which iOS 27's sheet drops
(a blank white tile; `GalleryView.share`; Ravenna's gallery does the same). Print… (painting-company
row 240: newcomers looked for print in the painting's More menu, never inside Share) is in More
and at the top of a gallery card's menu, beside Share, in every build: it makes the same PDF
(`TemplatePrintJob`, `Export/TemplatePrint.swift`: `saved` from the card's painting, `open` from
the session on screen, whatever is painted) and hands it, as data, with no file to delete, to the
system's print dialog (`PrintSheet`, `UIPrintInteractionController`), which hangs from the card
or the More button on an iPad. Share's Print Template… left on November 17, 2026 (one way to print
per menu: painting-company `process/design-budget.md`); Paint by Mosaic's release card keeps its own. From 1.3 (painting-company row 357) Print… opens Print's preview first (`PrintPreviewSheet`,
`Export/PrintPreview.swift`): the pages as they will print, drawn from the PDF itself
(`PrintPages`), a Blank / Painted switch (`PDFExporter.Layout.painted`: the template's pages
painted in, never printed), and two rows of `PDFExporter.Layout`'s choices: Size (`PDFExporter.sizes`:
the fewest legible sheets, then the picture across more, with its printed size; without
numbers there is no legibility floor) and Layers, one menu that stays open over the pages
(row 370: Numbers, Color Hints, Color Key over the lines, which always print; `Layout.templateStyle`; Numbers off takes the key and the header's counts with it, a coloring page). The paper is the
region's and the page turns the picture's way: the system's dialog asks for both after; its Print hands that layout's blank PDF to the dialog and closes once
it has printed (`PrintSheet.onPrinted`). `Layout(paper:)` is the PDF as it always was.
`print-preview` (with `-dark`, `-long-text`), `-painted`, `-sheets`, `-no-numbers` and `-hints` are its screenshots,
`PrintLayoutTests` its tests.
Printing takes no free painting. One dialog at a time (the controller is the system's one), and
Print… is not offered where the device can't print, nor in Refine's Try Painting (More offers it
only for a painting of the gallery's, `PaintView.asksForRating`). `TemplatePrintTests`; `GalleryActionsTests` and
`PaintingNavigationTests` tap it (`checkPrintDialog`, which skips where the simulator shows no
dialog it can see). Paint by Mosaic opens the same preview on a mosaic (Ravenna, above). The launch purge and the sweep of stale exports each
new export runs (`ArtworkExporter.staleExportAge`) catch what a closed app left behind. The completion share picture and the time-lapse stay on light
paper (`CanvasSnapshot.Options`). Send Template… (a gallery card's menu › Share) opens `SendTemplateSheet`: the
blank page and the Original Photo switch, off until the painter turns it on (the sweep of
November 9),
then Send… shares "<Title> Template.moonlight" (`ArtworkExporter.sharedPainting`): PaintCore's
`SharedPainting`, the template as it is (the painter's refinements are in it) with its title,
settings and paint names (their seed and vocabulary: the receiver's `Artwork.sentNicknameSeed`), LZFSE inside (`SharedPaintingCodec`), and with the switch on the photo and library
picture; never progress or refinements. The sheet deletes the file once the share sheet closes,
and stays up when the painter backs out of it. Whoever hasn't the app gets the PDF from Print…
instead. `PRIVACY.md` says what the file holds (no change to the privacy manifest: the painter
sends it, the developers collect nothing).

## Unlimited Paintings

- The app's one purchase (Paul, October 22: "3 free at first, then one per day", $4.99 once,
  $9.99 when Refine joins it): `UnlimitedPaintings` (`Model/`, in the environment from
  `PaintByNumberApp`) holds whether it is bought, its price and the painter's `FreePaintings`
  (three, one back at each midnight, never more than three; UserDefaults `freePaintings`).
  Library pictures, paintings someone sent and paintings made again never take one: only Start
  Painting on the painter's own photo does (`TemplatePreviewView.start`: `mayStart` before,
  `started` once the painting is saved), and with none left it opens `UnlockSheet`
  (`Features/Unlock/`), whose purchase starts the painting. A line under Start Painting counts
  what is left (`free-paintings`); Settings › Unlimited Paintings shows it, or Unlocked, and opens
  the same sheet, which has Restore Purchases (App Review requires one). Its mark is the design
  system's crescent and two of the Moon's stars, drawn as `Nightfall` draws them (the Lamplit
  Table's `factory/pieces/unlimited-paintings` on `claude/vibe-factory`).
- 1.1's count (`#if UNRELEASED`, so Debug builds and, once the gates come out, the release;
  painting-company row 235, the owner's decision of November 5): five, one back each day, and
  every new painting takes one, a library picture's and a page from scratch too
  (`UnlimitedPaintings.countsEveryPainting`, `FreePaintings.most`); making a painting is what
  counts, so painting and refining it, one someone sent and one made again take none. It is
  kept under UserDefaults `freePaintings.v2`, so everyone from 1.0 begins it with five and 1.0's
  `freePaintings` stays as it was. Ravenna's mosaics take from the same count: the key, `left`
  (an Int) and `since` (a JSONEncoder `Date`, nil while all five are left), and `FreePaintings`'
  rules. The sheet and Settings say "new paintings" there, and that paintings someone sends are
  free; Ravenna's Settings counts Free Mosaics, sharing the five with the paintings.
- StoreKit 2 on the device (`StoreKitUnlock`: the product
  `com.pbordjadze.paintbynumber.unlimited`, a non-consumable with Family Sharing on, bought with
  SwiftUI's `\.purchase`; `Transaction.updates` followed from launch for Ask to Buy, other
  devices, the family and refunds). Nothing reaches us (`PRIVACY.md` › Unlimited Paintings; no
  change to the privacy manifest). `App/UnlimitedPaintings.storekit` sells it in Xcode runs (Edit
  Scheme › Run › Options › StoreKit Configuration); App Store Connect must hold the product before
  a TestFlight or App Store build that carries it.
- Refine, and From Scratch with it, come with the unlock (painting-company row 143;
  `UnlimitedPaintings.includesRefine`, `locksRefine`): in a build that sells it, not yet bought,
  the preview's Refine and From Scratch open `UnlockSheet` worded for Refine (`forRefine`), whose
  Try It in the Tool Guide opens the guide on Bend Line, its practice pictures free (`RefineUnlockOffer`);
  bought there, Refine opens. Refine's paintings take free paintings as any other. Debug builds
  leave Refine open unless `-demoRefineLocked YES` (QA's and Xcode's launches ask the App Store); `create-refine-unlock` (with `-dark`,
  `-long-text`) is the sheet over a sample's preview; `ScratchUITests` and
  `UnlimitedPaintingsTests` cover it.
- SideStore builds (`UNRELEASED` without `DEBUG`) sell nothing: a sideloaded app can't buy from
  the App Store, so everything is unlocked there and none of it shows. Demo and test launches use
  `UnlockStoreStub` (DEBUG): `-demoFreePaintings <n>`, `-demoUnlocked YES`, `-demoPurchase
  fail|pending|cancel`, the count kept in memory. `create-unlock` (with `-dark`, `-long-text`) is
  the sheet over a photo's preview; `UnlimitedPaintingsTests`, `UnlockUITests` and
  `SettingsTests.testUnlimitedPaintingsShowsTheFreeOnesAndUnlocks` cover it.

## Settings

- `Preferences` is the snapshot that code outside views reads (the create flow); views bind the
  other `SettingsKey`s with `@AppStorage`, and `PaintView` hands a painting's session the
  painting settings (Advance to Next Color, Zen Mode, the palette's order) whoever presents it. Settings › Painting Length
  (`PaintingLength`, Relaxed by default) is what suggestions aim for; Settings › The Making-of plays the
  making-of show after Start Painting (off by default; `Features/MakingOf`); Settings › Music
  (`SkySetting`: Sun, Moon or Auto, the default) picks the sounds and whether the fill's
  sparkles are stars (Painting screen › Feedback). New paintings are coloring books at the book's defaults
  (`LineArtSettings()`), with no pipeline tuning in the release (SideStore's: Create flow › Kit
  paint): nothing in Settings changes how a template is
  made.
- Settings › About's Privacy Policy and Contact rows (`AboutLinks`, Ravenna's the same; painting-company
  row 310) open the policy the listing links to and an email to the address `PRIVACY.md` gives
  (`AboutLinksTests`).
- Printed templates are laid out for the region's paper (`PDFExporter.Paper.default(for:)`).
- Settings the app retired (Settings › Advanced's line art, tuning, line appearance and preview
  picture, and its switch per sound, haptic and flourish; the time-lapse's pace; Settings' paper
  size, Color Names, Preview and Detail Brushes,
  later Text Corrections, whose Text tool Refine now always offers (Paul, October 18), and The
  Marginarium; the Custom palette order with every painting's arrangement) are removed at launch by
  `Preferences.removeRetiredSettings`, Advanced's book Line Weight carried over to Settings ›
  Line Weight first; a setting retired later joins `Preferences.retiredKeys`.

## Design

The design system is claude.ai/artifact/HRz1Lc9bkLACNvPKhctojF (README, tokens, icon, motifs).
`Theme` and the asset catalog carry its tokens (`Theme.swift` names each: `paper` is `surface-base`,
the screen background; `signature` the Nightshade under prominent buttons' labels and tinted badges;
`gold`; the `Sparkle` shape). New York comes through `Font.display(_:weight:)`,
`Theme.styleNavigationTitles`, the swatch numerals and the canvas digits (`DigitAtlas`). The canvas
sheet is its own paper and ink in both appearances (`CanvasPalette.sheetPaperSRGB`/`sheetInkSRGB`;
Settings › Paper can make it dark). The fill moment's two gold sparkles are `CAShapeLayer`s over the
canvas (`CanvasView.popSparkles`); by Moon they are stars (`Sparkle.starPath`, the sparkle with
shorter, uneven arms on its diagonals). The app icon PNGs are rendered from the design system's
`pipo-app-icon-v2.svg` at 1024 px (dark: the same art; tinted: its grayscale); no generator script
lives in the repo.

## Accessibility

`CanvasView` is a VoiceOver container (`CanvasAccessibility`): up to 40 `canvas-area-<region>`
buttons for the selected color's unpainted areas in view, a `canvas-placeholder` when there are
none, custom actions, an "Unpainted areas" rotor and `accessibilityScroll`; it posts `layoutChanged`
on selection, progress and camera settle. Swatches are `swatch-N`, labelled "N, <color name>";
`current-color` shows the selected color's name. `PaintSpeech` holds the labels, values, hints and
announcements of swatches, areas, the canvas and progress; the action and rotor names are in
`CanvasView`, the spoken positions in `CanvasPosition`, the current-color label in `PaletteBar`, and
`ColorNameText` holds the localizable color names. `PaletteMetrics` scales swatches with Dynamic
Type up to 1.4×; the fixed-height bars clamp at `.xxLarge` and use the Large Content Viewer.
Reduce Motion reaches the
canvas through `CanvasView.reduceMotion` (instant fills and undos, no shine, stepped replay). UI
tests query these identifiers.

Debug launches with `-playHarness` replace the canvas's accessibility children with one
`area-N` button per region (one-based, including filled areas), centered on its primary label
point and valued with its paint number. `play-state` reads the session as the version 1 mailbox
state JSON; `play-settled` reports canvas/animation idleness, and `play-screen-scale` reports
the canvas display scale for screenshot-pixel drags. These readouts stay live as the camera
moves and never paint through accessibility activation. `PaintByNumberUITests/PlayTests`
consumes `PLAY_MAILBOX`, or skips when unset; its temporary-mailbox self-test runs in CI's
`ipad` group. All hooks and tests are guarded by `#if DEBUG`, but for
`PaintingNavigationTests`' tap on another color, which only passes `-playHarness` to find an area
of a paint whose swatch is out of view.
