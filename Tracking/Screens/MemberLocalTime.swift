import SwiftUI

struct TimeZoneGrid: Sendable {
    private struct Payload: Decodable {
        let tree: String
        let zones: [String]
    }

    private let tree: [UInt8]
    private let zones: [String]

    static let bundled = Bundle.main.url(forResource: "member-time-zones", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? Self(data: $0) }

    init(data: Data) throws {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        tree = Array(payload.tree.utf8)
        zones = payload.zones
    }

    func timeZone(latitude: Double, longitude: Double, accuracy: Double) -> TimeZone? {
        guard let center = identifier(latitude: latitude, longitude: longitude),
              !center.hasPrefix("Etc/GMT") else { return nil }
        let radius = max(250, accuracy.isFinite ? accuracy : 250)
        let lat = radius / 111_195
        let lon = lat / max(0.01, cos(latitude * .pi / 180))
        for dx in [-lon, 0, lon] {
            for dy in [-lat, 0, lat] where dx != 0 || dy != 0 {
                var x = longitude + dx
                if x > 180 { x -= 360 } else if x < -180 { x += 360 }
                guard identifier(latitude: latitude + dy, longitude: x) == center else { return nil }
            }
        }
        return TimeZone(identifier: center)
    }

    private func identifier(latitude: Double, longitude: Double) -> String? {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        var x = (180 + longitude) * 48 / 360.0.nextUp
        var y = (90 - latitude) * 24 / 180.0.nextUp
        var index = 2 * (48 * Int(y) + Int(x))
        var branch = -1
        for _ in 0..<32 {
            guard index >= 0, index + 1 < tree.count else { return nil }
            let value = 56 * Int(tree[index]) + Int(tree[index + 1]) - 1995
            let leaf = value + zones.count - 3136
            if leaf >= 0 { return zones.indices.contains(leaf) ? zones[leaf] : nil }
            branch += value + 1
            x = (x - Double(Int(x))) * 2
            y = (y - Double(Int(y))) * 2
            index = 2304 + 8 * branch + 4 * Int(y) + 2 * Int(x)
        }
        return nil
    }
}

struct RemoteClock: Equatable {
    let time: String
    let zone: String

    init?(now: Date, zone: TimeZone?, viewer: TimeZone, locale: Locale) {
        guard let zone, zone != viewer else { return nil }
        let year = TimeInterval(365 * 86_400)
        let dates = [now, now.addingTimeInterval(year / 2), now.addingTimeInterval(-year / 2)]
        guard dates.contains(where: {
            zone.secondsFromGMT(for: $0) != viewer.secondsFromGMT(for: $0)
                || zone.abbreviation(for: $0) != viewer.abbreviation(for: $0)
        }) else { return nil }
        let format = DateFormatter()
        format.locale = locale
        format.timeZone = zone
        format.setLocalizedDateFormatFromTemplate("jm")
        time = format.string(from: now)
        format.dateFormat = "z"
        self.zone = format.string(from: now)
    }
}

struct MemberLocalTime: View {
    let person: Person
    let now: Date
    @Environment(\.locale) private var locale

    private var zone: TimeZone? {
        guard !person.isYou, person.isLive(now: now), let position = person.position else { return nil }
        return TimeZoneGrid.bundled?.timeZone(latitude: position.point.latitude,
                                             longitude: position.point.longitude, accuracy: position.accuracy)
    }

    var body: some View {
        if let clock = RemoteClock(now: now, zone: zone, viewer: .autoupdatingCurrent, locale: locale) {
            Text("\(clock.time) \(clock.zone)")
                .monospacedDigit()
                .type(.clock)
                .multilineTextAlignment(.center)
                .padding(.leading, 44)
                .padding(.trailing, 17)
                .padding(.vertical, Design.Space.xs)
                .frame(minHeight: Design.Size.tap)
                .overlay(alignment: .leading) { Icon("clock", 19).padding(.leading, 17) }
                .background(Color.surface, in: .capsule)
                .raised(.float)
                .accessibilityLabel("\(person.name)’s local time: \(clock.time), \(clock.zone)")
                .accessibilityIdentifier("member-local-time")
        }
    }
}
