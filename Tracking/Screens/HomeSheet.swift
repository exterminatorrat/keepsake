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
    let toggle: () -> Void
    let select: (Person) -> Void
    let open: (Route) -> Void
    @Environment(\.comesLater) private var comesLater

    private func at(_ rest: CGFloat, _ open: CGFloat) -> CGFloat { mix(rest, open, progress) }

    var body: some View {
        let height = stage.size.height - at(stage.homeRest, stage.homeExpanded)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title.frame(height: 43).offset(y: -0.5).padding(.leading, at(36, 35)).padding(.trailing, 27)
                people.frame(height: at(54, 56)).padding(.leading, at(33, 32)).padding(.top, at(12, 15))
                tiles.padding(.horizontal, at(16, 17)).padding(.top, at(14, 10))
                today.frame(height: at(18, 26)).padding(.leading, 24).padding(.trailing, at(25, 26.5)).padding(.top, at(16, 4))
                list.padding(.horizontal, 16).padding(.top, at(8, 6))
                Color.clear.frame(height: 62 + stage.bottom + 16)
            }
            .padding(.top, at(6, 5))
        }
        .scrollDisabled(progress < 1)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { atStart = $1 }
        .padding(.top, at(24, 30))
        .frame(width: stage.size.width, height: height)
        .background(alignment: .top) { background }
        .overlay(alignment: .top) {
            Capsule().fill(Color(hex: 0xC0BFC9)).frame(width: 40, height: 5).padding(.top, at(13, 18)).accessibilityHidden(true)
        }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: at(43, 37), topTrailingRadius: at(43, 37), style: .circular)
    }

    private var background: some View {
        ZStack(alignment: .top) {
            Color(hex: 0xF7F7F9)
            Color(hex: 0xF6F7F7).opacity(progress)
            LinearGradient(stops: [
                .init(color: Color(hex: 0xEEEEF1), location: 0), .init(color: Color(hex: 0xFCFCFD), location: 0.09),
                .init(color: Color(hex: 0xFDFDFD), location: 0.45), .init(color: Color(hex: 0xFDFDFD), location: 0.55),
                .init(color: Color(hex: 0xFCFCFD), location: 0.91), .init(color: Color(hex: 0xEEEEF1), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(height: 226).opacity(1 - progress)
        }
        .clipShape(shape)
        .background(shape.fill(Color(hex: 0xF7F7F9)).shade(0x1F2232, 0.13, y: -6, blur: 20))
    }

    private var title: some View {
        Button(action: toggle) {
            HStack {
                Text(group.name).inter(22, 745)
                Spacer()
                Icon("chevron.right", at(19, 20))
            }
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(group.name)
        .accessibilityHint(progress < 0.5 ? "Shows today’s activity" : "Shows more of the map")
    }

    private var people: some View {
        HStack(spacing: at(8, 9)) {
            ForEach(members.prefix(3)) { person in
                Button { select(person) } label: { Avatar(look: person.look, size: at(54, 56)) }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(person.name)
            }
            if members.count > 3 {
                Button { select(members[3]) } label: {
                    Text("+\(members.count - 3)").inter(16, 550, Color(hex: 0x13635F))
                        .frame(width: at(48, 50), height: at(48, 50))
                        .background(Color(hex: 0xDDEEEA), in: .circle)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(members.count - 3) more people")
            }
        }
    }

    private var tiles: some View {
        HStack(spacing: 0) {
            tile("chat", "Chat", at(111, 111))
            Spacer(minLength: 0)
            tile("pin", "Saved Places", at(115, 116))
            Spacer(minLength: 0)
            tile("manage", "Manage", at(115, 111))
        }
    }

    private func tile(_ icon: String, _ name: String, _ width: CGFloat) -> some View {
        Button {
            if name == "Manage" { open(.page(group.id == Activities.you ? .start : .manage)) } else { comesLater(name) }
        } label: {
            VStack(spacing: at(7, 9)) {
                Icon(icon, at(23, 25))
                Text(name).inter(at(13, 14), 650)
            }
            .frame(width: width * stage.wide, height: at(66, 81))
            .card(at(17, 15), fill: .surface, border: Color(hex: 0xECECF1))
        }
        .buttonStyle(PressStyle())
    }

    private var today: some View {
        HStack {
            Text("Today").inter(at(16, 15.5), at(700, 680), Color(hex: 0x676982))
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
        let height = at(60, 65)
        let titleSize = at(14, 14.2)
        LazyVStack(spacing: 12) {
            if let notice { EventRow(title: notice.title, time: notice.action, height: height, titleSize: titleSize, action: notice.perform) }
            if let items = feed?.cards {
                ForEach(items) { item in
                    if case .arrived = item.kind {
                        EventRow(title: item.sentence(activities.roads), time: Words.time(item.start, item.person.timeZone),
                                 height: height, titleSize: titleSize) { open(.item(item)) }
                    } else {
                        ActivityCard(item: item, roads: activities.roads, showsPerson: true) { open(.item(item)) }
                    }
                }
                if items.isEmpty, notice == nil {
                    Text("No activity yet today").inter(14, 500, Color(hex: 0x626C78)).frame(height: height)
                }
                YesterdayRows(activities: activities, group: group, members: members, now: now, open: open)
            } else {
                ProgressView().frame(height: height)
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
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        Button { choose(group.id) } label: {
                            HStack(spacing: 10) {
                                AvatarStack(looks: looks[index], size: 28, step: 16)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.name).mapType(.row).foregroundStyle(Color.ink)
                                    Text(group.members).mapType(.detail).foregroundStyle(Color.quiet)
                                }
                                Spacer(minLength: 0)
                                Icon("check", 15, .teal).frame(width: 22, height: 22).background(Color.mint, in: .circle)
                                    .opacity(group.id == selected ? 1 : 0)
                                    .transaction { $0.animation = nil }
                            }
                            .padding(.vertical, 8)
                            .frame(minHeight: 56)
                            .contentShape(.rect)
                            .overlay(alignment: .bottom) { Divider() }
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(group.id == selected ? .isSelected : [])
                    }
                }
            }
            .frame(maxHeight: textSize.isAccessibilitySize ? 280 : min(224, CGFloat(groups.count) * 56))
            .scrollBounceBehavior(.basedOnSize)
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                action("plus", "Create group", .create)
                action("join", "Join group", .join)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 360)
        .background(Color.surface, in: .rect(cornerRadius: MapStyleTokens.pickerRadius))
        .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("circle-picker")
    }

    private func action(_ icon: String, _ name: String, _ page: GroupPage) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 6) {
                Icon(icon, 18)
                Text(name).mapType(.row)
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 4)
            .background(Color.mint, in: .capsule)
        }
        .buttonStyle(PressStyle())
    }
}

/// Over the map while there is no connection. The map stays, and says how old it is.
struct OfflineSheet: View {
    let bottom: CGFloat
    let lastRefresh: Date?
    let now: Date
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color(hex: 0xAEB7C2)).frame(width: 40, height: 5).padding(.top, 12)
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
            .padding(.top, 14)
            Spacer(minLength: 0)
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
            .padding(.bottom, 21)
        }
        .frame(height: 330)
        .padding(.bottom, bottom)
        .background(Color(hex: 0xF6F7F9), in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .circular))
    }
}
