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
    private enum ChromeHandoff: Equatable {
        case leaving(UUID)
        case entering(UUID)

        var removesChrome: Bool {
            if case .leaving = self { true } else { false }
        }
    }

    @MainActor @Observable
    fileprivate final class CameraState {
        var position = MapCameraPosition.automatic
        var observed: MapCamera?
        var projection: MKMapRect?
    }

    private struct MapViewport<Content: View>: View {
        @Bindable var camera: CameraState
        @ViewBuilder let content: (Binding<MapCameraPosition>, MKMapRect?) -> Content

        var body: some View { content($camera.position, camera.projection) }
    }

    let tracker: TrackingService
    let activities: Activities
    @State var path: [Route] = []
    @State var expanded = false
    @State var compact = false
    @State var choosing = false
    @State var memberID: Person.ID?
    @State var stop = Stop.middle
    @State var showSettings = false
    @State var groupID: SharingGroup.ID?
    @State var later: String?

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @AccessibilityFocusState(for: .voiceOver) private var focusedHomeControl: HomeControl?
    @AppStorage("askedForAlways") private var askedForAlways = false
    @State private var mapCamera = CameraState()
    @State private var chromeHandoff: ChromeHandoff?
    @State private var pickerExit: UUID?
    @State private var circleConfirmation: UUID?
    @State private var previousMember: Person.ID?
    @State private var flying: MapFlight?
    #if DEBUG && targetEnvironment(simulator)
    @State private var cameraTrace = DemoCameraTrace()
    #endif
    /// The place the map was last sent to.
    @State private var aimed: Aimed?
    @State private var isMapReady = false
    @State private var satellite = false
    /// How far a finger has moved the sheet, and the people beside it.
    @State private var drag: CGFloat = 0
    @State private var paging = MemberPaging()
    @State private var pagePosition: CGFloat = 0
    @State private var isSliding = false
    @State private var atListStart = true
    @State private var memberAtTop: [Int: Bool] = [:]
    @State private var wantsStart = false
    @State private var offlineSeen = false
    @State private var memberRings: [String: Int] = [:]

    private enum HomeControl: Hashable { case group, settings }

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
    private var motion: Animation? { reduceMotion ? nil : MapStyleTokens.detentSnap }

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        let _ = DemoCameraTrace.evaluated(.mapHome)
        #endif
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
        .accessibilityHidden(later != nil)
        .overlay { if let later { LaterDialog(name: later) { self.later = nil } } }
        .environment(\.comesLater) { later = $0 }
        .environment(\.openRoute) { path.append($0) }
        .environment(\.showGroup) { id in
            setSettings(false)
            path = []
            chromeHandoff = nil
            memberID = nil
            previousMember = nil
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
        .onChange(of: textSize.isAccessibilitySize, initial: true) { _, accessible in
            if accessible, memberID != nil { stop = .detail }
        }
        .onChange(of: ringRoster, initial: true) { _, roster in
            guard let roster else { return }
            let ordered = people.people(in: group.id) + [you]
            guard ordered.count == group.memberCount else { return }
            memberRings = MemberRingSlots(group: roster.group, orderedPeople: ordered).values
        }
        .onChange(of: showSettings) { wasOpen, open in
            if UIAccessibility.isVoiceOverRunning, wasOpen && !open && path.isEmpty { focusedHomeControl = .settings }
        }
        .onChange(of: choosing) { _, _ in
            if UIAccessibility.isVoiceOverRunning, path.isEmpty { focusedHomeControl = .group }
        }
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
    private var members: [Person] {
        (people.people(in: group.id) + [you]).map { person in
            guard let color = memberRings[person.id.uuidString] else { return person }
            var styled = person
            styled.look = color
            return styled
        }
    }

    private struct RingRoster: Equatable {
        let group: SharingGroup.ID
        let people: [Person.ID]
        let expectedCount: Int
    }

    private var ringRoster: RingRoster? {
        guard !Demo.isOn, !isAlone else { return nil }
        return RingRoster(group: group.id, people: people.people(in: group.id).map(\.id), expectedCount: group.memberCount)
    }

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
        let places = people.places(in: group.id)
        if !isConnected, !person.isYou, person.sharing == .on, let position = person.position {
            let place = places.first { $0.contains(position.point) }?.name ?? activities.roads.near(position.point)
            return Presence(title: "Last known location", second: place,
                            third: "Updated \(RecordingStatus.age(position.seenAt, now: now))", tag: .lastKnown)
        }
        return Presence(person, journal: activities.journal(person, in: group.id, on: now), places: places,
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
        #if DEBUG && targetEnvironment(simulator)
        DemoCameraTrace.evaluated(.chrome)
        #endif
        let person = members.first { $0.id == memberID }
        let showsChrome = chromeHandoff?.removesChrome != true
        let showsHome = person == nil && showsChrome
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                map(stage, members: members, now: now)
                    .frame(width: stage.size.width, height: stage.size.height)
                    .zIndex(-1)
                if isOffline { Design.Palette.offlineScrim.allowsHitTesting(false) }
                if showsHome {
                    Moving(value: homeRim(stage)) { rim in
                        mapButtons(y: stage.homeMapControlY(rim), stage: stage)
                            .opacity(max(0, 1 - homeProgress(stage, rim) * 3))
                    }
                    .allowsHitTesting(!expanded)
                    .accessibilityHidden(expanded)
                    Moving(value: homeRim(stage)) { rim in
                        MapStyleTokens.sheetScrim.opacity(homeProgress(stage, rim)).allowsHitTesting(false)
                    }
                    homeSheet(stage, members: members, now: now)
                        .transition(chromeTransition(distance: stage.size.height - homeRim(stage)))
                    if isOffline { offline(stage, now: now) }
                    TabBar(bottom: stage.bottom) { withAnimation(motion) { expanded = false; compact = false } }
                        .offset(y: stage.tabBar)
                        .transition(chromeTransition(distance: stage.size.height - stage.tabBar))
                }
                if let person, showsChrome {
                    Moving(value: memberProgress(stage)) { progress in
                        mapButtons(y: stage.mapControlY, stage: stage)
                            .opacity(min(1, max(0, 2 - progress)))
                        MapStyleTokens.sheetScrim.opacity(max(0, progress - 1)).allowsHitTesting(false)
                    }
                    .allowsHitTesting(stop != .detail)
                    .accessibilityHidden(stop == .detail)
                    memberSheet(stage, person: person, members: members, now: now)
                        .transition(chromeTransition(distance: stage.size.height - memberRim(stage, memberProgress(stage))))
                        #if DEBUG && targetEnvironment(simulator)
                        .onAppear { cameraTrace.chrome("member-sheet-mounted") }
                        #endif
                    memberTop(stage, person: person, now: now)
                        .transition(.identity)
                }
            }
            .accessibilityHidden(choosing || showSettings)
            .allowsHitTesting(!choosing && !showSettings)
            if choosing || showSettings {
                MapStyleTokens.modalScrim
                    .contentShape(.rect)
                    .onTapGesture { choosing ? setChoosing(false) : setSettings(false) }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                    .zIndex(1)
            }
            if showsHome {
                Moving(value: homeRim(stage)) { rim in
                    homeTop(stage)
                        .opacity(max(0, 1 - homeProgress(stage, rim) * 1.3))
                }
                    .accessibilityHidden(showSettings || expanded)
                    .allowsHitTesting(!showSettings && !expanded)
                    .transition(.identity)
                    .zIndex(showSettings ? 0.5 : 2)
            }
            if showSettings {
                SettingsScreen(tracker: tracker, activities: activities, group: group, close: { setSettings(false) })
                    .frame(height: stage.size.height - stage.settingsTop)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: Design.Radius.settings,
                                                     topTrailingRadius: Design.Radius.settings))
                    .offset(y: stage.settingsTop)
                    .accessibilityAddTraits(.isModal)
                    .transition(panelTransition(edge: .bottom))
                    .zIndex(3)
            }
        }
        .clipped()
        .onAppear { aim(stage, animated: false) }
        .onChange(of: chosenMember(members)) { old, new in
            if old?.id == new?.id { follow(stage) }
        }
        .onChange(of: Aim(person: memberID, group: group.id, expanded: expanded, compact: compact, stop: stop, stage: stage,
                          hasPlace: chosenMember(members) != nil)) { old, new in
            aim(stage, animated: true, fly: old.person != new.person && new.person != nil)
        }
        .onChange(of: reduceMotion) { _, enabled in
            if enabled, aimed != nil, !mapCamera.position.positionedByUser { aim(stage, animated: false) }
        }
    }

    private func panelTransition(edge: Edge) -> AnyTransition {
        reduceMotion ? .identity : .move(edge: edge).combined(with: .opacity)
    }

    private func chromeTransition(distance: CGFloat) -> AnyTransition {
        reduceMotion ? .identity : .offset(y: max(0, distance))
    }

    private struct Aim: Equatable {
        let person: Person.ID?
        let group: SharingGroup.ID
        let expanded: Bool
        let compact: Bool
        let stop: Stop
        let stage: Stage
        let hasPlace: Bool
    }

    // MARK: Map

    /// The part of the map nothing covers, whose middle holds the person in view.
    private func clear(_ stage: Stage) -> (top: CGFloat, bottom: CGFloat) {
        let height = stage.size.height
        guard memberID != nil else { return expanded ? (0, height - stage.homeExpanded) : (0, height - (compact ? stage.homeCompact : stage.homeRest)) }
        return switch stop {
        case .card: (108, height - stage.memberCard)
        case .middle: (108, height - stage.memberMiddle)
        case .detail: (stage.memberDetail - 34, height - stage.memberDetail)
        }
    }

    private func aim(_ stage: Stage, animated: Bool, fly: Bool = false) {
        let shown = members.filter { $0.position != nil }
        #if DEBUG && targetEnvironment(simulator)
        if Demo.screen == "interaction-entry-centered" {
            if !animated, memberID == nil, let point = shown.first(where: { $0.id == SampleFamily.leon })?.position?.point {
                mapCamera.position = .camera(MapCamera(centerCoordinate: point.coordinate,
                    distance: Self.scale * stage.size.height / (2 * tan(.pi / 12))))
                isMapReady = true
            }
            return
        }
        #endif
        guard let point = chosenMember(shown)?.point else {
            aimed = nil
            flying = nil
            if let observed = mapCamera.observed { mapCamera.position = .camera(observed) }
            isMapReady = true
            return
        }
        let place = MKMapPoint(point.coordinate)
        let others = shown.compactMap { $0.position?.point }.filter { $0 != point }.map { MKMapPoint($0.coordinate) }
        look(at: place, fit: fit(place, others, stage), stage, animated: animated, fly: fly)
    }

    private struct ChosenMember: Equatable {
        let id: Person.ID
        let point: DayJournal.Point
    }

    private func chosenMember(_ members: [Person]) -> ChosenMember? {
        let chosen = if let memberID { members.first { $0.id == memberID } } else { members.first { $0.position != nil } }
        guard let person = chosen,
              let point = person.position?.point else { return nil }
        return ChosenMember(id: person.id, point: point)
    }

    /// Keeps up with someone who moves, until you look elsewhere yourself.
    private func follow(_ stage: Stage) {
        guard flying == nil, !mapCamera.position.positionedByUser, let point = chosenMember(members)?.point else { return }
        if let aimed, MKMapPoint(point.coordinate).distance(to: aimed.place) < 25 { return }
        aim(stage, animated: true)
    }

    private func look(at place: MKMapPoint, fit: MapFit, _ stage: Stage, animated: Bool, fly: Bool = false) {
        let origin = fly && animated && !reduceMotion ? mapCamera.observed : nil
        let hop = origin.map { CLLocation(latitude: $0.centerCoordinate.latitude, longitude: $0.centerCoordinate.longitude)
            .distance(from: CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)) }
        let arc = hop.flatMap { MapFlight.arc(hop: $0, destination: Double(Self.scale * stage.size.height)) }
        let target = Aimed(place: place, fit: fit, arc: arc)
        aimed = target
        flying = arc == nil ? nil : target.flight
        #if DEBUG && targetEnvironment(simulator)
        if let origin, let arc {
            cameraTrace.begin(camera: origin, destination: view(of: target, stage), seconds: MapStyleTokens.cameraFlightTime(arc.travel))
        } else { cameraTrace.finish("superseded") }
        #endif
        if arc == nil {
            withAnimation(animated ? motion : nil) { mapCamera.position = .camera(view(of: target, stage)) }
        }
    }

    /// Everyone near the person in view, between the top buttons and the sheet.
    private func fit(_ place: MKMapPoint, _ others: [MKMapPoint], _ stage: Stage) -> MapFit {
        // An open card is about one person, whose picture stands on its edge.
        guard memberID == nil else { return MapFit(spot: middle(stage)) }
        let sheet = compact ? stage.homeCompact : stage.homeRest
        guard !expanded else { return MapFit(spot: middle(stage)) }
        let unit = MKMapPointsPerMeterAtLatitude(place.coordinate.latitude) * Self.scale
        let person = MapFit.Pin(radius: 36.5, below: 66.5)
        let around = others.map { other in
            MapFit.Pin(offset: CGSize(width: (other.x - place.x) / unit, height: (other.y - place.y) / unit),
                       radius: MapStyleTokens.mapAvatarDiameter / 2)
        }
        let top = stage.top + 84
        let buttons = CGRect(x: stage.size.width - 68, y: sheet - 123, width: 52, height: 113)
        let label = CGRect(x: 0, y: sheet - 30, width: 116, height: 30)
        return .around(person, others: around, spot: middle(stage), room: MapFit.Room(
            free: CGRect(x: 8, y: top, width: stage.size.width - 16, height: sheet - 4 - top), taken: [buttons, label]
        ))
    }

    private struct Aimed {
        let place: MKMapPoint
        let fit: MapFit
        let arc: MapFlight.Arc?
        let flight = MapFlight()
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
    private func view(of target: Aimed, _ stage: Stage, zoom: CGFloat = 1, nudge: CGSize = .zero) -> MapCamera {
        let scale = Self.scale * target.fit.spread
        let unit = MKMapPointsPerMeterAtLatitude(target.place.coordinate.latitude) * scale
        let spot = target.fit.spot
        // The map's own middle lies between the top of the screen and the sheet.
        let middle = CGPoint(x: stage.size.width / 2, y: (stage.size.height - clear(stage).bottom - 4) / 2)
        let center = MKMapPoint(x: target.place.x + unit * (nudge.width + middle.x - spot.x), y: target.place.y + unit * (nudge.height + middle.y - spot.y))
        // Apple's camera sees 30 degrees from top to bottom.
        let distance = scale * stage.size.height / (2 * tan(.pi / 12)) * zoom
        return MapCamera(centerCoordinate: center.coordinate, distance: distance)
    }

    /// While it is being laid out, Apple's map can come to rest at another zoom or beside the place.
    /// This reads what is on screen once it stops moving, and sends the map there again until both are right.
    private func settle(_ map: MapProxy, _ stage: Stage) async {
        guard let target = aimed else { return }
        if let arc = target.arc, let origin = mapCamera.observed {
            await fly(from: origin, to: view(of: target, stage), arc: arc, flight: target.flight)
            return
        }
        var last: Reading?, waits = 0, tries = 0, nudge = CGSize.zero
        while tries < 6 {
            try? await Task.sleep(for: .milliseconds(100))
            guard target.flight.isCurrent(aimed?.flight, cancelled: Task.isCancelled) else { return }
            guard !mapCamera.position.positionedByUser else { break }
            waits += 1
            let now = reading(map, target)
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
            let next = MapCameraPosition.camera(view(of: target, stage, zoom: 1 + CGFloat(tries) / 10_000, nudge: nudge))
            if isMapReady { withAnimation(motion) { mapCamera.position = next } } else { mapCamera.position = next }
        }
        isMapReady = true
    }

    private func fly(from origin: MapCamera, to end: MapCamera, arc: MapFlight.Arc, flight: MapFlight) async {
        let start = ContinuousClock.now
        let duration = MapStyleTokens.cameraFlightTime(arc.travel)
        while flight.isCurrent(aimed?.flight, cancelled: Task.isCancelled), flying == flight {
            let elapsed = start.duration(to: .now).components
            let progress = min(1, (Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18) / duration)
            let fraction = MapFlight.routeFraction(at: progress)
            let center = CLLocationCoordinate2D(
                latitude: origin.centerCoordinate.latitude + (end.centerCoordinate.latitude - origin.centerCoordinate.latitude) * fraction,
                longitude: MapFlight.longitude(from: origin.centerCoordinate.longitude, to: end.centerCoordinate.longitude, fraction: fraction))
            let heading = MapFlight.longitude(from: origin.heading, to: end.heading, fraction: fraction)
            let next = progress == 1 ? end : MapCamera(centerCoordinate: center,
                distance: arc.distance(from: origin.distance, to: end.distance, at: progress),
                heading: heading < 0 ? heading + 360 : heading, pitch: origin.pitch * (1 - fraction))
            var update = Transaction(animation: nil)
            update.disablesAnimations = true
            withTransaction(update) { mapCamera.position = .camera(next) }
            #if DEBUG && targetEnvironment(simulator)
            cameraTrace.update(next, source: "command")
            #endif
            if progress == 1 { break }
            try? await Task.sleep(for: MapStyleTokens.cameraFrameInterval)
        }
        guard flight.isCurrent(aimed?.flight, cancelled: Task.isCancelled), flying == flight else { return }
        flying = nil
        #if DEBUG && targetEnvironment(simulator)
        try? await Task.sleep(for: .milliseconds(150))
        if flight.isCurrent(aimed?.flight, cancelled: Task.isCancelled) { cameraTrace.finish("timeline-ended") }
        #endif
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
        let pins = isOffline ? [] : members.filter { $0.position != nil && !($0.id == memberID && stop == .detail && flying == nil) }
        return MapViewport(camera: mapCamera) { position, projection in
            MapReader { proxy in
                Map(position: position) {
                    ForEach(pins) { person in
                        if let position = person.position, !person.isLive(now: now) {
                            MapCircle(center: position.point.coordinate, radius: max(40, position.accuracy))
                                .foregroundStyle(MapStyleTokens.staleArea).stroke(MapStyleTokens.staleOutline, lineWidth: 1)
                        }
                    }
                }
                .mapStyle(satellite ? .hybrid(elevation: .flat) : .quiet)
                .mapControlVisibility(.hidden)
                .safeAreaPadding(EdgeInsets(top: 0, leading: Self.sidePadding,
                                            bottom: chromeHandoff == nil ? clear.bottom + 4 : 0, trailing: Self.sidePadding))
                .animation(motion, value: clear.bottom)
                .animation(nil, value: chromeHandoff != nil)
                .onMapCameraChange(frequency: .continuous) { update in
                    mapCamera.observed = update.camera
                    mapCamera.projection = update.rect
                    #if DEBUG && targetEnvironment(simulator)
                    cameraTrace.update(update.camera, source: "map")
                    #endif
                }
                .onChange(of: position.wrappedValue.positionedByUser) { _, userPositioned in
                    if userPositioned, flying != nil {
                        flying = nil
                        #if DEBUG && targetEnvironment(simulator)
                        cameraTrace.finish("user-interrupted")
                        #endif
                    }
                }
                .overlay(alignment: .topLeading) {
                    projectedPins(pins, chosen: chosen, proxy: proxy, projection: projection, stage: stage, now: now)
                }
                .task(id: aimed?.flight) { await settle(proxy, stage) }
            }
        }
        .overlay { MapStyleTokens.mapLoading.opacity(isMapReady ? 0 : 1).animation(reduceMotion ? nil : MapStyleTokens.mapReveal, value: isMapReady).allowsHitTesting(false) }
    }

    private func projectedPins(_ pins: [Person], chosen: Person.ID?, proxy: MapProxy,
                               projection: MKMapRect?, stage: Stage, now: Date) -> some View {
        let roof = stage.chromeTop
        let floor = if memberID == nil { homeRim(stage) }
                    else { memberRim(stage, memberProgress(stage)) }
        let viewport = CGRect(x: 0, y: roof, width: stage.size.width, height: max(0, floor - roof))
        let isMember = memberID != nil
        let departure = flying == nil ? nil : previousMember
        let tap = Design.Size.tap, inset = Design.Size.mapInset
        let buttons = CGRect(x: stage.size.width - inset - tap, y: isMember ? stage.mapControlY : stage.homeMapControlY(floor),
                             width: tap, height: tap * 2 + Design.Size.controlGap)
        let left = CGRect(x: inset, y: stage.mapChromeTop, width: tap, height: tap)
        let headWidth = stage.size.width - 2 * (tap + inset + Design.Space.xs)
        let center = CGRect(x: (stage.size.width - headWidth) / 2, y: stage.mapChromeTop, width: headWidth, height: tap)
        let obstacles: [CGRect] = if isMember {
            [left] + (textSize.isAccessibilitySize ? [] : [center]) + (stop != .detail ? [buttons] : [])
        } else if !expanded {
            [left, left.offsetBy(dx: stage.size.width - 2 * inset - tap, dy: 0), center, buttons]
        } else { [] }
        let legal = MapEdgeLayout.attribution(atFloor: floor, actualMapFloor: stage.size.height - clear(stage).bottom)
        let placements = pins.compactMap { person -> (person: Person, point: CGPoint)? in
            guard let coordinate = person.position?.point.coordinate, let projection, projection.width > 0, projection.height > 0 else { return nil }
            if let point = proxy.convert(coordinate, to: .local), point.x.isFinite, point.y.isFinite {
                return (person, CGPoint(x: point.x + Self.sidePadding, y: point.y))
            }
            let point = MKMapPoint(coordinate)
            let dx = (point.x - projection.midX).remainder(dividingBy: MKMapRect.world.width)
            return (person, CGPoint(x: stage.size.width * (0.5 + dx / projection.width),
                                    y: stage.size.height * (point.y - projection.minY) / projection.height))
        }
        .sorted { pinOrder($0.person.id, chosen, departure) > pinOrder($1.person.id, chosen, departure) }
        let padded = obstacles.map { $0.insetBy(dx: -Design.Space.xs, dy: -Design.Space.xs) }
        let badges = MapEdgeLayout.badges(for: placements.map(\.point), in: viewport, avoiding: padded + [legal])
        let positioned = zip(placements, badges).map { pair, badge in
            MapPinPlacement(person: pair.person, point: pair.point, badge: badge)
        }
        return ZStack {
            ForEach(positioned.reversed()) { placement in
                let (person, point, badge) = (placement.person, placement.point, placement.badge)
                let target = badge?.target ?? point
                let center = badge?.center ?? point
                let compact = badge?.compactness ?? 0
                let isLive = (person.isYou || isConnected) && person.isLive(now: now)
                if badge != nil || viewport.contains(point) {
                    Button {
                        if memberID == person.id { aim(stage, animated: true) } else { select(person) }
                    } label: {
                        let selected = person.id == chosen
                        let size = compact > 0.5 ? MapEdgeLayout.touch : MapStyleTokens.pinTarget
                        ZStack {
                            pin(person, isChosen: selected, isLive: isLive,
                                showsName: center.y - 66 > stage.chromeTop && center.x > 50 && center.x < stage.size.width - 50)
                                .scaleEffect(mix(1, 0.38, compact))
                                .opacity(1 - compact)
                            Avatar(look: person.look, size: Design.Size.edgeAvatar - 4)
                                .padding(2)
                                .background(selected ? Design.Palette.iris : Design.Palette.memberRings[person.look % Design.Palette.memberRings.count], in: .circle)
                                .opacity(compact)
                        }
                        .offset(x: center.x - target.x, y: center.y - target.y)
                        .frame(width: size, height: size)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(compact >= 0.99 ? "\(person.name), outside the map view" : "\(person.name), \(isLive ? "live" : "last known location")")
                    .accessibilityIdentifier(compact >= 0.99 ? "edge-avatar" : "map-avatar")
                    .position(target)
                    .zIndex(Double(pinOrder(person.id, chosen, departure)) + (compact >= 0.99 ? 0.5 : 0))
                }
            }
        }
        .frame(width: stage.size.width, height: stage.size.height)
        .transaction { $0.animation = nil }
    }

    private func pinOrder(_ person: Person.ID, _ chosen: Person.ID?, _ departure: Person.ID?) -> Int {
        MapFlight.pinOrder(isSelected: person == chosen, isDeparture: person == departure)
    }

    private struct MapPinPlacement: Identifiable {
        var id: Person.ID { person.id }
        let person: Person
        let point: CGPoint
        let badge: MapEdgeLayout.Badge?
    }

    private func pin(_ person: Person, isChosen: Bool, isLive: Bool, showsName: Bool) -> some View {
        let style: Pin.Style = memberID != nil ? (isChosen ? .memberSelected : .member) : expanded ? .expanded : isChosen ? .homeSelected : .home
        let named = showsName && isChosen && (style == .homeSelected || (style == .memberSelected && stop != .detail))
        return Pin(person: person, style: style, isLive: isLive,
                   mapPhotoDiameter: isChosen ? nil : MapStyleTokens.mapAvatarDiameter)
            .overlay(alignment: .top) {
                if named {
                    Text(person.name).type(.meta, wraps: false)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Color.surface, in: .capsule)
                        .raised(.float)
                        .fixedSize()
                        .offset(y: -34)
                        .accessibilityHidden(true)
                }
            }
    }

    private func mapButtons(y: CGFloat, stage: Stage) -> some View {
        VStack(spacing: Design.Size.controlGap) {
            RoundButton(icon: "locate", label: "Show where you are", iconSize: 24) { locate(stage) }
            RoundButton(icon: "layers", label: satellite ? "Show the street map" : "Show satellite pictures", iconSize: 24) {
                satellite.toggle()
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, Design.Size.mapInset)
        .offset(y: y)
    }

    private func locate(_ stage: Stage) {
        guard let point = you.position?.point else { path.append(.sharing); return }
        look(at: MKMapPoint(point.coordinate), fit: MapFit(spot: middle(stage)), stage, animated: true)
    }

    // MARK: Home

    private func homeTop(_ stage: Stage) -> some View {
        let groups = people.groups.isEmpty ? [group] : people.groups
        let looks = groups.map { Array((people.people(in: $0.id).map(\.look) + [4]).prefix(3)) }
        return ZStack(alignment: .topLeading) {
            if choosing || pickerExit != nil {
                GroupPicker(groups: groups, looks: looks, selected: group.id, open: { page in
                    setChoosing(false)
                    path.append(.page(page))
                }, choose: { setChoosing(false, picked: $0) })
                    .animation(nil, value: group.id)
                    .frame(maxWidth: .infinity)
                    .padding(.top, stage.mapChromeTop + Design.Size.tap + Design.Space.xxs)
                    .background {
                        UnevenRoundedRectangle(bottomLeadingRadius: Design.Radius.picker, bottomTrailingRadius: Design.Radius.picker)
                            .fill(Color.surface).raised(.float)
                    }
                    .offset(y: choosing || reduceMotion ? 0 : MapStyleTokens.circleRevealOffset)
                    .opacity(choosing ? 1 : 0)
                    .allowsHitTesting(choosing)
                    .accessibilityHidden(!choosing)
                    .accessibilityAction(.escape) { setChoosing(false) }
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .offset(y: MapStyleTokens.circleRevealOffset).combined(with: .opacity), removal: .identity))
            }
            HStack(spacing: 0) {
                RoundButton(icon: "gear.fill", label: "Settings", iconSize: 23) { setSettings(true) }
                    .accessibilityIdentifier("map-settings")
                    .accessibilityFocused($focusedHomeControl, equals: .settings)
                Spacer()
                RoundButton(icon: "bell", label: "Notifications") { later = "Notifications" }
                    .overlay(alignment: .topLeading) {
                        // Nothing sends notifications yet, so nothing may claim to be unread.
                        if Demo.isOn {
                            Circle().fill(Design.Palette.notification).strokeBorder(Color.surface, lineWidth: 1)
                                .frame(width: 11, height: 11).offset(x: 33, y: 2)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
            .padding(.horizontal, Design.Size.mapInset)
            .padding(.top, stage.mapChromeTop)
            .opacity(choosing ? 0 : 1)
            .allowsHitTesting(!choosing)
            .accessibilityHidden(choosing)
            Button { setChoosing(!choosing) } label: {
                GroupTitleLabel(name: group.name, expanded: choosing)
                    .background(Color.surface, in: .capsule)
                    .raised(.float, enabled: !choosing)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(group.name), choose a group")
            .accessibilityValue(choosing ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("circle-menu")
            .accessibilityFocused($focusedHomeControl, equals: .group)
            .accessibilityAction(.escape) { if choosing { setChoosing(false) } }
            .frame(maxWidth: stage.size.width - 2 * (Design.Size.tap + Design.Size.mapInset + Design.Space.xs))
            .frame(maxWidth: .infinity)
            .padding(.top, stage.mapChromeTop)
            .zIndex(1)
        }
        .task(id: circleConfirmation) {
            guard let confirmation = circleConfirmation else { return }
            try? await Task.sleep(for: MapStyleTokens.circleConfirmationTime)
            guard !Task.isCancelled, circleConfirmation == confirmation else { return }
            setChoosing(false)
        }
    }

    private func setChoosing(_ open: Bool, picked: SharingGroup.ID? = nil) {
        if let picked, picked != group.id {
            var selection = Transaction(animation: nil)
            selection.disablesAnimations = true
            withTransaction(selection) {
                atListStart = true
                groupID = picked
            }
            if !reduceMotion {
                circleConfirmation = UUID()
                return
            }
        }
        circleConfirmation = nil
        if open {
            withAnimation(reduceMotion ? nil : MapStyleTokens.circleOpen) {
                pickerExit = nil
                choosing = true
            }
        } else {
            guard choosing, !reduceMotion else { choosing = false; pickerExit = nil; return }
            let token = UUID()
            withAnimation(MapStyleTokens.circleClose, completionCriteria: .removed) {
                pickerExit = token
                choosing = false
            } completion: {
                if pickerExit == token { pickerExit = nil }
            }
        }
    }

    private func setSettings(_ open: Bool) {
        withAnimation(reduceMotion ? nil : open ? MapStyleTokens.settingsOpen : MapStyleTokens.settingsClose) { showSettings = open }
    }

    private func homeRim(_ stage: Stage) -> CGFloat {
        let rest = expanded ? stage.homeExpanded : compact ? stage.homeCompact : stage.homeRest
        return min(stage.homeCompact, max(stage.homeExpanded, rest + drag))
    }

    private func homeProgress(_ stage: Stage, _ rim: CGFloat) -> CGFloat {
        max(0, (stage.homeRest - rim) / (stage.homeRest - stage.homeExpanded))
    }

    private func homeSheet(_ stage: Stage, members: [Person], now: Date) -> some View {
        Moving(value: homeRim(stage)) { rim in
            HomeSheet(
                progress: homeProgress(stage, rim), stage: stage, group: group, members: members, activities: activities, now: now,
                notice: notice(now: now), atStart: $atListStart, presence: { presence($0, now: now) },
                toggle: { withAnimation(motion) { expanded.toggle(); compact = false } },
                select: select, open: { path.append($0) }
            )
            .offset(y: rim)
        }
        .gesture(SheetPan { velocity in
            guard abs(velocity.y) > abs(velocity.x) else { return false }
            return !expanded || (atListStart && velocity.y > 0)
        } changed: { if !reduceMotion { drag = $0.y } } ended: { move, velocity in
            let rest = expanded ? stage.homeExpanded : compact ? stage.homeCompact : stage.homeRest
            let end = rest + move.y + velocity.y * 0.15
            let near = [stage.homeExpanded, stage.homeRest, stage.homeCompact].min { abs($0 - end) < abs($1 - end) }
            withAnimation(motion) {
                expanded = near == stage.homeExpanded
                compact = near == stage.homeCompact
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
        OfflineSheet(bottom: Design.Size.tabs + stage.bottom, lastRefresh: people.refreshedAt ?? members.compactMap(\.lastConnected).max(), now: now) {
            Task {
                await people.refresh()
                // Still nothing, so show the last known places instead of asking forever.
                withAnimation(motion) { offlineSeen = !isConnected }
            }
        }
        .frame(height: stage.size.height, alignment: .bottom)
        .transition(panelTransition(edge: .bottom))
    }

    // MARK: One person

    private func select(_ person: Person) {
        guard chromeHandoff == nil else { return }
        previousMember = chosenMember(members)?.id
        if memberID != nil {
            resetPager()
            memberID = person.id
        } else {
            handoffChrome {
                stop = textSize.isAccessibilitySize ? .detail : .middle
                expanded = false
                compact = false
                choosing = false
                resetPager()
                memberID = person.id
            }
        }
    }

    private func resetPager() {
        paging = MemberPaging()
        pagePosition = 0
        isSliding = false
        drag = 0
        atListStart = true
        memberAtTop = [:]
    }

    private func closeMember() {
        guard chromeHandoff == nil else { return }
        handoffChrome {
            memberID = nil
            previousMember = nil
            stop = .card
            resetPager()
        }
    }

    private func handoffChrome(_ commit: @escaping () -> Void) {
        guard !reduceMotion else { commit(); return }
        let token = UUID()
        #if DEBUG && targetEnvironment(simulator)
        cameraTrace.chrome("exit-start")
        #endif
        withAnimation(MapStyleTokens.chromeExit, completionCriteria: .removed) {
            chromeHandoff = .leaving(token)
        } completion: {
            guard chromeHandoff == .leaving(token) else { return }
            #if DEBUG && targetEnvironment(simulator)
            cameraTrace.chrome("entry-start")
            #endif
            withAnimation(reduceMotion ? nil : MapStyleTokens.chromeEnter, completionCriteria: .removed) {
                chromeHandoff = .entering(token)
                commit()
            } completion: {
                if chromeHandoff == .entering(token) {
                    #if DEBUG && targetEnvironment(simulator)
                    cameraTrace.chrome("entry-end")
                    #endif
                    chromeHandoff = nil
                }
            }
        }
    }

    private func memberTop(_ stage: Stage, person: Person, now: Date) -> some View {
        ZStack(alignment: .leading) {
            RoundButton(icon: "back", label: "Back to map", iconSize: 21, action: closeMember)
                #if DEBUG && targetEnvironment(simulator)
                .accessibilityIdentifier(DemoCameraTrace.isEntryComparison && chromeHandoff == nil ? "member-entry-settled" : "")
                #endif
                .padding(.leading, Design.Size.mapInset)
            if isConnected, !textSize.isAccessibilitySize {
                MemberLocalTime(person: person, now: now)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 70)
                    .frame(maxWidth: .infinity)
            }
        }
        .offset(y: stage.mapChromeTop)
    }

    /// 0 at the card, 1 halfway, 2 open.
    private func memberProgress(_ stage: Stage) -> CGFloat {
        let stops = [stage.memberCard, stage.memberMiddle, stage.memberDetail]
        let top = min(stops[0], max(stops[2], stops[Int(stop.rawValue)] + (isSliding ? 0 : drag)))
        return top >= stops[1] ? (stops[0] - top) / (stops[0] - stops[1]) : 1 + (stops[1] - top) / (stops[1] - stops[2])
    }

    private func memberRim(_ stage: Stage, _ progress: CGFloat) -> CGFloat {
        progress < 1 ? mix(stage.memberCard, stage.memberMiddle, progress) : mix(stage.memberMiddle, stage.memberDetail, progress - 1)
    }

    private func memberSheet(_ stage: Stage, person: Person, members: [Person], now: Date) -> some View {
        let index = members.firstIndex { $0.id == person.id } ?? 0
        let slot = paging.slot
        let current = MemberSheet.Page(id: slot, person: person, presence: presence(person, now: now))
        let pages = (-2...2).compactMap { offset -> MemberSheet.Page? in
            guard offset != 0 else { return current }
            guard let peerIndex = MemberPaging.index(from: index, by: offset, count: members.count) else { return nil }
            let peer = members[peerIndex]
            return MemberSheet.Page(id: slot + offset, person: peer, presence: presence(peer, now: now))
        }
        return Moving(value: memberProgress(stage)) { progress in
            Moving(value: pagePosition) { position in
                MemberSheet(
                    progress: progress, pagePosition: position, current: current, pages: pages,
                    stage: stage, activities: activities, group: group.id, now: now, isConnected: isConnected,
                    reportScrollTop: { memberAtTop[$0] = $1 },
                    toggle: { withAnimation(motion) { stop = stop == .detail ? .middle : .detail } },
                    openDay: { path.append(.day($0, now)) }, open: { path.append(.item($0)) },
                    directions: { directions(to: person) }, back: closeMember,
                    page: { commitPage($0, members: members) },
                    pan: SheetPan { velocity in
                        if abs(velocity.x) > abs(velocity.y) {
                            isSliding = members.count > 1
                            return isSliding
                        }
                        isSliding = false
                        return stop != .detail || (memberAtTop[slot, default: true] && velocity.y > 0)
                    } changed: { move in
                        if isSliding {
                            let stride = MemberSheet.stride(stage)
                            if !reduceMotion { pagePosition = CGFloat(slot) - min(1, max(-1, move.x / stride)) }
                        } else if !reduceMotion { drag = move.y }
                    } ended: { move, velocity in
                        if isSliding {
                            isSliding = false
                            let step = MemberPaging.direction(translation: move.x, velocity: velocity.x, stride: MemberSheet.stride(stage))
                            commitPage(step, members: members)
                        } else {
                            settle(move.y + velocity.y * 0.15, stage: stage)
                        }
                    }
                )
            }
        }
    }

    private func settle(_ move: CGFloat, stage: Stage) {
        let stops: [(Stop, CGFloat)] = [(.card, stage.memberCard), (.middle, stage.memberMiddle), (.detail, stage.memberDetail)]
        let end = stops[Int(stop.rawValue)].1 + move
        if stop == .card, move > 120 { closeMember(); return }
        withAnimation(motion) {
            stop = stops.min { abs($0.1 - end) < abs($1.1 - end) }!.0
            drag = 0
        }
    }

    private func commitPage(_ step: Int, members: [Person]) {
        let animation = reduceMotion ? nil : MapStyleTokens.memberSnap
        withAnimation(animation) {
            if step != 0, let index = members.firstIndex(where: { $0.id == memberID }),
               let next = MemberPaging.index(from: index, by: step, count: members.count) {
                paging.advance(step)
                memberAtTop = memberAtTop.filter { abs($0.key - paging.slot) <= 2 }
                previousMember = memberID
                memberID = members[next].id
            }
            pagePosition = CGFloat(paging.slot)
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
