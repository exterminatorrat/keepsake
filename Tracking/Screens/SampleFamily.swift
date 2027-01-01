import Foundation
import Observation

/// Made-up people on public London streets, for tests and pictures of the design. The app itself never shows them.
@Observable @MainActor
final class SampleFamily: PeopleSource {
    typealias Point = DayJournal.Point

    static let zone = TimeZone(identifier: "Europe/London")!
    static let nora = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let leon = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    static let vera = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
    static let otto = UUID(uuidString: "00000000-0000-4000-8000-000000000004")!
    static let ines = UUID(uuidString: "00000000-0000-4000-8000-000000000005")!
    static let paul = UUID(uuidString: "00000000-0000-4000-8000-000000000006")!
    static let you = UUID(uuidString: "00000000-0000-4000-8000-000000000007")!
    /// You again, on a morning that ended at one place.
    static let hannah = UUID(uuidString: "00000000-0000-4000-8000-000000000008")!

    let now: Date?
    let sync: SyncStatus
    private let usual: [SharingGroup]
    private var hidden: Set<UUID> = []
    private let isBusy: Bool
    /// The groups some pictures need instead.
    private var more: SampleGroups?

    /// A busy morning has six people in the family, and something else to say about each of them.
    init(now: Date? = nil, sync: SyncStatus = .localOnly, isBusy: Bool = false, more: SampleGroups? = nil) {
        self.now = now
        self.sync = sync
        self.isBusy = isBusy
        self.more = more
        hidden = more?.hidden ?? []
        usual = [("Sample Family", isBusy ? 6 : 5), ("Close Friends", 4), ("School", 8), ("Basketball", 6), ("London Trip", 4)]
            .enumerated().map { index, group in
                SharingGroup(id: UUID(uuidString: "00000000-0000-4000-9000-00000000000\(index)")!, name: group.0, memberCount: group.1,
                             isTrip: index == 4, isOwner: index == 0)
            }
    }

    var groups: [SharingGroup] { more?.groups ?? usual }
    var refreshedAt: Date? {
        if case .offline = sync { clock.addingTimeInterval(-29 * 60) } else { nil }
    }

    func knows(_ group: SharingGroup.ID) -> Bool { more?.isLoading != true || group == groups.first?.id }

    private var clock: Date { now ?? .now }
    /// On a day that stands still, working everyone's place out once is enough.
    @ObservationIgnored private var still: [SharingGroup.ID: [Person]] = [:]

    func people(in group: SharingGroup.ID) -> [Person] {
        if let still = still[group] { return still }
        let people = gather(group)
        if now != nil { still[group] = people }
        return people
    }

    private func gather(_ group: SharingGroup.ID) -> [Person] {
        if !knows(group) { return [] }
        if let people = more?.people[group] { return people }
        func person(_ id: UUID, _ name: String, _ look: Int, battery: Int, sharing: Person.Sharing = .on, seen minutes: Double = 1) -> Person {
            let seen = clock.addingTimeInterval(-minutes * 60)
            let last = SampleDay(person: id, now: seen, isBusy: isBusy).samples(on: seen).last?.sample
            return Person(
                id: id, name: name, sharing: sharing, pausedAt: sharing == .paused && isBusy ? Self.pause(before: clock) : nil, movement: last?.tracking?.movement ?? .unknown,
                position: sharing == .on ? last.map { .init(point: $0.point, accuracy: 12, seenAt: seen) } : nil,
                batteryPercent: sharing == .on ? battery : nil, lastConnected: seen, timeZone: Self.zone, look: look
            )
        }
        let nora = person(Self.nora, "Nora", 0, battery: 68)
        let leon = person(Self.leon, "Leon", 1, battery: 54)
        let vera = person(Self.vera, "Vera", 2, battery: 81)
        let otto = person(Self.otto, "Otto", 3, battery: isBusy ? 9 : 37)
        let ines = person(Self.ines, "Ines", 4, battery: 0, sharing: .paused)
        return switch groups.firstIndex(where: { $0.id == group }) {
        case 0 where more != nil: [nora, leon, vera, otto, ines] + (0..<max(0, groups[0].memberCount - 6)).map {
            Person(id: UUID(uuidString: String(format: "00000000-0000-4000-b000-%012d", $0))!, name: "P\($0)", sharing: .on, look: $0 % 5)
        }
        case 0: isBusy ? [nora, vera, leon, otto, ines] : [nora, leon, vera, otto]
        case 1: [ines, person(Self.paul, "Paul", 0, battery: 9, seen: 18), leon]
        case 2: [vera, leon, otto]
        case 3: [otto, leon]
        case 4: [nora, vera, otto]
        default: []
        }
    }

    /// Half past eight.
    private static func pause(before now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.startOfDay(for: now).addingTimeInterval(8.5 * 3600)
    }

    var account: YourAccount? { more?.account ?? YourAccount(email: "hana@example.com", name: "Hana") }

    func invite(to group: SharingGroup.ID, renew: Bool) async throws -> GroupInvite {
        GroupInvite(code: "KEEP2468", expiresAt: clock.addingTimeInterval(48 * 3600))
    }

    /// Only where a picture has groups of its own, which can change.
    func create(_ name: String, isTrip: Bool) async throws -> SharingGroup.ID {
        try await work()
        let group = more!.make(name, isTrip: isTrip)
        hidden.insert(group)
        return group
    }

    func join(_ code: String) async throws -> SharingGroup.ID {
        try await work()
        guard code == "KEEP2468" else { throw GroupProblem.expiredCode }
        let group = more!.comeIn()
        hidden.insert(group)
        return group
    }

    func rename(_ name: String) async throws {
        try await work()
        guard let email = more?.account.email else { return }
        more?.account = YourAccount(email: email, name: name)
    }

    /// As long as a server takes.
    private func work() async throws {
        guard more != nil else { throw GroupProblem.notSetUp }
        try await Task.sleep(for: .milliseconds(600))
    }

    func places(in group: SharingGroup.ID) -> [SavedPlace] {
        [SavedPlace(name: "Home", kind: .home, point: SampleStreets.home),
         SavedPlace(name: "School", kind: .school, point: SampleStreets.school)]
    }

    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)? {
        // Pausing hides the live place. Someone can also keep their days to themselves.
        if person == Self.ines, !(isBusy && group == groups[0].id) { return nil }
        return SampleDay(person: person, now: now, isBusy: isBusy)
    }

    func road(near point: Point) -> String? {
        SampleStreets.names.map { ($0.name, $0.point.meters(to: point)) }.min { $0.1 < $1.1 }.flatMap { $0.1 < 450 ? $0.0 : nil }
    }

    let yourBattery: Int? = 76

    func isSharing(with group: SharingGroup.ID) -> Bool { !hidden.contains(group) }

    func shareHistory(days: Int?, with group: SharingGroup.ID) async throws { more?.share(days: days, with: group) }

    func setSharing(_ sharing: Bool, with group: SharingGroup.ID) {
        if sharing { hidden.remove(group) } else { hidden.insert(group) }
    }
}

/// One made-up person's days, written as the tracker would have saved them.
@MainActor
final class SampleDay: PagedHistory {
    let hasNoStore = false
    private let person: UUID
    private let now: Date?
    private let isBusy: Bool
    private let recording = UUID()
    /// Days written out by how long ago they were, with nothing on the others.
    private var written: [Int: [Leg]]?
    private let zone: TimeZone

    convenience init(_ only: [Leg], now: Date?) { self.init([0: only], now: now) }

    init(_ written: [Int: [Leg]], now: Date?, zone: TimeZone = SampleFamily.zone) {
        self.written = written
        self.now = now
        self.zone = zone
        person = SampleFamily.you
        isBusy = false
    }

    init(person: UUID, now: Date?, isBusy: Bool = false) {
        self.person = person
        self.now = now
        self.isBusy = isBusy
        zone = SampleFamily.zone
    }

    func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage {
        CapturePage(items: samples(on: from).filter { $0.sample.observedAt < to }, encodedPayloadBytes: 0, nextCursor: nil)
    }

    enum Leg {
        case rest(DayJournal.Point, Double, Double)
        case move([DayJournal.Point], Double, Double, Movement)
    }

    private func legs(daysAgo: Int) -> [Leg] {
        typealias Streets = SampleStreets
        func minute(_ hour: Double, _ minute: Double) -> Double { hour * 60 + minute }
        if let written { return written[daysAgo] ?? [] }
        if isBusy, daysAgo == 0, let legs = SampleMorning.legs(person) { return legs }
        switch person {
        case SampleFamily.nora where daysAgo != 1:
            return [
                .rest(Streets.start, 0, minute(5, 46)),
                .move(Streets.drive, minute(5, 46), minute(6, 10), .automotive),
                .rest(Streets.drive.last!, minute(6, 10), minute(6, 48)),
                .move(Streets.walk, minute(6, 48), minute(7, 12), .walking),
                .rest(Streets.home, minute(7, 12), minute(9, 50)),
                .move(Streets.toCorner, minute(9, 50), minute(10, 4), .walking),
                .rest(Streets.toCorner.last!, minute(10, 4), minute(11, 16)),
                .move(Streets.toSchool, minute(11, 16), minute(11, 26), .walking),
                .rest(Streets.school, minute(11, 26), minute(15, 42)),
                .move(Streets.toPark, minute(15, 42), minute(16, 10), .walking),
                .rest(Streets.toPark.last!, minute(16, 10), minute(17, 55)),
                .move(Streets.toPark.reversed() + [Streets.home], minute(17, 55), minute(18, 30), .walking),
                .rest(Streets.home, minute(18, 30), 1440),
            ]
        case SampleFamily.leon where daysAgo == 1:
            return [.rest(Streets.school, 0, minute(15, 12)),
                    .move(Streets.toCorner.reversed(), minute(15, 12), minute(15, 24), .walking),
                    .rest(Streets.leon, minute(15, 24), 1440)]
        case SampleFamily.leon:
            return [.rest(Streets.leon, 0, minute(9, 44)),
                    .move([Streets.leon, Streets.home], minute(9, 44), minute(9, 50), .walking),
                    .rest(Streets.home, minute(9, 50), 1440)]
        case SampleFamily.vera where daysAgo != 1:
            return [.rest(Streets.vera, 0, minute(10, 20)),
                    .move([Streets.vera, Streets.home, Streets.school], minute(10, 20), minute(10, 36), .walking),
                    .rest(Streets.school, minute(10, 36), 1440)]
        case SampleFamily.otto where daysAgo != 1:
            return [.rest(Streets.otto, 0, minute(18, 38)),
                    .move([Streets.otto, Streets.home], minute(18, 38), minute(18, 52), .walking),
                    .rest(Streets.home, minute(18, 52), 1440)]
        case SampleFamily.nora: return [.rest(Streets.home, 0, 1440)]
        case SampleFamily.vera: return [.rest(Streets.vera, 0, 1440)]
        case SampleFamily.otto: return [.rest(Streets.otto, 0, 1440)]
        case SampleFamily.paul: return [.rest(Streets.toPark.last!, 0, 1440)]
        default: return []
        }
    }

    func samples(on date: Date) -> [CaptureSampleEnvelope] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let clock = now ?? .now
        let midnight = calendar.startOfDay(for: date)
        let daysAgo = calendar.dateComponents([.day], from: midnight, to: calendar.startOfDay(for: clock)).day ?? 0
        var items: [CaptureSampleEnvelope] = []

        func add(_ minute: Double, _ place: DayJournal.Point, _ movement: Movement, _ marker: TrackingEvidence.Break? = nil) {
            let observed = midnight.addingTimeInterval(minute * 60)
            guard observed <= clock else { return }
            var sample = RouteSample(
                recordingID: recording, observedAt: observed, latitude: place.latitude, longitude: place.longitude,
                horizontalAccuracy: 6, isStationary: movement == .stationary
            )
            sample.tracking = TrackingEvidence(
                receivedAt: observed, quality: .precise, movement: movement, confidence: .high,
                motionAssisted: false, breakBefore: marker, background: false, conservingPower: false
            )
            items.append(CaptureSampleEnvelope(
                sample: sample, epoch: CaptureEpoch(recordingID: recording, revision: 1), sequence: Int64(items.count + 1)
            ))
        }

        for leg in legs(daysAgo: daysAgo) {
            switch leg {
            case .rest(let place, let start, let end):
                for minute in stride(from: start, to: end - 0.5, by: 4) { add(minute, place, .stationary, .timeGap) }
                add(end - 0.5, place, .stationary, .timeGap)
            case .move(let line, let start, let end, let movement):
                let steps = Int((end - start) * 4)
                for step in 0..<steps {
                    add(start + (end - start) * Double(step) / Double(steps), line.at(Double(step) / Double(max(1, steps - 1))), movement)
                }
            }
        }
        return items
    }
}

private extension [DayJournal.Point] {
    /// The place this far along the line, from 0 to 1.
    func at(_ part: Double) -> DayJournal.Point {
        let lengths = zip(self, dropFirst()).map { $0.meters(to: $1) }
        var left = lengths.reduce(0, +) * part
        for (index, length) in lengths.enumerated() {
            if left <= length, length > 0 {
                let share = left / length, a = self[index], b = self[index + 1]
                return DayJournal.Point(latitude: a.latitude + (b.latitude - a.latitude) * share,
                                        longitude: a.longitude + (b.longitude - a.longitude) * share)
            }
            left -= length
        }
        return last!
    }
}
