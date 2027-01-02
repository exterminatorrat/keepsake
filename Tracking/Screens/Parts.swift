import SwiftUI
import UIKit

// MARK: People

/// A plain head and shoulders until people have photos of their own.
struct Avatar: View {
    let look: Int
    let size: CGFloat
    var square = false

    var body: some View {
        let color = Design.Palette.memberRings[look % Design.Palette.memberRings.count]
        Image(systemName: "person.fill")
        .font(.system(size: size * 0.49, weight: .medium))
        .foregroundStyle(Color.ink.opacity(0.72))
        .frame(width: size, height: size)
        .background(Design.Palette.tint)
        .background(color.opacity(0.24))
        .overlay { color.opacity(0.14).allowsHitTesting(false) }
        .clipShape(.rect(cornerRadius: square ? Design.Radius.row : size / 2))
        .accessibilityHidden(true)
    }
}

/// Someone on the map. The dot is there only while their place is live.
struct Pin: View {
    enum Style { case home, homeSelected, expanded, member, memberSelected }

    let person: Person
    let style: Style
    let isLive: Bool
    var glows = true
    var mapPhotoDiameter: CGFloat? = nil

    var body: some View {
        let selected = style == .homeSelected || style == .memberSelected
        let size = selected ? Design.Size.selectedPin : mapPhotoDiameter ?? Design.Size.pin
        let ring = selected ? Design.Palette.iris : Design.Palette.memberRings[person.look % Design.Palette.memberRings.count]
        Avatar(look: person.look, size: size - 10)
            .padding(2).background(Design.Palette.avatarKeyline, in: .circle)
            .padding(3).background(ring, in: .circle)
            .overlay { Circle().strokeBorder(Design.Palette.avatarKeyline, lineWidth: 1) }
            .raised(.float, enabled: glows)
            .background {
                if selected, glows {
                    Circle().fill(Design.Palette.iris.opacity(0.14)).frame(width: size + 42, height: size + 42)
                }
            }
            .overlay(alignment: .bottom) {
                if glows {
                    VStack(spacing: 1) {
                        UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                            .fill(ring).frame(width: 8, height: 8).rotationEffect(.degrees(45))
                        Circle().fill(isLive ? ring : Design.Palette.offline)
                            .strokeBorder(Design.Palette.avatarKeyline, lineWidth: 1.5)
                            .frame(width: 10, height: 10)
                    }
                    .offset(y: 17)
                    .allowsHitTesting(false)
                }
            }
    }
}

/// Several people at once, each picture over the one before.
struct AvatarStack: View {
    let looks: [Int]
    let size: CGFloat
    let step: CGFloat
    var border: CGFloat = 1
    var borderColor = Color.white

    var body: some View {
        HStack(spacing: step - size) {
            ForEach(Array(looks.enumerated()), id: \.offset) { _, look in
                Avatar(look: look, size: size - border * 2).padding(border).background(borderColor, in: .circle)
            }
        }
    }
}

struct Battery: View {
    let percent: Int

    var body: some View {
        HStack(spacing: 6) {
            Canvas { context, _ in
                let ink = Color.ink
                context.scaleBy(x: 26 / 27, y: 1)
                context.stroke(Path(roundedRect: CGRect(x: 1, y: 2, width: 22, height: 12), cornerRadius: 2.8), with: .color(ink), lineWidth: 2)
                let fill = CGRect(x: 3.5, y: 4, width: max(1.5, 17 * CGFloat(percent) / 100), height: 8)
                context.fill(Path(roundedRect: fill, cornerRadius: 1.2),
                             with: .color(percent > 20 ? Design.Palette.batteryBar : Design.Palette.lowBattery))
                context.fill(Path(roundedRect: CGRect(x: 24, y: 5, width: 2.5, height: 6), cornerRadius: 1), with: .color(ink))
            }
            .frame(width: 26, height: 16)
            Text("\(percent)%").monospacedDigit().type(.caption, percent > 20 ? .ink : Design.Palette.lowBattery, wraps: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent) percent")
    }
}

// MARK: Controls

/// The round white buttons that float over the map and head every page.
struct RoundButton: View {
    let icon: String
    let label: String
    var iconSize: CGFloat = 24
    var size: CGFloat = Design.Size.tap
    var color = Color.ink
    var fill = Color.surface
    var floats = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, iconSize, color)
                .frame(width: size, height: size)
                .background(fill, in: .circle)
                .raised(.float, enabled: floats)
                .frame(minWidth: Design.Size.tap, minHeight: Design.Size.tap)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// The five tabs. Only Groups is built. The others say so when tapped.
struct TabBar: View {
    @Environment(\.comesLater) private var comesLater
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = 0
    let bottom: CGFloat
    var groups: () -> Void = {}

    private static let tabs = [("groups", "Groups"), ("explore", "Explore"), ("camera", "Camera"), ("friends", "Friends"), ("memories", "Memories")]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs, id: \.0) { icon, name in
                let active = icon == "groups"
                Button {
                    if active {
                        groups()
                        if !reduceMotion { bounce += 1 }
                    } else { comesLater(name) }
                } label: {
                    VStack(spacing: 3) {
                        if active {
                            Image(systemName: "person.3.fill").resizable().scaledToFit()
                                .foregroundStyle(Design.Palette.iris)
                                .frame(width: 25, height: 25)
                                .keyframeAnimator(initialValue: CGFloat(0), trigger: bounce) { content, lift in
                                    content.offset(y: -3 * lift).scaleEffect(1 + 0.12 * lift)
                                } keyframes: { _ in
                                    CubicKeyframe(1, duration: Design.Motion.tabHalf)
                                    CubicKeyframe(0, duration: Design.Motion.tabHalf)
                                }
                                .accessibilityHidden(true)
                        } else {
                            Icon("tab.\(icon)", 25, .quiet)
                        }
                        Text(name).type(.tab, active ? Design.Palette.action : .quiet, wraps: false)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: Design.Size.tabs)
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Label(name, image: "tab.\(icon)") }
            }
        }
        .frame(height: Design.Size.tabs + bottom, alignment: .top)
        .background { Color.surface.raised(.tabs) }
    }
}

extension EnvironmentValues {
    /// Tells someone who tapped it that a designed part isn't built yet.
    @Entry var comesLater: @MainActor (String) -> Void = { _ in }
    /// How far the top row sits below its place in the design, to clear the status bar.
    @Entry var topShift: CGFloat = 0
}

struct LaterDialog: View {
    let name: String
    let close: () -> Void
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        ZStack {
            Design.Palette.modalScrim.ignoresSafeArea().onTapGesture(perform: close).accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                panel.fixedSize(horizontal: false, vertical: true)
                ScrollView { panel }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth: 330)
            .background(Color.surface, in: .rect(cornerRadius: Design.Radius.alert))
            .padding(Design.Space.md)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, close)
            .onAppear { titleFocused = true }
        }
    }

    private var panel: some View {
        VStack(spacing: Design.Space.sm) {
            Icon("clock", 23).frame(width: 47, height: 47).background(Design.Palette.tint, in: .circle)
            Text("\(name) comes later").type(.title).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader).accessibilityFocused($titleFocused)
            Text("This version is about seeing each other and each day’s activity.")
                .type(.body, .quiet).multilineTextAlignment(.center)
            WideButton(title: "OK", action: close)
        }
        .padding(Design.Space.lg)
    }
}

// MARK: Activity

extension ActivityItem {
    /// "Nora arrived at Home", the way the feed says it.
    @MainActor func sentence(_ roads: RoadNames) -> String {
        let name = person.name
        switch kind {
        case .arrived(let place): return "\(name) arrived at \(place.name)"
        case .left(let place, _): return "\(name) left \(place.name)"
        case .stop(let point): return roads.name(near: point).map { "\(name) stopped near \($0)" } ?? "\(name) made a stop"
        case .gap: return person.isYou ? "Your location wasn’t recorded" : "\(name)’s location wasn’t recorded"
        case .journey(let journey):
            return switch journey.movement {
            case .walking: "\(name) took a walk"
            case .running: "\(name) went for a run"
            case .cycling: "\(name) took a ride"
            case .automotive: "\(name) took a drive"
            case .unknown, .stationary: "\(name) moved"
            }
        }
    }

    var icon: String {
        switch kind {
        case .arrived(let place): place.kind.icon
        case .left(_, let movement): movement.icon
        case .journey(let journey): journey.movement.icon
        case .stop: "row.place"
        case .gap: "unavailable"
        }
    }

    /// The same picture, drawn for the round rows of a day.
    var rowIcon: String { icon == "walk" ? "row.walk" : icon }

    var times: String { Words.times(start, end, person.timeZone) }
}

struct EventRow: View {
    let title: String
    let time: String
    var height: CGFloat = 65
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Button(action: action) {
            let layout = textSize >= .xxxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Design.Space.xxs))
                : AnyLayout(HStackLayout(spacing: Design.Space.sm))
            layout {
                Text(title).type(.row).frame(maxWidth: .infinity, alignment: .leading)
                Text(time).type(.meta, .quiet)
                Icon("chevron.right", 17, .quiet)
            }
            .padding(.horizontal, Design.Space.md)
            .padding(.vertical, Design.Space.xs)
            .frame(minHeight: height)
            .card()
        }
        .buttonStyle(PressStyle())
    }
}

/// Earlier days stay to one quiet line each.
struct PastRow: View {
    let title: String
    let time: String
    var gap: CGFloat = 15
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: gap) {
                Text(title).type(.caption).frame(maxWidth: .infinity, alignment: .leading)
                Text(time).type(.meta, .quiet)
                Icon("chevron.right", 15, .quiet)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, Design.Space.xs)
            .frame(minHeight: 45)
            .card()
        }
        .buttonStyle(PressStyle())
    }
}

/// A journey as a map with its street, or a stop as words.
struct ActivityCard: View {
    let item: ActivityItem
    let roads: RoadNames
    /// The group feed says whose it is. A person's own screen doesn't need to.
    let showsPerson: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                if case .journey(let journey) = item.kind {
                    RouteMap(lines: journey.lines)
                        .frame(height: 214)
                        .overlay(alignment: .topLeading) { chip(journey).padding(11) }
                }
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).type(.title)
                        Text(detail).type(.caption, .quiet)
                    }
                    Spacer(minLength: 8)
                    if item.isJourney { Icon("chevron.small", 15, .quiet) }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, Design.Space.sm)
                .frame(minHeight: 87)
            }
            .background(Color.surface)
            .clipShape(.rect(cornerRadius: Design.Radius.row))
            .raised(.row)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(showsPerson ? item.person.name + ", " : "")\(title), \(detail)")
    }

    private func chip(_ journey: DayJournal.Journey) -> some View {
        HStack(spacing: 6) {
            Icon(journey.movement.icon, 21, Design.Palette.driving)
            if showsPerson { Text(item.person.name).type(.meta) }
        }
        .padding(.horizontal, showsPerson ? 13 : 9)
        .frame(minWidth: showsPerson ? 86 : 39, alignment: showsPerson ? .leading : .center)
        .frame(minHeight: 39)
        .background(Color.surface, in: .capsule)
        .raised(.float)
    }

    private var title: String {
        switch item.kind {
        case .journey(let journey): roads.title(journey)
        case .stop(let point): roads.near(point)
        case .gap(let reason): reason.title
        case .arrived, .left: item.sentence(roads)
        }
    }

    private var detail: String {
        let time = item.isOngoing ? "Since \(Words.time(item.start, item.person.timeZone))" : item.times
        var parts = [time, Words.duration(item.duration)]
        switch item.kind {
        case .journey(let journey): if !showsPerson { parts.insert(journey.movement.journeyTitle, at: 0) }
        default: if showsPerson { parts.insert(item.person.name, at: 0) }
        }
        return parts.joined(separator: " · ")
    }
}

/// An empty list says what would appear in it.
struct EmptyBlock: View {
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: Design.Space.sm) {
            Icon("clock", 40, .quiet)
            Text(title).type(.title).accessibilityAddTraits(.isHeader)
            Text(text).type(.body, .quiet)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 334).padding(.horizontal, Design.Space.xl)
    }
}

/// Reading a day can fail, and a day can still be on its way. Neither may look like an empty day.
struct LoadBlock: View {
    let what: String
    /// Nil while loading.
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: Design.Space.sm) {
            if let retry {
                Icon("wifi.off", 40, Design.Palette.offline)
                Text("Couldn’t load \(what)").type(.title).accessibilityAddTraits(.isHeader)
                Text("Please try again.").type(.body, .quiet)
                WideButton(title: "Try again", action: retry).frame(maxWidth: 250)
            } else {
                HStack(spacing: Design.Space.sm) {
                    ProgressView().controlSize(.large).tint(.teal)
                    Text("Loading \(what)…").type(.body)
                }
                .accessibilityElement(children: .combine)
                .frame(minHeight: 120)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Design.Space.lg)
    }
}
