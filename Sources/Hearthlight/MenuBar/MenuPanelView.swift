import SwiftUI

struct MenuPanelView: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var status: EngineStatus
    var onBrushOff: () -> Void
    var actions: MomentActions
    var onOpenSettings: () -> Void
    var onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)
            Divider().overlay(Theme.hairline)
            VStack(alignment: .leading, spacing: 16) {
                // Only Snow is built so far; a picker with one choice would just be noise.
                if Scene.available.count > 1 { sky }
                snowfall
                moments
                quickToggles
            }
            .padding(16)
            .disabled(!prefs.effectsEnabled)
            .opacity(prefs.effectsEnabled ? 1 : 0.45)
            .animation(Theme.spring, value: prefs.effectsEnabled)
            Divider().overlay(Theme.hairline)
            footer
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .frame(width: 320)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 11) {
            AppMark(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hearthlight")
                    .font(.system(size: 14, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .animation(Theme.quick, value: subtitle)
            }
            Spacer()
            Toggle("Effects", isOn: $prefs.effectsEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Theme.ember)
                .labelsHidden()
                .accessibilityLabel("Desktop effects")
        }
    }

    private var subtitle: String {
        if !prefs.effectsEnabled { return "Effects are off" }
        if prefs.paused { return "Paused" }
        var parts = [prefs.intensityDescription]
        if !status.qualityNote.isEmpty { parts.append(status.qualityNote) }
        return parts.joined(separator: " · ")
    }

    // MARK: Sky

    private var sky: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Sky")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(Scene.allCases) { s in
                    SceneTile(scene: s, selected: prefs.scene == s) {
                        withAnimation(Theme.spring) { prefs.scene = s }
                    }
                }
            }
            if !Scene.allCases.allSatisfy(\.isAvailable) {
                Text("More skies are on the way.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Snowfall

    private var snowfall: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Snowfall")
            ValueSlider(title: "Intensity", value: $prefs.intensity, valueText: prefs.intensityDescription)
            HStack(alignment: .bottom, spacing: 10) {
                ValueSlider(title: "Wind", value: $prefs.wind, valueText: windText)
                Picker("Direction", selection: $prefs.windDirection) {
                    Image(systemName: "arrow.left").tag(WindDirection.left)
                    Image(systemName: "arrow.right").tag(WindDirection.right)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 64)
                .accessibilityLabel("Wind direction")
            }
        }
    }

    private var windText: String {
        switch prefs.wind {
        case ..<0.08: "Still"
        case ..<0.35: "Breeze"
        case ..<0.65: "Gusty"
        default: "Squall"
        }
    }

    // MARK: Moments

    private var moments: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Moments")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                MomentTile(title: prefs.fireplaceLit ? "Fire lit" : "Light fire", symbol: "flame",
                           active: prefs.fireplaceLit) { prefs.fireplaceLit.toggle() }
                MomentTile(title: "Lights", symbol: "lightbulb.2", active: prefs.lightsOn) { prefs.lightsOn.toggle() }
                MomentTile(title: actions.isFrozen() ? "Thaw" : "Freeze", symbol: "snowflake.circle",
                           active: actions.isFrozen(), enabled: prefs.frostEnabled) { actions.toggleFreeze() }
                MomentTile(title: "Plough", symbol: "car.side", active: false,
                           enabled: !actions.ploughBusy()) { actions.sendPlough() }
                MomentTile(title: "Call Santa", symbol: "gift", active: false,
                           enabled: prefs.santaVisits && !actions.santaBusy()) { actions.callSanta() }
                MomentTile(title: "Snowman", symbol: "figure.stand", active: false, enabled: prefs.snowmanEnabled) {
                    actions.buildSnowman()
                }
                .help("Builds a snowman for you. Or hold ⌥ Option and sweep the pointer through snow to roll your own.")
            }
            if prefs.snowmanEnabled {
                Text("Hold ⌥ and sweep through snow to roll a snowball.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Toggles & actions

    private var quickToggles: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    onBrushOff()
                } label: {
                    Label("Brush off snow", systemImage: "wind.snow").labelStyle(.titleAndIcon)
                }
                .buttonStyle(QuietButtonStyle())
                .help("Knock the snow off every window and the Dock")
                Button {
                    withAnimation(Theme.quick) { prefs.paused.toggle() }
                } label: {
                    Label(prefs.paused ? "Resume" : "Pause", systemImage: prefs.paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(QuietButtonStyle(prominent: prefs.paused))
            }
            HStack(spacing: 6) {
                ToggleChip(title: "Window snow", symbol: "macwindow", isOn: $prefs.accumulateOnWindows)
                ToggleChip(title: "Low Power", symbol: "leaf", isOn: $prefs.lowPowerMode)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if prefs.showStats {
                Text(String(format: "%.0f fps · %.2f ms/frame · %d particles · %d windows",
                            status.fps, status.frameCostMs, status.particles, status.windowsTracked))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
            }
            HStack(spacing: 2) {
                FooterButton(title: "Settings…", shortcut: "⌘,", action: onOpenSettings)
                Spacer()
                FooterButton(title: "Quit Hearthlight", shortcut: "⌘Q", action: onQuit)
            }
        }
    }
}

struct MomentActions {
    var toggleFreeze: () -> Void
    var isFrozen: () -> Bool
    var sendPlough: () -> Void
    var ploughBusy: () -> Bool
    var callSanta: () -> Void
    var santaBusy: () -> Bool
    var buildSnowman: () -> Void
}

private struct MomentTile: View {
    let title: String
    let symbol: String
    let active: Bool
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: { withAnimation(Theme.spring) { action() } }) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .foregroundStyle(active ? Theme.ember : .primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? Theme.emberSoft : (hover ? Theme.tileHover : Theme.tile))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hover = $0 }
        .animation(Theme.quick, value: hover)
        .accessibilityLabel(title)
    }
}

private struct SceneTile: View {
    let scene: Scene
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: scene.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .frame(height: 18)
                Text(scene.title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .foregroundStyle(selected ? Theme.ember : .primary)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Theme.emberSoft : (hover && scene.isAvailable ? Theme.tileHover : Theme.tile))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Theme.ember.opacity(0.55) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!scene.isAvailable)
        .opacity(scene.isAvailable ? 1 : 0.35)
        .onHover { hover = $0 }
        .animation(Theme.quick, value: hover)
        .help(scene.isAvailable ? scene.title : "\(scene.title) — coming soon")
        .accessibilityLabel(scene.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ToggleChip: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool
    @State private var hover = false

    var body: some View {
        Button {
            withAnimation(Theme.quick) { isOn.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                Circle()
                    .fill(isOn ? Theme.ember : Color.primary.opacity(0.18))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(isOn ? .primary : .secondary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hover ? Theme.tileHover : Theme.tile)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.quick, value: hover)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private struct FooterButton: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12))
                Text(shortcut).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hover ? Theme.tileHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
