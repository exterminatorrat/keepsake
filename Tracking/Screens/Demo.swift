import Foundation
import MapKit
import SwiftUI
import UIKit

/// Pictures of every designed state, for debug builds: `-demo member-card`, and `-boards YES` to leave out
/// the status bar like the design's boards do. A release build is never a demo.
@MainActor
enum Demo {
    #if DEBUG
    static let screen = UserDefaults.standard.string(forKey: "demo")
    static let isBoard = UserDefaults.standard.bool(forKey: "boards")
    #else
    static let screen: String? = nil
    static let isBoard = false
    #endif

    static var isOn: Bool { screen != nil }
    static var startsAtBottom: Bool { screen == "activity-scrolled" }
    static var startsInList: Bool { screen == "person-busy-scrolled" }

    #if DEBUG
    /// Tuesday, September 29, 2026, at 9:41 AM in London. The design's own day.
    private static let morning = Date(timeIntervalSince1970: 1_790_671_260)
    private static let night = morning.addingTimeInterval(12 * 3600)

    /// The moment behind `person-car`, and whether it is pulled up.
    static func scene(_ name: String) -> (name: String, stop: Panel.Stop)? {
        guard name.hasPrefix("person-") else { return nil }
        let isFull = name.hasSuffix("-full") || name.hasPrefix("person-busy")
        let scene = String(name.dropFirst(7)).replacing("-full", with: "").replacing("-scrolled", with: "")
        return SampleScene.names.contains(scene) ? (scene, isFull ? .full : .middle) : nil
    }

    @ViewBuilder
    static func view(_ name: String, tracker: TrackingService) -> some View {
        if let scene = scene(name) {
            let people = SampleScene(scene.name, morning: morning)
            DemoRoot(name: name, tracker: tracker, activities: Activities(people: people, yours: people.yours))
                .dynamicTypeSize(scene.name == "large" ? .xxxLarge : scene.name == "huge" ? .accessibility3 : .large)
        } else {
            family(name, tracker: tracker)
        }
    }

    @ViewBuilder
    private static func family(_ name: String, tracker: TrackingService) -> some View {
        let isLate = ["day", "group-day"].contains(name)
        // The pages about one day were drawn from a quieter one.
        let isBusy = !isLate && !["activity", "activity-scrolled", "no-activity-today", "journey", "visit"].contains(name)
        let people = SampleFamily(now: isLate ? night : morning, sync: name == "offline" ? .offline(waiting: 12) : .localOnly, isBusy: isBusy)
        let yours = SampleDay(person: isBusy ? SampleFamily.you : SampleFamily.otto, now: isLate ? night : morning, isBusy: isBusy)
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
private struct DemoRoot: View {
    let name: String
    let tracker: TrackingService
    @State var activities: Activities

    var body: some View {
        let now = activities.now
        let people = activities.people
        let group = people.groups[0]
        let nora = people.people(in: group.id)[0]
        let scene = Demo.scene(name), subject = (people as? SampleScene)?.subject
        let member = { (id: UUID, stop: Panel.Stop) in MapHome(tracker: tracker, activities: activities, memberID: id, stop: stop) }
        Group {
            if let scene, let subject { member(subject, scene.stop) } else { switch name {
            case "expanded": MapHome(tracker: tracker, activities: activities, stop: .full)
            case "low": MapHome(tracker: tracker, activities: activities, stop: .low)
            case "selector": MapHome(tracker: tracker, activities: activities, choosing: true)
            case "member-card": member(nora.id, .middle)
            case "detail": member(nora.id, .full)
            case "paused": MapHome(tracker: tracker, activities: activities, memberID: SampleFamily.ines, groupID: people.groups[1].id)
            case "last-known": MapHome(tracker: tracker, activities: activities, memberID: SampleFamily.paul, groupID: people.groups[1].id)
            case "activity", "activity-scrolled": MapHome(tracker: tracker, activities: activities, path: [.activity])
            case "day": MapHome(tracker: tracker, activities: activities, path: [.day(nora, now)])
            case "group-day": MapHome(tracker: tracker, activities: activities, path: [.groupDay(now)])
            case "not-shared":
                let ines = people.people(in: people.groups[1].id)[0]
                MapHome(tracker: tracker, activities: activities, path: [.day(ines, now)], groupID: people.groups[1].id)
            case "no-activity-today": member(SampleFamily.vera, .full)
            case "journey", "visit": DemoItem(activities: activities, group: group, person: nora, wantsJourney: name == "journey")
            case "settings": SettingsScreen(tracker: tracker, activities: activities, group: group)
            case "location-sharing": SettingsScreen(tracker: tracker, activities: activities, group: group, path: [.sharing])
            case "location-access": NavigationStack { AccessScreen(tracker: tracker) }
            case "later": MapHome(tracker: tracker, activities: activities, later: "Chat")
            default:
                if let page = DemoPage(name: name, people: people) { NavigationStack { page } }
                else { MapHome(tracker: tracker, activities: activities) }
            } }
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
            SignInScreen(form: AuthScreenState(step: name == "code" ? .code : .email, email: name == "code" ? "hana@example.com" : ""),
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
