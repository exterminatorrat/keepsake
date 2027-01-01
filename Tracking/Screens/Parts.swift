import SwiftUI
import UIKit

// MARK: People

/// A plain head and shoulders until people have photos of their own.
struct Avatar: View {
    let look: Int
    let size: CGFloat

    private static let looks: [(UInt32, UInt32)] = [
        (0xBFD8C9, 0x4E7C6B), (0xC9D3E3, 0x55688A), (0xE9CFC0, 0xA0654A),
        (0xE6DDB8, 0x8A7A3C), (0xD9CCE3, 0x75608C), (0xC7DDE2, 0x47767F),
    ]

    var body: some View {
        let (back, front) = Self.looks[look % Self.looks.count]
        Canvas { context, canvas in
            let s = canvas.width
            context.fill(Path(ellipseIn: CGRect(x: s * 0.33, y: s * 0.2, width: s * 0.34, height: s * 0.38)), with: .color(Color(hex: front)))
            context.fill(Path(ellipseIn: CGRect(x: s * 0.17, y: s * 0.64, width: s * 0.66, height: s * 0.7)), with: .color(Color(hex: front)))
        }
        .background(Color(hex: back))
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// Someone on the map. The dot is there only while their place is live.
struct Pin: View {
    enum Style {
        case home, homeSelected, member, memberSelected

        /// How wide the circle is.
        var size: CGFloat {
            switch self {
            case .home: 49
            case .homeSelected: 73
            case .member: 45
            case .memberSelected: 65
            }
        }
    }

    let person: Person
    let style: Style
    let isLive: Bool
    var glows = true

    /// Circle, picture, dot, the dot's corner, its border, its color.
    private var spec: (CGFloat, CGFloat, CGFloat, CGPoint, CGFloat, UInt32) {
        switch style {
        case .home: (style.size, 45, 11, CGPoint(x: 35, y: 35), 1.5, 0x31AD69)
        case .homeSelected: (style.size, 64, 20, CGPoint(x: 49, y: 50), 2, 0x31AD69)
        case .member: (style.size, 39, 11, CGPoint(x: 33, y: 33), 1.5, 0x08776E)
        case .memberSelected: (style.size, 59, 17, CGPoint(x: 44, y: 47), 2, 0x35A86C)
        }
    }

    var body: some View {
        let (size, photo, dot, corner, border, color) = spec
        let selected = style == .homeSelected || style == .memberSelected
        Avatar(look: person.look, size: photo)
            .frame(width: size, height: size)
            .background(.white, in: .circle)
            .shade(selected ? 0x08776E : 0x252A3C, glows ? selected ? 0.29 : 0.23 : 0, y: selected ? 0 : 3, blur: selected ? 15 : 11)
            .overlay(alignment: .topLeading) {
                if isLive {
                    Circle().fill(Color(hex: color)).strokeBorder(.white, lineWidth: border)
                        .frame(width: dot, height: dot).offset(x: corner.x, y: corner.y)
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
                let ink = Color(hex: 0x171B27)
                context.scaleBy(x: 26 / 27, y: 1)
                context.stroke(Path(roundedRect: CGRect(x: 1, y: 2, width: 22, height: 12), cornerRadius: 2.8), with: .color(ink), lineWidth: 2)
                let fill = CGRect(x: 3.5, y: 4, width: max(1.5, 17 * CGFloat(percent) / 100), height: 8)
                context.fill(Path(roundedRect: fill, cornerRadius: 1.2), with: .color(Color(hex: percent > 20 ? 0x68C584 : 0xF05147)))
                context.fill(Path(roundedRect: CGRect(x: 24, y: 5, width: 2.5, height: 6), cornerRadius: 1), with: .color(ink))
            }
            .frame(width: 26, height: 16)
            Text("\(percent)%").inter(14.3, 730)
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
    var size: CGFloat = 48
    var color = Color.ink
    var fill = Color.surface
    var floats = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, iconSize, color)
                .frame(width: size, height: size)
                .background(fill, in: .circle)
                .shade(0x1A1D2F, floats ? 0.09 : 0, y: 3, blur: 11)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// The five tabs. Only Groups is built. The others say so when tapped.
struct TabBar: View {
    @Environment(\.comesLater) private var comesLater
    let bottom: CGFloat
    var groups: () -> Void = {}

    private static let tabs = [("groups", "Groups"), ("explore", "Explore"), ("camera", "Camera"), ("friends", "Friends"), ("memories", "Memories")]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs, id: \.0) { icon, name in
                let active = icon == "groups"
                Button { if active { groups() } else { comesLater(name) } } label: {
                    VStack(spacing: 0) {
                        Group {
                            if icon == "camera" {
                                Icon("tab.camera", 24, .white).frame(width: 44, height: 42)
                                    .background(Color(hex: 0x1C2130), in: .rect(cornerRadius: 14, style: .circular))
                            } else {
                                Icon("tab.\(icon)", 24, active ? .teal : Color(hex: 0x5E6577))
                            }
                        }
                        .frame(height: 47)
                        Text(name).inter(10.8, active ? 700 : 520, active ? .teal : Color(hex: 0x62687C))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 61, alignment: .top)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.top, 5)
        .frame(height: 62 + bottom, alignment: .top)
        .background(.white)
        .overlay(alignment: .top) { Color(hex: 0xE8E8EE).frame(height: 1) }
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

    var body: some View {
        ZStack {
            Color(hex: 0x17172F, 0.38).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 12) {
                Icon("clock", 23).frame(width: 47, height: 47).background(Color.mint, in: .circle)
                Text("\(name) comes later").inter(20, 720, line: 26, tracking: -0.36, wraps: true).multilineTextAlignment(.center)
                Text("This version is about seeing each other and each day’s activity.")
                    .inter(14, 460, Color(hex: 0x656C80), line: 18, wraps: true).multilineTextAlignment(.center)
                Button(action: close) {
                    Text("OK").inter(15, 650, .white, line: 20).frame(maxWidth: .infinity).frame(height: 48)
                        .background(Color(hex: 0x172132), in: .rect(cornerRadius: 14, style: .circular))
                }
                .buttonStyle(PressStyle())
                .padding(.top, 5)
            }
            .padding(EdgeInsets(top: 24, leading: 20, bottom: 18, trailing: 20))
            .frame(width: 330)
            .background(.white, in: .rect(cornerRadius: 23, style: .circular))
            .dialogCard()
            .accessibilityAddTraits(.isModal)
        }
    }
}

extension View {
    func saysLater(_ name: Binding<String?>) -> some View {
        dialog(name.wrappedValue) { LaterDialog(name: $0) { name.wrappedValue = nil } }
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
    var titleSize: CGFloat = 14
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 15) {
                Text(title).inter(titleSize, 690).frame(maxWidth: .infinity, alignment: .leading)
                Text(time).inter(12, 530, Color(hex: 0x576171))
                Icon("chevron.right", 17, Color(hex: 0x777A8E))
            }
            .padding(.horizontal, 16)
            .frame(height: height)
            .card(22, border: Color(hex: 0xE0E7E5))
            .shade(0x273738, 0.05, y: 2, blur: 7)
        }
        .buttonStyle(PressStyle())
    }
}

/// Earlier days stay to one quiet line each.
struct PastRow: View {
    let title: String
    let time: String
    var gap: CGFloat = 15
    var timeColor: UInt32 = 0x777D90
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: gap) {
                Text(title).inter(13.7, 675).frame(maxWidth: .infinity, alignment: .leading)
                Text(time).inter(12, 520, Color(hex: timeColor))
                Icon("chevron.right", 15, Color(hex: 0x9095A7))
            }
            .padding(.horizontal, 15)
            .frame(height: 45)
            .background(Color(hex: 0xFEFEFF), in: .rect(cornerRadius: 10, style: .circular))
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
                        Text(title).inter(19, 750, Color(hex: 0x171523), line: 24, tracking: -0.456)
                        Text(detail).inter(14, 450, Color(hex: 0x676172), line: 20)
                    }
                    Spacer(minLength: 8)
                    if item.isJourney { Icon("chevron.small", 15, Color(hex: 0x747085)) }
                }
                .padding(.horizontal, 22)
                .frame(height: item.isJourney ? 87 : 86)
            }
            .padding(1)
            .background(.white)
            .clipShape(.rect(cornerRadius: 28, style: .circular))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .circular).strokeBorder(Color(hex: 0xE7E5EC)))
            .shade(0x26213A, 0.055, y: 3, blur: 10)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(showsPerson ? item.person.name + ", " : "")\(title), \(detail)")
    }

    private func chip(_ journey: DayJournal.Journey) -> some View {
        HStack(spacing: 6) {
            Icon(journey.movement.icon, 21, Color(hex: 0x182423))
            if showsPerson { Text(item.person.name).inter(12, 700, Color(hex: 0x182423), line: 16) }
        }
        .padding(.horizontal, showsPerson ? 13 : 9)
        .frame(minWidth: showsPerson ? 86 : 39, alignment: showsPerson ? .leading : .center)
        .frame(height: 39)
        .background(Color.white.opacity(0.96), in: .rect(cornerRadius: 14, style: .circular))
        .shade(0x211C30, 0.125, y: 1, blur: 5)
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
        VStack(spacing: 12) {
            Canvas { context, _ in
                let gray = Color(hex: 0x737F84)
                context.stroke(Path(ellipseIn: CGRect(x: 3.7, y: 3.7, width: 22.6, height: 22.6)), with: .color(gray), lineWidth: 1.9)
                context.stroke(Path { $0.move(to: CGPoint(x: 15, y: 8.7)); $0.addLine(to: CGPoint(x: 15, y: 15.1)); $0.addLine(to: CGPoint(x: 19.4, y: 17.6)) },
                               with: .color(gray), style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 30, height: 30)
            Text(title).inter(19, 650, Color(hex: 0x15182B), line: 24, wraps: true)
            Text(text).inter(14, 400, Color(hex: 0x626C78), line: 20, wraps: true)
        }
        .multilineTextAlignment(.center)
        .frame(width: 334)
    }
}

/// Reading a day can fail, and a day can still be on its way. Neither may look like an empty day.
struct LoadBlock: View {
    let what: String
    /// Nil while loading.
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            if let retry {
                Icon("wifi", 30, .teal).frame(width: 64, height: 64).background(Color.mint, in: .circle)
                Text("Couldn’t load \(what)").inter(23, 700, Color(hex: 0x19242D), line: 29, tracking: -0.4).padding(.top, 26)
                Text("Please try again.").inter(15, 480, Color(hex: 0x647773), line: 21).padding(.top, 8)
                Button(action: retry) {
                    Text("Try again").inter(15, 660, .white).frame(width: 220, height: 48)
                        .background(Color.teal, in: .rect(cornerRadius: 14, style: .circular))
                }
                .buttonStyle(PressStyle())
                .padding(.top, 24)
            } else {
                HStack(spacing: 14) {
                    ProgressView().controlSize(.large).tint(.teal)
                    Text("Loading \(what)…").inter(19, 660, Color(hex: 0x19242D), line: 24)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
