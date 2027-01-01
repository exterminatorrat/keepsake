import MapKit
import SwiftUI
import UIKit

enum Route: Hashable {
    case activity
    case day(Person, Date)
    case groupDay(Date)
    case item(ActivityItem)
    case sharing
    case page(GroupPage)
}

/// The map with everyone on it, the group's sheet over it, and one person's card when you pick them.
struct MapHome: View {
    enum Stop: CGFloat { case card = 0, middle = 1, detail = 2 }

    let tracker: TrackingService
    let activities: Activities
    @State var path: [Route] = []
    @State var expanded = false
    @State var choosing = false
    @State var memberID: Person.ID?
    @State var stop = Stop.card
    @State var showSettings = false
    @State var groupID: SharingGroup.ID?
    @State var later: String?

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("askedForAlways") private var askedForAlways = false
    @State private var camera = MapCameraPosition.automatic
    /// The place the map was last sent to.
    @State private var aimed: Aimed?
    @State private var isMapReady = false
    @State private var satellite = false
    /// How far a finger has moved the sheet, and the people beside it.
    @State private var drag: CGFloat = 0
    @State private var slide: CGFloat = 0
    @State private var isSliding = false
    @State private var atListStart = true
    @State private var wantsStart = false
    @State private var offlineSeen = false

    private var people: any PeopleSource { activities.people }
    private var group: SharingGroup { people.groups.first { $0.id == groupID } ?? people.groups.first ?? Self.alone }
    /// The map also works before you share it with anyone.
    private static let alone = SharingGroup(id: Activities.you, name: "Just you", memberCount: 1)
    private var isAlone: Bool { group.id == Self.alone.id }
    /// Nobody's place is current without a connection, so the map stands alone until you put the message away.
    private var isOffline: Bool { !isConnected && !offlineSeen && memberID == nil }
    /// Also while a question from iOS or Control Centre lies over the map, because the map still shows behind it.
    private var isOnScreen: Bool { phase != .background }
    private var isConnected: Bool { if case .offline = people.sync { false } else { true } }
    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.08) }

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                GeometryReader { proxy in
                    let stage = Self.stage(proxy)
                    // The very first pass has no size yet, and Apple's map never recovers from a camera made for one.
                    if proxy.size.width > 0, proxy.size.height > 0 {
                        screen(stage, members: members, now: activities.now)
                            .frame(width: stage.size.width, height: stage.size.height)
                            .ignoresSafeArea()
                            .environment(\.topShift, stage.top)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { destination($0) }
        }
        .overlay { if let later { LaterDialog(name: later) { self.later = nil } } }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsScreen(tracker: tracker, activities: activities, group: group)
        }
        .environment(\.comesLater) { later = $0 }
        .environment(\.openRoute) { path.append($0) }
        .environment(\.showGroup) { id in
            showSettings = false
            path = []
            memberID = nil
            groupID = id
        }
        #if DEBUG && targetEnvironment(simulator)
        .onChange(of: SimulatorFamilyTest.map.group) { _, id in groupID = id }
        #endif
        .environment(\.startRecording) { if tracker.state == .off || tracker.state == .permissionRequired { perform(.start) } }
        .task(id: Refresh(state: tracker.state, onScreen: isOnScreen, group: group.id)) { await refresh() }
        .task(id: Watch(onScreen: isOnScreen, group: group.id)) { if isOnScreen { await people.watch(group.id) } }
        .onChange(of: isConnected) { if isConnected { offlineSeen = false } }
        .onChange(of: tracker.permission) { continueStart() }
        .onChange(of: phase) { continueStart() }
    }

    static func stage(_ proxy: GeometryProxy) -> Stage {
        var insets = proxy.safeAreaInsets
        let size = CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
        if Demo.isBoard { insets.top = 0 }
        return Stage(size: size, insets: insets)
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .activity: GroupActivity(activities: activities, group: group, members: members) { path.append($0) }
        case .day(let person, let date):
            DayHistoryScreen(activities: activities, group: group, person: person, date: date) { path.append($0) }
        case .groupDay(let date):
            GroupDayScreen(activities: activities, group: group, you: you, date: date) { path.append($0) }
        case .item(let item): ItemScreen(item: item, roads: activities.roads)
        case .sharing: SharingScreen(tracker: tracker, people: people, group: group, you: you)
        case .page(let page): GroupPageView(page: page, people: people, group: group)
        }
    }

    // MARK: People

    /// The group in its own order, with you as one of its people.
    private var members: [Person] { people.people(in: group.id) + [you] }

    private var you: Person {
        // The tracker knows its newest place without reading a whole day. Pictures of the design have only days.
        let latest = activities.yours === tracker ? tracker.position?.sample : journalOfYou(daysAgo: 0)?.lastSample
        let isRecording = tracker.state == .recording
        return Person(
            id: Activities.you, name: "You", isYou: true, sharing: latest == nil ? .waiting : .on,
            movement: latest?.tracking?.movement ?? .unknown,
            position: latest.map { .init(point: $0.point, accuracy: $0.horizontalAccuracy, seenAt: $0.observedAt) },
            lastConnected: isRecording ? activities.now : nil, look: 4
        )
    }

    private func journalOfYou(daysAgo: Int) -> DayJournal? {
        let person = Person(id: Activities.you, name: "You", isYou: true, sharing: .on)
        return activities.journal(person, in: group.id, on: Self.day(-daysAgo, activities.now, person))
    }

    static func day(_ offset: Int, _ now: Date, _ person: Person) -> Date {
        person.calendar.date(byAdding: .day, value: offset, to: now) ?? now
    }

    private func presence(_ person: Person, now: Date) -> Presence {
        if person.isYou {
            let status = status(now: now)
            // Only what needs a word from you replaces where you are.
            if status.tone != .good { return Presence(title: status.title, second: status.detail) }
        }
        return Presence(person, journal: activities.journal(person, in: group.id, on: now), places: people.places(in: group.id),
                        roads: activities.roads, now: now)
    }

    private func status(now: Date) -> RecordingStatus {
        let source = tracker.source
        let you = you
        return RecordingStatus(RecordingStatus.Input(
            state: tracker.state, permission: tracker.permission, precise: tracker.precise,
            unavailable: source.unavailable, lastSaved: source.metrics.lastSave ?? you.position?.seenAt,
            lastPrecise: source.metrics.lastUsableObservation, movement: you.movement,
            quality: source.latest?.tracking?.quality, conserving: source.latest?.tracking?.conservingPower ?? false,
            askedForAlways: askedForAlways, sync: people.sync
        ), now: now)
    }

    // MARK: Screen

    private func screen(_ stage: Stage, members: [Person], now: Date) -> some View {
        let person = members.first { $0.id == memberID }
        let isMember = person != nil
        return ZStack(alignment: .topLeading) {
            map(stage, members: members, now: now)
            if isOffline { Color(hex: 0x1A1D2F, 0.16).frame(height: stage.size.height).allowsHitTesting(false) }
            if !isMember {
                if choosing { Color.clear.contentShape(.rect).onTapGesture { withAnimation(motion) { choosing = false } } }
                homeTop(stage)
                Moving(value: homeProgress(stage)) { progress in
                    mapButtons(size: 52, icon: 24, x: 16, y: stage.homeRest - 123, gap: 9, stage: stage)
                        .opacity(1 - progress * 3)
                }
                .allowsHitTesting(!expanded)
                Moving(value: homeProgress(stage)) { progress in
                    Color(hex: 0x212530, 0.196 * progress).frame(height: stage.homeExpanded + 22)
                }
                .allowsHitTesting(false)
                homeSheet(stage, members: members, now: now).transition(.move(edge: .bottom))
                if isOffline { offline(stage, now: now) }
                TabBar(bottom: stage.bottom) { withAnimation(motion) { expanded = false } }
                    .offset(y: stage.tabBar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let person {
                memberTop(stage, person: person, now: now)
                Moving(value: memberProgress(stage)) { progress in
                    mapButtons(size: 44, icon: 22, x: 20, y: stage.memberCard - 193, gap: 9, stage: stage)
                        .opacity(1 - progress * 3)
                }
                .allowsHitTesting(stop == .card)
                memberSheet(stage, person: person, members: members, now: now)
                    .transition(.move(edge: .bottom))
            }
        }
        .onAppear { aim(stage, animated: false) }
        .onChange(of: chosenPoint(members)) { follow(stage) }
        .onChange(of: Aim(person: memberID, group: group.id, expanded: expanded, stop: stop, stage: stage, hasPlace: members.contains { $0.position != nil })) { aim(stage, animated: true) }
    }

    private struct Aim: Equatable {
        let person: Person.ID?
        let group: SharingGroup.ID
        let expanded: Bool
        let stop: Stop
        let stage: Stage
        let hasPlace: Bool
    }

    // MARK: Map

    /// The part of the map nothing covers, whose middle holds the person in view.
    private func clear(_ stage: Stage) -> (top: CGFloat, bottom: CGFloat) {
        let height = stage.size.height
        guard memberID != nil else { return expanded ? (stage.homeExpanded - 78, height - stage.homeExpanded) : (0, height - stage.homeRest) }
        return switch stop {
        case .card: (108, height - stage.memberCard)
        case .middle: (82, height - stage.memberMiddle)
        case .detail: (stage.memberDetail - 34, height - stage.memberDetail)
        }
    }

    private func aim(_ stage: Stage, animated: Bool) {
        let shown = members.filter { $0.position != nil }
        guard let point = (shown.first { $0.id == memberID } ?? shown.first)?.position?.point else { isMapReady = true; return }
        let place = MKMapPoint(point.coordinate)
        let others = shown.compactMap { $0.position?.point }.filter { $0 != point }.map { MKMapPoint($0.coordinate) }
        look(at: place, fit: fit(place, others, stage), stage, animated: animated)
    }

    private func chosenPoint(_ members: [Person]) -> DayJournal.Point? {
        (members.first { $0.id == memberID && $0.position != nil } ?? members.first { $0.position != nil })?.position?.point
    }

    /// Keeps up with someone who moves, until you look elsewhere yourself.
    private func follow(_ stage: Stage) {
        guard !camera.positionedByUser, let point = chosenPoint(members) else { return }
        if let aimed, MKMapPoint(point.coordinate).distance(to: aimed.place) < 25 { return }
        aim(stage, animated: true)
    }

    private func look(at place: MKMapPoint, fit: MapFit, _ stage: Stage, animated: Bool) {
        let target = Aimed(place: place, fit: fit)
        aimed = target
        if animated { withAnimation(motion) { camera = view(of: target, stage) } } else { camera = view(of: target, stage) }
    }

    /// Everyone near the person in view, between the top buttons and the sheet.
    private func fit(_ place: MKMapPoint, _ others: [MKMapPoint], _ stage: Stage) -> MapFit {
        // An open card is about one person, whose picture stands on its edge.
        guard !showsOnlyOne else { return MapFit(spot: middle(stage)) }
        let isMember = memberID != nil
        let sheet = isMember ? stage.memberCard : expanded ? stage.homeExpanded : stage.homeRest
        let unit = MKMapPointsPerMeterAtLatitude(place.coordinate.latitude) * Self.scale
        let person = isMember ? MapFit.Pin(radius: 32.5, below: 59.5) : expanded ? MapFit.Pin(radius: 26.5) : MapFit.Pin(radius: 36.5, below: 66.5)
        let around = others.map { other in
            MapFit.Pin(offset: CGSize(width: (other.x - place.x) / unit, height: (other.y - place.y) / unit), radius: isMember ? 22.5 : expanded ? 26.5 : 24.5)
        }
        let top = stage.top + 84
        let buttons = isMember ? CGRect(x: stage.size.width - 64, y: sheet - 193, width: 44, height: 97)
            : CGRect(x: stage.size.width - 68, y: sheet - 123, width: 52, height: 113)
        let label = CGRect(x: 0, y: sheet - 30, width: 116, height: 30)
        return .around(person, others: around, spot: middle(stage), room: MapFit.Room(
            free: CGRect(x: 8, y: top, width: stage.size.width - 16, height: sheet - 4 - top), taken: expanded ? [label] : [buttons, label]
        ))
    }

    /// Past the first card, the boards show nobody else on the map.
    private var showsOnlyOne: Bool { memberID != nil && stop != .card }

    private struct Aimed {
        let place: MKMapPoint
        let fit: MapFit
        let id = UUID()
    }

    /// Meters shown by one point of the design's maps.
    private static let scale: CGFloat = 1.92
    private static let sidePadding: CGFloat = 6

    /// Where on screen the design puts the person in view: the middle of what nothing covers.
    private func middle(_ stage: Stage) -> CGPoint {
        let clear = clear(stage)
        return CGPoint(x: stage.size.width / 2, y: (clear.top + stage.size.height - clear.bottom - 4) / 2)
    }

    /// The streets around a place, with the place where its fit wants it.
    private func view(of target: Aimed, _ stage: Stage, zoom: CGFloat = 1, nudge: CGSize = .zero) -> MapCameraPosition {
        let scale = Self.scale * target.fit.spread
        let unit = MKMapPointsPerMeterAtLatitude(target.place.coordinate.latitude) * scale
        let spot = target.fit.spot
        // The map's own middle lies between the top of the screen and the sheet.
        let middle = CGPoint(x: stage.size.width / 2, y: (stage.size.height - clear(stage).bottom - 4) / 2)
        let center = MKMapPoint(x: target.place.x + unit * (nudge.width + middle.x - spot.x), y: target.place.y + unit * (nudge.height + middle.y - spot.y))
        // Apple's camera sees 30 degrees from top to bottom.
        let distance = scale * stage.size.height / (2 * tan(.pi / 12)) * zoom
        return .camera(MapCamera(centerCoordinate: center.coordinate, distance: distance))
    }

    /// While it is being laid out, Apple's map can come to rest at another zoom or beside the place.
    /// This reads what is on screen once it stops moving, and sends the map there again until both are right.
    private func settle(_ map: MapProxy, _ stage: Stage) async {
        var last: Reading?, waits = 0, tries = 0, nudge = CGSize.zero
        while tries < 6 {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            guard let aimed, !camera.positionedByUser else { break }
            waits += 1
            let now = reading(map, aimed)
            if let now, now.isRight, last?.isRight == true { break }
            // Still moving, or not drawn yet.
            let isStill = now != nil && now == last && waits > 2
            guard isStill || waits >= 10 else { last = now; continue }
            tries += 1
            waits = 0
            last = nil
            // At the right zoom but beside the place a second time, so aim that much to the other side.
            // A bigger miss is a map that has not arrived, not one that rests beside the place.
            let reach = stage.size.width / 2
            if isStill, let now, now.isRightZoom, tries > 1, abs(now.off.width + nudge.width) < reach, abs(now.off.height + nudge.height) < reach {
                nudge.width += now.off.width
                nudge.height += now.off.height
            } else {
                nudge = .zero
            }
            // A hair's breadth of zoom makes it a new place to go, which the map would otherwise ignore.
            let next = view(of: aimed, stage, zoom: 1 + CGFloat(tries) / 10_000, nudge: nudge)
            if isMapReady { withAnimation(motion) { camera = next } } else { camera = next }
        }
        isMapReady = true
    }

    /// How the map on screen compares with where it was sent.
    private struct Reading: Equatable {
        let scale: CGFloat
        let off: CGSize

        var isRightZoom: Bool { abs(scale - 1) < 0.02 }
        var isRight: Bool { isRightZoom && abs(off.width) < 2 && abs(off.height) < 2 }
    }

    private func reading(_ map: MapProxy, _ target: Aimed) -> Reading? {
        let middle = target.fit.spot
        // The map counts from inside its own side padding.
        let x = middle.x - Self.sidePadding
        guard let left = map.convert(CGPoint(x: x - 100, y: middle.y), from: .local), let right = map.convert(CGPoint(x: x + 100, y: middle.y), from: .local),
              let place = map.convert(target.place.coordinate, to: .local) else { return nil }
        let unit = MKMapPointsPerMeterAtLatitude(target.place.coordinate.latitude) * Self.scale * target.fit.spread
        return Reading(scale: (MKMapPoint(right).x - MKMapPoint(left).x) / (200 * unit), off: CGSize(width: place.x - x, height: place.y - middle.y))
    }

    private func map(_ stage: Stage, members: [Person], now: Date) -> some View {
        let clear = clear(stage)
        let chosen = memberID ?? members.first { $0.position != nil }?.id
        // The chosen person comes last, so nobody covers them.
        let pins = isOffline ? [] : members.filter { $0.position != nil && $0.id != chosen } + members.filter { $0.position != nil && $0.id == chosen }
        return MapReader { proxy in
            Map(position: $camera) {
                ForEach(pins) { person in
                    if let position = person.position {
                        let isLive = person.isLive(now: now)
                        let isChosen = person.id == chosen
                        let isHidden = showsOnlyOne && !isChosen
                        if !isLive, !isHidden {
                            MapCircle(center: position.point.coordinate, radius: max(40, position.accuracy))
                                .foregroundStyle(Color(hex: 0x75481A, 0.12)).stroke(Color(hex: 0x75481A, 0.4), lineWidth: 1)
                        }
                        Annotation(person.name, coordinate: position.point.coordinate) {
                            Button { select(person) } label: { pin(person, isChosen: isChosen, isLive: isLive) }
                                .buttonStyle(PressStyle())
                                .accessibilityLabel("\(person.name), \(isLive ? "live" : "last known location")")
                                // Standing over the open sheet, the same picture belongs to the sheet.
                                .opacity(isHidden || (isChosen && memberID != nil && stop == .detail) ? 0 : 1)
                                .allowsHitTesting(!isHidden)
                                .accessibilityHidden(isHidden)
                        }
                        .annotationTitles(.hidden)
                    }
                }
            }
            .mapStyle(satellite ? .hybrid(elevation: .flat) : .quiet)
            .mapControlVisibility(.hidden)
            .safeAreaPadding(EdgeInsets(top: 0, leading: Self.sidePadding, bottom: clear.bottom + 4, trailing: Self.sidePadding))
            .animation(motion, value: clear.bottom)
            .task(id: aimed?.id) { await settle(proxy, stage) }
        }
        .overlay { Color(hex: 0xE5EBE4).opacity(isMapReady ? 0 : 1).animation(.easeOut(duration: 0.2), value: isMapReady).allowsHitTesting(false) }
    }

    private func pin(_ person: Person, isChosen: Bool, isLive: Bool) -> some View {
        let style: Pin.Style = memberID != nil ? (isChosen ? .memberSelected : .member) : expanded ? .expanded : isChosen ? .homeSelected : .home
        let named = isChosen && (style == .homeSelected || (style == .memberSelected && stop == .card))
        return Pin(person: person, style: style, isLive: isLive)
            .overlay(alignment: .bottom) {
                if named {
                    let isHome = style == .homeSelected
                    Text(person.name).inter(isHome ? 14 : 13, isHome ? 680 : 700)
                        .padding(.horizontal, isHome ? 10 : 9)
                        .frame(height: isHome ? 34 : 29)
                        .background(Color.surface, in: .rect(cornerRadius: isHome ? 17 : 14, style: .circular))
                        .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
                        .fixedSize()
                        .offset(y: isHome ? 30 : 27)
                }
            }
    }

    private func mapButtons(size: CGFloat, icon: CGFloat, x: CGFloat, y: CGFloat, gap: CGFloat, stage: Stage) -> some View {
        VStack(spacing: gap) {
            RoundButton(icon: "locate", label: "Show where you are", iconSize: icon, size: size) { locate(stage) }
            RoundButton(icon: "layers", label: satellite ? "Show the street map" : "Show satellite pictures", iconSize: icon, size: size) {
                satellite.toggle()
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, x)
        .offset(y: y)
    }

    private func locate(_ stage: Stage) {
        guard let point = you.position?.point else { path.append(.sharing); return }
        look(at: MKMapPoint(point.coordinate), fit: MapFit(spot: middle(stage)), stage, animated: true)
    }

    // MARK: Home

    private func homeTop(_ stage: Stage) -> some View {
        let looks = Demo.isOn ? [[0, 1, 2], [4, 5, 1], [2, 1, 3], [3, 1, 4], [0, 2, 3]]
            : people.groups.map { Array((people.people(in: $0.id).map(\.look) + [4]).prefix(3)) }
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                RoundButton(icon: "gear.fill", label: "Settings", iconSize: 23) { showSettings = true }
                Spacer()
                RoundButton(icon: "bell", label: "Notifications") { later = "Notifications" }
                    .overlay(alignment: .topLeading) {
                        // Nothing sends notifications yet, so nothing may claim to be unread.
                        if Demo.isOn { Circle().fill(Color(hex: 0xF05147)).strokeBorder(.white, lineWidth: 1).frame(width: 11, height: 11).offset(x: 34, y: 5) }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.top, 28)
            Button { withAnimation(motion) { choosing.toggle() } } label: {
                HStack(spacing: 14) {
                    Text(group.name).inter(15.5, 650)
                    Icon(choosing ? "chevron.up" : "chevron.down", 19, .teal)
                }
                .frame(width: 182, height: 46)
                .background(Color.surface, in: .capsule)
                .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(group.name), choose a group")
            .frame(maxWidth: .infinity)
            .padding(.top, 29)
            if choosing {
                GroupPicker(groups: people.groups, looks: looks, selected: group.id, open: { page in
                    choosing = false
                    path.append(.page(page))
                }) { id in
                    withAnimation(motion) {
                        groupID = id
                        choosing = false
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 85)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .offset(y: stage.top)
        .zIndex(choosing ? 1 : 0)
    }

    private func homeProgress(_ stage: Stage) -> CGFloat {
        let travel = stage.homeRest - stage.homeExpanded
        return min(1, max(0, (expanded ? 1 : 0) - drag / travel))
    }

    private func homeSheet(_ stage: Stage, members: [Person], now: Date) -> some View {
        Moving(value: homeProgress(stage)) { progress in
            HomeSheet(
                progress: progress, stage: stage, group: group, members: members, activities: activities, now: now,
                notice: notice(now: now), atStart: $atListStart, toggle: { withAnimation(motion) { expanded.toggle() } },
                select: select, open: { path.append($0) }
            )
            .offset(y: mix(stage.homeRest, stage.homeExpanded, progress))
        }
        .gesture(SheetPan { velocity in
            guard abs(velocity.y) > abs(velocity.x) else { return false }
            return !expanded || (atListStart && velocity.y > 0)
        } changed: { drag = $0.y } ended: { move, velocity in
            let travel = stage.homeRest - stage.homeExpanded
            let end = (expanded ? 1 : 0) - (move.y + velocity.y * 0.15) / travel
            withAnimation(motion) {
                expanded = end > 0.5
                drag = 0
            }
        })
    }

    /// A row at the top of today when your own recording needs you.
    private func notice(now: Date) -> HomeSheet.Notice? {
        if Demo.isOn { return nil }
        let status = status(now: now)
        if let action = status.action { return HomeSheet.Notice(title: status.title, action: action.title) { perform(action) } }
        if isAlone { return HomeSheet.Notice(title: "See your people here", action: "Add a group") { path.append(.page(.start)) } }
        if !people.isSharing(with: group.id) {
            return HomeSheet.Notice(title: "This group can’t see you", action: "Share") { path.append(.sharing) }
        }
        return nil
    }

    private func offline(_ stage: Stage, now: Date) -> some View {
        OfflineSheet(bottom: 62 + stage.bottom, lastRefresh: people.refreshedAt ?? members.compactMap(\.lastConnected).max(), now: now) {
            Task {
                await people.refresh()
                // Still nothing, so show the last known places instead of asking forever.
                withAnimation(motion) { offlineSeen = !isConnected }
            }
        }
        .frame(height: stage.size.height, alignment: .bottom)
        .transition(.move(edge: .bottom))
    }

    // MARK: One person

    private func select(_ person: Person) {
        withAnimation(motion) {
            stop = .card
            expanded = false
            choosing = false
            memberID = person.id
        }
    }

    private func memberTop(_ stage: Stage, person: Person, now: Date) -> some View {
        ZStack(alignment: .topLeading) {
            RoundButton(icon: "back", label: "Back to map", iconSize: 21) {
                withAnimation(motion) {
                    memberID = nil
                    stop = .card
                }
            }
            .padding(.leading, 16)
            .padding(.top, 28)
            if !person.isYou, person.isLive(now: now), person.timeZone.secondsFromGMT(for: now) != TimeZone.current.secondsFromGMT(for: now) {
                HStack(spacing: 8) {
                    Icon("clock", 17)
                    Text("\(Words.time(now, person.timeZone)) · \(Words.offset(person.timeZone, at: now))").inter(12.4, 710)
                }
                .padding(.horizontal, 9)
                .frame(height: 37)
                .card(15, fill: .surface, border: Color(hex: 0xEDEDF2))
                .shade(0x1A1D2F, 0.09, y: 3, blur: 11)
                .frame(maxWidth: .infinity)
                .padding(.top, 33.5)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(Words.time(now, person.timeZone)) for \(person.name)")
            }
        }
        .offset(y: stage.top)
    }

    /// 0 at the card, 1 halfway, 2 open.
    private func memberProgress(_ stage: Stage) -> CGFloat {
        let stops = [stage.memberCard, stage.memberMiddle, stage.memberDetail]
        let top = min(stops[0], max(stops[2], stops[Int(stop.rawValue)] + (isSliding ? 0 : drag)))
        return top >= stops[1] ? (stops[0] - top) / (stops[0] - stops[1]) : 1 + (stops[1] - top) / (stops[1] - stops[2])
    }

    private func neighbour(_ step: Int, of person: Person, in members: [Person]) -> Person? {
        guard let index = members.firstIndex(where: { $0.id == person.id }), members.count > 1 else { return nil }
        return members[(index + step + members.count) % members.count]
    }

    private func memberSheet(_ stage: Stage, person: Person, members: [Person], now: Date) -> some View {
        Moving(value: memberProgress(stage)) { progress in
            Moving(value: slide) { slide in
                MemberSheet(
                    progress: progress, slide: slide, stage: stage, person: person, presence: presence(person, now: now),
                    before: neighbour(-1, of: person, in: members).map { ($0, presence($0, now: now)) },
                    after: neighbour(1, of: person, in: members).map { ($0, presence($0, now: now)) },
                    isLive: person.isLive(now: now), activities: activities, group: group.id, now: now, atStart: $atListStart,
                    toggle: { withAnimation(motion) { stop = stop == .detail ? .card : .detail } },
                    openDay: { path.append(.day(person, now)) }, open: { path.append(.item($0)) },
                    directions: { directions(to: person) },
                    back: {
                        withAnimation(motion) {
                            memberID = nil
                            stop = .card
                        }
                    }
                )
            }
        }
        .gesture(SheetPan { velocity in
            if abs(velocity.x) > abs(velocity.y) {
                isSliding = stop == .card && members.count > 1
                return isSliding
            }
            isSliding = false
            return stop != .detail || (atListStart && velocity.y > 0)
        } changed: { move in
            if isSliding { slide = move.x } else { drag = move.y }
        } ended: { move, velocity in
            isSliding ? settleSlide(move.x + velocity.x * 0.15, stage: stage, person: person, members: members)
                : settle(move.y + velocity.y * 0.15, stage: stage)
        })
    }

    private func settle(_ move: CGFloat, stage: Stage) {
        let stops: [(Stop, CGFloat)] = [(.card, stage.memberCard), (.middle, stage.memberMiddle), (.detail, stage.memberDetail)]
        let end = stops[Int(stop.rawValue)].1 + move
        withAnimation(motion) {
            // Pulling a card down puts it away.
            if stop == .card, move > 120 { memberID = nil }
            stop = stops.min { abs($0.1 - end) < abs($1.1 - end) }!.0
            drag = 0
        }
    }

    private func settleSlide(_ move: CGFloat, stage: Stage, person: Person, members: [Person]) {
        let step = move < -100 ? 1 : move > 100 ? -1 : 0
        guard step != 0, let next = neighbour(step, of: person, in: members) else {
            withAnimation(motion) { slide = 0 }
            return
        }
        withAnimation(motion) { slide = -CGFloat(step) * 359 * stage.wide } completion: {
            // The neighbour's card is now exactly where the current one belongs.
            slide = 0
            memberID = next.id
        }
    }

    private func directions(to person: Person) {
        guard let point = person.position?.point else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: point.coordinate))
        item.name = person.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }

    // MARK: Work

    private struct Refresh: Equatable {
        let state: TrackingService.State
        let onScreen: Bool
        let group: SharingGroup.ID
    }

    private struct Watch: Equatable {
        let onScreen: Bool
        let group: SharingGroup.ID
    }

    private func refresh() async {
        guard isOnScreen else { return }
        var stored: Int?
        while !Task.isCancelled {
            let now = activities.now
            let group = group.id
            let everyone = people.people(in: group)
            await activities.load(everyone, in: group, on: now)
            // Your store opens during the first check, and the state change runs this again.
            // After that, it is read only when something new was saved.
            if (tracker.state != .checking || activities.yours !== tracker), stored != tracker.source.metrics.stored {
                stored = tracker.source.metrics.stored
                await activities.load(you, in: group, on: now)
                await activities.load(you, in: group, on: Self.day(-1, now, you))
            }
            for person in everyone where activities.day(person, in: group, on: Self.day(-1, now, person)) == .loading {
                await activities.load(person, in: group, on: Self.day(-1, now, person))
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }

    private func perform(_ action: RecordingStatus.Action) {
        switch action {
        case .start:
            wantsStart = true
            start()
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .verifyStop: Task { await tracker.stop() }
        case .checkStorage: Task { await tracker.restore() }
        }
    }

    private func start() {
        if tracker.permission == .whileInUse { askedForAlways = true }
        Task { await tracker.start() }
    }

    /// One tap on Start carries through both permission questions. iOS asks each only once.
    private func continueStart() {
        guard wantsStart, phase == .active else { return }
        switch tracker.permission {
        case .always:
            wantsStart = false
            start()
        case .whileInUse where !askedForAlways: start()
        // The answer can arrive after the app is active again, so the tap stays pending.
        case .notDetermined, .whileInUse: break
        case .denied, .restricted: wantsStart = false
        }
    }
}
