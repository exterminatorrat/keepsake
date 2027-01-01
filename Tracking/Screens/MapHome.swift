import MapKit
import SwiftUI
import UIKit

enum Route: Hashable {
    case activity
    case day(Person, Date)
    case groupDay(Date)
    case item(ActivityItem)
    case settings(SettingsPage)
    /// Making a group, joining or inviting, over everything else.
    case entry(EntryStep)
}

/// The map with everyone on it, and one panel over it: about the group, or about one person when you pick them.
struct MapHome: View {
    let tracker: TrackingService
    let activities: Activities
    @State private var path: [Route]
    /// The card with all groups, and the one with the map's styles.
    @State private var choosing: Growth
    @State private var styling = Growth(.drops, delay: 0.15)
    @State private var memberID: Person.ID?
    /// Settings lie over everything, and keep their own way back.
    @State private var slide: SheetSlide
    @State private var settings: [Route]
    @State private var groupID: SharingGroup.ID?
    @State private var tab: HomeTab
    /// Making a group, joining one or inviting someone.
    @State private var entry = Entry()
    /// Whether the recording starts with the map, because sharing was just chosen on the way in.
    private let starts: Bool
    @State private var panel: Panel

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("askedForAlways") private var askedForAlways = false
    /// Where the map was last sent. The panel has no say in it.
    @State private var target: MapTarget?
    @State private var hand = MapHand()
    @State private var order = PeopleOrder()
    @State private var look: MapLook
    @State private var scene: MapScene
    @State private var turn = PageTurn()
    @State private var shelf = DetailShelf()
    @State private var rehearsal = Rehearsal.waits
    /// The height the group's panel goes back to.
    @State private var former = Panel.Stop.middle
    @State private var question: Question?
    @ScaledMetric private var textScale: CGFloat = 1
    @State private var wantsStart = false

    init(tracker: TrackingService, activities: Activities, path: [Route] = [], choosing: Bool = false, memberID: Person.ID? = nil,
         stop: Panel.Stop? = nil, groupID: SharingGroup.ID? = nil, starts: Bool = false, tab: HomeTab = .groups, styling: Bool = false, settings: [Route]? = nil) {
        self.tracker = tracker
        self.activities = activities
        _path = State(initialValue: path)
        _choosing = State(initialValue: Growth(.folds, isShown: choosing))
        _styling = State(initialValue: Growth(.drops, delay: 0.15, isShown: styling))
        _slide = State(initialValue: SheetSlide(isShown: settings != nil))
        _settings = State(initialValue: settings ?? [])
        let look = Demo.look ?? MapLook.saved()
        _look = State(initialValue: look)
        _scene = State(initialValue: MapScene(look))
        _memberID = State(initialValue: memberID)
        _groupID = State(initialValue: groupID)
        self.starts = starts
        _tab = State(initialValue: tab)
        _panel = State(initialValue: Panel(stop ?? .middle))
    }

    /// Someone's panel is drawn once before anyone asks for it.
    private enum Rehearsal { case waits, runs, done }

    private var people: any PeopleSource { activities.people }
    private var group: SharingGroup { people.groups.first { $0.id == groupID } ?? people.groups.first ?? Self.alone }
    /// The map also works before you share it with anyone.
    static let alone = SharingGroup(id: Activities.you, name: "Just you", memberCount: 1)
    private var isAlone: Bool { group.id == Self.alone.id }
    /// Also while a question from iOS or Control Centre lies over the map, because the map still shows behind it.
    private var isOnScreen: Bool { phase != .background }
    private var isConnected: Bool { if case .offline = people.sync { false } else { true } }
    /// Without a connection everyone stays where they were, and the heading says when that was.
    private var offline: GroupPanel.Offline? {
        isConnected || isAlone ? nil : GroupPanel.Offline(since: people.refreshedAt ?? everyone.filter { !$0.isYou }.compactMap(\.lastConnected).max())
    }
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
        .overlay { QuestionCard.Place(question: $question) }
        .accessibilityHidden(slide.isShown || entry.isShown)
        .overlay {
            if slide.isShown {
                SettingsSheet(slide: slide, path: $settings, sharing: YourSharing(tracker: tracker, activities: activities), group: group, you: you)
                    .accessibilityHidden(entry.isShown)
            }
        }
        .overlay { if let step = entry.step { EntryView(step: step, isNeeded: false, entry: entry, world: world) {} } }
        .environment(\.colorScheme, .light)
        .environment(\.openRoute) { go($0) }
        .environment(\.showGroup) { show($0) }
        #if DEBUG && targetEnvironment(simulator)
        .onChange(of: SimulatorFamilyTest.map.group) { _, id in groupID = id }
        #endif
        .environment(\.startRecording) { startRecording() }
        .task { if starts { startRecording() } }
        .task(id: Refresh(state: tracker.state, onScreen: isOnScreen, group: group.id)) { await refresh() }
        .task(id: Watch(onScreen: isOnScreen, group: group.id)) { if isOnScreen { await people.watch(group.id) } }
        .task(id: members.contains { $0.position != nil }) { await rehearse() }
        .onChange(of: tracker.permission) { continueStart() }
        .onChange(of: look) { if !Demo.isOn { look.save() } }
        // Only the clock and the battery above all this turn white.
        .preferredColorScheme(!entry.isShown && (slide.isOpen || tab == .groups && scene.isDark) ? .dark : .light)
        .onChange(of: phase) { continueStart() }
    }

    /// Pages about the map go over it, and everything about sharing opens in settings.
    private func go(_ route: Route) {
        switch route {
        case .settings: openSettings([route])
        case .entry(let step): entry.open(step, calm: reduceMotion)
        default: path.append(route)
        }
    }

    /// Back to the map, with this group on it.
    private func show(_ id: SharingGroup.ID?) {
        slide.close()
        choosing.close()
        path = []
        memberID = nil
        groupID = id
        tab = .groups
        panel.move(to: .middle, animated: false)
    }

    private var world: EntryWorld {
        EntryWorld(account: nil, sharing: YourSharing(tracker: tracker, activities: activities)) { id, starts in
            show(id)
            GroupsOpened.add(id)
            entry.leave(calm: reduceMotion)
            if starts { startRecording() }
        }
    }

    private func openSettings(_ path: [Route] = []) {
        settings = path
        slide.open(calm: reduceMotion)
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
        case .settings, .entry: EmptyView()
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
            Group {
                map(stage, detail: detail, members: members, now: now)
                overMap(stage, detail: detail, members: members, now: now)
            }
            .accessibilityHidden(tab != .groups)
            TabBar(height: stage.tabs, chosen: tab, choose: choose)
                .offset(y: stage.tabBar)
                .leaves(styling.isOpen, by: stage.tabs + 40)
            top(stage).accessibilityHidden(tab != .groups)
            if tab != .groups {
                TabPage(tab: tab, size: CGSize(width: stage.size.width, height: stage.tabBar), top: stage.controls, you: you.likeness).id(tab).transition(.opacity)
            }
            if styling.isShown {
                MapStyleCard(stage: stage, button: MapButtons.lower(stage.size.height - heights(stage, detail)[panel.stop], width: stage.size.width),
                             growth: styling, scene: scene, look: $look)
            }
            if choosing.isShown {
                GroupPicker(stage: stage, people: people, group: group, isDark: scene.isDark, growth: choosing) { page in
                    choosing.close()
                    entry.open(page, calm: reduceMotion)
                } choose: { id in
                    if id != group.id, memberID != nil { showGroup() }
                    groupID = id
                    GroupsOpened.add(id)
                    choosing.close()
                }
            }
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
        .onChange(of: Aim(person: memberID, group: group.id, stage: stage, placed: Set(members.filter { $0.position != nil }.map(\.id)))) { old, new in
            // A screen that gets its real size or margins only now was never seen with the others.
            let isSameScreen = old.stage == new.stage
            if old.isSameView(as: new), !old.placed.isEmpty {
                // Makes room for whoever has just come, and never because someone has gone.
                if memberID == nil, !hand.hasMoved, !new.placed.isSubset(of: old.placed) { go(to: aim(stage, detail, members)) }
            } else if isSameScreen, old.person != new.person, old.group == new.group {
                // Going back leaves the map alone, and someone without a place has nowhere to go.
                if person?.position != nil { go(to: aim(stage, detail, members)) }
            } else if isSameScreen || !hand.hasMoved { go(to: aim(stage, detail, members), glides: isSameScreen) }
        }
        .onChange(of: everyone.compactMap { $0.position?.point }) { _, points in makeRoom(for: points, stage, members) }
    }

    /// A tap on the tab that is open goes back to where it began.
    private func choose(_ next: HomeTab) {
        guard next == tab else { return withAnimation(.easeOut(duration: 0.2)) { tab = next } }
        guard tab == .groups else { return }
        if memberID == nil { panel.move(to: .middle) } else { showGroup() }
    }

    private func top(_ stage: Stage) -> some View {
        HomeTop(stage: stage, group: group, isDark: scene.isDark, choosing: choosing, settings: { openSettings() }) {
            choosing.open(calm: reduceMotion)
            Task { await people.lookAround() }
        }
    }

    // MARK: Map

    /// What moves the map. Nothing else may, least of all the panel.
    private struct Aim: Equatable {
        let person: Person.ID?
        let group: SharingGroup.ID
        let stage: Stage
        /// Everyone who has a place. Yours often comes a moment after the others'.
        let placed: Set<Person.ID>

        /// Whether only the people on the map are others than before.
        func isSameView(as other: Aim) -> Bool { person == other.person && group == other.group && stage == other.stage }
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

    /// Steps aside when someone walks behind a button or off the edge, and only if that shows more people than before.
    private func makeRoom(for points: [DayJournal.Point], _ stage: Stage, _ members: [Person]) {
        guard memberID == nil, !hand.hasMoved, let target, !target.keepsZoom, let point = chosenPoint(members),
              MKMapPoint(point.coordinate).distance(to: target.place) < 25, let next = aim(stage, nil, members) else { return }
        if next.clear(points, stage: stage) > target.clear(points, stage: stage) { go(to: next) }
    }

    private func locate(_ stage: Stage) {
        guard let point = you.position?.point else { openSettings([.settings(.sharing(group.id))]); return }
        go(to: MapTarget(place: MKMapPoint(point.coordinate), fit: MapFit(spot: MapTarget.tip(memberID == nil ? .usual : .chosen, stage))))
    }

    private func map(_ stage: Stage, detail: PersonDetail?, members: [Person], now: Date) -> some View {
        let marks = members.compactMap { person in
            person.position.map {
                MapMark(person: person, point: $0.point, isLive: person.isLive(now: now),
                        size: memberID == nil ? .usual : person.id == memberID ? .chosen : .others)
            }
        }
        return PeopleMap(marks: marks, route: detail.flatMap(route), target: target ?? aim(stage, detail, members), look: look, scene: scene,
                         // Apple's words stay above the card with the styles too, so that nothing shifts when it opens.
                         bottom: max(stage.size.height - stage.home.low, 8 + MapStyleCard.usualHeight), hand: hand, select: select) { if memberID != nil { showGroup() } }
            .onAppear { scene.spot = CGPoint(x: stage.size.width / 2, y: (stage.controls + Stage.control + stage.home.middle) / 2) }
    }

    /// The journey someone is still on.
    private func route(_ detail: PersonDetail) -> MapRoute? {
        guard detail.words.isLive, case .ready(let journal) = detail.day, case .journey(let journey)? = journal.entries.last?.kind else { return nil }
        return MapRoute(way: DayLine.Way(journey.movement), lines: journey.lines, color: detail.person.color)
    }

    // MARK: Panel

    /// What someone's panel needs, which is the same for everyone at the usual size of text.
    private func heights(_ stage: Stage, _ detail: PersonDetail?) -> Panel.Heights {
        guard let detail else { return stage.home }
        let middle = max(stage.home.full, stage.tabBar - detail.needed)
        return Panel.Heights(low: middle, middle: middle, full: stage.home.full)
    }

    private func overMap(_ stage: Stage, detail: PersonDetail?, members: [Person], now: Date) -> some View {
        let isHome = detail == nil, notice = self.notice(now: now), offline = self.offline, width = stage.size.width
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
                if isHome, rehearsal == .runs, let person = members.first {
                    PersonRehearsal(detail: self.detail(person, members: members, width: width, now: now), group: group)
                }
                // Stays where it is under a person, so that going back has nothing to build.
                Kept(key: GroupPanel.Key(stage: stage, group: group, members: members, now: now, offline: offline, notice: notice)) {
                    GroupPanel(panel: panel, stage: stage, group: group, members: members, activities: activities, now: now, offline: offline, notice: notice,
                               select: select, open: { go($0) })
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
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.easeOut(duration: 0.2), value: detail == nil)
        } floating: {
            MapButtons(style: look.style, isDark: scene.isDark, styling: styling, locate: { locate(stage) }, change: { styling.open(calm: reduceMotion) })
        }
        .leaves(styling.isOpen, by: stage.size.height)
    }

    /// A row above everyone when your own recording needs you.
    private func notice(now: Date) -> GroupPanel.Notice? {
        if Demo.isOn { return nil }
        let status = status(now: now)
        if let action = status.action { return GroupPanel.Notice(title: status.title, action: action.title) { perform(action) } }
        if !isAlone, !people.isSharing(with: group.id) {
            return GroupPanel.Notice(title: "This group can’t see you", action: "Share") { openSettings([.settings(.sharing(group.id))]) }
        }
        return nil
    }

    private func actions(for person: Person, now: Date) -> PersonActions {
        PersonActions(
            close: showGroup, directions: { directions(to: person) }, openDay: { path.append(.day(person, now)) }, openSharing: { openSettings([.settings(.sharing(group.id))]) },
            reload: { Task { await activities.load(person, in: group.id, on: activities.now) } },
            share: { share(!people.isSharing(with: group.id)) }, turn: { turnPage(by: $0) }
        )
    }

    private func select(_ person: Person) {
        guard person.id != memberID else { return }
        if memberID == nil { former = panel.stop }
        turn.open(person.id, in: members)
        panel.pace = Panel.usualPace
        choosing.close()
        withAnimation(.easeOut(duration: 0.2)) {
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
        question = Question(title: "Pause your sharing?", text: "\(group.name) stops seeing where you are until you turn it back on.",
                            no: "Keep sharing", yes: "Pause") { people.setSharing(false, with: group.id) }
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

    /// Once the map has settled, and never while a finger is on the panel.
    private func rehearse() async {
        guard rehearsal == .waits, members.contains(where: { $0.position != nil }) else { return }
        repeat { try? await Task.sleep(for: .seconds(1)) } while panel.isHeld && !Task.isCancelled
        guard !Task.isCancelled else { return }
        rehearsal = memberID == nil ? .runs : .done
        try? await Task.sleep(for: .milliseconds(300))
        rehearsal = .done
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

    /// A picture of the design records nothing.
    private func startRecording() { if !Demo.isOn, tracker.state == .off || tracker.state == .permissionRequired { perform(.start) } }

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
