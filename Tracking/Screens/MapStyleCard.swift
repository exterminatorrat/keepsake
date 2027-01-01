import SwiftUI

/// What the map looks like. Grows out of the map button, and the map stays in full view above it.
struct MapStyleCard: View {
    let stage: Stage
    /// Where the map button is.
    let button: CGRect
    let growth: Growth
    let scene: MapScene
    @Binding var look: MapLook
    @Environment(\.dynamicTypeSize) private var type
    @State private var natural: CGFloat = 288

    /// Apple's own label stays above this.
    nonisolated static let usualHeight: CGFloat = 288

    var body: some View {
        let most = (stage.size.height / 2).rounded(), isTall = natural > most
        let height = min(natural, most)
        GrowingCard(
            growth: growth, from: button, to: CGRect(x: 8, y: stage.size.height - 8 - height, width: stage.size.width - 16, height: height),
            radius: 40, fill: scene.isDark ? .night : .white, scales: true, hasList: isTall
        ) { part in
            Icon("map.fold", 22, scene.isDark ? .white : .ink).frame(width: 44, height: 44).opacity(1 - part * 4)
                .allowsHitTesting(false)
        } content: {
            if isTall { ScrollView { inside }.scrollIndicators(.hidden) } else { inside }
        }
        .sensoryFeedback(.selection, trigger: look.style)
    }

    private var inside: some View {
        VStack(spacing: 16) {
            header
            HStack(alignment: .top, spacing: 12) {
                ForEach(MapLook.Style.allCases) { style in choice(style) }
            }
            let layout = type > .xxLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                cell("Traffic", $look.traffic)
                cell("Places", $look.places)
            }
        }
        .padding(16)
        .frame(width: stage.size.width - 16)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0.rounded() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Map style").inter(22, 700, line: 28, tracking: -0.4).accessibilityAddTraits(.isHeader)
                Text(look.style.line).inter(15, 400, .second, line: 20, tracking: -0.17, wraps: true)
                    .id(look.style)
                    .transition(.asymmetric(insertion: .offset(y: 8).combined(with: .opacity).animation(.easeOut(duration: 0.2).delay(0.12)),
                                            removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
            Spacer(minLength: 0)
            CornerButton(icon: "round.close", label: "Close") { growth.close() }
        }
    }

    private func choice(_ style: MapLook.Style) -> some View {
        let isChosen = look.style == style
        return Button { withAnimation(.spring(duration: 0.38, bounce: 0)) { look.style = style } } label: {
            VStack(spacing: 8) {
                picture(style, isChosen: isChosen)
                Text(style.title).inter(15, isChosen ? 600 : 500, isChosen ? .ink : .second, line: 20, tracking: -0.17)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(PicturePress())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(style.title))
        .accessibilityHint(Text(style.line))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    private func picture(_ style: MapLook.Style, isChosen: Bool) -> some View {
        Color.clear.aspectRatio(MapScene.picture.width / MapScene.picture.height, contentMode: .fit)
            .overlay {
                fill(style == .satellite ? scene.pictures.satellite : scene.pictures.standard)
                    .overlay(alignment: .bottomTrailing) {
                        if style == .automatic {
                            fill(scene.pictures.near).frame(width: 43, height: 43).clipShape(.circle).padding(2.5).background(.white, in: .circle).padding(6)
                        }
                    }
                    .clipShape(.rect(cornerRadius: isChosen ? 14 : 20, style: .continuous))
                    .padding(isChosen ? 6 : 0)
            }
            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.teal, lineWidth: 3).opacity(isChosen ? 1 : 0) }
            .overlay(alignment: .topLeading) {
                Icon("check.bold", 14, .white).frame(width: 24, height: 24).background(Color.teal, in: .circle)
                    .padding(2).background(.white, in: .circle)
                    .padding(10)
                    .scaleEffect(isChosen ? 1 : 0.6).opacity(isChosen ? 1 : 0)
            }
    }

    private func fill(_ image: UIImage) -> some View {
        Color.soft.overlay { Image(uiImage: image).resizable().scaledToFill().id(image).transition(.opacity) }.clipped()
    }

    private func cell(_ title: LocalizedStringKey, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).inter(17, 500, line: 22, tracking: -0.19) }
            .toggleStyle(SwitchStyle())
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color(hex: 0xE6E7EC)) }
    }
}

/// A picture that gives way a little, and darkens, under a finger.
private struct PicturePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect)
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.ink.opacity(configuration.isPressed ? 0.16 : 0))
                    .aspectRatio(MapScene.picture.width / MapScene.picture.height, contentMode: .fit)
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
