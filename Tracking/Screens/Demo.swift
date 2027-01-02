import Foundation
import MapKit
import SwiftUI
import UIKit

/// The standalone Debug app opens the interaction map. Debug simulators also accept picture arguments.
@MainActor
enum Demo {
    #if DEBUG
    static let isStandalone = Bundle.main.bundleIdentifier == "com.exterminatorrat.keepsake.demo"
    #if targetEnvironment(simulator)
    static let screen = isStandalone ? "interaction-map" : UserDefaults.standard.string(forKey: "demo")
    static let isBoard = !isStandalone && UserDefaults.standard.bool(forKey: "boards")
    #else
    static let screen: String? = isStandalone ? "interaction-map" : nil
    static let isBoard = false
    #endif
    #else
    static let isStandalone = false
    static let screen: String? = nil
    static let isBoard = false
    #endif

    static var isOn: Bool { screen != nil }
    static var startsAtBottom: Bool { screen == "activity-scrolled" }

    #if DEBUG
    /// Tuesday, September 29, 2026, at 9:41 AM in London. The design's own day.
    private static let morning = Date(timeIntervalSince1970: 1_790_671_260)
    private static let night = morning.addingTimeInterval(12 * 3600)

    static func makeTracker() -> TrackingService {
        let inputs = DemoRecorderInputs()
        return TrackingService(
            observer: LocationAuthorizationObserver(authorizationClient: inputs, servicesStatusSource: inputs),
            upstream: inputs, openArchive: { _ in nil }, anchors: inputs, environment: inputs,
            servicesEnabled: { false }, foreground: { false }
        )
    }

    @ViewBuilder
    static func view(_ name: String, tracker: TrackingService) -> some View {
        let isLate = ["day", "group-day"].contains(name)
        let people = SampleFamily(now: isLate ? night : morning, sync: name == "offline" ? .offline(waiting: 12) : .localOnly,
                                  remoteDemo: name.hasPrefix("interaction-"))
        let yours = SampleDay(person: SampleFamily.otto, now: isLate ? night : morning)
        DemoRoot(name: name, tracker: tracker, activities: Activities(people: people, yours: yours))
    }

    /// The app's own picture of itself, without the camera housing that covers the top of a real screen.
    static func savePicture() async {
        try? await Task.sleep(for: .seconds(8))
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        try? image.pngData()?.write(to: URL.documentsDirectory.appending(path: "picture.png"), options: .atomic)
    }

    /// Asks Apple for the walking and driving lines the sample streets are drawn from.
    static func printRoutes() async {
        typealias Streets = SampleStreets
        let pairs: [(String, DayJournal.Point, DayJournal.Point, MKDirectionsTransportType)] = [
            ("drive", Streets.drive.first!, Streets.drive.last!, .automobile), ("walk", Streets.walk.first!, Streets.walk.last!, .walking),
            ("toCorner", Streets.toCorner.first!, Streets.toCorner.last!, .walking), ("toSchool", Streets.toSchool.first!, Streets.toSchool.last!, .walking),
            ("toPark", Streets.toPark.first!, Streets.toPark.last!, .walking),
        ]
        var text = ""
        for (name, from, to, transport) in pairs {
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.coordinate))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.coordinate))
            request.transportType = transport
            do {
                guard let route = try await MKDirections(request: request).calculate().routes.first else { continue }
                var points = [CLLocationCoordinate2D](repeating: .init(), count: route.polyline.pointCount)
                route.polyline.getCoordinates(&points, range: NSRange(location: 0, length: points.count))
                text += "\(name) \(route.name) \(Int(route.distance)) m\n" + points.map { String(format: "%.5f, %.5f", $0.latitude, $0.longitude) }.joined(separator: ", ") + "\n"
            } catch { text += "\(name) failed: \(error)\n" }
        }
        try? text.write(to: URL.documentsDirectory.appending(path: "routes.txt"), atomically: true, encoding: .utf8)
    }
    #endif
}

#if DEBUG
@MainActor
private final class DemoRecorderInputs: LocationAuthorizationClient, LocationServicesStatusSource, WakeAnchoring,
                                        TrackingSurroundings, RecorderLocationUpdateSource {
    let authorization = LocationAuthorization.denied
    let fullAccuracy = false
    let isBackground = false
    let isLowPower = false
    let canRefreshInBackground = false
    var onChange: (() -> Void)?
    var onWake: ((WakeEvent) -> Void)?

    func requestWhenInUseAuthorization() {}
    nonisolated func servicesEnabled() async -> Bool { false }
    func arm(around center: CLLocationCoordinate2D?) {}
    func disarm() {}
    func stayAwake(_ reason: String) -> @MainActor () -> Void { {} }
    func begin() {}
    func end() {}
    func enableMotion() {}
    func refreshMotion() {}
    func conditions(precise: Bool) -> TrackingConditions {
        TrackingConditions(precise: false, background: false, lowPower: false, lowBattery: false, thermalPressure: false, motion: nil)
    }
    func collect(_ receive: @escaping @MainActor (RecorderLocationUpdate) async -> Bool) async throws {}
}
#endif

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class DemoCameraTrace {
    enum Body: Int, CaseIterable {
        case mapHome, chrome, memberSheet, cameraCommand, mapUpdate
    }

    static var isEntryComparison: Bool { Demo.screen?.hasPrefix("interaction-entry-") == true }
    private static weak var activeChrome: DemoCameraTrace?

    static func evaluated(_ body: Body) {
        activeChrome?.bodyCounts[body.rawValue] += 1
    }

    private struct Sample: Encodable {
        let seconds: Double
        let latitude: Double
        let longitude: Double
        let distance: Double
        let source: String

        init(_ camera: MapCamera, seconds: Double, source: String) {
            self.seconds = seconds
            self.source = source
            latitude = camera.centerCoordinate.latitude
            longitude = camera.centerCoordinate.longitude
            distance = camera.distance
        }
    }

    private struct Flight: Encodable {
        let demo: String
        let startedUptime: TimeInterval
        let plannedSeconds: Double
        let destination: Sample
        let outcome: String
        let samples: [Sample]
    }

    private var start: TimeInterval?
    private var destination: Sample?
    private var samples: [Sample] = []
    private var chromeEvents: [String] = []
    private var bodyCounts = Body.allCases.map { _ in 0 }

    func begin(camera: MapCamera, destination: MapCamera, seconds: Double) {
        guard Demo.screen?.hasPrefix("interaction-") == true,
              UserDefaults.standard.bool(forKey: "trace-camera") else { return }
        finish("superseded")
        start = ProcessInfo.processInfo.systemUptime
        self.destination = Sample(destination, seconds: seconds, source: "goal")
        samples = [Sample(camera, seconds: 0, source: "origin")]
    }

    func update(_ camera: MapCamera, source: String) {
        Self.evaluated(source == "command" ? .cameraCommand : .mapUpdate)
        guard let start else { return }
        samples.append(Sample(camera, seconds: ProcessInfo.processInfo.systemUptime - start, source: source))
    }

    func finish(_ outcome: String) {
        guard let start, let destination, let demo = Demo.screen else { return }
        self.start = nil
        self.destination = nil
        let flight = Flight(demo: demo, startedUptime: start, plannedSeconds: destination.seconds,
                            destination: destination, outcome: outcome, samples: samples)
        samples = []
        guard var line = try? JSONEncoder().encode(flight) else { return }
        line.append(0x0A)
        append(line, to: "flight-camera.jsonl")
    }

    func chrome(_ event: String) {
        guard let demo = Demo.screen, demo == "interaction-map" || Self.isEntryComparison,
              UserDefaults.standard.bool(forKey: "trace-camera") else { return }
        if event == "exit-start" {
            chromeEvents = []
            bodyCounts = Body.allCases.map { _ in 0 }
            Self.activeChrome = self
        }
        let counts = bodyCounts.map(String.init).joined(separator: "\t")
        chromeEvents.append("\(ProcessInfo.processInfo.systemUptime)\t\(demo)\t\(event)\t\(counts)\n")
        if event == "entry-end" {
            append(Data(chromeEvents.joined().utf8), to: "chrome-handoff.tsv")
            chromeEvents = []
            Self.activeChrome = nil
        }
    }

    private func append(_ line: Data, to name: String) {
        let file = URL.documentsDirectory.appending(path: name)
        var data = (try? Data(contentsOf: file)) ?? Data()
        data.append(line)
        try? data.write(to: file, options: .atomic)
    }
}
#endif

#if DEBUG
private struct DemoRoot: View {
    let name: String
    let tracker: TrackingService
    @State var activities: Activities

    var body: some View {
        let now = activities.now
        let people = activities.people
        let group = people.groups[0]
        let nora = people.people(in: group.id)[0]
        let member = { (id: UUID, stop: MapHome.Stop) in MapHome(tracker: tracker, activities: activities, memberID: id, stop: stop) }
        Group {
            switch name {
            case "expanded": MapHome(tracker: tracker, activities: activities, expanded: true)
            case "people-compact": MapHome(tracker: tracker, activities: activities, compact: true)
            case "selector": MapHome(tracker: tracker, activities: activities, choosing: true)
            case "member-card", "mid-swipe", "interaction-partial": member(nora.id, .middle)
            case "interaction-compact": member(nora.id, .card)
            case "detail", "interaction-expanded": member(nora.id, .detail)
            case "interaction-remote": member(SampleFamily.leon, .middle)
            case "paused": MapHome(tracker: tracker, activities: activities, memberID: SampleFamily.ines, groupID: people.groups[1].id)
            case "last-known": MapHome(tracker: tracker, activities: activities, memberID: SampleFamily.paul, groupID: people.groups[1].id)
            case "activity", "activity-scrolled": MapHome(tracker: tracker, activities: activities, path: [.activity])
            case "day": MapHome(tracker: tracker, activities: activities, path: [.day(nora, now)])
            case "group-day": MapHome(tracker: tracker, activities: activities, path: [.groupDay(now)])
            case "not-shared":
                let ines = people.people(in: people.groups[1].id)[0]
                MapHome(tracker: tracker, activities: activities, path: [.day(ines, now)], groupID: people.groups[1].id)
            case "no-activity-today": member(SampleFamily.vera, .detail)
            case "journey", "visit": DemoItem(activities: activities, group: group, person: nora, wantsJourney: name == "journey")
            case "settings": MapHome(tracker: tracker, activities: activities, showSettings: true)
            case "location-sharing": SettingsScreen(tracker: tracker, activities: activities, group: group, path: [.sharing])
            case "location-access": NavigationStack { AccessScreen(tracker: tracker) }
            case "later": MapHome(tracker: tracker, activities: activities, later: "Chat")
            default:
                if let page = DemoPage(name: name, people: people) { NavigationStack { page } }
                else { MapHome(tracker: tracker, activities: activities) }
            }
        }
        .statusBarHidden(Demo.isBoard)
        .task {
            if name == "routes" { await Demo.printRoutes() }
            if Demo.isBoard { await Demo.savePicture() }
        }
    }
}

/// The pages around groups and your account.
private struct DemoPage: View {
    private static let names = ["start", "create", "join", "join-expired", "joined", "invite", "manage", "leave", "members", "no-members",
                                "could-not-load", "remove", "shared-history", "account", "sign-in", "code", "name"]
    let name: String
    let people: any PeopleSource

    init?(name: String, people: any PeopleSource) {
        guard Self.names.contains(name) else { return nil }
        self.name = name
        self.people = people
    }

    var body: some View {
        let family = people.groups[0]
        let friends = people.groups[1]
        switch name {
        case "create": CreateGroupScreen(people: people, name: "Weekend in London")
        case "join": JoinGroupScreen(people: people, code: "KEEP 2468")
        case "join-expired": JoinGroupScreen(people: people, code: "KEEP 2468", problem: .expiredCode)
        case "joined": JoinedScreen(group: friends)
        case "invite": InviteScreen(people: people, group: family)
        case "manage": ManageGroupScreen(people: people, group: family)
        case "leave": ManageGroupScreen(people: people, group: friends, question: friends.leaving(people) {})
        case "members": MembersScreen(people: people, group: family)
        case "no-members": MembersScreen(people: people, group: SharingGroup(id: UUID(), name: "New group", memberCount: 1, isOwner: true))
        case "could-not-load": MembersScreen(people: people, group: SharingGroup(id: UUID(), name: "Sample Family", memberCount: 5))
        case "remove": MembersScreen(people: people, group: family, question: MembersScreen.removing(people.people(in: family.id)[0], from: family, people))
        case "shared-history": SharedHistoryScreen(people: people, group: family)
        case "account": AccountScreen(people: people)
        case "sign-in", "code":
            SignInScreen(form: AuthScreenState(step: name == "code" ? .code : .email, email: name == "code" ? "alex@example.com" : ""),
                         sendCode: { _ in }, check: { _ in }, useAnotherEmail: {})
        case "name": NameScreen(name: "", isNew: true) { _ in }
        default: GroupPageView(page: .start, people: people, group: family)
        }
    }
}

/// Opens the first walk or stop of the day once it is read.
private struct DemoItem: View {
    let activities: Activities
    let group: SharingGroup
    let person: Person
    let wantsJourney: Bool

    var body: some View {
        let item = activities.items(person, in: group.id, on: activities.now).first { item in
            switch item.kind {
            case .journey(let journey): wantsJourney && journey.movement == .walking
            case .stop: !wantsJourney
            default: false
            }
        }
        NavigationStack {
            if let item { ItemScreen(item: item, roads: activities.roads) } else { Color.white }
        }
        .task { await activities.load(person, in: group.id, on: activities.now) }
    }
}
#endif
