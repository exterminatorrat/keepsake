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

/// The map with everyone on it, and one panel over it: about the group, or about one person when you pick them.
struct MapHome: View {
    let tracker: TrackingService
    let activities: Activities
    @State private var path: [Route]
    @State private var choosing: Bool
    @State private var memberID: Person.ID?
    @State private var showSettings = false
    @State private var groupID: SharingGroup.ID?
    @State private var later: String?
    @State private var panel: Panel

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("askedForAlways") private var askedForAlways = false
    /// Where the map was last sent. The panel has no say in it.
    @State private var target: MapTarget?
    @State private var hand = MapHand()
    @State private var satellite = false
    @State private var turn = PageTurn()
    @State private var wantsStart = false
    @State private var offlineSeen = false

    init(tracker: TrackingService, activities: Activities, path: [Route] = [], choosing: Bool = false, memberID: Person.ID? = nil,
         stop: Panel.Stop? = nil, groupID: SharingGroup.ID? = nil, later: String? = nil) {
        self.tracker = tracker
        self.activities = activities
        _path = State(initialValue: path)
        _choosing = State(initialValue: choosing)
        _memberID = State(initialValue: memberID)
        _groupID = State(initialValue: groupID)
        _later = State(initialValue: later)
        _panel = State(initialValue: Panel(stop ?? (memberID == nil ? .middle : .low)))
    }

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
    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.36, bounce: 0.06) }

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
        .saysLater($later)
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
            panel.move(to: .middle, animated: false)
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
        let presence = person.map { self.presence($0, now: now) }
        return ZStack(alignment: .topLeading) {
            map(stage, members: members, now: now)
            if isOffline { Color(hex: 0x1A1D2F, 0.16).frame(height: stage.size.height).allowsHitTesting(false).transition(.opacity) }
            overMap(stage, person: person, presence: presence, members: members, now: now)
            if let person {
                PersonTop(stage: stage, person: person, now: now, back: showGroup).transition(.opacity)
                MemberBar(stage: stage, isLive: person.position != nil && presence?.tag == nil,
                          directions: { directions(to: person) }, back: showGroup)
                    .transition(.opacity)
            } else {
                TabBar(bottom: stage.bottom) { panel.move(to: .middle) }
                    .offset(y: stage.tabBar)
                    .transition(.opacity)
                if choosing { Color.clear.contentShape(.rect).onTapGesture { withAnimation(motion) { choosing = false } } }
                top(stage).transition(.opacity)
            }
        }
        .onAppear { if target == nil { target = aim(stage, members) } }
        .onChange(of: chosenPoint(members)) { old, _ in follow(stage, members, from: old) }
        .onChange(of: Aim(person: memberID, group: group.id, stage: stage, hasPlace: members.contains { $0.position != nil })) { old, new in
            // A screen that gets its real size or margins only now was never seen with the others.
            let isSameScreen = old.stage == new.stage
            if isSameScreen || !hand.hasMoved { go(to: aim(stage, members), glides: isSameScreen) }
        }
        .onChange(of: isOffline) { if isOffline { panel.move(to: .middle) } }
    }

    private func top(_ stage: Stage) -> some View {
        let looks = Demo.isOn ? [[0, 1, 2], [4, 5, 1], [2, 1, 3], [3, 1, 4], [0, 2, 3]]
            : people.groups.map { Array((people.people(in: $0.id).map(\.look) + [4]).prefix(3)) }
        return HomeTop(stage: stage, groups: people.groups, looks: looks, group: group, choosing: $choosing, motion: motion, settings: { showSettings = true }) { page in
            choosing = false
            path.append(.page(page))
        } choose: { id in
            withAnimation(motion) {
                groupID = id
                choosing = false
            }
        }
    }

    // MARK: Map

    /// What moves the map. Nothing else may, least of all the panel.
    private struct Aim: Equatable {
        let person: Person.ID?
        let group: SharingGroup.ID
        let stage: Stage
        let hasPlace: Bool
    }

    /// Who the map is about. Without a place for the one you picked, it still shows where the others are.
    private func chosen(_ members: [Person]) -> Person? {
        members.first { $0.id == memberID && $0.position != nil } ?? members.first { $0.position != nil }
    }

    private func chosenPoint(_ members: [Person]) -> DayJournal.Point? { chosen(members)?.position?.point }

    private func aim(_ stage: Stage, _ members: [Person]) -> MapTarget? {
        guard let point = chosenPoint(members) else { return nil }
        let others = members.compactMap { $0.position?.point }.filter { $0 != point }
        return .around(point, others: others, stage: stage, isMember: memberID != nil)
    }

    private func go(to next: MapTarget?, glides: Bool = true) {
        guard var next else { return }
        next.glides = glides
        next.number = (target?.number ?? 0) + 1
        target = next
    }

    /// Keeps up with someone who moves, until you look elsewhere yourself.
    private func follow(_ stage: Stage, _ members: [Person], from old: DayJournal.Point?) {
        guard !hand.hasMoved, let old, let point = chosenPoint(members), let target else { return }
        // Small steps stay small steps of the picture, and a map that shows you instead stays with you.
        guard MKMapPoint(old.coordinate).distance(to: target.place) < 25, MKMapPoint(point.coordinate).distance(to: target.place) >= 25 else { return }
        go(to: aim(stage, members))
    }

    private func locate(_ stage: Stage) {
        guard let point = you.position?.point else { path.append(.sharing); return }
        go(to: MapTarget(place: MKMapPoint(point.coordinate), fit: MapFit(spot: MapTarget.spot(stage, isMember: memberID != nil))))
    }

    private func map(_ stage: Stage, members: [Person], now: Date) -> some View {
        // Nobody else may look like the person in the panel.
        let chosen = memberID ?? chosen(members)?.id
        let marks = isOffline ? [] : members.compactMap { person in
            person.position.map {
                MapMark(person: person, point: $0.point, isLive: person.isLive(now: now), isChosen: person.id == chosen, isClose: memberID != nil)
            }
        }
        return PeopleMap(marks: marks, target: target ?? aim(stage, members), satellite: satellite, bottom: stage.size.height - stage.home.low,
                         hand: hand, select: select) { PersonFace(mark: $0) }
    }

    // MARK: Panel

    private func overMap(_ stage: Stage, person: Person?, presence shown: Presence?, members: [Person], now: Date) -> some View {
        let isHome = person == nil && !isOffline, notice = self.notice(now: now)
        return PanelHost(
            panel: panel, heights: person != nil ? stage.person : isOffline ? stage.offline : stage.home, dim: person == nil ? 0.196 : 0,
            sideways: person.flatMap { person in
                members.count < 2 ? nil : Panel.Sideways { turn.x = $0 } ended: { turnPage($0, $1, width: stage.size.width, from: person, in: members) }
            },
            putAway: person == nil ? nil : { showGroup() }
        ) {
            ZStack(alignment: .top) {
                // Stays where it is under a person, so that going back has nothing to build.
                Kept(key: HomeSheet.Key(stage: stage, group: group, members: members, now: now, notice: notice)) {
                    HomeSheet(panel: panel, stage: stage, group: group, members: members, activities: activities, now: now, notice: notice,
                              select: select, open: { path.append($0) })
                }
                .equatable()
                .opacity(isHome ? 1 : 0)
                .allowsHitTesting(isHome)
                .accessibilityHidden(!isHome)
                if let person, let shown {
                    PersonPager(
                        turn: turn, width: stage.size.width,
                        current: MemberSheet(
                            stage: stage, person: person, presence: shown, activities: activities, group: group.id, now: now,
                            openDay: { path.append(.day(person, now)) }, open: { path.append(.item($0)) }
                        ),
                        before: neighbour(-1, of: person, in: members), after: neighbour(1, of: person, in: members),
                        presence: { presence($0, now: now) }
                    )
                    .transition(.opacity)
                } else if isOffline {
                    OfflineSheet(lastRefresh: people.refreshedAt ?? members.compactMap(\.lastConnected).max(), now: now) {
                        Task {
                            await people.refresh()
                            // Still nothing, so show the last known places instead of asking forever.
                            withAnimation(motion) { offlineSeen = !isConnected }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .modifier(ScrollsWhenOpen(panel: panel))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.easeOut(duration: 0.2), value: person == nil)
            .animation(.easeOut(duration: 0.2), value: isOffline)
        } floating: {
            MapButtons(satellite: satellite, locate: { locate(stage) }, change: { satellite.toggle() })
        }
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

    private func select(_ person: Person) {
        turn.x = 0
        withAnimation(motion) {
            choosing = false
            memberID = person.id
        }
        panel.move(to: .low)
    }

    private func showGroup() {
        withAnimation(motion) { memberID = nil }
        panel.move(to: .middle)
    }

    private func neighbour(_ step: Int, of person: Person, in members: [Person]) -> Person? {
        guard let index = members.firstIndex(where: { $0.id == person.id }), members.count > 1 else { return nil }
        return members[(index + step + members.count) % members.count]
    }

    private func turnPage(_ move: CGFloat, _ speed: CGFloat, width: CGFloat, from person: Person, in members: [Person]) {
        let end = move + speed * 0.099
        let step = end < -width * 0.3 ? 1 : end > width * 0.3 ? -1 : 0
        guard step != 0, let next = neighbour(step, of: person, in: members) else {
            withAnimation(motion) { turn.x = 0 }
            return
        }
        // The next person takes over at once, in exactly the place where the finger left them.
        withAnimation(motion) { memberID = next.id }
        turn.x = move + CGFloat(step) * width
        Task {
            try? await Task.sleep(for: .milliseconds(17))
            withAnimation(motion) { turn.x = 0 }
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
