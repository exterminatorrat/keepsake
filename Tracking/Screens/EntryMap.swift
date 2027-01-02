import MapKit
import SwiftUI

/// The map behind getting in: a drawn town with a few made-up people, or the real one once there are real people to show.
/// It is a picture. Nothing on it can be touched, and a screen reader passes it by.
struct EntryMap: View {
    let stage: EntryStage
    /// Whether the made-up people are on it.
    let hasExamples: Bool
    /// The people of a group that someone has just joined, and where the sheet under them begins.
    let people: [Person]
    let edge: CGFloat
    @State private var shown = 0
    /// Nothing but streets and the people on them.
    private static let calm = MapLook(style: .standard, traffic: false, places: false)
    @State private var look = MapScene(Self.calm)
    @State private var hand = MapHand()
    /// The first real map takes a moment of everything, so it waits until the page under it has come.
    @State private var isReady = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            town
            if !people.isEmpty, isReady, hasRoom {
                real.overlay(alignment: .top) { StatusShade(controls: stage.button, isDark: false) }.zIndex(1).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hasExamples)
        .animation(.easeOut(duration: 0.2), value: people.isEmpty)
        .animation(.easeOut(duration: 0.3), value: isReady)
        .animation(.easeOut(duration: 0.2), value: hasRoom)
        .task(id: people.isEmpty) {
            if !people.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            if !Task.isCancelled { isReady = !people.isEmpty }
        }
        .frame(width: stage.width, height: stage.size.height, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Over a tall page on a small phone there is no room for a single face, and a strip of a real map says nothing.
    private var hasRoom: Bool { edge - stage.top > 110 }

    // MARK: The town

    private var town: some View {
        let scale = stage.town, left = (stage.width - 402 * scale) / 2
        return ZStack(alignment: .topLeading) {
            Color(hex: 0xF9F8F3)
            Image("entry.streets").resizable().frame(width: 402 * scale, height: 620 * scale).offset(x: left)
            if hasExamples {
                ZStack(alignment: .topLeading) {
                    ForEach(Example.all, id: \.name) { one in
                        let way = one.outline(scale: scale, left: left)
                        way.stroke(.white, style: one.pen(wider: 4))
                        way.stroke(one.likeness.color.ink, style: one.pen(wider: 0))
                    }
                    ForEach(Example.all, id: \.name) { one in
                        MapPin(likeness: one.likeness, size: .usual, isLive: true, badge: nil)
                            .offset(x: left + one.place.x * scale - 26, y: one.place.y * scale - 59.2)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    /// Someone who doesn't exist, for a picture of what this app is.
    private struct Example {
        let name: String
        let look: Int
        /// On a map 402 wide.
        let place: CGPoint
        let way: DayLine.Way
        let line: String

        var likeness: Likeness { Likeness(name, look: look) }

        /// The places move apart with the map. The widths of lines and pins stay.
        func outline(scale: CGFloat, left: CGFloat) -> Path {
            Path(outline: line).applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: left, ty: 0))
        }

        func pen(wider: CGFloat) -> StrokeStyle {
            let (width, dash): (CGFloat, [CGFloat]) = switch way {
            case .walking: (5, [0.1, 8])
            case .running: (5, [6, 8.5])
            case .cycling: (5, [11, 8.5])
            default: (5.5, [])
            }
            // The white under a line is one piece, also under dots.
            return StrokeStyle(lineWidth: width + wider, lineCap: .round, lineJoin: .round, dash: wider > 0 ? [] : dash)
        }

        static let all = [
            Example(name: "N", look: 0, place: CGPoint(x: 122, y: 166), way: .walking, line: "M-20 196C-8.3 194 26.3 189 50 184C71.6 179.4 90.9 157.5 114.7 163.1"),
            Example(name: "V", look: 2, place: CGPoint(x: 300, y: 214), way: .driving, line: "M425 166C405.3 173.6 342.3 195.1 306 211.3"),
            Example(name: "L", look: 1, place: CGPoint(x: 103, y: 350), way: .cycling, line: "M-20 452C-7 442 32.3 413.7 58 392C72.6 379.6 85.8 367 99.5 353.5"),
            Example(name: "O", look: 3, place: CGPoint(x: 334, y: 340), way: .running, line: "M376 540C370 506.7 359 473.3 352 440C345.6 409.4 340.6 372.7 335.4 346.6"),
        ]
    }

    // MARK: The real one

    /// Everyone who shares, one after the other, in the space above the sheet.
    private var real: some View {
        let marks = people.compactMap { person in
            person.position.map { MapMark(person: person, point: $0.point, isLive: person.isLive(now: Demo.isOn ? $0.seenAt : .now), size: .usual) }
        }
        let (target, isClear) = MapTarget.above(edge, marks.map(\.point), stage: stage)
        // Nobody is cut by the sheet or the edge of the screen.
        let room = zip(marks.prefix(shown), isClear).compactMap { $1 ? $0 : nil }
        return PeopleMap(marks: room, route: nil, target: target, look: Self.calm,
                         scene: look, bottom: stage.size.height - edge, left: 108, hand: hand, select: { _ in }, tapped: { _ in })
            .frame(width: stage.width, height: stage.size.height)
            .task(id: marks.count) {
                for count in shown..<max(shown, marks.count) {
                    try? await Task.sleep(for: .milliseconds(60))
                    shown = count + 1
                }
            }
    }
}

extension MapTarget {
    /// As many of these people as there is room for over a sheet that begins at `edge`, with your own face standing on it.
    /// Also says who of them stands there whole.
    static func above(_ edge: CGFloat, _ points: [DayJournal.Point], stage: EntryStage) -> (MapTarget?, [Bool]) {
        guard let first = points.first else { return (nil, []) }
        let place = MKMapPoint(first.coordinate), size = MapPin.Size.usual, top = stage.top + 4
        let others = points.dropFirst().map { pin($0, from: place) }
        let you = MapFit.Pin(radius: size.rawValue / 2, below: size.rise, right: size.reach)
        let room = MapFit.Room(free: CGRect(x: 16, y: top, width: stage.width - 32, height: max(0, edge - 8 - top)),
                               taken: [CGRect(x: 8, y: edge - 92, width: 100, height: 92)])
        var fit = MapFit.around(you, others: others, spot: CGPoint(x: stage.width / 2, y: (top + edge) / 2), room: room)
        let isClear = ([you] + others).map { fit.isClear($0, in: room) }
        fit.spot.y += size.rise
        // Another sheet is another place for everyone.
        return (MapTarget(place: place, fit: fit, number: Int(edge)), isClear)
    }
}
