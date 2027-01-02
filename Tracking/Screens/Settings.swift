import SwiftUI
import UIKit

struct SettingsScreen: View {
    let tracker: TrackingService
    let activities: Activities
    let group: SharingGroup
    @State var path: [Route] = []
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var later: String?

    private var members: [Person] {
        activities.people.people(in: group.id) + [Person(id: Activities.you, name: "You", isYou: true, sharing: .on, look: 4)]
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    Text("Settings").font(MapStyleTokens.headerHead)
                        .padding(.horizontal, 65)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("settings-heading")
                        .accessibilityFocused($titleFocused)
                    RoundButton(icon: "close", label: "Close settings", iconSize: 21, size: 47, action: closeSettings)
                        .padding(.leading, 16)
                        .accessibilityIdentifier("settings-close")
                }
                .frame(minHeight: 55)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        sectionTitle(group.name).padding(.top, 6)
                        groupCard.padding(.top, 6)
                        rows([("set.bell", "Notifications"), ("set.locate", "Location Sharing"), ("set.people", "Manage Members"),
                              ("set.people", "Activity Sharing"), ("set.pin", "Saved Places")], top: 0)
                        sectionTitle("Universal").padding(.top, 13)
                        rows([("set.account", "Account"), ("set.privacy", "Privacy Center"), ("set.gear", "App Settings"),
                              ("set.help", "Help & Support")], top: MapStyleTokens.settingsRowRadius).padding(.top, 5)
                        Link("Time zones © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                            .font(MapStyleTokens.rowDetail)
                            .foregroundStyle(Color.quiet)
                            .padding(.top, 16)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                    .padding(.bottom, 40)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(MapStyleTokens.settingsSurface.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .accessibilityAction(.escape, closeSettings)
            .onAppear { titleFocused = true }
            .navigationDestination(for: Route.self) { route in
                if case .page(let page) = route { GroupPageView(page: page, people: activities.people, group: group) }
                else { SharingScreen(tracker: tracker, people: activities.people, group: group, you: members[members.count - 1]) }
            }
        }
        .environment(\.comesLater) { later = $0 }
        .environment(\.openRoute) { path.append($0) }
        .overlay { if let later { LaterDialog(name: later) { self.later = nil } } }
    }

    private func closeSettings() {
        if let close { close() } else { dismiss() }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(MapStyleTokens.rowHead).foregroundStyle(Color.quiet)
            .frame(minHeight: 37).padding(.leading, 7)
            .accessibilityAddTraits(.isHeader)
    }

    /// What each row opens. A row that is missing here isn't built yet.
    private func route(_ name: String) -> Route? {
        let page: Route? = switch name {
        case "Group": .page(.manage)
        case "Location Sharing": .sharing
        case "Activity Sharing": .page(.history)
        case "Manage Members": .page(.members)
        default: nil
        }
        if name == "Account" { return .page(.account) }
        return page != nil && group.id == Activities.you ? .page(.start) : page
    }

    private var groupCard: some View {
        Button { if let route = route("Group") { path.append(route) } } label: {
            HStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ForEach([1, 2, 0], id: \.self) { index in
                        if index < members.count {
                            let size: CGFloat = index == 1 ? 47 : 41
                            Avatar(look: members[index].look, size: size - 4).padding(2).background(.white, in: .circle)
                                .offset(x: [0, 22, 47][index], y: [6, 3, 6][index])
                        }
                    }
                }
                .frame(width: 88, height: 53, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.name).font(MapStyleTokens.rowHead).foregroundStyle(Color.ink)
                    Text(group.members).font(MapStyleTokens.rowDetail).foregroundStyle(Color.quiet)
                }
                .offset(y: 1.5)
                .padding(.leading, 17)
                Spacer(minLength: 0)
                Icon("chevron.right", 19, Color(hex: 0x9298A9)).offset(y: 1).padding(.trailing, 18)
            }
            .padding(.leading, 19)
            .padding(.vertical, 8)
            .frame(minHeight: 85)
            .card(MapStyleTokens.settingsRowRadius, fill: MapStyleTokens.settingsRow, border: MapStyleTokens.settingsRule)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }

    private func rows(_ rows: [(String, String)], top: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.1) { icon, name in
                Button { if let route = route(name) { path.append(route) } else { later = name } } label: {
                    HStack(spacing: 22) {
                        Icon(icon, 23).frame(width: 36, height: 36)
                        Text(name).font(MapStyleTokens.rowHead).foregroundStyle(Color.ink)
                        Spacer(minLength: 0)
                        Icon("chevron.right", 18, .quiet)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: 72)
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
            }
        }
        .background(MapStyleTokens.settingsRow, in: UnevenRoundedRectangle(topLeadingRadius: top,
                         bottomLeadingRadius: MapStyleTokens.settingsRowRadius, bottomTrailingRadius: MapStyleTokens.settingsRowRadius,
                         topTrailingRadius: top, style: .circular))
    }
}

/// Who sees you, and when. Each group has its own answer, and it is always yours.
struct SharingScreen: View {
    let tracker: TrackingService
    let people: any PeopleSource
    @State var group: SharingGroup
    let you: Person
    @Environment(\.dismiss) private var dismiss
    @Environment(\.comesLater) private var comesLater
    @Environment(\.startRecording) private var startRecording
    @State private var showsAccess = false
    @State private var showsRecording = false

    private let quiet = Color(hex: 0x61677A)

    var body: some View {
        let isOn = Binding { people.isSharing(with: group.id) } set: { sharing in
            people.setSharing(sharing, with: group.id)
            if sharing { startRecording() }
        }
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    RoundButton(icon: "back.settings", label: "Back", iconSize: 22, fill: .white) { dismiss() }.offset(x: 18, y: 24)
                    VStack(spacing: 21) {
                        GroupMenu(group: $group, groups: people.groups) { name in
                            Text(name).inter(18, 650, line: 25)
                                .overlay(alignment: .trailing) { Icon("chevron.date", 14, .teal).offset(x: 31, y: 3.5) }
                                .offset(x: -5)
                        }
                        .frame(maxWidth: .infinity)
                        AvatarStack(looks: (people.people(in: group.id) + [you]).prefix(4).map(\.look), size: 36, step: 28, border: 2, borderColor: Color(hex: 0xFCFCFD))
                    }
                    .padding(.top, 35)
                }
                .frame(height: 130, alignment: .top)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Location Sharing").inter(28, 650, line: 35, tracking: -0.7).padding(.leading, 6).accessibilityAddTraits(.isHeader)
                        Text("Share your location with this group.").inter(15, 450, quiet, line: 21).padding(.leading, 6).padding(.top, 6)
                        live(isOn).padding(.top, 15)
                        VStack(spacing: 0) {
                            row("pause", isOn.wrappedValue ? "Pause sharing" : "Resume sharing",
                                isOn.wrappedValue ? "Temporarily stop sharing your location" : "Let this group see your location again") {
                                isOn.wrappedValue.toggle()
                            }
                            divider
                            row("period", "Share for a period", "Automatically stop at a set time") { comesLater("Sharing for a period") }
                        }
                        .card(19, fill: Color(hex: 0xFCFCFD), border: Color(hex: 0xEBEDF1))
                        .padding(.top, 17)
                        Text("LOCATION DETAILS").inter(12, 650, quiet, line: 15, tracking: 0.95).padding(.leading, 6).padding(.top, 32)
                        VStack(spacing: 0) {
                            row("precision", "Location precision", "Balance battery life and accuracy", value: tracker.precise ? "Standard" : "Reduced") {
                                showsRecording = true
                            }
                            divider
                            row("access", "iPhone location access", "Keep updates when the app is closed", value: access) { showsAccess = true }
                        }
                        .card(19, fill: Color(hex: 0xFCFCFD), border: Color(hex: 0xEBEDF1))
                        .padding(.top, 9)
                        HStack(alignment: .top, spacing: 16) {
                            Icon("lock", 21, quiet).padding(.top, 9)
                            Text("Pausing stops new location updates. Activity and history have separate sharing controls.")
                                .inter(13, 470, quiet, line: 18, wraps: true).frame(width: 298, alignment: .leading)
                        }
                        .padding(.leading, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 72)
                        .background(Color(hex: 0xEEF0F4), in: .rect(cornerRadius: 18, style: .circular))
                        .padding(.top, 23)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Color(hex: 0xF5F5F8))
        .navigationDestination(isPresented: $showsAccess) { AccessScreen(tracker: tracker) }
        .sheet(isPresented: $showsRecording) { RecordingControls(tracker: tracker) }
    }

    private var access: String {
        if Demo.isOn { return "On" }
        return switch tracker.permission {
        case .always: "On"
        case .whileInUse: "Limited"
        case .notDetermined, .denied, .restricted: "Off"
        }
    }

    private var divider: some View { Color(hex: 0xEBEDF1).frame(height: 1).padding(.leading, 55) }

    private func live(_ isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                Icon("locate", 22).frame(width: 49, height: 49).background(Color(hex: 0xEDF0F3), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Live location").inter(15, 600, line: 20)
                    Text(isOn.wrappedValue ? "On" : "Paused").inter(16, 630, line: 22)
                }
                Spacer(minLength: 0)
                Button { withAnimation(.smooth(duration: 0.2)) { isOn.wrappedValue.toggle() } } label: {
                    Capsule().fill(isOn.wrappedValue ? Color.teal : Color(hex: 0xC4C9D1)).frame(width: 48, height: 28)
                        .overlay(alignment: isOn.wrappedValue ? .trailing : .leading) { Circle().fill(.white).frame(width: 22, height: 22).padding(3) }
                }
                .buttonStyle(PressStyle())
                .accessibilityRepresentation { Toggle("Live location", isOn: isOn) }
            }
            .padding(.leading, 15)
            .padding(.trailing, 25)
            .frame(height: 79)
            Text(isOn.wrappedValue ? "This group can see your live location. iPhone access controls when it can update."
                 : "This group can’t see where you are. Your own days are still kept on this iPhone.")
                .inter(13, 500, quiet, line: 18, wraps: true)
                .offset(y: 3.5)
                .padding(.leading, 18)
                .padding(.trailing, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 45)
                .background(Color(hex: 0xEEF1F4))
        }
        .background(Color(hex: 0xFCFCFD))
        .clipShape(.rect(cornerRadius: 19, style: .circular))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .circular).strokeBorder(Color(hex: 0xEBEDF1)))
    }

    private func row(_ icon: String, _ title: String, _ detail: String, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Icon(icon, 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).inter(15, 570, line: 20)
                    Text(detail).inter(12, 450, quiet, line: 16)
                }
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    if let value { Text(value).inter(13, 500, quiet) }
                    Icon("chevron.right", 14, Color(hex: 0x81869A)).offset(y: 2)
                }
            }
            .padding(.top, 2.5)
            .padding(.leading, 17)
            .padding(.trailing, 12)
            .frame(height: 65.5)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// What iPhone allows. Only the Settings app can change it.
struct AccessScreen: View {
    let tracker: TrackingService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsRecording = false

    private let gray = Color(hex: 0x5A6577)

    var body: some View {
        let isAlways = tracker.permission == .always && !Demo.isOn
        let isPrecise = tracker.precise && !Demo.isOn
        let isFine = isAlways && isPrecise
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            ZStack(alignment: .topLeading) {
                ScrollView {
                    VStack(spacing: 21) {
                        Icon("access.arrow", 46).frame(width: 102, height: 102).background(Color(hex: 0xEAEEF2), in: .circle)
                            .overlay(alignment: .bottomTrailing) {
                                Icon(isFine ? "check" : "exclaim", 14, .white).frame(width: 26, height: 26)
                                    .background(isFine ? Color.teal : Color(hex: 0x925400), in: .circle)
                                    .overlay(Circle().strokeBorder(Color(hex: 0xF6F7F9), lineWidth: 2)).offset(x: -2, y: -2)
                            }
                        VStack(spacing: 10) {
                            Text(isFine ? "Location access is on" : "Location access is limited").inter(23, 680, line: 28, tracking: -0.41)
                                .accessibilityAddTraits(.isHeader)
                            Text("Check iPhone Settings to improve accuracy. Your group sharing choices stay separate.")
                                .inter(15, 500, gray, line: 22, tracking: -0.27, wraps: true).multilineTextAlignment(.center).frame(width: 332)
                        }
                        VStack(spacing: 0) {
                            row("access.arrow", "Precise Location", "Show a more accurate location", isPrecise ? "On" : "Off")
                            Color(hex: 0xE3E7EB).frame(height: 1)
                            row("access.background", "Background access", "Update when the app isn’t\nopen",
                                isAlways ? "On" : tracker.permission == .denied && !Demo.isOn ? "Off" : "Limited")
                            Color(hex: 0xE3E7EB).frame(height: 1)
                            row("access.accuracy", "Location accuracy", isPrecise ? "The map shows your exact place" : "The map shows an approximate area",
                                isPrecise ? "Full" : "Reduced")
                        }
                        .padding(1)
                        .card(18, border: Color(hex: 0xE3E7EB))
                        .padding(.top, 33)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 142)
                    .padding(.bottom, 180)
                }
                .scrollBounceBehavior(.basedOnSize)
                VStack(spacing: 17) {
                    Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } label: {
                        Text("Open iPhone Settings").inter(15, 650, .white, tracking: -0.27).frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.ink, in: .rect(cornerRadius: 16, style: .circular))
                    }
                    Button { showsRecording = true } label: { Text("Learn more").inter(14, 620, .teal).frame(height: 44) }
                }
                .buttonStyle(PressStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 51)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                RoundButton(icon: "back.day", label: "Back", fill: .white) { dismiss() }.offset(x: 18, y: 18)
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Color(hex: 0xF6F7F9))
        .sheet(isPresented: $showsRecording) { RecordingControls(tracker: tracker) }
    }

    private func row(_ icon: String, _ title: String, _ detail: String, _ value: String) -> some View {
        HStack(spacing: 11) {
            Icon(icon, 20).frame(width: 38, height: 38).background(Color(hex: 0xF0F3F5), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).inter(14, 600, line: 17, tracking: -0.25)
                Text(detail).inter(12, 500, gray, line: 16, tracking: -0.22, wraps: true)
            }
            .frame(width: 176, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(value).inter(12, 550, gray, tracking: -0.22)
                Icon("chevron.small", 15, Color(hex: 0x697386)).offset(x: 0.6)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 65)
        .accessibilityElement(children: .combine)
    }
}
