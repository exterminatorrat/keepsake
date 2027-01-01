import Foundation
import Testing
@testable import KeepsakeTracking

struct DayJournalTests {
    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
    private let recording = UUID()

    private func item(_ second: Double, _ meters: Double, _ movement: Movement, quality: TrackingEvidence.Quality = .precise,
                      breakBefore: TrackingEvidence.Break? = nil, recording id: UUID? = nil,
                      revision: Int64 = 1) -> CaptureSampleEnvelope {
        let observed = start.addingTimeInterval(second)
        var sample = RouteSample(recordingID: id ?? recording, observedAt: observed, latitude: meters / 111_320, longitude: 0,
                                 horizontalAccuracy: 5, isStationary: movement == .stationary)
        sample.tracking = TrackingEvidence(receivedAt: observed, quality: quality, movement: movement, confidence: .high,
                                           motionAssisted: false, breakBefore: breakBefore, background: true, conservingPower: false)
        return CaptureSampleEnvelope(sample: sample, epoch: CaptureEpoch(recordingID: id ?? recording, revision: revision),
                                     sequence: Int64(second))
    }

    private func move(_ seconds: ClosedRange<Double>, from meters: Double, speed: Double, _ movement: Movement) -> [CaptureSampleEnvelope] {
        stride(from: seconds.lowerBound, through: seconds.upperBound, by: 10).map {
            item($0, meters + ($0 - seconds.lowerBound) * speed, movement)
        }
    }

    private func names(_ journal: DayJournal) -> [String] {
        journal.entries.map { entry in
            switch entry.kind {
            case .stop: "stop"
            case .journey(let journey): journey.movement.rawValue
            case .gap(let reason): "\(reason)"
            }
        }
    }

    @Test func walkingAndDrivingStaySeparateAndAddUp() {
        let items = [item(0, 0, .stationary), item(400, 0, .stationary, breakBefore: .timeGap)]
            + move(410...1010, from: 0, speed: 1.5, .walking)
            + move(1020...1620, from: 915, speed: 15, .automotive)
            + [item(1630, 9_915, .stationary), item(2000, 9_915, .stationary, breakBefore: .timeGap)]
        let journal = DayJournal(items)
        #expect(names(journal) == ["stop", "walking", "automotive", "stop"])
        let summary = DaySummary(journal)
        #expect(summary.totals.map(\.movement) == [.automotive, .walking])
        #expect(abs(summary.totals[0].meters - 9_015) < 20)
        #expect(abs(summary.totals[1].meters - 900) < 5)
        #expect(summary.stops == 2)
        #expect(summary.missing == 0)
    }

    @Test func redLightsTrafficAndShortLabelFlipsDoNotSplitADrive() {
        let items = move(0...300, from: 0, speed: 12, .automotive)
            + [item(310, 3_600, .stationary), item(400, 3_600, .stationary, breakBefore: .timeGap)]
            + move(410...700, from: 3_600, speed: 12, .automotive)
            + move(710...830, from: 7_100, speed: 1.5, .walking)
            + move(840...1200, from: 7_300, speed: 12, .automotive)
        #expect(names(DayJournal(items)) == ["automotive"])
    }

    @Test func lostSignalIsShownAndNeverDrawnThrough() throws {
        var after = move(1200...1500, from: 5_000, speed: 1.5, .walking)
        after[0] = item(1200, 5_000, .walking, breakBefore: .signalLoss)
        let journal = DayJournal(move(0...300, from: 0, speed: 1.5, .walking) + after)
        #expect(names(journal) == ["walking", "signalLost", "walking"])
        #expect(abs(journal.meters - 900) < 5)
        #expect(DaySummary(journal).missing == 900)
        #expect(journal.journeys.flatMap(\.lines).count == 2)
    }

    @Test func shortSilenceOpensTheLineWithoutCountingItsDistance() throws {
        var after = move(420...600, from: 1_000, speed: 1.5, .walking)
        after[0] = item(420, 1_000, .walking, breakBefore: .timeGap)
        let journal = DayJournal(move(0...300, from: 0, speed: 1.5, .walking) + after)
        #expect(names(journal) == ["walking"])
        #expect(journal.journeys.first?.lines.count == 2)
        #expect(abs(journal.meters - 720) < 5)
    }

    @Test func aLongRestInOnePlaceIsAStayNotAGap() {
        let journal = DayJournal([item(0, 0, .stationary), item(28_800, 40, .stationary, breakBefore: .timeGap)])
        #expect(names(journal) == ["stop"])
        #expect(journal.entries.first?.duration == 28_800)
    }

    @Test func wakingSomewhereElseIsMissingTime() {
        let journal = DayJournal([item(0, 0, .stationary), item(400, 0, .stationary, breakBefore: .timeGap),
                                  item(9_000, 8_000, .stationary, breakBefore: .timeGap)])
        #expect(names(journal) == ["stop", "noUpdates", "stop"])
    }

    @Test func separateRecordingsSaySo() {
        let second = UUID()
        let journal = DayJournal(move(0...300, from: 0, speed: 1.5, .walking)
            + [item(4_000, 450, .stationary, breakBefore: .start, recording: second)])
        #expect(names(journal) == ["walking", "notRecording", "stop"])
    }

    @Test func emptyDayHasNothingToShow() {
        #expect(DayJournal([]).entries.isEmpty)
        #expect(DaySummary(.empty).totals.isEmpty)
    }
}

struct RecordingStatusTests {
    private let now = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private func status(_ state: TrackingService.State, _ change: (inout RecordingStatus.Input) -> Void = { _ in }) -> RecordingStatus {
        var input = RecordingStatus.Input(state: state)
        change(&input)
        return RecordingStatus(input, now: now)
    }

    @Test func silenceIsNormalAtRestAndAWarningOnTheMove() {
        let saved = now.addingTimeInterval(-3 * 3600)
        let resting = status(.recording) { $0.lastSaved = saved; $0.movement = .stationary; $0.quality = .precise }
        #expect(resting.tone == .good)
        #expect(resting.detail == "Recording · saved 3 h ago")
        let moving = status(.recording) { $0.lastSaved = saved; $0.movement = .automotive; $0.quality = .precise }
        #expect(moving.tone == .attention)
        #expect(moving.title == "No new points")
    }

    @Test func offlineKeepsRecordingAndCountsWhatWaits() {
        let offline = status(.recording) {
            $0.lastSaved = now; $0.movement = .walking; $0.quality = .precise; $0.sync = .offline(waiting: 42)
        }
        #expect(offline.tone == .good)
        #expect(offline.detail == "Offline · 42 points waiting to send")
    }

    @Test func everyPermissionOffersTheNextStep() {
        #expect(status(.permissionRequired) { $0.permission = .notDetermined }.action == .start)
        #expect(status(.permissionRequired) { $0.permission = .whileInUse }.action == .start)
        #expect(status(.permissionRequired) { $0.permission = .whileInUse; $0.askedForAlways = true }.action == .openSettings)
        #expect(status(.permissionRequired) { $0.permission = .denied }.action == .openSettings)
        #expect(status(.recording) { $0.precise = false }.action == .openSettings)
    }
}

@MainActor
struct SavedHistoryTests {
    private final class Pages: PagedHistory {
        var hasNoStore = false
        var results: [Result<CapturePage, any Error>]
        init(_ results: [Result<CapturePage, any Error>]) { self.results = results }

        func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage {
            try results.removeFirst().get()
        }
    }

    private let empty = CapturePage(items: [], encodedPayloadBytes: 0, nextCursor: nil)

    @Test func startsOverWhenTheSnapshotIsInvalidated() async throws {
        let pages = Pages([.failure(CapturePersistenceError.cursorInvalidated), .success(empty)])
        #expect(try await pages.journal(on: .now).entries.isEmpty)
        #expect(pages.results.isEmpty)
    }

    @Test func aClosedStoreIsEmptyOnlyBeforeTheFirstRecording() async throws {
        let first = Pages([.failure(RouteStoreError.storeClosed)])
        first.hasNoStore = true
        #expect(try await first.journal(on: .now).entries.isEmpty)
        let later = Pages([.failure(RouteStoreError.storeClosed)])
        await #expect(throws: RouteStoreError.storeClosed) { try await later.journal(on: .now) }
    }
}

@MainActor
struct PersonTests {
    private let now = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private func person(seen minutes: Double, connected: Double, _ movement: Movement, battery: Int? = nil) -> Person {
        Person(id: UUID(), name: "Rosa", sharing: .on, movement: movement,
               position: .init(point: .init(latitude: 0, longitude: 0), accuracy: 10, seenAt: now.addingTimeInterval(-minutes * 60)),
               batteryPercent: battery, lastConnected: now.addingTimeInterval(-connected * 60))
    }

    private func words(_ person: Person) -> PersonWords {
        PersonWords(person, journal: nil, places: [], roads: RoadNames(known: { _ in "Fulham Road" }), you: nil, now: now)
    }

    @Test func anOldPinNeverReadsAsLive() {
        #expect(person(seen: 1, connected: 1, .walking).isLive(now: now))
        #expect(person(seen: 90, connected: 2, .stationary).isLive(now: now))
        #expect(!person(seen: 18, connected: 2, .walking).isLive(now: now))
        let old = words(person(seen: 18, connected: 18, .unknown, battery: 40))
        #expect(old.title == "Near Fulham Road")
        #expect(old.state.hasPrefix("Last seen at "))
        #expect(old.isOld && !old.isLive)
        // What the battery was then says nothing about now.
        #expect(old.batteryText == "40% then")
    }

    @Test func pausedPeopleHaveNoPlace() {
        let paused = Person(id: UUID(), name: "Theo", sharing: .paused)
        #expect(words(paused).title == "Sharing paused")
        #expect(words(paused).second == "Only Theo can turn it back on.")
        #expect(words(paused).battery == nil)
        #expect(!paused.isLive(now: now))
    }
}

@MainActor
struct ActivityItemTests {
    /// 9:41 AM in London, on the made-up family's day.
    private let morning = Date(timeIntervalSince1970: 1_790_671_260)

    private func day(at hours: Double) async throws -> (SampleFamily, [ActivityItem]) {
        let now = morning.addingTimeInterval(hours * 3600)
        let family = SampleFamily(now: now), group = family.groups[0].id
        let nora = family.people(in: group)[0]
        let journal = try await SampleDay(person: nora.id, now: now).journal(on: now, calendar: nora.calendar)
        return (family, journal.items(for: nora, places: family.places(in: group)))
    }

    @Test func savedPlacesBecomeArrivalsAndDepartures() async throws {
        let (family, items) = try await day(at: 12)
        let roads = RoadNames { family.road(near: $0) }
        #expect(items.map { $0.sentence(roads) } == [
            "Nora took a drive", "Nora stopped near Fulham Road", "Nora took a walk", "Nora arrived at Home", "Nora left Home", "Nora took a walk",
            "Nora stopped near Old Church Street", "Nora took a walk", "Nora arrived at School", "Nora left School", "Nora took a walk",
            "Nora stopped near Albert Bridge Road", "Nora took a walk", "Nora arrived at Home",
        ])
        #expect(items.last?.isOngoing == true)
        let departure = try #require(items.first { if case .left = $0.kind { true } else { false } })
        // The way from there begins the same minute.
        #expect(items.contains { if case .journey = $0.kind { $0.start == departure.start } else { false } })
    }

    @Test func theFeedLeavesOutDeparturesAndTheStartOfTheDay() async throws {
        let (_, items) = try await day(at: 0)
        #expect(items.count == 4)
        #expect(items.cards.count == 4)
        #expect(items.highlights.count == 1)
    }

    @Test func timesShareTheirHalfOfTheDay() {
        let start = morning.addingTimeInterval(-173 * 60)
        #expect(Words.duration(24 * 60) == "24 min")
        #expect(Words.duration(72 * 60) == "1 h 12 min")
        #expect(Words.times(start, start.addingTimeInterval(24 * 60), SampleFamily.zone) == "6:48–7:12\u{A0}AM")
    }
}
