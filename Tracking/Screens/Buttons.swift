import SwiftUI

/// The app's one kind of button with words: 50 high, in three weights.
struct ActionButton: View {
    enum Kind { case main, second, destructive }

    let title: String
    var icon: String?
    var kind = Kind.main
    let action: () -> Void

    var body: some View {
        let (fill, ink): (Color, Color) = switch kind {
        case .main: (.ink, .white)
        case .second: (.soft, .ink)
        case .destructive: (Color(hex: 0xFBEBEC), .destructive)
        }
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Icon(icon, 20, ink) }
                Text(title).inter(16, 620, ink, line: 20, tracking: -0.2)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(fill, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

/// Buttons side by side, all as wide as each other, or under each other when the reader's text is large.
struct ButtonRow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type > .xxLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }
    }
}

/// Close and plus: a small gray circle in a panel's corner, with room for a finger around it.
struct CornerButton: View {
    /// What the finger gets beyond the circle on each side. Whoever places the circle counts from its edge.
    static let margin: CGFloat = 6
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, 18)
                .frame(width: 32, height: 32)
                .background(Color.soft, in: .circle)
                .padding(Self.margin)
        }
        .buttonStyle(PressStyle())
        .padding(-Self.margin)
        .accessibilityLabel(label)
    }
}

/// The circles that float over the map: white over streets, dark over satellite pictures.
struct MapButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 24
    var isDark = false
    /// On a page instead of the map.
    var ground: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let button = Icon(icon, size, isDark ? .white : .ink).frame(width: 44, height: 44)
            if let ground { button.background(ground, in: .circle) } else { button.background(isDark ? Color.night : .white, in: .circle).floats() }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

extension View {
    /// The one soft shadow of everything that floats over the map.
    func floats() -> some View { shade(0x17172F, 0.12, y: 2, blur: 10) }
}
