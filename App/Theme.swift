import SwiftUI

// Shipkey's look: near-black, one green, monospace where a value is shown.
enum Theme {
    static let background = Color(red: 0.039, green: 0.039, blue: 0.039)
    static let surface = Color(red: 0.082, green: 0.082, blue: 0.086)
    static let raised = Color.white.opacity(0.07)       // what sits on a surface: fields, chips, icon tiles
    static let line = Color.white.opacity(0.08)
    static let green = Color(red: 0, green: 1, blue: 0.255)
    static let cyan = Color(red: 0, green: 0.83, blue: 1)
    static let warn = Color(red: 1, green: 0.78, blue: 0.3)
    static let danger = Color(red: 1, green: 0.42, blue: 0.42)
    static let text = Color.white.opacity(0.92)
    static let muted = Color.white.opacity(0.55)

    // One scale for every screen.
    static let margin: CGFloat = 16         // screen edge, and the inside of a card
    static let gap: CGFloat = 12            // between cards
    static let cardRadius: CGFloat = 20
    static let controlRadius: CGFloat = 14  // buttons and fields
}

struct PrimaryButtonStyle: ButtonStyle {
    var color = Theme.green
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.black.opacity(enabled ? 1 : 0.6))
            .background(color.opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.3), in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct QuietButtonStyle: ButtonStyle {
    var color = Theme.text
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(color.opacity(enabled ? 1 : 0.4))
            .background(Theme.surface.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).stroke(Theme.line))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// A small action inside a row: Pair, Revoke, Remove.
struct PillButtonStyle: ButtonStyle {
    var color = Theme.green
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(color.opacity(enabled ? 1 : 0.4))
            .background(color.opacity(configuration.isPressed ? 0.24 : 0.13), in: Capsule())
            .contentShape(Capsule())
    }
}

// A whole row that is a button: it dims while it is pressed.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}
