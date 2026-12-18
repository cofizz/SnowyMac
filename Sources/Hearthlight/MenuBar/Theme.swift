import SwiftUI

/// Hearthlight's visual language: native materials and typography, one warm ember accent,
/// quiet secondary surfaces, 8-pt spacing grid.
enum Theme {
    static let ember = Color(red: 0.89, green: 0.50, blue: 0.24)
    static let emberSoft = Color(red: 0.89, green: 0.50, blue: 0.24).opacity(0.14)
    static let tile = Color.primary.opacity(0.055)
    static let tileHover = Color.primary.opacity(0.09)
    static let hairline = Color.primary.opacity(0.08)

    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let quick = Animation.easeOut(duration: 0.16)
}

/// The app mark: an ember-coloured rounded square holding a snowflake over a hearth arch.
struct AppMark: View {
    var size: CGFloat = 30
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Theme.ember)
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            Image(systemName: "snowflake")
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.ember.opacity(0.35), radius: 3, y: 1)
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

/// Compact slider row: label left, live value right, slider below.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var valueText: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(Theme.quick, value: valueText)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
                .tint(Theme.ember)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
    }
}

/// Hover-aware button style for quiet secondary actions.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        QuietButton(configuration: configuration, prominent: prominent)
    }
    private struct QuietButton: View {
        let configuration: ButtonStyle.Configuration
        let prominent: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .frame(maxWidth: .infinity)
                .foregroundStyle(prominent ? Theme.ember : .primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(prominent ? Theme.emberSoft : (hover ? Theme.tileHover : Theme.tile))
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(Theme.quick, value: configuration.isPressed)
                .animation(Theme.quick, value: hover)
                .onHover { hover = $0 }
        }
    }
}
