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

    /// What iPhone would say in a picture of settings.
    static var access: Reach.Access {
        switch screen {
        case "set-open", "access": .whileOpen
        case "set-noaccess", "access-off": .off
        default: .always
        }
    }
    /// Whether iPhone never asked about location in this picture.
    static var canStillAsk: Bool { ["create", "ready", "before-asks"].contains(screen) }
    static var isPrecise: Bool { screen != "access" && screen != "access-rough" }

    /// A picture never takes over how you like your own map.
    static var look: MapLook? { screen.map { MapLook(style: $0 == "style-satellite" ? .satellite : $0 == "style-automatic" ? .automatic : .standard, traffic: $0 == "style-satellite") } }

    /// The one in the design, whatever the iPhone is set to.
    static var calendar: Calendar? {
        guard isOn else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = SampleFamily.zone
        calendar.firstWeekday = 2
        return calendar
    }

    #if DEBUG
    /// Tuesday, September 29, 2026, at 9:41 AM in London. The design's own day.
    private static let morning = Date(timeIntervalSince1970: 1_790_671_260)
    /// Settings were drawn for Thursday, December 31.
    private static let lastDay = Date(timeIntervalSince1970: 1_798_710_060)

    /// Getting in was drawn for the day after.
    private static let newYear = lastDay.addingTimeInterval(24 * 3600)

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
        } else if let day = DemoDay(name) {
            let people = SampleDays(day.kind)
            DemoRoot(name: name, tracker: tracker, activities: Activities(people: people, yours: people.yours))
                .dynamicTypeSize(name == "day-large" ? .xxxLarge ... .xxxLarge : .xSmall ... .accessibility5)
        } else if DemoEntry.names.contains(name) {
            let people = SampleFamily(now: newYear, isBusy: true, more: DemoEntry.groups(name))
            DemoEntry(name: name, tracker: tracker, activities: Activities(people: people, yours: SampleDay(person: SampleFamily.hannah, now: newYear, isBusy: true)))
        } else {
            family(name, tracker: tracker)
        }
    }

    @ViewBuilder
    private static func family(_ name: String, tracker: TrackingService) -> some View {
        // The pages about one day were drawn from a quieter one.
        let isBusy = !["activity", "activity-scrolled", "no-activity-today", "journey", "visit"].contains(name)
        let pages = DemoSettings.pages(name) != nil || name == "set-home"
        let now = pages ? lastDay : morning
        let people = SampleFamily(now: now, sync: ["offline", "picker-offline"].contains(name) ? .offline(waiting: 12) : .localOnly, isBusy: isBusy, more: groups(name))
        let yours = SampleDay(person: pages ? SampleFamily.hannah : isBusy ? SampleFamily.you : SampleFamily.otto, now: now, isBusy: isBusy)
        DemoRoot(name: name, tracker: tracker, activities: Activities(people: people, yours: yours))
    }

    private static func groups(_ name: String) -> SampleGroups? {
        switch name {
        case "picker-one", "set-one": return .one
        case "picker-many": return .many
        case "picker-loading":
            var groups = SampleGroups.list
            groups.isLoading = true
            return groups
        case "set-large": return .long
        case "set-paused", "sharing-paused": return .settings(paused: true)
        case "history-off": return .settings(days: 0)
        case "history-all": return .settings(days: nil)
        default:
            if name.hasPrefix("picker") || name.hasPrefix("style") { return .list }
            return DemoSettings.pages(name) == nil && name != "set-home" && HomeTab(rawValue: name) == nil ? nil : .settings()
        }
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
            if let scene, let subject { member(subject, scene.stop) } else if let day = DemoDay(name), day.person != nil { day.home(tracker, activities) } else { switch name {
            case "expanded": MapHome(tracker: tracker, activities: activities, stop: .full)
            case "low": MapHome(tracker: tracker, activities: activities, stop: .low)
            case "selector": MapHome(tracker: tracker, activities: activities, choosing: true)
            case "member-card": member(nora.id, .middle)
            case "detail": member(nora.id, .full)
            case "paused": MapHome(tracker: tracker, activities: activities, memberID: SampleFamily.ines, groupID: people.groups[1].id)
            case "last-known": MapHome(tracker: tracker, activities: activities, memberID: SampleFamily.paul, groupID: people.groups[1].id)
            case "activity", "activity-scrolled": MapHome(tracker: tracker, activities: activities, path: [.activity])
            case "everyone-day": MapHome(tracker: tracker, activities: activities, everyone: now)
            case "no-activity-today": member(SampleFamily.vera, .full)
            case "journey", "visit": DemoItem(activities: activities, group: group, person: nora, wantsJourney: name == "journey")
            case "picker", "picker-one", "picker-many", "picker-loading", "picker-offline":
                MapHome(tracker: tracker, activities: activities, choosing: true, stop: .low)
            case "style-standard", "style-satellite", "style-automatic": MapHome(tracker: tracker, activities: activities, styling: true)
            case "explore", "camera", "friends", "memories": MapHome(tracker: tracker, activities: activities, tab: HomeTab(rawValue: name) ?? .groups)
            default:
                if let pages = DemoSettings.pages(name) { DemoSettings(name: name, tracker: tracker, activities: activities, pages: pages) }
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

/// The moment behind `day-busy`: whose day, how long ago, and which leg of it.
@MainActor
private struct DemoDay {
    let kind: SampleDays.Kind
    /// Nil for everyone's.
    var person: UUID?
    var ago = 0
    var stop = Panel.Stop.middle
    var leg: Int?
    var isOlder = false

    init?(_ name: String) {
        guard name == "day" || name.hasPrefix("day-") || name == "everyone-day" else { return nil }
        kind = switch name {
        case "day-offline", "day-failed": .offline
        case "day-loading": .slow
        case "day-long": .away
        default: .usual
        }
        person = switch name {
        case "everyone-day": nil
        case "day-long": SampleFamily.leon
        case "day-private": SampleFamily.ines
        default: SampleFamily.nora
        }
        ago = switch name {
        case "day-busy", "day-loading": 1
        case "day-missing", "day-missing-full", "day-long": 2
        case "day-quiet": 3
        case "day-nothing": 4
        case "day-failed": 5
        default: 0
        }
        stop = name.hasSuffix("-full") ? .full : name == "day-low" ? .low : .middle
        leg = ["day-journey", "day-large"].contains(name) ? 5 : name == "day-visit" ? 6 : nil
        isOlder = name == "day-older"
    }

    func home(_ tracker: TrackingService, _ activities: Activities) -> some View {
        let id = person ?? SampleFamily.nora
        return MapHome(tracker: tracker, activities: activities, memberID: id, stop: stop,
                       open: OpenDay(id, on: activities.now.addingTimeInterval(-86_400 * Double(ago)), leg: leg, isOlder: isOlder))
    }
}

/// Getting in, on any of its pages and from there on by hand, with a sign-in that only pretends.
private struct DemoEntry: View {
    static let names = ["sign-in", "sign-in-wrong", "sign-in-large", "mail", "mail-old", "name", "alone", "create", "create-trip", "invite", "join", "join-refused", "joined", "ready", "before-asks"]
    private static let mail = "hannah@example.com", trip = "Weekend in London"

    let name: String
    let tracker: TrackingService
    /// Kept, because what is typed and made here changes them.
    @State private var activities: Activities
    @State private var account: Account
    @State private var entry: Entry
    @State private var isReady = false

    static func groups(_ name: String) -> SampleGroups {
        switch name {
        case "sign-in", "sign-in-wrong", "sign-in-large", "mail", "mail-old", "name": .none(name: "")
        case "invite": .fresh("Sample Family", isOwner: true)
        case "joined": .fresh("Großeltern, Tanten und Cousins in Baden-Württemberg", isOwner: false)
        case "before-asks": .fresh("Sample Family", isOwner: false)
        case "ready": .fresh(trip, isTrip: true, isOwner: true)
        default: .none()
        }
    }

    init(name: String, tracker: TrackingService, activities: Activities) {
        self.name = name
        self.tracker = tracker
        _activities = State(initialValue: activities)
        let defaults = UserDefaults(suiteName: "demo") ?? .standard
        defaults.removePersistentDomain(forName: "demo")
        if name.hasPrefix("mail") {
            defaults.set(Self.mail, forKey: "signIn.askedEmail")
            defaults.set(Date.now.addingTimeInterval(name == "mail" ? -11 : -300), forKey: "signIn.askedAt")
        }
        let isOut = name.hasPrefix("sign-in") || name.hasPrefix("mail")
        _account = State(initialValue: Account(service: DemoSignIn(isIn: !isOut, person: AccountIdentity(id: AccountID(rawValue: SampleFamily.hannah), email: Self.mail)), defaults: defaults))
        UserDefaults.standard.removeObject(forKey: "sharesAsked.\(Self.mail)")
        // Something for Paste, which iOS dims when there is nothing.
        UIPasteboard.general.string = name.hasPrefix("join") || name == "alone" ? "Join Sample Family on Keepsake. Tap Join with a code and type KEEP 2468." : "123456"

        let group = activities.people.groups.first?.id
        let path: [EntryStep] = switch (name, group) {
        case ("create", _), ("create-trip", _): [.create]
        case ("join", _), ("join-refused", _): [.join]
        case ("invite", let group?): [.invite(group, isNew: true)]
        case ("joined", let group?): [.question(group, .joined)]
        case ("ready", let group?): [.question(group, .made)]
        case ("before-asks", let group?): [.asks(group, .joined)]
        default: []
        }
        let entry = Entry(path: path)
        switch name {
        case "sign-in-wrong":
            entry.email = "hannah@example"
            entry.problem = EmailSlip(entry.email)?.sentence
        case "sign-in-large": entry.email = "hannah.maria.vonhohenstein@example.com"
        case "name": entry.name = "Hannah"
        case "create": entry.groupName = "Sample Family"
        case "create-trip": (entry.groupName, entry.isTrip) = (Self.trip, true)
        case "join": (entry.code, entry.caret) = (InviteCode(field: "KEEP2"), 5)
        case "join-refused": (entry.code, entry.caret, entry.answer) = (InviteCode(field: "KEEP2463"), 8, .wrongCode)
        default: break
        }
        entry.startsTyping = ["sign-in-wrong", "create"].contains(name)
        _entry = State(initialValue: entry)
    }

    var body: some View {
        ZStack {
            if isReady { EntryRoot(tracker: tracker, activities: activities, account: account, isLoaded: true, hasTried: true, entry: entry) }
        }
        .task {
            await account.open()
            if name == "mail-old" {
                entry.pasted = "keepsake://sign-in?code=1f5f6ea6d0d9cbe5ea8e4f6"
                await account.check(entry.pasted)
            }
            isReady = true
        }
    }
}

/// A server that sends no email, and takes 123456 as the code from it.
private struct DemoSignIn: SignInService {
    let isIn: Bool
    let person: AccountIdentity

    func storedAccount() async throws -> AccountIdentity? { isIn ? person : nil }
    func restore() async throws -> AccountIdentity? { isIn ? person : nil }
    func accessToken(for account: AccountID, refresh: Bool) async throws -> String { "" }
    func sendEmailCode(to email: String) async throws { try await Task.sleep(for: .milliseconds(600)) }
    func signIn(with link: String, email: String) async throws -> AccountIdentity { throw AppServiceError.usedLink }
    func verifyEmailCode(_ code: String, email: String) async throws -> AccountIdentity {
        try await Task.sleep(for: .milliseconds(600))
        guard code == "123456" else { throw AppServiceError.usedLink }
        return person
    }
    func signOutOnThisDevice() async throws {}
}

/// Settings over the map, on any of their pages.
private struct DemoSettings: View {
    let name: String
    let tracker: TrackingService
    let activities: Activities
    let pages: (Activities) -> [SettingsPage]
    @State private var question: Question?

    static func pages(_ name: String) -> ((Activities) -> [SettingsPage])? {
        let family = { (activities: Activities) in activities.people.groups[0].id }, friends = { (activities: Activities) in activities.people.groups[1].id }
        return switch name {
        case "set", "set-open", "set-noaccess", "set-paused", "set-large", "set-one": { _ in [] }
        case "sharing", "sharing-paused": { [.sharing(family($0))] }
        case "history", "history-all", "history-off": { [.history(family($0))] }
        case "group-owner": { [.group(family($0))] }
        case "group-member", "leave": { [.group(friends($0))] }
        case "members", "remove": { [.group(family($0)), .members(family($0))] }
        case "account", "sign-out": { _ in [.account] }
        case "access", "access-off", "access-rough", "access-fine": { _ in [.access] }
        default: nil
        }
    }

    var body: some View {
        MapHome(tracker: tracker, activities: activities, settings: pages(activities).map { .settings($0) })
            .overlay { QuestionCard.Place(question: $question) }
            .onAppear {
                let people = activities.people, groups = people.groups
                if name == "leave" { question = groups[1].leaving(people) {} }
                if name == "remove" { question = groups[0].removing(people.people(in: groups[0].id)[0], people) }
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
