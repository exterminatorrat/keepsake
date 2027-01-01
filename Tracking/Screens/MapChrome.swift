import SwiftUI

/// Settings, the group and the bell, over the group's map.
struct HomeTop: View {
    let stage: Stage
    let group: SharingGroup
    let isDark: Bool
    /// The card with all groups grows out of the name, and for as long as it is there it stands in for it.
    let choosing: Growth
    /// While a day is open only the way back is up here.
    var isAway = false
    let settings: () -> Void
    let choose: () -> Void
    @Environment(\.comesLater) private var comesLater

    var body: some View {
        ZStack {
            HStack {
                MapButton(icon: "gear", label: "Settings", isDark: isDark, action: settings)
                Spacer()
                MapButton(icon: "bell", label: "Notifications", isDark: isDark) { comesLater("Notifications") }
            }
            .padding(.horizontal, 16)
            .opacity(choosing.isOpen ? 0 : 1)
            .animation(.easeOut(duration: choosing.isOpen ? 0.08 : 0.2), value: choosing.isOpen)
            Button(action: choose) { GroupName(name: group.name, isDark: isDark).floats() }
                .buttonStyle(PressStyle())
                .opacity(choosing.hidesButton ? 0 : 1)
                .accessibilityLabel("\(group.name), group")
                .accessibilityHint("Double tap to change")
        }
        .frame(maxWidth: .infinity)
        .offset(y: stage.controls)
        .opacity(isAway ? 0 : 1)
        .allowsHitTesting(!isAway)
        .accessibilityHidden(isAway)
    }
}

/// The group you are looking at, as wide as its name needs up to a limit.
struct GroupName: View {
    let name: String
    var isDark = false
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    /// Padding, the room before the arrow, and the arrow.
    private static let around: CGFloat = 20 + 8 + 16 + 16

    static func width(_ name: String, scale: CGFloat) -> CGFloat {
        let scale = min(1.3, max(0.9, scale))
        let text = (name as NSString).size(withAttributes: [.font: Inter.font(17 * scale, 600), .kern: -0.19 * scale]).width
        return min(250, text.rounded(.up) + around)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(name).inter(17, 600, isDark ? .white : .ink, line: 22, tracking: -0.19).frame(maxWidth: .infinity, alignment: .leading)
            Icon("fold", 16, isDark ? .white : .ink)
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(width: Self.width(name, scale: scale), height: Stage.control)
        .background(isDark ? Color.night : .white, in: .capsule)
    }
}

/// The two buttons that ride above the panel's edge: where you are, and what the map looks like.
struct MapButtons: View {
    nonisolated static let gap: CGFloat = 12
    let style: MapLook.Style
    let isDark: Bool
    /// The card for the map's style grows out of the lower button.
    let styling: Growth
    /// Back to the whole day, while one leg of it is chosen. Its place is there for as long as a day is open.
    var whole: (isShown: Bool, go: () -> Void)?
    /// Nil where whoever the map is about never leaves it.
    let locate: (() -> Void)?
    let change: () -> Void

    /// Where the lower button is over a sheet whose upper edge is at `top`.
    static func lower(_ top: CGFloat, width: CGFloat) -> CGRect {
        CGRect(x: width - 16 - Stage.control, y: top - gap - Stage.control, width: Stage.control, height: Stage.control)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: Self.gap) {
            if let locate {
                MapButton(icon: "locate", label: "Show where you are", isDark: isDark, action: locate)
                    .opacity(styling.isOpen ? 0 : 1)
            }
            HStack(spacing: Self.gap) {
                if let whole { wholeDay(whole.isShown, whole.go) }
                MapButton(icon: "map.fold", label: "Map style, \(style.rawValue.capitalized)", size: 22, isDark: isDark, action: change)
                    .opacity(styling.hidesButton ? 0 : 1)
            }
        }
        .padding(.trailing, 16)
        .padding(.bottom, Self.gap)
    }

    private func wholeDay(_ isShown: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text("Whole day").inter(17, 600, isDark ? .white : .ink, line: 22)
                .padding(.horizontal, 14)
                .frame(minWidth: 116, minHeight: Stage.control)
                .background(isDark ? Color.night : .white, in: .capsule)
                .floats()
        }
        .buttonStyle(PressStyle())
        .opacity(isShown && !styling.isOpen ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: isShown)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        .accessibilityIdentifier("whole-day")
    }
}
