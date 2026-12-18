import SwiftUI
import Combine
import ServiceManagement

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, weather, snow, effects, audio, performance, displays, privacy
    /// Sections with something to configure. Weather stays hidden until live weather exists.
    static var shown: [SettingsSection] { allCases.filter { $0 != .weather } }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"; case .appearance: "Appearance"; case .weather: "Weather"
        case .snow: "Snow & Physics"; case .effects: "Special Effects"; case .audio: "Audio"
        case .performance: "Performance"; case .displays: "Displays"; case .privacy: "Privacy"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"; case .appearance: "paintbrush"; case .weather: "cloud.sun"
        case .snow: "snowflake"; case .effects: "sparkles"; case .audio: "speaker.wave.2"
        case .performance: "gauge.with.dots.needle.33percent"; case .displays: "display.2"; case .privacy: "hand.raised"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var status: EngineStatus
    let engine: EffectEngine
    /// Section shown when the window first opens (`--settings-section <name>` for screenshots).
    static var initialSection: SettingsSection = .general
    @State private var section: SettingsSection = SettingsView.initialSection

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.shown, selection: $section) { s in
                Label(s.title, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            detail
                .navigationTitle(section.title)
        }
        .frame(minWidth: 700, minHeight: 500)
        .tint(Theme.ember)
    }

    @ViewBuilder private var detail: some View {
        switch section {
        case .general: GeneralPane(prefs: prefs)
        case .appearance: AppearancePane(prefs: prefs)
        case .weather: NotYetPane(symbol: "cloud.sun", title: "Live weather",
                                  text: "Following the weather in your city is being built next, together with Rain, Storm, Autumn, Petals, Fireflies, Meteors, Mist, Clouds and Clear skies. Nothing here can be configured yet.")
        case .snow: SnowPane(prefs: prefs)
        case .effects: EffectsPane(prefs: prefs, director: engine.director)
        case .audio: AudioPane(prefs: prefs)
        case .performance: PerformancePane(prefs: prefs, status: status)
        case .displays: DisplaysPane(prefs: prefs)
        case .privacy: PrivacyPane(engine: engine, status: status)
        }
    }
}

// MARK: - Panes

private struct GeneralPane: View {
    @ObservedObject var prefs: Preferences
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Desktop effects", isOn: $prefs.effectsEnabled)
                if Scene.available.count > 1 {
                    Picker("Sky", selection: $prefs.scene) {
                        ForEach(Scene.available) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                }
            }
            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            } footer: {
                Text("Hearthlight lives in the menu bar and has no Dock icon.")
                .settingsFooter()
            }
            Section("Diagnostics") {
                Toggle("Show performance readout in the menu", isOn: $prefs.showStats)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppearancePane: View {
    @ObservedObject var prefs: Preferences
    var body: some View {
        Form {
            Section {
                Picker("Draw effects", selection: $prefs.placement) {
                    ForEach(OverlayPlacement.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text(prefs.placement == .inFront
                     ? "Snow falls over your windows and settles on them. Clicks always pass straight through."
                     : "Snow falls on the desktop only, behind every window. Snow does not settle on windows in this mode.")
                .settingsFooter()
            }
            Section {
                LabeledContent("Opacity") {
                    Slider(value: $prefs.overlayOpacity, in: 0.25...1) {
                        Text("Opacity")
                    } minimumValueLabel: { Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary) }
                      maximumValueLabel: { Image(systemName: "circle.fill").foregroundStyle(.secondary) }
                    .labelsHidden()
                    .tint(Theme.ember)
                }
                Toggle("Show over full-screen apps", isOn: $prefs.showOverFullScreenApps)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SnowPane: View {
    @ObservedObject var prefs: Preferences
    var body: some View {
        Form {
            Section("Snowfall") {
                slider("Intensity", $prefs.intensity, prefs.intensityDescription)
                slider("Flake size", $prefs.flakeSize, prefs.flakeSize < 0.35 ? "Fine" : prefs.flakeSize < 0.75 ? "Medium" : prefs.flakeSize < 1.25 ? "Large" : "Very large", range: 0...2)
                slider("Wind", $prefs.wind, String(format: "%.0f%%", prefs.wind * 100))
                Picker("Wind blows", selection: $prefs.windDirection) {
                    Text("Left").tag(WindDirection.left)
                    Text("Right").tag(WindDirection.right)
                }
                .pickerStyle(.segmented)
            }
            Section {
                Toggle("Windows", isOn: $prefs.accumulateOnWindows)
                    .disabled(prefs.placement == .behindWindows)
                Toggle("Bottom of the screen", isOn: $prefs.accumulateOnGround)
                Toggle("The Dock", isOn: $prefs.accumulateOnDock)
                slider("Build-up speed", $prefs.accumulationRate, String(format: "%.0f%%", prefs.accumulationRate * 100))
                slider("Melting", $prefs.meltRate, String(format: "%.0f%%", prefs.meltRate * 100))
            } header: {
                Text("Snow settles on")
            } footer: {
                Text("Snow on the Dock needs Accessibility access (Privacy). Without it, snow settles at the bottom of the screen behind the Dock.")
                .settingsFooter()
            }
            Section {
                Toggle("Shake a window to knock its snow off", isOn: $prefs.shakeToClear)
            } footer: {
                Text("Move a window gently and its snow rides along. Jerk it and the snow slides off the end.")
                .settingsFooter()
            }
            Section {
                Button("Restore Snow Defaults") { prefs.resetSnowDefaults() }
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ title: String, _ v: Binding<Double>, _ text: String, range: ClosedRange<Double> = 0...1) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: v, in: range).labelsHidden().tint(Theme.ember)
                Text(text).font(.callout).foregroundStyle(.secondary).frame(width: 96, alignment: .trailing)
            }
        }
    }
}

private struct EffectsPane: View {
    @ObservedObject var prefs: Preferences
    let director: EffectsDirector

    var body: some View {
        Form {
            Section {
                Toggle("Snowballs and snowmen", isOn: $prefs.snowmanEnabled)
                Button("Build a Snowman") { director.buildSnowman() }.disabled(!prefs.snowmanEnabled)
            } header: { Text("Snowman") } footer: {
                Text("Hold ⌥ Option and sweep the pointer through settled snow to roll a snowball; it grows as it rolls. Keep ⌥ held and lift it onto another ball to stack. Three in a stack become a snowman. Shake the window and they tumble.")
                .settingsFooter()
            }
            Section("Snowplough") {
                Toggle("Visits when the snow gets deep", isOn: $prefs.ploughVisits)
                Picker("How often", selection: $prefs.ploughFrequency) {
                    ForEach(Frequency.allCases) { Text($0.title).tag($0) }
                }.disabled(!prefs.ploughVisits)
                Button("Send the Plough Now") { director.sendPlough() }
            }
            Section {
                Toggle("Fireplace lit", isOn: $prefs.fireplaceLit)
                Picker("Position", selection: $prefs.fireplaceSide) {
                    ForEach(Side.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Warmth melts nearby snow", isOn: $prefs.fireMeltsSnow)
            } header: { Text("Fireplace") } footer: {
                Text("The fireplace sits at the bottom of the main display, beside the Dock.")
                .settingsFooter()
            }
            Section {
                Toggle("Allow freezing the screen", isOn: $prefs.frostEnabled)
                Button(director.isFrozen ? "Thaw Now" : "Freeze Now") { director.toggleFreeze() }
                    .disabled(!prefs.frostEnabled)
            } header: { Text("Frost") } footer: {
                Text("Frost creeps in from the edges. Move the pointer to scrape it away. Double-click the bare desktop, or choose Thaw, to melt it. Clicks always reach your apps.")
                .settingsFooter()
            }
            Section("Window lights") {
                Toggle("Lights on windows", isOn: $prefs.lightsOn)
                Picker("Colours", selection: $prefs.lightsPalette) {
                    ForEach(LightsPalette.allCases) { Text($0.title).tag($0) }
                }
                Picker("Pattern", selection: $prefs.lightsMode) {
                    ForEach(LightsMode.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Brightness") {
                    Slider(value: $prefs.lightsBrightness, in: 0.2...1).labelsHidden().tint(Theme.ember)
                }
            }
            Section {
                Toggle("Surprise visits", isOn: $prefs.santaVisits)
                Picker("How often", selection: $prefs.santaFrequency) {
                    ForEach(Frequency.allCases) { Text($0.title).tag($0) }
                }.disabled(!prefs.santaVisits)
                Button("Call Santa Now") { director.callSanta() }
            } header: { Text("Santa") } footer: {
                Text("Now and then a sleigh crosses the sky and may drop a present. Click a present to open it.")
                .settingsFooter()
            }
        }
        .formStyle(.grouped)
    }
}

private struct AudioPane: View {
    @ObservedObject var prefs: Preferences
    var body: some View {
        Form {
            Section {
                Toggle("Sound effects", isOn: $prefs.soundEnabled)
                LabeledContent("Volume") {
                    Slider(value: $prefs.soundVolume, in: 0...1).labelsHidden().tint(Theme.ember)
                }.disabled(!prefs.soundEnabled)
                Toggle("Fireplace crackle", isOn: $prefs.fireSound).disabled(!prefs.soundEnabled)
            } footer: {
                Text("Sounds were recorded for Hearthlight and play entirely on this Mac. Audio switches itself off when nothing is playing.")
                .settingsFooter()
            }
        }
        .formStyle(.grouped)
    }
}

private struct PerformancePane: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var status: EngineStatus
    private var maxDisplayFPS: Int { NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60 }

    var body: some View {
        Form {
            Section {
                Toggle("Low Power Mode", isOn: $prefs.lowPowerMode)
                Toggle("Follow the system's Low Power Mode", isOn: $prefs.followSystemLowPower)
                Toggle("Pause on battery power", isOn: $prefs.pauseWhenOnBattery)
            } footer: {
                Text("Low Power halves the number of flakes and caps animation at 30 frames per second.")
                .settingsFooter()
            }
            Section {
                Toggle("Adjust quality automatically", isOn: $prefs.adaptiveQuality)
                Picker("Frame rate limit", selection: $prefs.maxFrameRate) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                    if maxDisplayFPS > 60 { Text("\(maxDisplayFPS) fps (ProMotion)").tag(120) }
                }
                Toggle("Calmer motion when Reduce Motion is on", isOn: $prefs.respectReduceMotion)
            }
            Section("Right now") {
                LabeledContent("Frame rate", value: String(format: "%.0f fps", status.fps))
                LabeledContent("CPU time per frame", value: String(format: "%.2f ms", status.frameCostMs))
                LabeledContent("Particles", value: "\(status.particles)")
                LabeledContent("Windows tracked", value: "\(status.windowsTracked)")
                if !status.qualityNote.isEmpty { LabeledContent("Adjusted for", value: status.qualityNote) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct DisplaysPane: View {
    @ObservedObject var prefs: Preferences
    var body: some View {
        Form {
            Section {
                Picker("Show effects on", selection: $prefs.displayChoice) {
                    ForEach(DisplayChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
            }
            Section("Connected") {
                ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { i, s in
                    LabeledContent {
                        Text("\(Int(s.frame.width)) × \(Int(s.frame.height)) pt · \(s.maximumFramesPerSecond) Hz")
                            .foregroundStyle(.secondary)
                    } label: {
                        Label(s.localizedName + (i == 0 ? " (main)" : ""), systemImage: "display")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PrivacyPane: View {
    let engine: EffectEngine
    @ObservedObject var status: EngineStatus
    @State private var trusted = AXIsProcessTrusted()
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                LabeledContent("Window positions") {
                    Text("Read locally, never stored or sent").foregroundStyle(.secondary)
                }
                LabeledContent("Window contents and titles") {
                    Text("Never read").foregroundStyle(.secondary)
                }
                LabeledContent("Network") {
                    Text("Not used").foregroundStyle(.secondary)
                }
                LabeledContent("Pointer") {
                    Text("Position and the ⌥ key, read locally").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Hearthlight only needs to know where windows are, so snow can settle on them. That information stays on this Mac.")
                .settingsFooter()
            }
            Section {
                LabeledContent("Accessibility") {
                    HStack {
                        Text(trusted ? "Allowed" : "Not allowed").foregroundStyle(trusted ? .green : .secondary)
                        if !trusted {
                            Button("Allow…") { engine.dock.requestAccess() }
                        }
                    }
                }
            } footer: {
                Text("Optional. Used only to find the Dock so snow can settle on top of it. Hearthlight does not read or control other apps.")
                .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in trusted = AXIsProcessTrusted() }
    }
}

private struct NotYetPane: View {
    let symbol: String
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.ember)
            Text(title).font(.title3.weight(.semibold))
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

extension View {
    /// Multi-line section footers: leading-aligned like the rest of the form.
    func settingsFooter() -> some View {
        multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}
