import SwiftUI

/// The five tabs. Only Groups is built. The others say so when tapped.
struct TabBar: View {
    /// With the home indicator's part.
    let height: CGFloat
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
        .frame(height: height)
        .background(.white)
        .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
    }
}
