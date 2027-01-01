import SwiftUI

/// The five tabs. Only Groups is built. The others say so when tapped.
struct TabBar: View {
    var groups: () -> Void = {}
    @Environment(\.comesLater) private var comesLater

    private static let tabs = [("groups", "Groups"), ("explore", "Explore"), ("camera", "Camera"), ("friends", "Friends"), ("memories", "Memories")]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs, id: \.0) { icon, name in
                let isActive = icon == "groups"
                Button { if isActive { groups() } else { comesLater(name) } } label: {
                    VStack(spacing: 0) {
                        Group {
                            if icon == "camera" {
                                Icon("tab.camera", 22, .white).frame(width: 48, height: 34)
                                    .background(Color.ink, in: .rect(cornerRadius: 12, style: .continuous))
                            } else {
                                Icon("tab.\(icon)", 26, isActive ? .teal : .second)
                            }
                        }
                        .frame(height: 38)
                        Text(name).inter(11, isActive ? 680 : 520, isActive ? .teal : .second, line: 14)
                    }
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name)
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
    }
}

/// The white bar at the foot of the screen, which holds the tabs, or the days of a week.
struct BottomBar<Content: View>: View {
    /// With the home indicator's part.
    let height: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .top) { content }
            .frame(maxWidth: .infinity)
            .frame(height: height, alignment: .top)
            .background(.white)
            .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
    }
}
