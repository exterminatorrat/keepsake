import SwiftUI

struct MemberRingSlots {
    private(set) var values: [String: Int]

    init(group: SharingGroup.ID, orderedPeople: [Person], defaults: UserDefaults = .standard) {
        let key = "Keepsake.member-rings.\(group.uuidString)"
        let prior = defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
        let count = Design.Palette.memberRings.count
        let active = Set(orderedPeople.map { $0.id.uuidString })
        values = prior.filter { active.contains($0.key) && (0..<count).contains($0.value) }
        var occupancy = Array(repeating: 0, count: count)
        for slot in values.values { occupancy[slot] += 1 }
        for person in orderedPeople where values[person.id.uuidString] == nil {
            guard let slot = occupancy.indices.min(by: { occupancy[$0] < occupancy[$1] }) else { continue }
            values[person.id.uuidString] = slot
            occupancy[slot] += 1
        }
        if values != prior { defaults.set(values, forKey: key) }
    }
}

struct MemberActionRail: View {
    let bottom: CGFloat
    let showsActions: Bool
    let expanded: Bool
    let call: () -> Void
    let message: () -> Void
    let day: () -> Void
    let map: () -> Void
    let directions: () -> Void
    let back: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 7) {
            if showsActions {
                if textSize >= .accessibility3 {
                    Menu {
                        Button("Call", systemImage: "phone", action: call)
                        Button("Message", systemImage: "bubble", action: message)
                        Button(expanded ? "Map" : "View day", systemImage: expanded ? "map" : "calendar", action: expanded ? map : day)
                        Button("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", action: directions)
                    } label: {
                        actionFace("more", "Member actions", iconOnly: false)
                    }
                    .accessibilityLabel("Member actions")
                } else if textSize >= .xxxLarge {
                    HStack(spacing: 7) {
                        action("phone", "Call", call)
                        action("chat", "Message", message)
                    }
                    HStack(spacing: 7) {
                        dayAction
                        action("directions", "Directions", directions)
                    }
                } else {
                    HStack(spacing: 7) {
                        action("phone", "Call", call)
                        action("chat", "Message", message)
                        dayAction
                        action("directions", "Directions", directions, iconOnly: true)
                    }
                }
            } else {
                let layout = textSize >= .xxxLarge
                    ? AnyLayout(VStackLayout(spacing: 7))
                    : AnyLayout(HStackLayout(spacing: 7))
                layout {
                    action("map", "Back to map", back)
                    action("calendar", "View day", day)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, bottom)
        .background(alignment: .bottom) {
            LinearGradient(stops: [
                .init(color: Design.Palette.canvas.opacity(0), location: 0),
                .init(color: Design.Palette.canvas.opacity(0.49), location: 0.49),
                .init(color: Design.Palette.canvas, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: Design.Size.railFade + bottom)
            .allowsHitTesting(false)
        }
        .accessibilityIdentifier("member-actions")
    }

    private var dayAction: some View {
        action(expanded ? "map" : "calendar", expanded ? "Map" : "View day", expanded ? map : day)
    }

    private func action(_ icon: String, _ title: String, _ perform: @escaping () -> Void, iconOnly: Bool = false) -> some View {
        Button(action: perform) {
            actionFace(icon, title, iconOnly: iconOnly)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
    }

    private func actionFace(_ icon: String, _ title: String, iconOnly: Bool) -> some View {
        HStack(spacing: 5) {
            Icon(icon, 18)
            if !iconOnly { Text(title).type(.button).multilineTextAlignment(.center) }
        }
        .padding(.horizontal, Design.Space.xxs).padding(.vertical, 5)
        .frame(minWidth: Design.Size.tap, maxWidth: iconOnly ? Design.Size.tap : .infinity, minHeight: Design.Size.rail)
        .background { Capsule().fill(Color.surface).raised(.action) }
        .contentShape(.capsule)
    }
}

struct MemberSummary<Heading: View>: View {
    let person: Person
    let presence: Presence
    let expanded: CGFloat
    let now: Date
    let place: SavedPlace?
    var showsLocalTime = false
    var directions: (() -> Void)?
    @ViewBuilder var heading: Heading
    @Environment(\.dynamicTypeSize) private var textSize

    private var showsLiveDetails: Bool {
        presence.tag == nil && person.isLive(now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.sm) {
            let layout = textSize >= .xxxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Design.Space.xxs))
                : AnyLayout(HStackLayout(spacing: Design.Space.xs))
            layout {
                HStack(spacing: Design.Space.xs) {
                    heading
                    if showsLiveDetails {
                        Circle().fill(Design.Palette.live).frame(width: 10, height: 10)
                            .accessibilityLabel("Live")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsLiveDetails, let percent = person.batteryPercent { Battery(percent: percent) }
            }
            if showsLocalTime { MemberLocalTime(person: person, now: now) }
            HStack(alignment: .top, spacing: Design.Space.xs) {
                VStack(alignment: .leading, spacing: 3) {
                    if presence.tag == .paused {
                        HStack(alignment: .top, spacing: Design.Space.xs) {
                            Icon("pause", 23, Design.Palette.paused)
                            Text(presence.title).type(.row, Design.Palette.paused)
                        }
                    } else {
                        Text(presence.title).type(.title, presence.tag == .lastKnown ? Design.Palette.offline : .ink)
                    }
                    if !presence.second.isEmpty { Text(presence.second).type(.listPlace, .quiet) }
                    if !presence.third.isEmpty { Text(presence.third).type(.listTime, .quiet) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if presence.isHome, textSize < .xxxLarge {
                    Image("HomeHouse").resizable().scaledToFit().frame(width: 118, height: 78)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, mix(24, 44, expanded))
        .padding(.bottom, Design.Space.md)
        .background { Color.clear.contentShape(.rect) }
        .contentShape(.rect)
        if showsLiveDetails, let place {
            if let directions {
                Button(action: directions) {
                    MemberActivityRow(icon: place.kind.icon, title: place.name, detail: "Saved Place", chevron: true)
                        .card()
                }
                .buttonStyle(PressStyle())
                .accessibilityHint("Opens directions in Maps")
            } else {
                MemberActivityRow(icon: place.kind.icon, title: place.name, detail: "Saved Place").card()
            }
        }
    }
}

struct MemberActivityRow: View {
    let icon: String
    let title: String
    let detail: String
    var time: String? = nil
    var chevron = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(alignment: .center, spacing: Design.Space.sm) {
            Icon(icon, 23, Design.Palette.action)
                .frame(width: 40, height: 40)
                .background(Design.Palette.tint, in: .rect(cornerRadius: Design.Radius.tile))
            VStack(alignment: .leading, spacing: Design.Space.xxs) {
                Text(title).type(.row)
                if !detail.isEmpty { Text(detail).type(.caption, .quiet) }
                if let time, textSize >= .xxxLarge { Text(time).type(.meta, .quiet) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let time, textSize < .xxxLarge {
                Text(time).type(.meta, .quiet, wraps: false).fixedSize()
            }
            if chevron { Icon("chevron.right", 17, .quiet) }
        }
        .padding(.horizontal, Design.Space.md)
        .padding(.vertical, Design.Space.xs)
        .frame(minHeight: time == nil ? 63 : 72)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct MemberActivityList: View {
    let person: Person
    let activities: Activities
    let group: SharingGroup.ID
    let now: Date
    let expanded: Bool
    let openDay: () -> Void
    let open: (ActivityItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? Design.Space.sm : 0) {
            Button(action: openDay) {
                Text(expanded ? "Recent activity" : "Today").type(.section)
                    .frame(maxWidth: .infinity, minHeight: Design.Size.tap, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("View day")
            .padding(.horizontal, Design.Space.xxs)

            switch activities.day(person, in: group, on: now) {
            case .loading:
                LoadBlock(what: "this day", retry: nil)
            case .failed:
                LoadBlock(what: "this day") { Task { await activities.load(person, in: group, on: now) } }
            case .notShared:
                EmptyBlock(title: "History isn’t shared", text: "\(person.name) hasn’t shared activity with this group.")
            case .ready(let items):
                let rows = Array(items.reversed())
                if rows.isEmpty {
                    EmptyBlock(title: "No activity today", text: "There are no shared visits or journeys for this day.")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { item in
                            Button { open(item) } label: {
                                MemberActivityRow(icon: item.rowIcon, title: activityTitle(item),
                                                  detail: activityDetail(item), time: Words.time(item.start, person.timeZone))
                            }
                            .buttonStyle(PressStyle())
                            if item.id != rows.last?.id {
                                Design.Palette.divider.frame(height: 1).padding(.leading, 68)
                            }
                        }
                    }
                    .card()
                }
            }
        }
    }

    private func activityTitle(_ item: ActivityItem) -> String {
        switch item.kind {
        case .arrived(let place): "Arrived at \(place.name)"
        case .left(let place, _): "Left \(place.name)"
        case .journey(let journey): activities.roads.title(journey)
        case .stop(let point): activities.roads.near(point)
        case .gap(let reason): reason.title
        }
    }

    private func activityDetail(_ item: ActivityItem) -> String {
        switch item.kind {
        case .journey(let journey): "\(Words.duration(item.duration)) · \(Words.distance(journey.meters))"
        case .arrived, .left: "Today"
        case .stop, .gap: Words.duration(item.duration)
        }
    }
}
