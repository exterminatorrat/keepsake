import SwiftUI

/// The five tabs.
struct TabBar: View {
    let chosen: HomeTab
    /// Also for the one that is open already.
    let choose: (HomeTab) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HomeTab.allCases, id: \.self) { tab in
                let isActive = tab == chosen
                Button { choose(tab) } label: {
                    VStack(spacing: 0) {
                        Group {
                            if tab == .camera {
                                Icon("tab.camera", 22, .white).frame(width: 48, height: 34)
                                    .background(Color.ink, in: .rect(cornerRadius: 12, style: .continuous))
                            } else {
                                Icon("tab.\(tab.rawValue)", 26, isActive ? .teal : .second)
                            }
                        }
                        .frame(height: 38)
                        Text(tab.name).inter(11, isActive ? 680 : 520, isActive ? .teal : .second, line: 14)
                    }
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(tab.name)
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
