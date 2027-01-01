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
                        Text("Today").inter(16, 680, Color(hex: 0x425350), line: 22).padding(EdgeInsets(top: 2, leading: 6, bottom: 1, trailing: 6))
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
                        YesterdayRows(activities: activities, group: group, members: members, now: now, open: open)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 40)
                }
                .defaultScrollAnchor(Demo.startsAtBottom ? .bottom : .top)
            }
            .ignoresSafeArea()
        }
        .page(Color(hex: 0xF6F7F7))
    }

    private var header: some View {
        HStack(spacing: 13) {
            RoundButton(icon: "back.activity", label: "Back", iconSize: 19, size: 44, color: Color(hex: 0x182423), fill: .white, floats: false) { dismiss() }
            VStack(alignment: .leading, spacing: 4) {
                Text("Group activity").inter(22, 730, Color(hex: 0x182423), line: 25, tracking: -0.55).accessibilityAddTraits(.isHeader)
                Text(group.name).inter(13, 500, Color(hex: 0x4C605D), line: 17)
            }
            Spacer()
        }
        .padding(EdgeInsets(top: 26, leading: 16, bottom: 14, trailing: 16))
        .frame(height: 97)
        .overlay(alignment: .bottom) { Color(hex: 0xE0E7E5).frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
    }
}

extension ActivityItem {
    var isJourney: Bool { if case .journey = kind { true } else { false } }
}

extension Activities {
    func items(_ person: Person, in group: SharingGroup.ID, on date: Date) -> [ActivityItem] {
        if case .ready(let items) = day(person, in: group, on: date) { items } else { [] }
    }
}

/// Yesterday's comings and goings under today's list.
struct YesterdayRows: View {
    let activities: Activities
    let group: SharingGroup
    let members: [Person]
    let now: Date
    let open: (Route) -> Void

    var body: some View {
        let date = MapHome.day(-1, now, members[0])
        let items = activities.feed(members, in: group.id, on: date)?.highlights ?? []
        if !items.isEmpty {
            Button { open(.groupDay(date)) } label: { Text("Yesterday").inter(15.5, 680, Color(hex: 0x686C82)) }
                .buttonStyle(PressStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            .frame(height: 31)
            VStack(spacing: 8) {
                ForEach(items) { item in
                    PastRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone),) { open(.item(item)) }
                }
            }
        }
    }
}
