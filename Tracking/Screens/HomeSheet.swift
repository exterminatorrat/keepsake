import SwiftUI

/// The group in the panel: its people, its tools and what happened today.
struct HomeSheet: View {
    struct Notice {
        let title: String
        let action: String
        let perform: () -> Void
    }

    /// Everything it is drawn from, apart from the days, which it watches itself.
    struct Key: Equatable {
        private struct Face: Equatable {
            let id: Person.ID
            let name: String
            let look: Int
        }

        private let stage: Stage
        private let group: SharingGroup
        private let faces: [Face]
        /// "Since" and "ago" are given in minutes.
        private let halfMinute: Int
        private let notice: [String]

        init(stage: Stage, group: SharingGroup, members: [Person], now: Date, notice: Notice?) {
            self.stage = stage
            self.group = group
            faces = members.map { Face(id: $0.id, name: $0.name, look: $0.look) }
            halfMinute = Int(now.timeIntervalSinceReferenceDate / 30)
            self.notice = notice.map { [$0.title, $0.action] } ?? []
        }
    }

    let panel: Panel
    let stage: Stage
    let group: SharingGroup
    let members: [Person]
    let activities: Activities
    let now: Date
    let notice: Notice?
    let select: (Person) -> Void
    let open: (Route) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HomeTitle(panel: panel, name: group.name).frame(height: 44)
                people.frame(height: 54).padding(.leading, 24).padding(.top, 12)
                tiles.padding(.horizontal, 16).padding(.top, 14)
                today.frame(height: 18).padding(.leading, 24).padding(.trailing, 25).padding(.top, 18)
                list.padding(.horizontal, 16).padding(.top, 10)
                Color.clear.frame(height: 62 + stage.bottom + 16)
            }
            .padding(.top, 26)
        }
        .scrollIndicators(.hidden)
    }

    private var people: some View {
        HStack(spacing: 8) {
            ForEach(members.prefix(3)) { person in
                Button { select(person) } label: { Avatar(look: person.look, size: 54) }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(person.name)
                    .accessibilityIdentifier("person-\(person.name)")
            }
            if members.count > 3 {
                Button { select(members[3]) } label: {
                    Text("+\(members.count - 3)").inter(16, 550, Color(hex: 0x13635F))
                        .frame(width: 48, height: 48)
                        .background(Color(hex: 0xDDEEEA), in: .circle)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(members.count - 3) more people")
            }
        }
    }

    private var tiles: some View {
        HStack(spacing: 11) {
            Tile(icon: "chat", name: "Chat")
            Tile(icon: "pin", name: "Saved Places")
            Tile(icon: "manage", name: "Manage") { open(.page(group.id == Activities.you ? .start : .manage)) }
        }
    }

    private struct Tile: View {
        let icon: String
        let name: String
        var action: (() -> Void)?
        @Environment(\.comesLater) private var comesLater

        var body: some View {
            Button { if let action { action() } else { comesLater(name) } } label: {
                VStack(spacing: 7) {
                    Icon(icon, 23)
                    Text(name).inter(13, 650)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 66)
                .card(17, fill: .surface, border: Color(hex: 0xECECF1))
            }
            .buttonStyle(PressStyle())
        }
    }

    private var today: some View {
        HStack {
            Text("Today").inter(16, 700, Color(hex: 0x676982))
            Spacer()
            Button { open(.activity) } label: {
                Text("See all").inter(14, 645, .teal).padding(.vertical, 13).padding(.leading, 30)
            }
            .buttonStyle(PressStyle())
            .padding(.vertical, -13)
            .accessibilityLabel("See all activity")
        }
    }

    @ViewBuilder private var list: some View {
        let feed = activities.feed(members, in: group.id, on: now)
        LazyVStack(spacing: 12) {
            if let notice { EventRow(title: notice.title, time: notice.action, height: 62, action: notice.perform) }
            if let items = feed?.cards {
                ForEach(items) { item in
                    if case .arrived = item.kind {
                        EventRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone), height: 62) { open(.item(item)) }
                    } else {
                        ActivityCard(item: item, roads: activities.roads, showsPerson: true) { open(.item(item)) }
                    }
                }
                if items.isEmpty, notice == nil {
                    Text("No activity yet today").inter(14, 500, Color(hex: 0x626C78)).frame(height: 62)
                }
                YesterdayRows(activities: activities, group: group, members: members, now: now, open: open)
            } else {
                ProgressView().frame(height: 62)
            }
        }
    }
}

/// Draws what it holds again only when `key` changes, or something that it watches itself.
struct Kept<Key: Equatable & Sendable, Content: View>: View, Equatable {
    nonisolated let key: Key
    @ViewBuilder let content: () -> Content

    nonisolated static func == (old: Self, new: Self) -> Bool { old.key == new.key }

    var body: some View { content() }
}

/// The group's name, which also opens and closes the panel. Only this is drawn again when the panel changes height.
private struct HomeTitle: View {
    let panel: Panel
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = panel.nearest == .full
        Button { panel.move(to: isOpen ? .middle : .full) } label: {
            HStack {
                Text(name).inter(22, 745)
                Spacer()
                Icon("chevron.up", 20).rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(reduceMotion ? nil : .spring(duration: 0.3), value: isOpen)
            }
            .frame(maxHeight: .infinity)
            .padding(.leading, 24)
            .padding(.trailing, 27)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityIdentifier("panel-title")
        .accessibilityHint(isOpen ? "Shows more of the map" : "Shows today’s activity")
    }
}

/// Yesterday's comings and goings under today's list.
struct YesterdayRows: View {
    let activities: Activities
    let group: SharingGroup
    let members: [Person]
    let now: Date
    var showsAll = true
    let open: (Route) -> Void

    var body: some View {
        let date = MapHome.day(-1, now, members[0])
        let items = activities.feed(members, in: group.id, on: date)?.highlights ?? []
        if !items.isEmpty {
            HStack {
                Button { open(.groupDay(date)) } label: { Text("Yesterday").inter(15.5, 680, Color(hex: 0x686C82)) }
                    .buttonStyle(PressStyle())
                Spacer()
                if showsAll {
                    Button { open(.groupDay(date)) } label: { Text("See all").inter(14, 640, .teal) }.buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 31)
            VStack(spacing: 8) {
                ForEach(items) { item in
                    PastRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone),
                            gap: showsAll ? 15 : 14, timeColor: showsAll ? 0x777D90 : 0x576171) { open(.item(item)) }
                }
            }
        }
    }
}

/// Every group you share with, under its name at the top of the map.
struct GroupPicker: View {
    let groups: [SharingGroup]
    let looks: [[Int]]
    let selected: SharingGroup.ID
    let open: (GroupPage) -> Void
    let choose: (SharingGroup.ID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                Button { choose(group.id) } label: {
                    HStack(spacing: 5) {
                        AvatarStack(looks: looks[index % looks.count], size: 23, step: 12)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.name).inter(11.8, 660, Color(hex: 0x344360))
                            Text(group.members).inter(10.4, 520, Color(hex: 0x788596))
                        }
                        Spacer(minLength: 0)
                        if group.id == selected {
                            Icon("check", 15, .teal).frame(width: 18, height: 18).background(Color.mint, in: .circle)
                        }
                    }
                    .frame(height: 44)
                    .overlay(alignment: .bottom) { Color(hex: 0xE1ECE9).frame(height: 1) }
                    .frame(height: 45)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(group.id == selected ? .isSelected : [])
            }
            action("plus", "Create group", .create).padding(.top, 8)
            action("join", "Join group", .join)
        }
        .padding(.top, 1.5)
        .padding(.horizontal, 9)
        .frame(width: 182, height: 76 + 45 * CGFloat(groups.count), alignment: .top)
        .background(Color.surface, in: .rect(cornerRadius: 22, style: .circular))
        .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
    }

    private func action(_ icon: String, _ name: String, _ page: GroupPage) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 13) {
                Icon(icon, 18, Color(hex: 0x3E4C65))
                Text(name).inter(11.7, 650, Color(hex: 0x344360))
                Spacer(minLength: 0)
            }
            .padding(.leading, 3)
            .frame(height: 30)
        }
        .buttonStyle(PressStyle())
    }
}

/// Over the map while there is no connection. The map stays, and says how old it is.
struct OfflineSheet: View {
    let lastRefresh: Date?
    let now: Date
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 9) {
                Icon("wifi", 30, Color(hex: 0x5A6577)).frame(width: 68, height: 68).background(Color(hex: 0xEAEEF2), in: .circle)
                    .overlay(alignment: .bottomTrailing) {
                        Icon("cross", 13, .white).frame(width: 20, height: 20).background(Color(hex: 0xA93142), in: .circle).offset(x: -1)
                    }
                Text("You’re offline").inter(21, 680, line: 26, tracking: -0.38)
                Text("You can see the cached map. People’s locations won’t update until you reconnect.")
                    .inter(14, 500, Color(hex: 0x5A6577), line: 21, tracking: -0.25, wraps: true)
                    .multilineTextAlignment(.center).frame(width: 322)
            }
            .padding(.top, 30)
            VStack(spacing: 8) {
                Button(action: retry) {
                    HStack(spacing: 10) {
                        Icon("retry", 19, .white)
                        Text("Retry").inter(15, 650, .white, tracking: -0.27)
                    }
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Color.teal, in: .rect(cornerRadius: 16, style: .circular))
                }
                .buttonStyle(PressStyle())
                if let lastRefresh {
                    HStack(spacing: 10) {
                        Icon("refreshed", 22)
                        Text("Map last refreshed").inter(13, 580, line: 18, tracking: -0.23)
                        Spacer()
                        Text(RecordingStatus.age(lastRefresh, now: now)).inter(12, 500, Color(hex: 0x5A6577), tracking: -0.22)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .background(Color(hex: 0xEBEEF2), in: .rect(cornerRadius: 16, style: .circular))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
