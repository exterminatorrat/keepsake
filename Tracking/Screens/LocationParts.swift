import CoreLocation
import MapKit
import SwiftUI

extension DayJournal.Point {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension RouteSample {
    var point: DayJournal.Point { DayJournal.Point(latitude: latitude, longitude: longitude) }
}

/// Dotted on foot, solid on wheels. Draws exactly the lines the journal allows, so missing time stays an open space.
struct JourneyLines: MapContent {
    private struct Line: Identifiable {
        let id: Int
        let movement: Movement
        let points: [DayJournal.Point]
    }

    private let lines: [Line]

    init(journeys: [DayJournal.Journey]) {
        let all = journeys.flatMap { journey in journey.lines.map { (journey.movement, $0) } }
        lines = all.enumerated().map { Line(id: $0.offset, movement: $0.element.0, points: $0.element.1) }
    }

    var body: some MapContent {
        ForEach(lines) { line in
            MapPolyline(coordinates: line.points.map(\.coordinate))
                .stroke(line.movement.color, style: StrokeStyle(
                    lineWidth: 5, lineCap: .round, lineJoin: .round,
                    dash: line.movement == .walking || line.movement == .running ? [1, 9] : []
                ))
        }
    }
}

struct YourPin: View {
    let fresh: Bool

    var body: some View {
        Circle()
            .fill(fresh ? KeepsakeColor.accentFill : KeepsakeColor.quietFill)
            .stroke(.white, lineWidth: 3)
            .frame(width: 24, height: 24)
            .padding(10)
            .background((fresh ? KeepsakeColor.accentFill : KeepsakeColor.quietFill).opacity(0.2), in: .circle)
            .accessibilityElement()
            .accessibilityLabel(fresh ? "You" : "You, last saved position")
    }
}

struct PersonPin: View {
    let person: Person
    let now: Date

    var body: some View {
        VStack(spacing: 4) {
            Initial(person: person, size: 44, now: now)
                .overlay { Circle().stroke(.white, lineWidth: 3) }
                .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
            if !person.isLive(now: now) {
                Text(person.detail(now: now))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KeepsakeColor.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(KeepsakeColor.surface, in: .capsule)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(person.name), \(person.detail(now: now))")
    }
}

struct Initial: View {
    let person: Person
    let size: CGFloat
    let now: Date

    var body: some View {
        Text(person.initial)
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(person.isLive(now: now) ? KeepsakeColor.accentFill : KeepsakeColor.quietFill, in: .circle)
            .accessibilityHidden(true)
    }
}

struct SampleTag: View {
    var body: some View {
        Text("Sample")
            .font(.caption.weight(.semibold))
            .foregroundStyle(KeepsakeColor.attention)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay { Capsule().stroke(KeepsakeColor.attention) }
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(KeepsakeColor.accentFill, in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

enum Words {
    static func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2)
        )
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
