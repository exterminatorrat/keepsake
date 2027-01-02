import SwiftUI

enum HomeTab: String, CaseIterable {
    case groups, explore, camera, friends, memories

    var name: String { rawValue.capitalized }

    /// What the page will be for. Nil for the map, which is there already.
    var promise: String? {
        switch self {
        case .groups: nil
        case .explore: "Photos your friends choose to post will\u{A0}be\u{A0}here."
        case .camera: "Photos you take on a trip will go to the trip’s group, with the place you took them."
        case .friends: "Friends who aren’t in your groups will\u{A0}be\u{A0}here."
        case .memories: "When a trip ends, its days will stay here, with your photos."
        }
    }
}

/// The tabs beside the map. The next one comes up over the last, so the map never shows between them.
struct TabPages: View {
    let tab: HomeTab
    let size: CGSize
    let top: CGFloat
    let you: Likeness
    @State private var seen: Set<HomeTab> = []

    var body: some View {
        ZStack {
            Color.white
            ForEach(HomeTab.allCases.filter { $0 != .groups && ($0 == tab || seen.contains($0)) }, id: \.self) { page in
                let isOn = page == tab
                TabPage(tab: page, size: size, top: top, you: you)
                    .opacity(isOn ? 1 : 0)
                    .animation(isOn ? .easeOut(duration: 0.2) : .linear(duration: 0.01).delay(0.2), value: isOn)
                    .zIndex(isOn ? 1 : 0)
                    .allowsHitTesting(isOn)
                    .accessibilityHidden(!isOn)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: tab, initial: true) { seen.insert(tab) }
    }
}

/// A tab that isn't built yet: what it will be for, and a picture of it that stands on the tab bar.
struct TabPage: View {
    let tab: HomeTab
    /// As much as the tab bar leaves.
    let size: CGSize
    /// The screen's edge above which nothing may stand.
    let top: CGFloat
    /// Yours, for the page about friends.
    let you: Likeness
    @State private var words: CGFloat = 0

    var body: some View {
        let free = size.height - words - 24, whole = TabPicture.height(tab)
        // Never so small that it says nothing. Then the page scrolls.
        let scale = max(0.6, min(size.width / 402, free / whole))
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tab.name).inter(28, 700, line: 34, tracking: -0.56, wraps: true).environment(\.largestText, 1.5).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Coming later").inter(17, 600, line: 24, wraps: true)
                        Text(tab.promise ?? "").inter(17, 400, .second, line: 24, wraps: true)
                    }
                }
                .environment(\.largestText, 2.2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, top + 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { words = $0 }
                Spacer(minLength: 24)
                if words > 0 { TabPicture(tab: tab, scale: scale, width: size.width, you: you) }
            }
            .frame(minHeight: size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea()
        .frame(width: size.width, height: size.height)
        .background(.white)
        .accessibilityElement(children: .contain)
    }
}

/// Grounds, prints and faces, all of them drawn. Every number is from a picture 402 wide whose foot is at 791.
private struct TabPicture: View {
    let tab: HomeTab
    let scale: CGFloat
    let width: CGFloat
    let you: Likeness

    private static let foot: CGFloat = 791
    /// From the highest thing in it down to the tab bar.
    static func height(_ tab: HomeTab) -> CGFloat {
        switch tab {
        case .groups: 1
        case .explore: 506
        case .camera: 452
        case .friends: 483
        case .memories: 452
        }
    }

    /// The tip of the picture, which is where its own numbers begin.
    private var top: CGFloat { Self.foot - Self.height(tab) }
    private static let coral = PersonColor.all[2], sand = PersonColor.all[3], lilac = PersonColor.all[4], teal = PersonColor.your

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch tab {
            case .groups: EmptyView()
            case .explore: explore
            case .camera: camera
            case .friends: friends
            case .memories: memories
            }
        }
        .frame(width: width, height: Self.height(tab) * scale, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    // The grounds go on flat on both sides, for a phone that is wider than the picture.

    @ViewBuilder private var explore: some View {
        ground("M-300 490H110C150 490 156 446 190 446H702", Self.lilac)
        print("print.bridge", 122, 150, x: 254, foot: 446)
        face("M", 4, 40, x: 206, foot: 446)
        ground("M-300 604H222C254 604 272 640 306 640H702", Self.sand)
        print("print.dyke", 150, 176, x: 16, foot: 604)
        face("J", 3, 40, x: 181, foot: 604)
        ground("M-300 772H106C138 772 138 752 170 752H702", Self.coral)
        print("print.pier", 150, 206, x: 226, foot: 752)
        face("T", 2, 40, x: 178, foot: 752)
    }

    @ViewBuilder private var camera: some View {
        ground("M-300 700H702", Self.teal)
        print("print.hill", 360, 350, x: 16, foot: 700)
        face("O", 3, 56, x: 190, foot: 700)
        face("L", 1, 56, x: 252, foot: 700)
        face("V", 2, 56, x: 314, foot: 700)
    }

    @ViewBuilder private var friends: some View {
        fill("M-300 700H40C150 700 180 510 232 430C258 390 284 376 312 376C350 376 380 408 408 440H702V791H-300Z", Self.sand.mid)
        figure(.standing, Self.coral, x: 312, foot: 377)
        fill("M-300 600H-6C20 560 50 480 118 480C190 480 226 580 290 630C330 660 370 670 408 676H702V791H-300Z", Self.lilac.mid)
        figure(.cycling, Self.sand, x: 118, foot: 482)
        fill("M-300 700H20C90 700 130 662 170 626C198 600 226 580 258 580C310 580 340 630 408 640H702V791H-300Z", Self.coral.mid)
        figure(.walking, Self.lilac, x: 258, foot: 581)
        ground("M-300 700H702", Self.teal)
        EntryFace(likeness: you, isOpen: false, closed: 1, size: 84 * scale).offset(x: left(16), y: (700 - 84 - top) * scale)
        face("T", 2, 84, x: 111.3, foot: 700)
        face("M", 4, 84, x: 206.7, foot: 700)
        face("J", 3, 84, x: 302, foot: 700)
    }

    @ViewBuilder private var memories: some View {
        fill("M-300 646H116C142 646 128 556 152 556H254C278 556 264 606 286 606H702V791H-300Z", Self.sand.mid)
        line("M-300 646H116M152 556H254M286 606H702", 2.5, Self.sand.ink)
        line("M120 646C142 646 128 556 148 556", 5.5, Self.sand.ink)
        line("M258 556.5C276 558 266 604 282 605.8", 5, Self.sand.ink, [0.1, 8])
        print("print.coast", 94, 96, x: 16, foot: 646)
        print("print.lighthouse", 104, 206, x: 144, foot: 556)
        print("print.street", 94, 120, x: 282, foot: 606)
        time("9:10", under: 68, at: 646)
        time("13:30", under: 201, at: 556)
        time("18:45", under: 334, at: 606)
    }

    // MARK: Pieces

    private func left(_ x: CGFloat) -> CGFloat { width / 2 + (x - 201) * scale }

    private func outline(_ text: String) -> Path {
        Path(outline: text).applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: left(0), ty: -top * scale))
    }

    private func fill(_ text: String, _ color: Color) -> some View { outline(text).fill(color) }

    private func line(_ text: String, _ width: CGFloat, _ color: Color, _ dash: [CGFloat] = []) -> some View {
        outline(text).stroke(color, style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round, dash: dash.map { $0 * scale }))
    }

    /// Filled down to the tab bar, with its line on top.
    @ViewBuilder private func ground(_ text: String, _ color: PersonColor) -> some View {
        fill(text + "V791H-300Z", color.mid)
        line(text, 2.5, color.ink)
    }

    private func print(_ name: String, _ wide: CGFloat, _ high: CGFloat, x: CGFloat, foot: CGFloat) -> some View {
        Image(name).resizable().frame(width: wide * scale, height: high * scale)
            .clipShape(.rect(cornerRadius: 10 * scale, style: .continuous))
            .padding(5 * scale)
            .background(.white, in: .rect(cornerRadius: 14 * scale, style: .continuous))
            .shade(0x17172F, 0.14, y: 2, blur: 6)
            .offset(x: left(x), y: (foot - high - 10 - top) * scale)
    }

    private func face(_ letter: String, _ look: Int, _ size: CGFloat, x: CGFloat, foot: CGFloat) -> some View {
        EntryFace(likeness: Likeness(letter, look: look), isOpen: false, closed: 1, size: size * scale).offset(x: left(x), y: (foot - size - top) * scale)
    }

    /// A friend on top of a hill, in their own color.
    private func figure(_ figure: Figure, _ color: PersonColor, x: CGFloat, foot: CGFloat) -> some View {
        let size = 0.8 * scale
        return FigureView(figure: figure, person: color.ink, ink: .ink).scaleEffect(size, anchor: .topLeading)
            .offset(x: left(x) - figure.size.width / 2 * size, y: (foot - top) * scale - figure.size.height * size)
    }

    private func time(_ text: String, under x: CGFloat, at y: CGFloat) -> some View {
        Text(text).inter(13, 600, line: 18).fixedSize().frame(width: 100).offset(x: left(x) - 50, y: (y + 10 - top) * scale)
    }
}
