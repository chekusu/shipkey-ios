import SwiftUI

// Shipkey's look: near-black, one green, monospace where a value is shown.
enum Theme {
    static let background = Color(red: 0.039, green: 0.039, blue: 0.039)
    static let surface = Color(red: 0.078, green: 0.078, blue: 0.078)
    static let line = Color.white.opacity(0.10)
    static let green = Color(red: 0, green: 1, blue: 0.255)
    static let cyan = Color(red: 0, green: 0.83, blue: 1)
    static let warn = Color(red: 1, green: 0.78, blue: 0.3)
    static let danger = Color(red: 1, green: 0.42, blue: 0.42)
    static let text = Color.white.opacity(0.92)
    static let muted = Color.white.opacity(0.55)
}

struct PrimaryButtonStyle: ButtonStyle {
    var color = Theme.green
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.black)
            .background(color.opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.3), in: RoundedRectangle(cornerRadius: 14))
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
            .background(Theme.surface.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }
}
