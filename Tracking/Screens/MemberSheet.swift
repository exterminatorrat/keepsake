import SwiftUI

/// One person over the map, at three heights: 0 is a card, 1 is halfway, 2 fills the screen.
struct MemberSheet: View {
    let progress: CGFloat
    /// How far the cards have moved sideways.
    let slide: CGFloat
    let stage: Stage
    let person: Person
    let presence: Presence
    let before: (Person, Presence)?
    let after: (Person, Presence)?
    let isLive: Bool
    let activities: Activities
    let group: SharingGroup.ID
    let now: Date
    @Binding var atStart: Bool
    let toggle: () -> Void
    let openDay: () -> Void
    let open: (ActivityItem) -> Void
    let directions: () -> Void
    let back: () -> Void
    @Environment(\.comesLater) private var comesLater

    /// A value at each of the three heights.
    private func at(_ card: CGFloat, _ middle: CGFloat, _ detail: CGFloat) -> CGFloat {
        progress < 1 ? mix(card, middle, progress) : mix(middle, detail, progress - 1)
    }

    private var top: CGFloat { at(stage.memberCard, stage.memberMiddle, stage.memberDetail) }
    private var left: CGFloat { at(25, 10, 0) * stage.wide }
    private var width: CGFloat { stage.size.width - left * 2 + at(-1, 0, 0) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let before { neighbour(before, step: -1) }
            if let after { neighbour(after, step: 1) }
            sheet.offset(x: left + slide, y: top)
            bar.offset(y: stage.memberBar)
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
    }

    private func neighbour(_ other: (Person, Presence), step: CGFloat) -> some View {
        let shift = step * (step < 0 ? 358 : 359) * stage.wide + slide
        // It rises to the middle card's place as it takes over.
        let near = max(0, 1 - abs(shift) / (359 * stage.wide))
        return MemberHead(person: other.0, presence: other.1, at: { card, _, _ in card }, edge: 0, lines: near, message: {}, openDay: {})
            .frame(width: width, height: 346, alignment: .top)
            .background(Color(hex: 0xFBFBFD), in: .rect(cornerRadius: 28, style: .circular))
            .offset(x: left + shift, y: stage.memberCard + 16 * (1 - near) + progress * 340)
            .opacity(1 - progress)
            .accessibilityHidden(true)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: at(28, 30, 30), topTrailingRadius: at(28, 30, 30), style: .circular)
    }

    private var sheet: some View {
        let open = max(0, progress - 1)
        return ScrollView {
            VStack(spacing: 0) {
                MemberHead(person: person, presence: presence, at: at, edge: left, message: { comesLater("Messages") }, openDay: openDay)
                    .frame(height: at(222, 256, 275), alignment: .top)
                days
                    .padding(.horizontal, at(0, 6, 16))
                    .opacity(at(0, 0.84, 1))
                Color.clear.frame(height: stage.size.height - stage.memberBar + 24)
            }
        }
        .scrollDisabled(progress < 2)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { atStart = $1 }
        .frame(width: width, height: stage.size.height - top)
        .clipShape(shape)
        .background {
            shape.fill(Color(hex: 0xFCFCFE)).overlay(shape.fill(Color(hex: 0xF6F6F8)).opacity(min(1, progress)))
                .background(alignment: .top) { Hump().fill(Color(hex: 0xF6F6F8)).frame(width: 116, height: 44).offset(y: -37).opacity(open) }
                .shade(0x1E2133, 0.1, y: -2, blur: 21)
        }
        .overlay(alignment: .top) {
            Button(action: toggle) {
                Capsule().fill(Color.grabber).frame(width: at(31, 36, 36), height: 4).padding(.top, at(8, 10, 10))
                    .frame(width: 90, height: 24, alignment: .top)
            }
            .buttonStyle(PressStyle())
            .opacity(1 - open)
            .accessibilityLabel(progress < 2 ? "Show the day" : "Show the map")
        }
        .overlay(alignment: .top) {
            Pin(person: person, style: .memberSelected, isLive: isLive, glows: false).offset(y: -33).opacity(open > 0.98 ? 1 : 0).allowsHitTesting(false)
        }
    }

    @ViewBuilder private var days: some View {
        switch activities.day(person, in: group, on: now) {
        case .loading: ProgressView().frame(height: 120)
        case .failed:
            LoadBlock(what: "this day") { Task { await activities.load(person, in: group, on: now) } }.padding(.top, 20)
        case .notShared:
            EmptyBlock(title: "History isn’t shared", text: "\(person.name) hasn’t shared activity with this group.").padding(.top, 40)
        case .ready(let items):
            // Newest first. The arrival is already in the words above.
            let cards = items.reversed().filter { if case .arrived = $0.kind { false } else if case .left = $0.kind { false } else { true } }
            if cards.isEmpty {
                EmptyBlock(title: "No activity today", text: "There are no shared visits or journeys for this day.").padding(.top, 40)
            }
            LazyVStack(spacing: 13) {
                ForEach(cards) { item in
                    ActivityCard(item: item, roads: activities.roads, showsPerson: false) { open(item) }
                }
            }
        }
    }

    private var bar: some View {
        let live = presence.tag == nil && person.position != nil
        return VStack(spacing: 0) {
            // The list fades out before the buttons.
            LinearGradient(colors: [Color(hex: 0xF6F6F8, 0), Color(hex: 0xF6F6F8)], startPoint: .top, endPoint: .bottom)
                .frame(height: 24).opacity(min(1, progress))
            Group {
                if live {
                    HStack(spacing: 14) {
                        barButton("directions", "Directions", action: directions)
                        barButton("phone", "Call") { comesLater("Calls") }
                    }
                    .padding(.top, 9)
                } else {
                    Button(action: back) {
                        Text("Back to map").inter(14, 700, Color(hex: 0x172132)).frame(maxWidth: .infinity).frame(height: 46)
                            .card(23, border: Color(hex: 0xE1E6E9))
                    }
                    .buttonStyle(PressStyle())
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, 26 * stage.wide)
            .frame(maxWidth: .infinity)
            .frame(height: stage.size.height - stage.memberBar, alignment: .top)
            .background(LinearGradient(stops: [.init(color: Color(hex: 0xF6F6F8, live ? mix(0.91, 1, min(1, progress)) : 0), location: 0),
                                               .init(color: Color(hex: 0xF6F6F8, live ? 1 : progress), location: 0.4)],
                                       startPoint: .top, endPoint: .bottom))
        }
        .offset(y: -24)
    }

    private func barButton(_ icon: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Icon(icon, 20)
                Text(name).inter(13, 670)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .card(22, border: Color(hex: 0xEDEDF2))
        }
        .buttonStyle(PressStyle())
    }
}

/// Name, battery, where they are and the two actions. Every part has a place at each height of the sheet.
private struct MemberHead: View {
    let person: Person
    let presence: Presence
    let at: (CGFloat, CGFloat, CGFloat) -> CGFloat
    /// The sheet's own left edge, since the actions stay put while the sheet widens.
    let edge: CGFloat
    /// A neighbour's lines appear as it takes over.
    var lines: CGFloat = 1
    let message: () -> Void
    let openDay: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            HStack(spacing: 10) {
                Text(person.name).inter(at(25, 32, 32), 760)
                if presence.tag == nil, person.position != nil {
                    Circle().fill(Color(hex: 0x429F69)).frame(width: 10, height: 10).accessibilityHidden(true)
                }
            }
            .frame(height: 40)
            .offset(x: at(26, 14, 23), y: at(20, 24, 42))
            if let battery = person.batteryPercent, presence.tag == nil {
                Battery(percent: battery)
                    .frame(width: at(82, 86, 86), height: 34)
                    .card(15, fill: Color(hex: 0xFBFBFD), border: Color(hex: 0xEDEDF1))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, at(24, 24, 20))
                    .offset(y: at(25, 29, 48))
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(presence.title).inter(17.8, 730)
                Text(presence.second).inter(15.1, 520, .quiet)
                Text(presence.third).inter(15.1, 520, .quiet)
            }
            .offset(x: at(27, 14, 22), y: at(74, 87, 106))
            if presence.isHome {
                Image("HomeHouse").resizable().scaledToFit()
                    .frame(width: at(102, 155, 155), height: at(68, 103, 103))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, at(25, 13, 25))
                    .offset(y: at(78, 74, 93))
                    .accessibilityHidden(true)
            }
            if let tag = presence.tag {
                let isPaused = tag == .paused
                Text(isPaused ? "Paused" : "Last known").inter(12, 700, Color(hex: isPaused ? 0x465264 : 0x75481A))
                    .frame(width: 91, height: 29)
                    .background(Color(hex: isPaused ? 0xE9EDF0 : 0xF7EDDC), in: .rect(cornerRadius: 15, style: .circular))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, at(26, 24, 20))
                    .offset(y: at(82, 95, 114))
            }
            HStack(spacing: 0) {
                action("chat", 20, "Message", 13, 9, message)
                Color(hex: 0xE9E9F0, lines).frame(width: 1)
                action("calendar", 22, "View day", 12.5, 9, openDay)
            }
            .frame(height: 52)
            .overlay(alignment: .top) { Color(hex: 0xE9E9F0, lines).frame(height: 1) }
            .overlay(alignment: .bottom) { Color(hex: 0xE9E9F0, lines).frame(height: 1) }
            .padding(.horizontal, at(0, 15, 25))
            .offset(y: at(170, 189, 208))
        }
        .accessibilityElement(children: .contain)
    }

    private func action(_ icon: String, _ iconSize: CGFloat, _ name: String, _ size: CGFloat, _ gap: CGFloat, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: gap) {
                Icon(icon, iconSize)
                Text(name).inter(size, 670)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(PressStyle())
    }
}

/// The rise in the sheet's edge that holds the picture.
private struct Hump: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 44))
            path.addCurve(to: CGPoint(x: 23, y: 29), control1: CGPoint(x: 14, y: 44), control2: CGPoint(x: 21, y: 38))
            path.addCurve(to: CGPoint(x: 58, y: 0), control1: CGPoint(x: 26, y: 12), control2: CGPoint(x: 39, y: 0))
            path.addCurve(to: CGPoint(x: 93, y: 29), control1: CGPoint(x: 77, y: 0), control2: CGPoint(x: 90, y: 12))
            path.addCurve(to: CGPoint(x: 116, y: 44), control1: CGPoint(x: 95, y: 38), control2: CGPoint(x: 102, y: 44))
            path.closeSubpath()
        }
    }
}
