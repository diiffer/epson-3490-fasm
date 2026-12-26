import SwiftUI

let accent = Color(red: 1, green: 0.89, blue: 0.36)

enum Graphite {
    static let base = Color(white: 0.085)
    static let panel = Color(white: 0.105)
    static let canvas = Color(white: 0.136)
    static let selected = Color(white: 0.21)
    static let line = Color.white.opacity(0.085)
    static let label = Color(red: 0.69, green: 0.68, blue: 0.72)
    static let cyan = Color(red: 0.45, green: 0.85, blue: 0.89)
}

extension View {
    func graphitePanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return background(Graphite.panel).clipShape(shape)
            .overlay(shape.strokeBorder(Graphite.line).allowsHitTesting(false))
    }
}

struct PanelButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).frame(height: 32)
            .foregroundStyle(enabled ? (primary ? accent : .white) : Graphite.label)
            .background(primary && enabled ? Graphite.selected : Graphite.canvas, in: shape)
            .overlay(shape.strokeBorder(Graphite.line))
            .opacity(enabled ? (configuration.isPressed ? 0.62 : 1) : 0.52)
    }
}
