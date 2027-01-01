import SwiftUI

/// One person in the panel: who and where they are first, then their day.
struct MemberSheet: View {
    let stage: Stage
    let person: Person
    let presence: Presence
    let activities: Activities
    let group: SharingGroup.ID
    let now: Date
    let openDay: () -> Void
    let open: (ActivityItem) -> Void
    var showsDay = true
    @Environment(\.comesLater) private var comesLater

    func showing(day: Bool) -> MemberSheet {
        var sheet = self
        sheet.showsDay = day
        return sheet
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                MemberHead(person: person, presence: presence, message: { comesLater("Messages") }, openDay: openDay)
                if showsDay { days.padding(.horizontal, 16).padding(.top, 24) }
                Color.clear.frame(height: stage.size.height - stage.memberBar + 24)
            }
        }
        .scrollIndicators(.hidden)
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
}

/// The people on either side wait beside the one in view, and follow a finger that moves sideways.
/// They and the day come once the panel and the map have stopped. Nobody sees either of them before that.
struct PersonPager: View {
    let turn: PageTurn
    let width: CGFloat
    let current: MemberSheet
    let before: Person?
    let after: Person?
    let presence: (Person) -> Presence
    @State private var isSettled = false

    var body: some View {
        ZStack(alignment: .top) {
            current.showing(day: isSettled)
            if isSettled {
                beside(before, -width)
                beside(after, width)
            }
        }
        .frame(width: width)
        .modifier(Turning(turn: turn))
        .task {
            try? await Task.sleep(for: .milliseconds(550))
            isSettled = true
        }
    }

    @ViewBuilder private func beside(_ other: Person?, _ x: CGFloat) -> some View {
        if let other {
            MemberHead(person: other, presence: presence(other), message: {}, openDay: {}).frame(width: width).offset(x: x).accessibilityHidden(true)
        }
    }

    /// The only part that is drawn again while a finger moves.
    private struct Turning: ViewModifier {
        let turn: PageTurn
        func body(content: Content) -> some View { content.offset(x: turn.x) }
    }
}

/// How far the people in the panel have moved sideways.
@Observable @MainActor
final class PageTurn { var x: CGFloat = 0 }

/// What you can do about someone, in the tabs' place under the panel.
struct MemberBar: View {
    let stage: Stage
    let isLive: Bool
    let directions: () -> Void
    let back: () -> Void
    @Environment(\.comesLater) private var comesLater

    var body: some View {
        VStack(spacing: 0) {
            // The list fades out before the buttons.
            LinearGradient(colors: [Color(hex: 0xF7F7F9, 0), Color(hex: 0xF7F7F9)], startPoint: .top, endPoint: .bottom).frame(height: 24).allowsHitTesting(false)
            Group {
                if isLive {
                    HStack(spacing: 14) {
                        barButton("directions", "Directions", action: directions)
                        barButton("phone", "Call") { comesLater("Calls") }
                    }
                } else {
                    Button(action: back) {
                        Text("Back to map").inter(14, 700, Color(hex: 0x172132)).frame(maxWidth: .infinity).frame(height: 46)
                            .card(23, border: Color(hex: 0xE1E6E9))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
            .frame(height: stage.size.height - stage.memberBar, alignment: .top)
            .background(Color(hex: 0xF7F7F9))
        }
        .offset(y: stage.memberBar - 24)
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

/// Name, battery, where they are and the two actions.
private struct MemberHead: View {
    let person: Person
    let presence: Presence
    let message: () -> Void
    let openDay: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            HStack(spacing: 10) {
                Text(person.name).inter(28, 760)
                if presence.tag == nil, person.position != nil {
                    Circle().fill(Color(hex: 0x429F69)).frame(width: 10, height: 10).accessibilityHidden(true)
                }
            }
            .frame(height: 40)
            .offset(y: 26)
            if let battery = person.batteryPercent, presence.tag == nil {
                Battery(percent: battery)
                    .frame(width: 84, height: 34)
                    .card(15, fill: Color(hex: 0xFBFBFD), border: Color(hex: 0xEDEDF1))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: 29)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(presence.title).inter(17.8, 730)
                Text(presence.second).inter(15.1, 520, .quiet)
                Text(presence.third).inter(15.1, 520, .quiet)
            }
            .padding(.trailing, presence.isHome ? 112 : presence.tag == nil ? 0 : 100)
            .offset(y: 80)
            if presence.isHome {
                Image("HomeHouse").resizable().scaledToFit()
                    .frame(width: 102, height: 68)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: 82)
                    .accessibilityHidden(true)
            }
            if let tag = presence.tag {
                let isPaused = tag == .paused
                Text(isPaused ? "Paused" : "Last known").inter(12, 700, Color(hex: isPaused ? 0x465264 : 0x75481A))
                    .frame(width: 91, height: 29)
                    .background(Color(hex: isPaused ? 0xE9EDF0 : 0xF7EDDC), in: .rect(cornerRadius: 15, style: .circular))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: 84)
            }
            HStack(spacing: 0) {
                action("chat", 20, "Message", message)
                Color(hex: 0xE9E9F0).frame(width: 1)
                action("calendar", 22, "View day", openDay)
            }
            .frame(height: 52)
            .overlay(alignment: .top) { Color(hex: 0xE9E9F0).frame(height: 1) }
            .overlay(alignment: .bottom) { Color(hex: 0xE9E9F0).frame(height: 1) }
            .offset(y: 166)
        }
        .padding(.horizontal, 24)
        .frame(height: 218)
        .accessibilityElement(children: .contain)
    }

    private func action(_ icon: String, _ iconSize: CGFloat, _ name: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Icon(icon, iconSize)
                Text(name).inter(13, 670)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(PressStyle())
    }
}
