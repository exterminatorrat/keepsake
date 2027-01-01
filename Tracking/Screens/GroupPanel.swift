import SwiftUI

/// The group in the panel: who is where and whether they are all right, as faces, as a list, or as a list with everyone's day.
struct GroupPanel: View {
    struct Notice {
        let title: String
        let action: String
        let perform: () -> Void
    }

    /// There is no connection, and this is the last time there was news.
    struct Offline: Hashable {
        let since: Date?
    }

    /// Everything it is drawn from, apart from the days, which it watches itself.
    struct Key: Equatable {
        private let stage: Stage
        private let group: SharingGroup
        private let members: [Person]
        /// "Since" and "ago" are given in minutes.
        private let halfMinute: Int
        private let offline: Offline?
        private let notice: [String]

        init(stage: Stage, group: SharingGroup, members: [Person], now: Date, offline: Offline?, notice: Notice?) {
            self.stage = stage
            self.group = group
            self.members = members
            halfMinute = Int(now.timeIntervalSinceReferenceDate / 30)
            self.offline = offline
            self.notice = notice.map { [$0.title, $0.action] } ?? []
        }
    }

    let panel: Panel
    let stage: Stage
    let group: SharingGroup
    /// In the order they are shown.
    let members: [Person]
    let activities: Activities
    let now: Date
    let offline: Offline?
    let notice: Notice?
    let select: (Person) -> Void
    let open: (Route) -> Void

    var body: some View {
        let isAlone = group.id == Activities.you
        // Names still on their way from the server. Their places are kept free.
        let missing = isAlone || members.count > 1 ? 0 : max(0, group.memberCount - members.count)
        let calendar = (members.last { $0.isYou } ?? members.first)?.calendar ?? .current
        GroupBoard(panel: panel, stage: stage, rows: rows, missing: missing,
                   headlines: offline.map { $0.headlines(now: now, calendar.timeZone) } ?? (isAlone ? ["See your people here"] : members.count > 1 ? members.headlines(now: now)
                       : missing > 0 ? [group.name] : ["Nobody else is here yet"]),
                   isOffline: offline != nil, now: now, calendar: calendar, notice: isAlone ? nil : notice,
                   everyone: isAlone ? nil : { open(.groupDay(now)) },
                   add: isAlone ? { open(.entry(.alone)) } : group.isOwner ? { open(.entry(.invite(group.id, isNew: false))) } : nil,
                   addTitle: isAlone ? "Add a group" : "Invite someone", select: select)
    }

    private var rows: [GroupRow] {
        let places = activities.people.places(in: group.id)
        let you = members.last { $0.isYou }?.position?.point
        return members.map { person in
            let line = activities.line(person, in: group.id, on: now)
            let ending: DayLine.Ending = person.sharing == .paused
                ? .paused(person.pausedAt ?? line?.legs.last?.end ?? now)
                : person.isLive(now: now) ? .now : person.position.map { .lastSeen($0.seenAt) } ?? .now
            return GroupRow(
                person: person, fact: PersonFact(person, journal: activities.journal(person, in: group.id, on: now), places: places,
                                                 roads: activities.roads, you: you, now: now),
                line: line, ending: ending
            )
        }
    }
}

extension GroupPanel.Offline {
    func headlines(now: Date, _ zone: TimeZone) -> [String] {
        guard let since else { return ["You’re offline"] }
        let time = Words.recent(since, now: now, zone)
        return ["Offline, last update \(time)", "Offline since \(time)"]
    }
}

private struct GroupBoard: View {
    let panel: Panel
    let stage: Stage
    let rows: [GroupRow]
    let missing: Int
    let headlines: [String]
    let isOffline: Bool
    let now: Date
    let calendar: Calendar
    let notice: GroupPanel.Notice?
    let everyone: (() -> Void)?
    let add: (() -> Void)?
    let addTitle: String
    let select: (Person) -> Void

    @ScaledMetric(relativeTo: .body) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hand = GroupHand()

    var body: some View {
        let fixed = reduceMotion ? panel.nearest : nil
        let ride = PanelRide(panel: panel, heights: stage.home, fixed: fixed)
        let sizes = RowSizes(rows, scale: min(1.3, max(0.9, textScale)), width: stage.size.width)
        let plan = GroupPlan(width: stage.size.width, scale: sizes.scale, count: rows.count + missing, hasNotice: notice != nil,
                             isStacked: sizes.isStacked, long: sizes.long)
        ZStack {
            ZStack(alignment: .topLeading) {
                list(plan, sizes, ride)
                ListFoot(ride: ride, tabBar: stage.tabBar).opacity(plan.row(plan.count, .middle) > stage.tabBar - stage.home.middle ? 1 : 0)
                header(plan, ride)
                StripLayer(plan: plan, rows: rows, hand: hand, select: select).modifier(Fading(ride: ride, fade: .strip))
            }
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 1), value: rows.map(\.id))
            .id(fixed)
            .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.2), value: fixed)
    }

    // MARK: The list

    private func list(_ plan: GroupPlan, _ sizes: RowSizes, _ ride: PanelRide) -> some View {
        let end = plan.row(plan.count, .full)
        return ScrollView {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(height: end + (add == nil ? 0 : 60) + (everyone == nil ? 0 : 60) + 16 + stage.size.height - stage.tabBar)
                ZStack(alignment: .topLeading) {
                    if let notice {
                        NoticeRow(notice: notice).padding(.horizontal, GroupPlan.margin)
                            .modifier(rise(ride, plan.row(0, .middle) - 64, plan.row(0, .full) - 64))
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        Button { select(row.person) } label: { RowWords(row: row, plan: plan, column: sizes.columns[index], isLong: sizes.long.contains(index)) }
                            .buttonStyle(RowPressStyle(id: row.id, hand: hand))
                            .accessibilityLabel(row.spoken)
                            .accessibilityIdentifier("person-\(row.person.name)")
                            .modifier(rise(ride, plan.words(index, .middle), plan.words(index, .full)))
                    }
                }
                .modifier(Fading(ride: ride, fade: .list))
                DayLines(rows: rows, plan: plan, hours: hours(plan), now: now, ride: ride).modifier(Fading(ride: ride, fade: .day))
                if missing > 0 { WaitingRows(indices: rows.count..<plan.count, plan: plan, ride: ride, hand: hand) }
                FaceLayer(plan: plan, rows: rows, names: sizes.names, ride: ride, hand: hand)
                if let everyone {
                    AddRow(title: "Everyone’s day", icon: "calendar", action: everyone)
                        .accessibilityIdentifier("everyones-day")
                        .modifier(rise(ride, plan.row(plan.count, .middle) + 10, plan.row(plan.count, .full) + 6))
                        .modifier(Fading(ride: ride, fade: .day))
                }
                if let add {
                    AddRow(title: addTitle, action: add)
                        .modifier(rise(ride, plan.row(plan.count, .middle) + 10, plan.row(plan.count, .full) + (everyone == nil ? 6 : 66)))
                        // With hardly anyone here there is room for this in the middle, too.
                        .modifier(Fading(ride: ride, fade: rows.count < 3 && missing == 0 ? .list : .day))
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .modifier(ScrollsWhenOpen(panel: panel))
    }

    /// Something that is only in the list, and waits at its place in the middle until the list comes.
    private func rise(_ ride: PanelRide, _ middle: CGFloat, _ full: CGFloat) -> Riding {
        Riding(ride: ride, low: CGPoint(x: 0, y: middle), middle: CGPoint(x: 0, y: middle), full: CGPoint(x: 0, y: full))
    }

    private func hours(_ plan: GroupPlan) -> DayHours {
        DayHours(rows.compactMap(\.line), now: now, width: plan.textWidth, room: 49 * plan.scale, calendar: calendar)
    }

    // MARK: The header

    private func header(_ plan: GroupPlan, _ ride: PanelRide) -> some View {
        ZStack(alignment: .topLeading) {
            Color.white.frame(height: 56).allowsHitTesting(false)
            ZStack(alignment: .topLeading) {
                // The list scrolls away under the hours.
                Color.white.frame(height: GroupPlan.hours + 18 * plan.scale + 5)
                HourScale(hours: hours(plan), zone: calendar.timeZone, width: plan.textWidth).offset(x: GroupPlan.textLeft, y: GroupPlan.hours)
            }
            .modifier(Fading(ride: ride, fade: .day))
            Heading(panel: panel, lines: headlines, color: isOffline ? .warning : .ink)
            .padding(.leading, GroupPlan.margin)
            .padding(.trailing, add == nil ? GroupPlan.margin : 64)
            .offset(y: GroupPlan.heading - 22)
            if let add {
                CornerButton(icon: "plus", label: addTitle, action: add)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, GroupPlan.margin)
                    .offset(y: GroupPlan.heading - 16)
            }
        }
    }
}

/// The news in one line, as long as it may be. A tap goes on to everyone's day and back.
private struct Heading: View {
    let panel: Panel
    let lines: [String]
    let color: Color

    var body: some View {
        let isFull = panel.stop == .full
        Button { panel.move(to: isFull ? .middle : .full) } label: {
            ViewThatFits(in: .horizontal) {
                ForEach(lines, id: \.self) { Text($0).inter(22, 700, color, line: 28, tracking: -0.4).fixedSize() }
                Text(lines.last ?? "").inter(22, 700, color, line: 28, tracking: -0.4)
            }
            .id(lines)
            .transition(.opacity)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .animation(.easeOut(duration: 0.2), value: lines)
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("panel-title")
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(isFull ? "Shows more of the map" : "Shows everyone’s day")
    }
}

/// The hours over everyone's day, ending now.
private struct HourScale: View {
    let hours: DayHours
    let zone: TimeZone
    let width: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(hours.marks) { mark in
                Text(Words.recent(mark.date, now: mark.date, zone)).inter(13, 400, .second, line: 18).fixedSize()
                    .frame(width: 0, alignment: mark.x == 0 ? .leading : .center)
                    .offset(x: mark.x)
            }
            Text("Now").inter(13, 600, line: 18).frame(width: width, alignment: .trailing)
        }
        .frame(width: width, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// Something about your own sharing that needs a word from you.
private struct NoticeRow: View {
    let notice: GroupPanel.Notice

    var body: some View {
        Button(action: notice.perform) {
            HStack(spacing: 12) {
                Text(notice.title).inter(15, 500, line: 20).frame(maxWidth: .infinity, alignment: .leading)
                Text(notice.action).inter(15, 600, .teal, line: 20)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Color.soft, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// The last rows: everyone's day, and someone who isn't here yet.
private struct AddRow: View {
    let title: String
    var icon = "plus"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Icon(icon, 24, .teal).frame(width: GroupPlan.face, height: GroupPlan.face).background(Color.soft, in: .circle)
                Text(title).inter(17, 600, .teal, line: 22, tracking: -0.2)
            }
            .padding(.leading, GroupPlan.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

/// Draws what it holds again only when `key` changes, or something that it watches itself.
struct Kept<Key: Equatable & Sendable, Content: View>: View, Equatable {
    nonisolated let key: Key
    @ViewBuilder let content: () -> Content

    nonisolated static func == (old: Self, new: Self) -> Bool { old.key == new.key }

    var body: some View { content() }
}
