import SwiftUI

/// The group over the map: its people, its tools and what happened today. 0 is resting, 1 is open.
struct HomeSheet: View {
    struct Notice {
        let title: String
        let action: String
        let perform: () -> Void
    }

    let progress: CGFloat
    let stage: Stage
    let group: SharingGroup
    let members: [Person]
    let activities: Activities
    let now: Date
    let notice: Notice?
    @Binding var atStart: Bool
    let presence: (Person) -> Presence
    let toggle: () -> Void
    let select: (Person) -> Void
    let open: (Route) -> Void
    @Environment(\.comesLater) private var comesLater
    @Environment(\.dynamicTypeSize) private var textSize

    private func at(_ rest: CGFloat, _ open: CGFloat) -> CGFloat { mix(rest, open, progress) }

    var body: some View {
        let height = stage.size.height - at(stage.homeRest, stage.homeExpanded)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title.padding(.horizontal, Design.Space.lg)
                segments.padding(.top, Design.Space.xxs)
                people.padding(.top, Design.Space.sm).padding(.horizontal, Design.Space.md)
                if progress >= 1 {
                    today.padding(.horizontal, Design.Space.lg).padding(.top, Design.Space.sm)
                    list.padding(.horizontal, Design.Space.md)
                }
                Color.clear.frame(height: Design.Size.tabs + stage.bottom + Design.Space.md)
            }
        }
        .id(group.id)
        .scrollDisabled(progress < 1)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { atStart = $1 }
        .padding(.top, Design.Space.md)
        .frame(width: stage.size.width, height: height)
        .background(alignment: .top) { background }
        .overlay(alignment: .top) {
            Capsule().fill(Color.grabber).frame(width: Design.Size.grip.width, height: Design.Size.grip.height)
                .padding(.top, 11).accessibilityHidden(true)
        }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: Design.Radius.sheet, topTrailingRadius: Design.Radius.sheet)
    }

    private var background: some View {
        shape.fill(Design.Palette.canvas).raised(.sheet)
    }

    private var title: some View {
        Button(action: toggle) {
            HStack {
                Text(group.name).type(.heading, wraps: textSize >= .xxxLarge)
                Spacer(minLength: Design.Space.xs)
                Icon("chevron.right", 17)
            }
            .frame(minHeight: Design.Size.tap)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(group.name)
        .accessibilityHint(progress < 0.5 ? "Shows today’s activity" : "Shows more of the map")
    }

    private var people: some View {
        LazyVStack(spacing: 0) {
            ForEach(members) { person in
                personRow(person, presence: presence(person))
                if person.id != members.last?.id {
                    Design.Palette.divider.frame(height: 1)
                        .padding(.leading, 84).accessibilityHidden(true)
                }
            }
        }
        .card()
    }

    private func personRow(_ person: Person, presence: Presence) -> some View {
        let detail = presence.tag == .lastKnown && !presence.third.isEmpty ? presence.third : presence.second
        let battery = person.sharing == .on && presence.tag == nil ? person.batteryPercent : nil
        let spokenValue = [presence.title, detail, battery.map { "Battery \($0) percent" } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        return HStack(spacing: 0) {
            Button { select(person) } label: {
                HStack(alignment: .top, spacing: Design.Space.md) {
                    Avatar(look: person.look, size: Design.Size.portrait, square: true)
                        .overlay(alignment: .bottom) {
                            if let percent = battery, textSize < .xxxLarge {
                                HStack(spacing: 3) {
                                    Image(systemName: "battery.75percent")
                                        .font(.system(size: 10)).foregroundStyle(percent > 20 ? Design.Palette.batteryBar : Design.Palette.lowBattery)
                                    Text("\(percent)%").monospacedDigit().type(.badge, wraps: false)
                                }
                                .padding(.horizontal, 5).frame(height: 16)
                                .background(Color.surface, in: .capsule).raised(.row)
                                .offset(y: 6)
                                .accessibilityElement(children: .ignore).accessibilityLabel("Battery \(percent) percent")
                            }
                        }
                        .accessibilityHidden(false)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(person.name).type(.person)
                        Text(presence.title).type(.listPlace, presence.tag == .paused ? Design.Palette.paused : .quiet)
                        if !detail.isEmpty { Text(detail).type(.listTime, .quiet) }
                        if let percent = battery, textSize >= .xxxLarge {
                            Battery(percent: percent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, Design.Space.sm)
                .frame(minHeight: Design.Size.person)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(person.name)
            .accessibilityValue(spokenValue)
            if !person.isYou, textSize < .accessibility1 {
                Button { comesLater("Messages") } label: {
                    Icon("chat", 20, Design.Palette.action).frame(width: Design.Size.tap, height: Design.Size.tap)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Message \(person.name)")
            }
        }
        .padding(.leading, Design.Space.md).padding(.trailing, Design.Space.xxs)
    }

    private var segments: some View {
        HStack(spacing: Design.Size.controlGap) {
            segment("people", "People", selected: true) {
                if progress < 1 { toggle() }
            }
            segment("chat", "Chat") { comesLater("Chat") }
            segment("pin", "Saved Places") { comesLater("Saved Places") }
            segment("calendar", "Group activity") { open(.activity) }
            segment("manage", "Manage group") { open(.page(group.id == Activities.you ? .start : .manage)) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, min(Design.Space.lg, max(Design.Space.sm, (stage.size.width - 280) / 2)))
    }

    private func segment(_ icon: String, _ name: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Icon(icon, 23, selected ? .surface : .quiet)
                if selected, textSize < .xxxLarge, stage.size.width >= 390 {
                    Text(name).type(.button, .surface, wraps: false)
                }
            }
            .padding(.horizontal, selected && textSize < .xxxLarge ? Design.Space.md : 0)
            .frame(minWidth: 48, minHeight: 40)
            .background(selected ? Color.ink : .surface, in: .capsule)
            .raised(.row, enabled: !selected)
            .frame(minHeight: Design.Size.tap)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(name, image: icon) }
    }

    private var today: some View {
        HStack {
            Text("Today").type(.section).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { open(.activity) } label: {
                Text("See all").type(.button, Design.Palette.action).frame(minHeight: Design.Size.tap)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("See all activity")
        }
    }

    @ViewBuilder private var list: some View {
        let feed = activities.feed(members, in: group.id, on: now)
        let height = at(60, 65)
        LazyVStack(spacing: 12) {
            if let notice { EventRow(title: notice.title, time: notice.action, height: height, action: notice.perform) }
            if let items = feed?.cards {
                ForEach(items) { item in
                    if case .arrived = item.kind {
                        EventRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone),
                                 height: height) { open(.item(item)) }
                    } else {
                        ActivityCard(item: item, roads: activities.roads, showsPerson: true) { open(.item(item)) }
                    }
                }
                if items.isEmpty, notice == nil {
                    Text("No activity yet today").type(.body, .quiet).frame(minHeight: height)
                }
                YesterdayRows(activities: activities, group: group, members: members, now: now, open: open)
            } else {
                LoadBlock(what: "today’s activity", retry: nil)
            }
        }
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
                Button { open(.groupDay(date)) } label: { Text("Yesterday").type(.section) }
                    .buttonStyle(PressStyle())
                Spacer()
                if showsAll {
                    Button { open(.groupDay(date)) } label: { Text("See all").type(.button, Design.Palette.action) }.buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: Design.Size.tap)
            VStack(spacing: 8) {
                ForEach(items) { item in
                    PastRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone),
                            gap: showsAll ? 15 : 14) { open(.item(item)) }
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
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: Design.Space.xs) {
            ScrollView { rows }
                .frame(maxHeight: textSize >= .xxxLarge ? 270 : min(285, CGFloat(groups.count) * Design.Size.pickerRow))
                .scrollBounceBehavior(.basedOnSize)
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                action("Create group", .create)
                action("Join group", .join)
            }
        }
        .padding(.horizontal, Design.Space.md)
        .padding(.bottom, Design.Space.md)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("circle-picker")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                Button { choose(group.id) } label: {
                    HStack(spacing: Design.Space.sm) {
                        AvatarStack(looks: Array(looks[index].prefix(2)), size: 37, step: 23, border: 2)
                            .frame(width: 60, alignment: .leading)
                        Text(group.name).type(.row)
                        Spacer(minLength: 0)
                        Icon("check", 18, Design.Palette.action).frame(width: 24)
                            .opacity(group.id == selected ? 1 : 0)
                            .transaction { $0.animation = nil }
                    }
                    .padding(.vertical, Design.Space.xxs)
                    .padding(.horizontal, Design.Space.xs)
                    .frame(minHeight: Design.Size.pickerRow)
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(group.name), \(group.members)")
                .accessibilityAddTraits(group.id == selected ? .isSelected : [])
            }
        }
    }

    private func action(_ name: String, _ page: GroupPage) -> some View {
        Button { open(page) } label: {
            Text(name).type(.button, Design.Palette.onAction)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Design.Space.xs)
                .frame(maxWidth: .infinity, minHeight: Design.Size.pickerAction)
                .background(Design.Palette.action, in: .capsule)
                .frame(minHeight: Design.Size.tap)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

struct GroupTitleLabel: View {
    let name: String
    let expanded: Bool
    var maximumWidth: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            Image("Fold").resizable().scaledToFit().frame(width: 23, height: 23)
                .clipShape(.rect(cornerRadius: 5)).accessibilityHidden(true)
            Text(name.trimmingCharacters(in: .whitespacesAndNewlines))
                .type(.row, wraps: false)
                .layoutPriority(-1)
            Icon(expanded ? "chevron.up" : "chevron.down", 17)
        }
        .padding(.horizontal, Design.Space.sm)
        .frame(maxWidth: maximumWidth)
        .frame(minHeight: Design.Size.tap)
        .contentShape(.rect)
    }
}

/// Over the map while there is no connection. The map stays, and says how old it is.
struct OfflineSheet: View {
    let bottom: CGFloat
    let lastRefresh: Date?
    let now: Date
    let retry: () -> Void

    var body: some View {
        VStack(spacing: Design.Space.md) {
            Capsule().fill(Color.grabber).frame(width: Design.Size.grip.width, height: Design.Size.grip.height)
            VStack(spacing: Design.Space.xs) {
                Icon("wifi.off", 44, Design.Palette.offline)
                Text("You’re offline").type(.title).accessibilityAddTraits(.isHeader)
                Text("You can see the cached map. People’s locations won’t update until you reconnect.")
                    .type(.body, .quiet).multilineTextAlignment(.center)
            }
            VStack(spacing: Design.Space.xs) {
                WideButton(title: "Retry", icon: "retry", action: retry)
                if let lastRefresh {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Design.Space.xs) {
                            refreshLabel.fixedSize(horizontal: true, vertical: false)
                            Spacer()
                            Text(RecordingStatus.age(lastRefresh, now: now)).type(.meta, .quiet, wraps: false).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: Design.Space.xxs) {
                            refreshLabel
                            Text(RecordingStatus.age(lastRefresh, now: now)).type(.meta, .quiet)
                        }
                    }
                    .padding(Design.Space.sm)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .card()
                }
            }
        }
        .padding(.horizontal, Design.Space.xl)
        .padding(.top, Design.Space.sm)
        .padding(.bottom, bottom + Design.Space.lg)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: Design.Radius.sheet, topTrailingRadius: Design.Radius.sheet)
                .fill(Design.Palette.canvas).raised(.sheet)
        }
    }

    private var refreshLabel: some View {
        HStack(spacing: Design.Space.xs) {
            Icon("refreshed", 22)
            Text("Map last refreshed").type(.meta)
        }
    }
}
