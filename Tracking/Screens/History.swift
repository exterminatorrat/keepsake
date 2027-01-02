import SwiftUI

/// Everyone's day in one list, from "See all".
struct GroupActivity: View {
    let activities: Activities
    let group: SharingGroup
    let members: [Person]
    let open: (Route) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            let now = activities.now
            let feed = activities.feed(members, in: group.id, on: now)?.cards
            VStack(spacing: 0) {
                header.padding(.top, stage.top)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Text("Today").type(.row, Design.Palette.secondary).padding(EdgeInsets(top: 2, leading: 6, bottom: 1, trailing: 6))
                        if let feed {
                            ForEach(feed) { item in
                                if case .arrived = item.kind {
                                    EventRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone)) { open(.item(item)) }
                                } else {
                                    ActivityCard(item: item, roads: activities.roads, showsPerson: true) { open(.item(item)) }
                                }
                            }
                            if feed.isEmpty {
                                EmptyBlock(title: "No activity today", text: "There are no shared visits or journeys for this day.")
                                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                            }
                        } else {
                            LoadBlock(what: "activity", retry: nil).padding(.vertical, 80)
                        }
                        YesterdayRows(activities: activities, group: group, members: members, now: now, showsAll: false, open: open)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 40)
                }
                .defaultScrollAnchor(Demo.startsAtBottom ? .bottom : .top)
            }
            .ignoresSafeArea()
        }
        .page(Design.Palette.canvas)
    }

    private var header: some View {
        HStack(spacing: 13) {
            RoundButton(icon: "back.activity", label: "Back", iconSize: 19, size: 44, color: Design.Palette.ink, fill: .surface, floats: false) { dismiss() }
            VStack(alignment: .leading, spacing: 4) {
                Text("Group activity").type(.title, Design.Palette.ink).accessibilityAddTraits(.isHeader)
                Text(group.name).type(.meta, Design.Palette.secondary)
            }
            Spacer()
        }
        .padding(EdgeInsets(top: 26, leading: 16, bottom: 14, trailing: 16))
        .frame(minHeight: 97)
        .overlay(alignment: .bottom) { Design.Palette.divider.frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
    }
}

/// Seven days around the chosen one. Days that haven't happened can't be opened.
struct WeekPicker: View {
    @Binding var date: Date
    let now: Date
    let calendar: Calendar
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize >= .xxxLarge {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { week }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(0, anchor: .center) }
                    .onChange(of: date) { _, _ in proxy.scrollTo(0, anchor: .center) }
            }
        } else { week }
    }

    private var week: some View {
        HStack(spacing: textSize >= .xxxLarge ? Design.Space.xs : 0) {
            ForEach(-4..<3, id: \.self) { offset in
                let day = calendar.date(byAdding: .day, value: offset, to: date) ?? date
                let isFuture = calendar.startOfDay(for: day) > now
                Button { date = day } label: {
                    VStack(spacing: 2) {
                        Text(label(day, .dateTime.weekday(.abbreviated))).type(.tab, offset == 0 ? .ink : .quiet)
                        Text(label(day, .dateTime.day())).type(.row, .ink)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, Design.Space.xxs).padding(.vertical, Design.Space.xs)
                    .frame(minWidth: Design.Size.tap, minHeight: 52)
                    .background(offset == 0 ? Design.Palette.tint : .clear, in: .capsule)
                }
                .buttonStyle(PressStyle())
                .disabled(isFuture)
                .accessibilityLabel(label(day, .dateTime.weekday(.wide).month(.wide).day()))
                .accessibilityAddTraits(offset == 0 ? .isSelected : [])
                .id(offset)
                if offset < 2 { Spacer(minLength: 0) }
            }
        }
        .frame(minHeight: 56)
    }

    private func label(_ day: Date, _ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = calendar.timeZone
        return day.formatted(style)
    }
}

/// The date under a name. It opens a calendar for days further back.
private struct DateButton: View {
    @Binding var date: Date
    let now: Date
    let person: Person
    var weight: CGFloat = 510
    var hasChevron = true
    @State private var isPicking = false

    var body: some View {
        Button { isPicking = true } label: {
            HStack(spacing: 6) {
                Text(Words.day(date, person.timeZone)).type(.meta, Design.Palette.secondary)
                if hasChevron { Icon("chevron.date", 16, .teal) }
            }
            .frame(minHeight: Design.Size.tap)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Opens a calendar")
        .popover(isPresented: $isPicking) {
            DatePicker("Day", selection: $date, in: (person.calendar.date(byAdding: .day, value: -90, to: now) ?? now)...now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.calendar, person.calendar)
                .environment(\.timeZone, person.timeZone)
                .tint(.teal)
                .padding(12)
                .frame(width: 330)
                .presentationCompactAdaptation(.popover)
        }
        .onChange(of: date) { isPicking = false }
    }
}

/// One person's day from morning to night.
struct DayHistoryScreen: View {
    let activities: Activities
    let group: SharingGroup
    let person: Person
    @State var date: Date
    let open: (Route) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            let day = activities.day(person, in: group.id, on: date)
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: Design.Space.sm) {
                    RoundButton(icon: "back.day", label: "Back") { dismiss() }
                    if textSize < .xxxLarge { Avatar(look: person.look, size: 53) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(person.isYou ? "Your day" : person.name).type(.title).accessibilityAddTraits(.isHeader)
                        DateButton(date: $date, now: activities.now, person: person)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Design.Space.md).padding(.top, Design.Space.xl)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(minHeight: 107, alignment: .top)
                WeekPicker(date: $date, now: activities.now, calendar: person.calendar).padding(.horizontal, 24)
                content(day, stage: stage)
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Design.Palette.canvas)
        .task(id: date) { await activities.load(person, in: group.id, on: date) }
    }

    @ViewBuilder private func content(_ day: Activities.Day, stage: Stage) -> some View {
        switch day {
        case .loading: LoadBlock(what: "this day", retry: nil).padding(.top, 180)
        case .failed: LoadBlock(what: "this day") { Task { await activities.load(person, in: group.id, on: date) } }.padding(.top, 120)
        case .notShared:
            ScrollView { notShared.padding(.vertical, textSize >= .xxxLarge ? 24 : 97) }
        case .ready(let items):
            let rows = items.rows
            if rows.isEmpty {
                EmptyBlock(title: Words.noActivity(date, now: activities.now, person.calendar), text: "There are no shared visits or journeys for this day.").padding(.top, 141)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                            row(item, isFirst: index == 0, isLast: index == rows.count - 1)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 25.5)
                    .padding(.bottom, 40)
                }
            }
        }
    }

    private func row(_ item: ActivityItem, isFirst: Bool, isLast: Bool) -> some View {
        let roads = activities.roads
        let isTeal = isFirst && item.isJourney
        let (title, detail) = words(item, roads)
        return Button { open(.item(item.journeyAfterLeaving(in: activities.items(person, in: group.id, on: date)) ?? item)) } label: {
            HStack(spacing: Design.Space.xs) {
                if textSize < .xxxLarge {
                    Text(Words.time(item.start, person.timeZone)).type(.meta, .quiet).frame(width: 65, alignment: .leading)
                    TimelineDot(isTeal: isTeal, isFirst: isFirst, isLast: isLast, height: 79)
                }
                Icon(item.rowIcon, 20, isTeal ? .teal : Design.Palette.ink).frame(width: 40, height: 40)
                    .background(Design.Palette.tint, in: .rect(cornerRadius: Design.Radius.tile))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).type(.row)
                    Text(detail).type(.meta, .quiet)
                    if textSize >= .xxxLarge { Text(Words.time(item.start, person.timeZone)).type(.meta, .quiet) }
                }
                Spacer(minLength: 0)
                Icon("chevron.right", 16, Design.Palette.secondary)
            }
            .padding(.vertical, Design.Space.xxs)
            .frame(minHeight: 79)
            .overlay(alignment: .bottom) { if !isLast { Design.Palette.divider.frame(height: 1) } }
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }

    private func words(_ item: ActivityItem, _ roads: RoadNames) -> (String, String) {
        switch item.kind {
        case .arrived(let place): return ("Arrived at \(place.name)", "Saved place")
        case .left(let place, let movement):
            return ("Left \(place.name)", movement == .automotive ? "By car" : movement == .cycling ? "By bike" : movement == .unknown ? "Moving" : "On foot")
        case .stop(let point): return (roads.near(point), item.isOngoing ? "Still here" : Words.duration(item.duration))
        case .gap(let reason): return (reason.title, "\(Words.duration(item.duration)) · until \(Words.time(item.end, person.timeZone))")
        case .journey(let journey):
            let name = journey.movement.journeyTitle
            let title = roads.title(journey)
            let words = title == name ? name : title.hasPrefix("Along ") ? "\(name) along \(title.dropFirst(6))" : title
            return (words, "\(Words.duration(item.duration)) · finished at \(Words.time(item.end, person.timeZone))")
        }
    }

    private var notShared: some View {
        VStack(spacing: 12) {
            Icon("lock", 40, Design.Palette.offline)
            Text("History isn’t shared").type(.heading).accessibilityAddTraits(.isHeader)
            Text("\(person.name) hasn’t shared activity for this day with \(group.name). Live location is controlled separately.")
                .type(.body, .quiet).multilineTextAlignment(.center)
            WideButton(title: "Back to member") { dismiss() }.frame(maxWidth: 250)
        }
        .frame(maxWidth: 332)
        .padding(.horizontal, Design.Space.xl)
    }
}

/// The dot on a day's line, with the line's two halves above and below it.
private struct TimelineDot: View {
    let isTeal: Bool
    let isFirst: Bool
    let isLast: Bool
    let height: CGFloat

    var body: some View {
        Circle().fill(isTeal ? Color.teal : Design.Palette.secondary).strokeBorder(.white, lineWidth: 1).frame(width: 8, height: 8)
            .overlay {
                VStack(spacing: 0) {
                    Design.Palette.divider.opacity(isFirst ? 0 : 1)
                    Design.Palette.divider.opacity(isLast ? 0 : 1)
                }
                .frame(width: 1, height: height)
            }
            .accessibilityHidden(true)
    }
}

extension ActivityItem {
    var isJourney: Bool { if case .journey = kind { true } else { false } }

    /// "Left School" opens the way from there.
    func journeyAfterLeaving(in items: [ActivityItem]) -> ActivityItem? {
        guard case .left = kind else { return nil }
        return items.first { $0.isJourney && $0.start == start && $0.person.id == person.id }
    }
}

extension [ActivityItem] {
    /// A day's lines, oldest first. Leaving a place and the way from there are one line.
    var rows: [ActivityItem] {
        let departures = Set(compactMap { item -> String? in
            if case .left = item.kind { "\(item.person.id)\(item.start)" } else { nil }
        })
        return filter { !($0.isJourney && departures.contains("\($0.person.id)\($0.start)")) }
    }
}

extension Activities {
    func items(_ person: Person, in group: SharingGroup.ID, on date: Date) -> [ActivityItem] {
        if case .ready(let items) = day(person, in: group, on: date) { items } else { [] }
    }
}

/// The group's name at the head of a page. It opens the list of your groups.
struct GroupMenu<Name: View>: View {
    @Binding var group: SharingGroup
    let groups: [SharingGroup]
    @ViewBuilder let name: (String) -> Name

    var body: some View {
        Menu {
            Picker("Group", selection: $group) {
                ForEach(groups) { Text($0.name).tag($0) }
            }
        } label: { name(group.name) }
        .accessibilityLabel("\(group.name), choose a group")
    }
}

/// The whole group's day, from morning to night.
struct GroupDayScreen: View {
    let activities: Activities
    @State var group: SharingGroup
    let you: Person
    @State var date: Date
    let open: (Route) -> Void
    @Environment(\.dismiss) private var dismiss

    private var members: [Person] { activities.people.people(in: group.id) + [you] }

    var body: some View {
        let members = members
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            let all = members.flatMap { activities.items($0, in: group.id, on: date) }
            let rows = all.rows.sorted { $0.start < $1.start }
            let isLoading = members.contains { activities.day($0, in: group.id, on: date) == .loading }
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    RoundButton(icon: "back.day", label: "Back", color: Design.Palette.ink) { dismiss() }.offset(x: 16, y: 28)
                    VStack(spacing: 0) {
                        GroupMenu(group: $group, groups: activities.people.groups) { name in
                            HStack(spacing: 6) {
                                Text(name).type(.title, Design.Palette.ink).offset(y: -1.5)
                                Icon("chevron.date", 17, .teal)
                            }
                        }
                        DateButton(date: $date, now: activities.now, person: members[0], weight: 500, hasChevron: false).padding(.top, 4)
                        HStack(spacing: -5) {
                            AvatarStack(looks: members.prefix(4).map(\.look), size: 36, step: 27, border: 2)
                            if members.count > 4 {
                                Text("+\(members.count - 4)").type(.meta, Design.Palette.secondary).frame(width: 36, height: 36)
                                    .background(Design.Palette.tint, in: .circle)
                            }
                        }
                        .padding(.top, 16)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 31)
                }
                .frame(minHeight: 146, alignment: .top)
                WeekPicker(date: $date, now: activities.now, calendar: members[0].calendar).padding(.horizontal, 24)
                if rows.isEmpty {
                    if isLoading { LoadBlock(what: "this day", retry: nil).padding(.top, 140) } else {
                        EmptyBlock(title: Words.noActivity(date, now: activities.now, members[0].calendar), text: "There are no shared visits or journeys for this day.").padding(.top, 102)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                                row(item, isFirst: index == 0, isLast: index == rows.count - 1) { open(.item(item.journeyAfterLeaving(in: all) ?? item)) }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 17.5)
                        .padding(.bottom, 40)
                    }
                }
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Design.Palette.canvas)
        .task(id: [group.id.uuidString, "\(date)"]) { await activities.load(members, in: group.id, on: date) }
    }

    private func row(_ item: ActivityItem, isFirst: Bool, isLast: Bool, action: @escaping () -> Void) -> some View {
        let isTeal = isFirst && item.isJourney
        let time = Words.time(item.start, item.person.timeZone)
        // Here the words say whose place it was, so leaving shows the place too.
        let icon = if case .left(let place, _) = item.kind { place.kind.icon } else { item.rowIcon }
        let detail = switch item.kind {
        case .arrived, .left: time
        case .stop where item.isOngoing: time
        case .stop, .journey, .gap: "\(time) · \(Words.duration(item.duration))"
        }
        return Button(action: action) {
            HStack(spacing: 12) {
                Avatar(look: item.person.look, size: 36)
                TimelineDot(isTeal: isTeal, isFirst: isFirst, isLast: isLast, height: 77)
                Icon(icon, 20, isTeal ? .teal : Design.Palette.ink).frame(width: 40, height: 40)
                    .background(isTeal ? Color.mint : Design.Palette.tint, in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.sentence(activities.roads)).type(.caption, Design.Palette.ink)
                    Text(detail).type(.meta, Design.Palette.secondary)
                }
                Spacer(minLength: 0)
                Icon("chevron.right", 16, Design.Palette.secondary)
            }
            .padding(.vertical, Design.Space.xs)
            .frame(minHeight: 77)
            .overlay(alignment: .bottom) { if !isLast { Design.Palette.divider.frame(height: 1) } }
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }
}
