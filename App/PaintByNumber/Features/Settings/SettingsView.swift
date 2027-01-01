import CoreHaptics
import Foundation
import PaintCore
import Ravenna
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.autoAdvance) private var autoAdvance = SettingsDefault.autoAdvance
    @AppStorage(SettingsKey.haptics) private var haptics = SettingsDefault.haptics
    @AppStorage(SettingsKey.sounds) private var sounds = SettingsDefault.sounds
    @AppStorage(SettingsKey.sky) private var sky = SkySetting.default
    @AppStorage(SettingsKey.paintingLength) private var paintingLength = PaintingLength.default
    @AppStorage(SettingsKey.paperAppearance) private var paperAppearance = PaperAppearance.default
    @AppStorage(SettingsKey.lineWeight) private var lineWeight = LineWeight.default
    /// On until switched off here (`TipPreference`).
    @AppStorage(SettingsKey.tipsEnabled) private var tipsEnabled = SettingsDefault.tipsEnabled
    @AppStorage(SettingsKey.playsMakingOf) private var playsMakingOf = SettingsDefault.playsMakingOf
    @Environment(UnlimitedPaintings.self) private var paintings
    @State private var path: [Destination] = []
    @State private var isUnlocking = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    private let appInfo = AppInfo()
    /// iPad and the simulator have no haptics: nothing to switch, and the header says Sound alone.
    private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    private enum Destination: Hashable { case acknowledgements }
    private static let paintingLengthRow = "painting-length"
    /// Worth a Look Here has the turn and lies among the rows (`TipForm.inline`), not in a popover.
    private var showsDrawerTipInline: Bool {
        PaintTips.desk.turn == .drawerWorthALook
            && TipForm.of(.drawerWorthALook, isCompact: sizeClass == .compact,
                          isAccessibilitySize: textSize.isAccessibilitySize) == .inline
    }
    @State private var tipsReset = false
    /// The secret door's year setter is out under the Year row (`EraDoor`): tapped, the row brings it.
    @State private var showsClock = false
    /// The year the Year row's wheel rests on (`EraClock.Reading`).
    @State private var clockYear = EraClock.Reading()

    init() {
        #if DEBUG
        if ShellDemo.current == .settingsAcknowledgements { _path = State(initialValue: [.acknowledgements]) }
        if ShellDemo.current == .settingsClock { _showsClock = State(initialValue: true) }
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        Toggle(isOn: $autoAdvance) {
                            SwiftUI.Label("Advance to Next Color", systemImage: "arrow.forward.circle")
                        }
                        Picker(selection: $paperAppearance) {
                            ForEach(PaperAppearance.allCases) { appearance in
                                Text(appearance.name).tag(appearance)
                            }
                        } label: {
                            // "Page" in SideStore builds: Print's Paper is Letter or A4 (the UI
                            // pass of Nov 18, 2026).
                            SwiftUI.Label("Page", systemImage: "circle.lefthalf.filled")
                        }
                        .accessibilityIdentifier("paper-appearance")
                        Picker(selection: $lineWeight) {
                            ForEach(LineWeight.allCases) { weight in
                                Text(weight.name).tag(weight)
                            }
                        } label: {
                            SwiftUI.Label("Line Weight", systemImage: "lineweight")
                        }
                        .accessibilityIdentifier("settings-line-weight")
                    } header: {
                        // Not the "Painting" key: that one names a picture, this one the activity.
                        Text(String(localized: "settings.section.painting", defaultValue: "Painting",
                                    comment: "Header of the Settings section about how painting behaves (the activity, not a picture); it holds Advance to Next Color, Paper and Line Weight"))
                    }

                    // Zen Mode's day, shown as Zen shows it: in how it moves (painting-company row
                    // 394). Its switch stays in the painting's More menu; this is only a look.
                    Section {
                        ZenDemoView()
                    } header: {
                        Text("Zen Mode")
                    } footer: {
                        Text("Zen Mode follows its zodiac, but would rather not say which.")
                    }

                    Section {
                        Toggle(isOn: $tipsEnabled) {
                            SwiftUI.Label("Tips", systemImage: "lightbulb")
                        }
                        .accessibilityIdentifier("settings-tips")
                        Button {
                            PaintTips.showAgain()
                            tipsReset = true
                        } label: {
                            if tipsReset {
                                SwiftUI.Label("Tips Will Show Again", systemImage: "checkmark")
                            } else {
                                // Every row's words are in the text's color and its symbol in the tint,
                                // a button's and a link's too, which the system tints whole. A plain
                                // color: `.primary` is the level of the style around it, here the
                                // tint (painting-company row 329).
                                SwiftUI.Label {
                                    Text("Show Tips Again").foregroundStyle(Color.primary)
                                } icon: {
                                    Image(systemName: "arrow.counterclockwise")
                                }
                            }
                        }
                        .disabled(tipsReset)
                        .accessibilityIdentifier("settings-show-tips-again")
                    } footer: {
                        Text("Tips appear beside things as you reach them, one at a time. Turn them off here whenever you like.")
                    }

                    Section {
                        if supportsHaptics {
                            Toggle(isOn: $haptics) {
                                SwiftUI.Label("Haptics", systemImage: "hand.tap")
                            }
                        }
                        Toggle(isOn: $sounds) {
                            SwiftUI.Label("Sounds", systemImage: "speaker.wave.2")
                        }
                        // A theme of its own, apart from the appearance and the paper: Sun, Moon or
                        // Auto, one row like Paper's (Paul, October 18, from the plain list he
                        // first asked for).
                        Picker(selection: $sky) {
                            ForEach(SkySetting.allCases) { choice in
                                Text(choice.name).tag(choice)
                            }
                        } label: {
                            SwiftUI.Label("Music", systemImage: "music.note")
                        }
                        .accessibilityIdentifier("settings-music")
                    } header: {
                        if supportsHaptics {
                            Text("Sound & Haptics")
                        } else {
                            Text("Sound")
                        }
                    } footer: {
                        // Only Auto has hours to explain: under Sun or Moon the line described a
                        // choice not made.
                        if sky == .auto {
                            Text(String(localized: "settings.sky.footer",
                                        defaultValue: "Auto plays Sun from \(Sky.clockText(Sky.sunrise)) and Moon from \(Sky.clockText(Sky.nightfall)), your time.",
                                        comment: "Footer of Settings › Sound, under its Music row while it is set to Auto (the other choices are Sun and Moon). The arguments are the hours, as the painter's clock writes them: when Sun begins (6 AM) and when Moon begins (7 PM)"))
                        }
                    }

                    // On a phone Worth a Look Here lies here, in a section of its own over New
                    // Paintings, and the rows make room: every popover's place covered some row's
                    // label (painting-company row 240). Inside that section, the first row's
                    // corners went square under it.
                    if showsDrawerTipInline {
                        Section {
                            GentleTipView(id: .drawerWorthALook)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        }
                        .transition(.opacity)
                    }

                    Section {
                        Picker(selection: $paintingLength) {
                            ForEach(PaintingLength.allCases, id: \.self) { length in
                                Text(length.name).tag(length)
                            }
                        } label: {
                            SwiftUI.Label("Painting Length", systemImage: "hourglass")
                        }
                        .accessibilityIdentifier("painting-length")
                        .id(Self.paintingLengthRow)
                        // Worth a Look Here, the first time Settings opens, once the row is there to point at.
                        .onAppear { PaintTips.drawerRowReached() }
                    } header: {
                        // Above the section's title, over the rows before it, which it doesn't tell of:
                        // from Painting Length's row it covered the Making-of row (hung below) or the
                        // Preview row and this title (hung above).
                        Text("New Paintings")
                            .gentleTip(.drawerWorthALook, arrowEdge: .bottom, only: .popover)
                    } footer: {
                        Text(paintingLength.footer)
                            .accessibilityIdentifier("painting-length-footer")
                    }

                    Section {
                        Toggle(isOn: $playsMakingOf) {
                            SwiftUI.Label("The Making-of", systemImage: "film")
                        }
                        .accessibilityIdentifier("settings-making-of")
                    } footer: {
                        Text("After Start Painting, watch your photo become its painting, step by step. It takes about 20 seconds, and a tap skips it.")
                    }

                    if paintings.isSold { unlimitedPaintings }

                    Section {
                        LabeledContent {
                            Text(appInfo.summary)
                        } label: {
                            SwiftUI.Label("Version", systemImage: "info.circle")
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("about-version")
                        // The secret door: a plain Year row at the present (or the year its wheel
                        // rests on); its setter's first year, 0547, opens Ravenna (`EraDoor`).
                        Button {
                            withAnimation { showsClock.toggle() }
                            // Closed without opening an era: the row reads its own year again.
                            clockYear.isOpen = showsClock
                            if !showsClock { clockYear.year = nil }
                        } label: {
                            LabeledContent {
                                // Tinted as the pickers' values beside it are: it, too, is tapped
                                // to change (painting-company row 281).
                                EraClock.Value(clockYear, home: EraYear.present)
                                    .foregroundStyle(.tint)
                            } label: {
                                SwiftUI.Label {
                                    Text("Year").foregroundStyle(Color.primary)
                                } icon: {
                                    Image(systemName: "clock")
                                }
                            }
                        }
                        .accessibilityIdentifier("about-year")
                        if showsClock {
                            EraClock(year: EraYear.present) { year in
                                guard let era = Era.opened(by: year), era != .moonlight else { return }
                                dismiss()
                                EraDoor.shared.go(to: era)
                            }
                            .reporting(to: clockYear)
                            .transformEnvironment(\.eraClockSound) { if !sounds { $0 = nil } }
                            .accessibilityIdentifier("era-clock")
                            .id("era-clock")
                        }
                        NavigationLink(value: Destination.acknowledgements) {
                            SwiftUI.Label("Acknowledgements", systemImage: "text.book.closed")
                        }
                        .accessibilityIdentifier("about-acknowledgements")
                        Link(destination: AboutLinks.privacyPolicy) {
                            SwiftUI.Label {
                                Text("Privacy Policy").foregroundStyle(Color.primary)
                            } icon: {
                                Image(systemName: "hand.raised")
                            }
                        }
                        .accessibilityIdentifier("about-privacy")
                        Link(destination: AboutLinks.contact) {
                            LabeledContent {
                                Text(verbatim: AboutLinks.supportAddress)
                            } label: {
                                SwiftUI.Label {
                                    Text("Contact").foregroundStyle(Color.primary)
                                } icon: {
                                    Image(systemName: "envelope")
                                }
                            }
                        }
                        .accessibilityIdentifier("about-contact")
                    } header: {
                        Text("About")
                    } footer: {
                        Text("Your photos and paintings stay on this device unless you share them or choose to send feedback. Paint by Moonlight has no accounts, ads or tracking.")
                    }
                }
                #if DEBUG
                // On a phone the row is below the fold, and its tip comes only once it is reached.
                .task {
                    if ShellDemo.current == .settingsClock {
                        try? await Task.sleep(for: .seconds(1))
                        withAnimation { proxy.scrollTo("era-clock", anchor: .center) }
                        try? await Task.sleep(for: .seconds(1))
                        DemoMode.markReady()
                        return
                    }
                    guard ShellDemo.current == .settingsTip else { return }
                    try? await Task.sleep(for: .seconds(1))
                    withAnimation { proxy.scrollTo(Self.paintingLengthRow, anchor: .center) }
                }
                #endif
            }
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .acknowledgements: AcknowledgementsView()
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .tint(Theme.signature)
                        // Esc closes it, as ⌘. did.
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .presentationDetents([.large])
        .pageSizedOnPad()
        .besideTheFold()
        .tint(Theme.accent)
        // Tips on or off takes effect at once, and Show Tips Again can be used once more after the
        // switch has been turned off.
        .onChange(of: tipsEnabled) { _, enabled in
            PaintTips.setEnabled(enabled)
            if !enabled { tipsReset = false }
        }
        .onAppear { PaintTips.drawerOpened() }
        .onDisappear { PaintTips.desk.leave(.drawer) }
        .sheet(isPresented: $isUnlocking) { UnlockSheet() }
    }

    /// Unlimited Paintings (`UnlimitedPaintings`): bought, or the free paintings left and the way
    /// to buy it or restore it (`UnlockSheet`). SideStore builds sell nothing and show none of it.
    private var unlimitedPaintings: some View {
        Section {
            if paintings.isUnlocked {
                LabeledContent {
                    Text("Unlocked")
                } label: {
                    SwiftUI.Label("Unlimited Paintings", systemImage: "infinity")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-unlimited")
            } else {
                LabeledContent {
                    Text(String(localized: "settings.freePaintings.left", defaultValue: "\(paintings.freeLeft) left",
                                comment: "Settings › Unlimited Paintings: the value of its Free Paintings row before the unlock is bought; the argument is how many free paintings are left (at most 5)"))
                } label: {
                    SwiftUI.Label("Free Paintings", systemImage: "photo")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-free-paintings")
                Button {
                    isUnlocking = true
                } label: {
                    SwiftUI.Label {
                        Text("Unlimited Paintings").foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: "infinity")
                    }
                }
                .accessibilityIdentifier("settings-unlimited")
            }
        } footer: {
            if paintings.isUnlocked {
                Text("Thank you for supporting Paint by Moonlight.")
            } else {
                Text("Each new painting takes one, and one comes back each day, up to five. Paintings someone sends you are always free. Drawing your own, on a blank page or over a painting, comes with Unlimited Paintings.")
            }
        }
    }
}
