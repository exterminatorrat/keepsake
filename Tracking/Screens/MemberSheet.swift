import SwiftUI

/// One person over the map, at three heights: 0 is a card, 1 is halfway, 2 fills the screen.
struct MemberSheet: View {
    struct Page: Identifiable {
        let id: Int
        let person: Person
        let presence: Presence
    }

    let progress: CGFloat
    let pagePosition: CGFloat
    let current: Page
    let pages: [Page]
    let stage: Stage
    let activities: Activities
    let group: SharingGroup.ID
    let now: Date
    let reportScrollTop: (Int, Bool) -> Void
    let toggle: () -> Void
    let openDay: (Person) -> Void
    let open: (ActivityItem) -> Void
    let directions: () -> Void
    let back: () -> Void
    let page: (Int) -> Void
    let pan: SheetPan
    @Environment(\.comesLater) private var comesLater
    @Environment(\.dynamicTypeSize) private var textSize
    @AccessibilityFocusState(for: .voiceOver) private var focusedMember: Int?

    /// A value at each of the three heights.
    private func at(_ card: CGFloat, _ middle: CGFloat, _ detail: CGFloat) -> CGFloat {
        progress < 1 ? mix(card, middle, progress) : mix(middle, detail, progress - 1)
    }

    private var top: CGFloat { at(stage.memberCard, stage.memberMiddle, stage.memberDetail) }
    private var left: CGFloat { MapStyleTokens.cardInset }
    private var width: CGFloat { stage.size.width - left * 2 }
    private var stride: CGFloat { Self.stride(stage) }

    static func stride(_ stage: Stage) -> CGFloat {
        stage.size.width - MapStyleTokens.cardInset * 2 + MapStyleTokens.pageGutter
    }

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        let _ = DemoCameraTrace.evaluated(.memberSheet)
        #endif
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(pages) { item in
                    let active = item.id == current.id
                    sheet(item, active: active)
                        .offset(x: left + (CGFloat(item.id) - pagePosition) * stride)
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                }
            }
            .frame(width: stage.size.width, height: max(0, stage.memberBar - top), alignment: .topLeading)
            .contentShape(.rect)
            .gesture(pan)
            .offset(y: top)
            bar.offset(y: stage.memberBar)
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
        .onChange(of: current.id) { old, next in
            if focusedMember == old { focusedMember = next }
        }
    }

    private var shape: UnevenRoundedRectangle {
        let radius = at(MapStyleTokens.cardRadius, MapStyleTokens.expandedRadius, MapStyleTokens.expandedRadius)
        return UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
    }

    private func sheet(_ item: Page, active: Bool) -> some View {
        let open = max(0, progress - 1)
        let person = item.person
        return ScrollView {
            VStack(spacing: 0) {
                if textSize.isAccessibilitySize {
                    accessibleHead(item, active: active)
                } else {
                    MemberHead(person: person, presence: item.presence, at: at,
                               title: title(item, active: active, accessible: false),
                               message: { comesLater("Messages") }, openDay: { openDay(person) })
                        .frame(height: at(222, 256, 275), alignment: .top)
                }
                days(person)
                    .padding(.horizontal, at(0, 6, 16))
                    .opacity(at(0, 0.84, 1))
                    .accessibilityHidden(progress < 1)
                Color.clear.frame(height: stage.size.height - stage.memberBar + 24)
            }
        }
        .scrollDisabled(progress < 2)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { reportScrollTop(item.id, $1) }
        .frame(width: width, height: max(1, stage.size.height - top))
        .clipShape(shape)
        .background {
            shape.fill(MapStyleTokens.cardSurface).overlay(shape.fill(MapStyleTokens.sheetSurface).opacity(min(1, progress)))
                .background(alignment: .top) { Hump().fill(MapStyleTokens.sheetSurface).frame(width: 116, height: 44).offset(y: -37).opacity(open) }
                .shade(0x1E2133, 0.1, y: -2, blur: 21)
        }
        .overlay(alignment: .top) {
            Button(action: toggle) {
                ZStack(alignment: .top) {
                    Capsule().fill(Color.grabber).frame(width: at(31, 36, 36), height: 4)
                        .padding(.top, at(8, 10, 10)).opacity(1 - open)
                    Pin(person: person, style: .memberSelected, isLive: person.isLive(now: now), glows: false)
                        .offset(y: -33).opacity(open)
                }
                .frame(width: 90, height: 44, alignment: .top)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(progress < 2 ? "Show the day" : "Show the map")
        }
        .accessibilityElement(children: .contain)
    }

    private func accessibleHead(_ item: Page, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            title(item, active: active, accessible: true)
            Text(item.presence.title).mapType(.row)
            if !item.presence.second.isEmpty { Text(item.presence.second).mapType(.detail) }
            if !item.presence.third.isEmpty { Text(item.presence.third).mapType(.detail) }
            if let percent = item.person.batteryPercent, item.presence.tag == nil { Battery(percent: percent) }
            Button("Message") { comesLater("Messages") }
            Button("View day") { openDay(item.person) }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 44)
        .padding(.bottom, 16)
    }

    private func title(_ item: Page, active: Bool, accessible: Bool) -> some View {
        Group {
            if accessible { Text(item.person.name).mapType(.heading) }
            else {
                Text(item.person.name).inter(at(MapStyleTokens.memberTitleCompact, MapStyleTokens.memberTitleExpanded,
                                                MapStyleTokens.memberTitleExpanded), MapStyleTokens.memberTitleWeight)
            }
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(active ? "member-name" : "")
        .accessibilityHidden(!active)
        .accessibilityFocused($focusedMember, equals: item.id)
        .accessibilityActions {
            if active, pages.count > 1 {
                Button("Next member") { page(1) }
                Button("Previous member") { page(-1) }
            }
        }
    }

    @ViewBuilder private func days(_ person: Person) -> some View {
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
        let live = current.presence.tag == nil && current.person.position != nil
        return VStack(spacing: 0) {
            // The list fades out before the buttons.
            LinearGradient(colors: [MapStyleTokens.sheetSurface.opacity(0), MapStyleTokens.sheetSurface], startPoint: .top, endPoint: .bottom)
                .frame(height: 24).opacity(min(1, progress))
                .allowsHitTesting(false)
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
            .background(LinearGradient(stops: [.init(color: MapStyleTokens.sheetSurface.opacity(live ? mix(0.91, 1, min(1, progress)) : 0), location: 0),
                                               .init(color: MapStyleTokens.sheetSurface.opacity(live ? 1 : min(1, progress)), location: 0.4)],
                                       startPoint: .top, endPoint: .bottom))
        }
        .offset(y: -24)
        .accessibilityIdentifier("member-actions")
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
private struct MemberHead<Title: View>: View {
    let person: Person
    let presence: Presence
    let at: (CGFloat, CGFloat, CGFloat) -> CGFloat
    let title: Title
    let message: () -> Void
    let openDay: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            HStack(spacing: 10) {
                title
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
                Color(hex: 0xE9E9F0).frame(width: 1)
                action("calendar", 22, "View day", 12.5, 9, openDay)
            }
            .frame(height: 52)
            .overlay(alignment: .top) { Color(hex: 0xE9E9F0).frame(height: 1) }
            .overlay(alignment: .bottom) { Color(hex: 0xE9E9F0).frame(height: 1) }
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
