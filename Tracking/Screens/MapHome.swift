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
    @State private var order = PeopleOrder()
    @State private var satellite = false
    @State private var turn = PageTurn()
    @State private var shelf = DetailShelf()
    /// The height the group's panel goes back to.
    @State private var former = Panel.Stop.middle
    @State private var question: Question?
    @ScaledMetric private var textScale: CGFloat = 1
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
        _panel = State(initialValue: Panel(stop ?? .middle))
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
        .asks($question)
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
        let insets = proxy.safeAreaInsets
        let size = CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
        return Stage(size: size, insets: insets, isBoard: Demo.isBoard)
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

    /// The group with you as one of its people, whoever is on the move first.
    private var members: [Person] { order.arrange(everyone, now: activities.now, isHeld: panel.isHeld) }
    /// The same people in the group's own order, which never changes by itself.
    private var everyone: [Person] { people.people(in: group.id) + [you] }

    private var you: Person {
        // The tracker knows its newest place without reading a whole day. Pictures of the design have only days.
        let latest = activities.yours === tracker ? tracker.position?.sample : journalOfYou(daysAgo: 0)?.lastSample
        let isRecording = tracker.state == .recording
        return Person(
            id: Activities.you, name: "You", isYou: true, ownName: people.account?.name, sharing: latest == nil ? .waiting : .on,
            movement: latest?.tracking?.movement ?? .unknown,
            position: latest.map { .init(point: $0.point, accuracy: $0.horizontalAccuracy, seenAt: $0.observedAt) },
            batteryPercent: people.yourBattery, lastConnected: isRecording ? activities.now : nil, look: PersonColor.yours
        )
    }

    private func journalOfYou(daysAgo: Int) -> DayJournal? {
        let person = Person(id: Activities.you, name: "You", isYou: true, sharing: .on)
        return activities.journal(person, in: group.id, on: Self.day(-daysAgo, activities.now, person))
    }

    static func day(_ offset: Int, _ now: Date, _ person: Person) -> Date {
        person.calendar.date(byAdding: .day, value: offset, to: now) ?? now
    }

    private func detail(_ person: Person, members: [Person], width: CGFloat, now: Date) -> PersonDetail {
        var problem: RecordingStatus?
        if person.isYou, !Demo.isOn {
            let status = status(now: now)
            if status.tone != .good { problem = status }
        }
        let key = DetailShelf.Key(person: person, you: members.last { $0.isYou }?.position?.point, group: group.id, width: width, scale: textScale,
                                  time: Int(now.timeIntervalSinceReferenceDate / 30), status: [problem?.title, problem?.detail])
        return shelf.detail(key) {
            PersonDetail(person, members: members, activities: activities, group: group.id, width: width, textScale: textScale, now: now, status: problem)
        }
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
        let detail = person.map { self.detail($0, members: members, width: stage.size.width, now: now) }
        return ZStack(alignment: .topLeading) {
            map(stage, detail: detail, members: members, now: now)
            if isOffline { Color(hex: 0x1A1D2F, 0.16).frame(height: stage.size.height).allowsHitTesting(false).transition(.opacity) }
            overMap(stage, detail: detail, members: members, now: now)
            TabBar(height: stage.tabs) { if memberID == nil { panel.move(to: .middle) } else { showGroup() } }
                .offset(y: stage.tabBar)
            if choosing { Color.clear.contentShape(.rect).onTapGesture { withAnimation(motion) { choosing = false } } }
            top(stage)
        }
        .onAppear {
            if let memberID, turn.order.isEmpty { turn.open(memberID, in: members) }
            if target == nil { target = aim(stage, detail, members) }
        }
        .onChange(of: chosen(members).map { Chosen(id: $0.id, point: $0.position?.point) }) { old, new in
            // Someone else is not the same person in a new place.
            if old?.id == new?.id {
                follow(stage, detail, members, from: old?.point)
            } else if let memberID, new?.id == memberID, !hand.hasMoved {
                // The place of the one in view may come a moment after their panel.
                go(to: aim(stage, detail, members))
            }
        }
        .onChange(of: Aim(person: memberID, group: group.id, stage: stage, hasPlace: members.contains { $0.position != nil })) { old, new in
            // A screen that gets its real size or margins only now was never seen with the others.
            let isSameScreen = old.stage == new.stage
            if isSameScreen, old.person != new.person, old.group == new.group {
                // Going back leaves the map alone, and someone without a place has nowhere to go.
                if person?.position != nil { go(to: aim(stage, detail, members)) }
            } else if isSameScreen || !hand.hasMoved { go(to: aim(stage, detail, members), glides: isSameScreen) }
        }
        .onChange(of: isOffline) { if isOffline { panel.move(to: .middle) } }
    }

    private func top(_ stage: Stage) -> some View {
        let faces = people.groups.map { Array(people.likenesses(in: $0.id).prefix(3)) }
        return HomeTop(stage: stage, groups: people.groups, people: faces, group: group, choosing: $choosing, motion: motion, settings: { showSettings = true }) { page in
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
        members.first { $0.id == memberID && $0.position != nil } ?? everyone.first { $0.position != nil }
    }

    private struct Chosen: Equatable {
        let id: Person.ID
        let point: DayJournal.Point?
    }

    private func chosenPoint(_ members: [Person]) -> DayJournal.Point? { chosen(members)?.position?.point }

    private func aim(_ stage: Stage, _ detail: PersonDetail?, _ members: [Person]) -> MapTarget? {
        guard let point = chosenPoint(members) else { return nil }
        let others = members.compactMap { $0.position?.point }.filter { $0 != point }
        if let detail, detail.person.position != nil { return .person(point, others: others, stage: stage, edge: heights(stage, detail).middle) }
        return .around(point, others: others, stage: stage)
    }

    private func go(to next: MapTarget?, glides: Bool = true) {
        guard var next else { return }
        next.glides = glides
        next.number = (target?.number ?? 0) + 1
        target = next
    }

    /// Keeps up with someone who moves, until you look elsewhere yourself.
    private func follow(_ stage: Stage, _ detail: PersonDetail?, _ members: [Person], from old: DayJournal.Point?) {
        guard !hand.hasMoved, let old, let point = chosenPoint(members), let target else { return }
        // Small steps stay small steps of the picture, and a map that shows you instead stays with you.
        guard MKMapPoint(old.coordinate).distance(to: target.place) < 25, MKMapPoint(point.coordinate).distance(to: target.place) >= 25 else { return }
        go(to: aim(stage, detail, members))
    }

    private func locate(_ stage: Stage) {
        guard let point = you.position?.point else { path.append(.sharing); return }
        go(to: MapTarget(place: MKMapPoint(point.coordinate), fit: MapFit(spot: MapTarget.tip(memberID == nil ? .usual : .chosen, stage))))
    }

    private func map(_ stage: Stage, detail: PersonDetail?, members: [Person], now: Date) -> some View {
        let marks = isOffline ? [] : members.compactMap { person in
            person.position.map {
                MapMark(person: person, point: $0.point, isLive: person.isLive(now: now),
                        size: memberID == nil ? .usual : person.id == memberID ? .chosen : .others)
            }
        }
        return PeopleMap(marks: marks, route: detail.flatMap(route), target: target ?? aim(stage, detail, members), satellite: satellite,
                         bottom: stage.size.height - stage.home.low, hand: hand, select: select) { if memberID != nil { showGroup() } }
    }

    /// The journey someone is still on.
    private func route(_ detail: PersonDetail) -> MapRoute? {
        guard detail.words.isLive, case .ready(let journal) = detail.day, case .journey(let journey)? = journal.entries.last?.kind else { return nil }
        return MapRoute(way: DayLine.Way(journey.movement), lines: journey.lines, color: detail.person.color)
    }

    // MARK: Panel

    /// What someone's panel needs, which is the same for everyone at the usual size of text.
    private func heights(_ stage: Stage, _ detail: PersonDetail?) -> Panel.Heights {
        if isOffline { return stage.offline }
        guard let detail else { return stage.home }
        let middle = max(stage.home.full, stage.tabBar - detail.needed)
        return Panel.Heights(low: middle, middle: middle, full: stage.home.full)
    }

    private func overMap(_ stage: Stage, detail: PersonDetail?, members: [Person], now: Date) -> some View {
        let isHome = detail == nil && !isOffline, notice = self.notice(now: now), width = stage.size.width
        return PanelHost(
            panel: panel, heights: heights(stage, detail),
            sideways: detail.flatMap { detail in
                turn.order.count < 2 ? nil : Panel.Sideways {
                    turn.carry($0, from: turn.index(of: detail.person.id) ?? 0, width: width)
                } ended: { turnPage(by: PageTurn.step($0, $1)) }
            },
            putAway: detail == nil ? nil : { showGroup() },
            grabber: detail?.person.color.mid ?? .grabber
        ) {
            ZStack(alignment: .top) {
                // Stays where it is under a person, so that going back has nothing to build.
                Kept(key: GroupPanel.Key(stage: stage, group: group, members: members, now: now, notice: notice)) {
                    GroupPanel(panel: panel, stage: stage, group: group, members: members, activities: activities, now: now, notice: notice,
                               select: select, open: { path.append($0) })
                }
                .equatable()
                .opacity(isHome ? 1 : 0)
                .allowsHitTesting(isHome)
                .accessibilityHidden(!isHome)
                if let detail {
                    PersonPanel(panel: panel, stage: stage, turn: turn, detail: detail, other: { id in
                        members.first { $0.id == id }.map { self.detail($0, members: members, width: width, now: now) }
                    }, group: group, isSharing: people.isSharing(with: group.id), actions: actions(for: detail.person, now: now))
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.easeOut(duration: 0.2), value: detail == nil)
            .animation(.easeOut(duration: 0.2), value: isOffline)
        } floating: {
            MapButtons(satellite: satellite, locate: { locate(stage) }, change: { satellite.toggle() })
        }
    }

    /// A row above everyone when your own recording needs you.
    private func notice(now: Date) -> GroupPanel.Notice? {
        if Demo.isOn { return nil }
        let status = status(now: now)
        if let action = status.action { return GroupPanel.Notice(title: status.title, action: action.title) { perform(action) } }
        if !isAlone, !people.isSharing(with: group.id) {
            return GroupPanel.Notice(title: "This group can’t see you", action: "Share") { path.append(.sharing) }
        }
        return nil
    }

    private func actions(for person: Person, now: Date) -> PersonActions {
        PersonActions(
            close: showGroup, directions: { directions(to: person) }, openDay: { path.append(.day(person, now)) }, openSharing: { path.append(.sharing) },
            reload: { Task { await activities.load(person, in: group.id, on: activities.now) } },
            share: { share(!people.isSharing(with: group.id)) }, turn: { turnPage(by: $0) }
        )
    }

    private func select(_ person: Person) {
        guard person.id != memberID else { return }
        if memberID == nil { former = panel.stop }
        turn.open(person.id, in: members)
        panel.pace = Panel.usualPace
        withAnimation(.easeOut(duration: 0.2)) {
            choosing = false
            memberID = person.id
        }
        panel.move(to: .middle)
    }

    private func showGroup() {
        guard memberID != nil else { return }
        panel.pace = 0.3
        withAnimation(.easeOut(duration: 0.2)) { memberID = nil }
        panel.move(to: former)
        // Only this one move is quicker.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            panel.pace = Panel.usualPace
        }
    }

    /// To the next person, to the one before, or back to where this one was.
    private func turnPage(by step: Int) {
        guard let id = memberID, let index = turn.index(of: id) else { return }
        let next = min(turn.order.count - 1, max(0, index + step))
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.86)) {
            turn.at = CGFloat(next)
            memberID = turn.order[next]
        }
        if next != index { UISelectionFeedbackGenerator().selectionChanged() }
    }

    /// Stopping is asked about first, because the others notice it. Starting again is not.
    private func share(_ isOn: Bool) {
        let people = people, group = group
        if isOn { people.setSharing(true, with: group.id); return }
        question = Question(icon: "locate", title: "Pause your sharing?", text: "\(group.name) stops seeing where you are until you turn it back on.",
                            yes: "Pause my sharing") { people.setSharing(false, with: group.id) }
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
