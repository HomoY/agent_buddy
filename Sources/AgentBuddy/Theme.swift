import AppKit
import SwiftUI

/// Agent Buddy's look, after Typeless (as Prompt Board's is), a little softer: a
/// warm light-grey page with off-white cards on it (warm greys in dark mode),
/// warm charcoal text in four strengths, translucent grey fills, hairline
/// borders, charcoal pill buttons, one blue accent, and a soft, layered shadow
/// under what floats. Nothing pure white or pure black, to be easy on the eyes.
enum Theme {
    // MARK: Colours

    /// Light, then dark.
    static func color(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: dynamic(light, dark))
    }

    static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
    }

    /// Behind everything: the panel, a window's frame.
    static let pageColor = dynamic(rgb(234, 232, 229), rgb(23, 22, 22))
    static let page = Color(nsColor: pageColor)
    /// What sits on the page: a card, the history, the message box.
    static let cardColor = dynamic(rgb(247, 246, 244), rgb(36, 33, 33))
    static let card = Color(nsColor: cardColor)
    /// A layer above a card: a menu, a popup.
    static let raised = color(rgb(250, 249, 247), rgb(60, 59, 59))
    /// A surface inside a card: an answer's box.
    static let inset = color(rgb(234, 232, 229, 0.7), rgb(255, 255, 255, 0.05))

    static let text = color(rgb(42, 40, 38), rgb(242, 241, 240))
    static let text2 = color(rgb(42, 40, 38, 0.76), rgb(242, 241, 240, 0.75))
    static let text3 = color(rgb(42, 40, 38, 0.58), rgb(242, 241, 240, 0.55))
    static let text4 = color(rgb(42, 40, 38, 0.38), rgb(242, 241, 240, 0.35))

    /// The charcoal pill (off-white in dark mode), and what's written on it.
    static let action = color(rgb(52, 49, 46), rgb(242, 241, 240))
    static let actionHover = color(rgb(76, 72, 69), rgb(227, 226, 226))
    static let onAction = color(rgb(244, 242, 239), rgb(17, 17, 17))

    /// Translucent greys: a quiet button, something hovered, something chosen.
    static let fill = color(rgb(119, 119, 119, 0.10), rgb(119, 119, 119, 0.35))
    static let fillHover = color(rgb(119, 119, 119, 0.07), rgb(242, 241, 240, 0.08))
    static let fillSelected = color(rgb(119, 119, 119, 0.15), rgb(242, 241, 240, 0.14))

    static let border = color(rgb(119, 119, 119, 0.18), rgb(242, 241, 240, 0.10))
    static let borderStrong = color(rgb(119, 119, 119, 0.32), rgb(242, 241, 240, 0.22))

    static let accentColor = dynamic(rgb(31, 93, 242), rgb(79, 123, 255))
    static let accent = Color(nsColor: accentColor)
    static let accentSoft = color(rgb(52, 107, 255, 0.10), rgb(52, 107, 255, 0.22))
    static let success = color(rgb(0, 135, 112), rgb(0, 168, 140))
    static let warning = color(rgb(217, 119, 6), rgb(245, 158, 11))
    static let danger = color(rgb(214, 48, 49), rgb(255, 99, 99))

    // MARK: Shapes

    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
}

extension View {
    /// Floating, as Typeless's bar does: two soft shadows.
    func floatingShadow(_ lifted: Bool = false) -> some View {
        self
            .shadow(color: Color(white: 0.067, opacity: lifted ? 0.16 : 0.10), radius: lifted ? 16 : 10, x: 0, y: lifted ? 10 : 7)
            .shadow(color: Color(white: 0.067, opacity: 0.04), radius: 3, x: 0, y: 2)
    }

    /// A card on the page, with its hairline edge.
    func card(radius: CGFloat = Theme.medium, fill: Color = Theme.card) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// The black pill: what a place does first (Jump to, Done).
struct PrimaryButton: ButtonStyle {
    var small = false
    /// In this colour instead of the usual charcoal (red, for the occupied notice).
    var tint: Color?
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovered in
            configuration.label
                .uiFont(small ? 11.5 : 12.5, weight: .medium)
                .foregroundStyle(tint == nil ? Theme.onAction : .white)
                .padding(.horizontal, small ? 10 : 13)
                .frame(minHeight: small ? 24 : 28)
                .background(Capsule().fill(fill(hovered || configuration.isPressed)))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Capsule())
        }
    }

    private func fill(_ hovered: Bool) -> Color {
        let lit = enabled && hovered
        if let tint {
            return lit ? tint.opacity(0.82) : tint
        }
        return lit ? Theme.actionHover : Theme.action
    }
}

/// A quiet pill: grey, darker when hovered; `on`, tinted blue.
struct QuietButton: ButtonStyle {
    var on = false
    var small = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovered in
            configuration.label
                .uiFont(small ? 11.5 : 12.5, weight: .medium)
                .foregroundStyle(on ? Theme.accent : Theme.text)
                .padding(.horizontal, small ? 10 : 12)
                .frame(minHeight: small ? 24 : 28)
                .background(Capsule().fill(on ? Theme.accentSoft : enabled && (hovered || configuration.isPressed) ? Theme.fillSelected : Theme.fill))
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Capsule())
        }
    }
}

/// An icon alone, grey until hovered.
struct IconButton: ButtonStyle {
    var size: CGFloat = 26
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovered in
            configuration.label
                .uiFont(12.5, weight: .medium)
                .foregroundStyle(enabled && hovered ? Theme.text : Theme.text3)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: Theme.small, style: .continuous)
                    .fill(enabled && (hovered || configuration.isPressed) ? Theme.fillSelected : Color.clear))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
    }
}

/// Whether the mouse is over it, for the hover looks.
struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovered = false

    var body: some View {
        content(hovered)
            .onHover { hovered = $0 }
    }
}

/// Two or three choices in a pill, the chosen one raised (Typeless's tabs).
struct PillPicker<Value: Hashable>: View {
    let choices: [(Value, String)]
    @Binding var selection: Value
    /// Each as wide as the others, across the row.
    var stretch = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.0) { value, name in
                Button {
                    selection = value
                } label: {
                    Text(name)
                        .uiFont(12, weight: selection == value ? .semibold : .medium)
                        .foregroundStyle(selection == value ? Theme.text : Theme.text3)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: stretch ? .infinity : nil, minHeight: 24)
                        .background(Capsule().fill(selection == value ? Theme.raised : Color.clear))
                        .shadow(color: selection == value ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 1)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.fill))
    }
}

/// A pill-shaped search field with its magnifier.
struct SearchPill: View {
    @Binding var text: String
    var prompt = "Search"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .uiFont(11, weight: .medium)
                .foregroundStyle(Theme.text3)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .uiFont(12.5)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.text4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Capsule().fill(Theme.fill))
    }
}
