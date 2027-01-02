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

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    Text("Settings").type(.section)
                        .padding(.horizontal, 60)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("settings-heading")
                        .accessibilityFocused($titleFocused)
                    RoundButton(icon: "close", label: "Close settings", iconSize: 17, size: Design.Size.tap,
                                floats: false, action: closeSettings)
                        .padding(.leading, Design.Space.xs)
                        .accessibilityIdentifier("settings-close")
                }
                .frame(minHeight: Design.Size.settingsHeader)
                .background(Color.surface)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Button(action: openGroupManagement) { sectionTitle(group.name) }
                            .buttonStyle(PressStyle())
                            .accessibilityHint("Manages this group")
                        rows([("set.bell", "Notifications"), ("set.locate", "Location Sharing"), ("waveform", "Activity Sharing"),
                              ("set.pin", "Saved Places"), ("set.people", "Manage Members")])
                        sectionTitle("Universal")
                        rows([("set.account", "Account"), ("set.privacy", "Privacy Center"), ("set.gear", "App Settings"),
                              ("set.help", "Help & Support")])
                        Link("Time zones © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                            .type(.caption, .quiet)
                            .padding(Design.Space.md)
                            .padding(.top, Design.Space.lg)
                    }
                    .padding(.bottom, Design.Space.xl)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Design.Palette.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .accessibilityAction(.escape, closeSettings)
            .onAppear { titleFocused = true }
            .navigationDestination(for: Route.self) { route in
                if case .page(let page) = route { GroupPageView(page: page, people: activities.people, group: group) }
                else {
                    SharingScreen(tracker: tracker, people: activities.people, group: group,
                                  you: Person(id: Activities.you, name: "You", isYou: true, sharing: .on, look: 4))
                }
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
        Text(title).type(.meta, .quiet)
            .frame(maxWidth: .infinity, minHeight: Design.Size.settingsSection, alignment: .leading)
            .padding(.leading, Design.Space.lg)
            .contentShape(.rect)
            .accessibilityAddTraits(.isHeader)
    }

    private func openGroupManagement() {
        if let route = route("Group") { path.append(route) }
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

    private func rows(_ rows: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.1) { icon, name in
                Button { if let route = route(name) { path.append(route) } else { later = name } } label: {
                    HStack(spacing: Design.Space.md) {
                        Group {
                            if icon == "waveform" {
                                Image(systemName: "waveform.path.ecg").font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(Color.ink).accessibilityHidden(true)
                            } else { Icon(icon, 23) }
                        }
                        .frame(width: 24)
                        Text(name).type(.settings)
                        Spacer(minLength: 0)
                        Icon("chevron.right", 17, .quiet)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: Design.Size.settingsRow)
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .overlay(alignment: .bottomLeading) {
                    if name != rows.last?.1 {
                        Design.Palette.divider.frame(height: 1).padding(.leading, 55)
                    }
                }
            }
        }
        .background(Color.surface)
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

    private let quiet = Color.quiet

    var body: some View {
        let isOn = Binding { people.isSharing(with: group.id) } set: { sharing in
            people.setSharing(sharing, with: group.id)
            if sharing { startRecording() }
        }
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    RoundButton(icon: "back.settings", label: "Back", iconSize: 22) { dismiss() }.offset(x: 18, y: 24)
                    VStack(spacing: 21) {
                        GroupMenu(group: $group, groups: people.groups) { name in
                            HStack(spacing: Design.Space.xs) {
                                Text(name).type(.row)
                                Icon("chevron.date", 14, Design.Palette.action)
                            }
                            .padding(.horizontal, 66)
                        }
                        .frame(maxWidth: .infinity)
                        AvatarStack(looks: (people.people(in: group.id) + [you]).prefix(4).map(\.look), size: 36, step: 28, border: 2, borderColor: .surface)
                    }
                    .padding(.top, 35)
                }
                .frame(minHeight: 130, alignment: .top)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Location Sharing").type(.heading).padding(.leading, 6).accessibilityAddTraits(.isHeader)
                        Text("Share your location with this group.").type(.body, quiet).padding(.leading, 6).padding(.top, 6)
                        live(isOn).padding(.top, 15)
                        VStack(spacing: 0) {
                            row("pause", isOn.wrappedValue ? "Pause sharing" : "Resume sharing",
                                isOn.wrappedValue ? "Temporarily stop sharing your location" : "Let this group see your location again") {
                                isOn.wrappedValue.toggle()
                            }
                            divider
                            row("period", "Share for a period", "Automatically stop at a set time") { comesLater("Sharing for a period") }
                        }
                        .card()
                        .padding(.top, 17)
                        Text("Location details").type(.section).padding(.leading, 6).padding(.top, Design.Space.section)
                        VStack(spacing: 0) {
                            row("precision", "Location precision", "Balance battery life and accuracy", value: tracker.precise ? "Standard" : "Reduced") {
                                showsRecording = true
                            }
                            divider
                            row("access", "iPhone location access", "Keep updates when the app is closed", value: access) { showsAccess = true }
                        }
                        .card()
                        .padding(.top, 9)
                        HStack(alignment: .top, spacing: 16) {
                            Icon("lock", 21)
                            Text("Pausing stops new location updates. Activity and history have separate sharing controls.")
                                .type(.caption).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(Design.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Design.Palette.tint, in: .rect(cornerRadius: Design.Radius.row))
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
        .page(Design.Palette.canvas)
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

    private var divider: some View { Design.Palette.divider.frame(height: 1).padding(.leading, 55) }

    private func live(_ isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                Icon("locate", 22).frame(width: 44, height: 44).background(Design.Palette.tint, in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Live location").type(.row)
                    Text(isOn.wrappedValue ? "On" : "Paused").type(.caption, isOn.wrappedValue ? Design.Palette.live : Design.Palette.paused)
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                Toggle("Live location", isOn: isOn)
                    .labelsHidden()
                    .tint(Design.Palette.action)
                    .frame(minHeight: Design.Size.tap)
            }
            .padding(.leading, 15)
            .padding(.trailing, 25)
            .padding(.vertical, Design.Space.sm)
            .frame(minHeight: 70)
            Text(isOn.wrappedValue ? "This group can see your live location. iPhone access controls when it can update."
                 : "This group can’t see where you are. Your own days are still kept on this iPhone.")
                .type(.caption)
                .padding(Design.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Design.Palette.tint)
        }
        .clipShape(.rect(cornerRadius: Design.Radius.row))
        .card()
    }

    private func row(_ icon: String, _ title: String, _ detail: String, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Icon(icon, 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).type(.row)
                    Text(detail).type(.meta, quiet)
                }
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    if let value { Text(value).type(.meta, quiet) }
                    Icon("chevron.right", 17, quiet)
                }
            }
            .padding(.vertical, Design.Space.xs)
            .padding(.leading, 17)
            .padding(.trailing, 12)
            .frame(minHeight: 65)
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

    private let gray = Color.quiet

    var body: some View {
        let isAlways = tracker.permission == .always && !Demo.isOn
        let isPrecise = tracker.precise && !Demo.isOn
        let isFine = isAlways && isPrecise
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            ZStack(alignment: .topLeading) {
                ScrollView {
                    VStack(spacing: 21) {
                        Icon("access.arrow", 46).frame(width: 102, height: 102).background(Design.Palette.tint, in: .circle)
                            .overlay(alignment: .bottomTrailing) {
                                Icon(isFine ? "check" : "exclaim", 14, isFine ? Design.Palette.live : Design.Palette.paused)
                                    .frame(width: 26, height: 26)
                                    .background(Color.surface, in: .circle)
                            }
                        VStack(spacing: 10) {
                            Text(isFine ? "Location access is on" : "Location access is limited").type(.heading)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            Text("Check iPhone Settings to improve accuracy. Your group sharing choices stay separate.")
                                .type(.body, gray).multilineTextAlignment(.center).frame(maxWidth: 332)
                        }
                        VStack(spacing: 0) {
                            row("access.arrow", "Precise Location", "Show a more accurate location", isPrecise ? "On" : "Off")
                            Design.Palette.divider.frame(height: 1).padding(.leading, 55)
                            row("access.background", "Background access", "Update when the app isn’t\nopen",
                                isAlways ? "On" : tracker.permission == .denied && !Demo.isOn ? "Off" : "Limited")
                            Design.Palette.divider.frame(height: 1).padding(.leading, 55)
                            row("access.accuracy", "Location accuracy", isPrecise ? "The map shows your exact place" : "The map shows an approximate area",
                                isPrecise ? "Full" : "Reduced")
                        }
                        .card()
                        .padding(.top, 33)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 142)
                    .padding(.bottom, 180)
                }
                .scrollBounceBehavior(.basedOnSize)
                VStack(spacing: 17) {
                    WideButton(title: "Open iPhone Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Button { showsRecording = true } label: { Text("Learn more").type(.button, Design.Palette.action).frame(minHeight: 44) }
                }
                .buttonStyle(PressStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 51)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                RoundButton(icon: "back.day", label: "Back") { dismiss() }.offset(x: 18, y: 18)
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Design.Palette.canvas)
        .sheet(isPresented: $showsRecording) { RecordingControls(tracker: tracker) }
    }

    private func row(_ icon: String, _ title: String, _ detail: String, _ value: String) -> some View {
        HStack(spacing: 11) {
            Icon(icon, 20).frame(width: 38, height: 38).background(Design.Palette.tint, in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(.row)
                Text(detail).type(.meta, gray)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(value).type(.meta, gray)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, Design.Space.xs)
        .frame(minHeight: 65)
        .accessibilityElement(children: .combine)
    }
}
