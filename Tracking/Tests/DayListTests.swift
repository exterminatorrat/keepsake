import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

/// Days written by hand, in London on Tuesday 29 September 2026.
enum MadeDay {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    static let home = DayJournal.Point(latitude: 51.5, longitude: -0.17)

    static func at(_ hour: Int, _ minute: Int = 0, day: Int = 29) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    /// A place this far north of home.
    static func out(_ meters: Double) -> DayJournal.Point { .init(latitude: home.latitude + meters / 111_195, longitude: home.longitude) }

    static func visit(_ start: Date, _ end: Date, _ meters: Double = 0) -> DayJournal.Entry {
        .init(id: 0, start: start, end: end, kind: .stop(.init(number: 0, point: out(meters), isLast: false)))
    }

    static func way(_ movement: Movement, _ start: Date, _ end: Date, _ from: Double, _ to: Double) -> DayJournal.Entry {
        .init(id: 0, start: start, end: end, kind: .journey(.init(movement: movement, meters: abs(to - from), lines: [[out(from), out((from + to) / 2), out(to)]])))
    }

    static func gap(_ start: Date, _ end: Date, _ reason: DayJournal.GapReason = .signalLost) -> DayJournal.Entry {
        .init(id: 0, start: start, end: end, kind: .gap(reason))
    }

    static func list(_ entries: [DayJournal.Entry], now: Date, ending: DayLine.Ending = .now, after previous: DayList? = nil) -> DayList {
        DayList(DayJournal(entries: entries, lastSample: nil), on: DaySpan(at(12), now: now, calendar: calendar), ending: ending, after: previous) {
            $0.meters(to: home) < 50 ? PlaceWords(title: "Home", area: "Home") : PlaceWords(title: "12 Old Street", second: "EC1V London", area: "Shoreditch")
        }
    }

    /// Home, by bike to work, a walk at noon, and then no news for a while.
    static let busy = [
        visit(at(0), at(7, 40)), way(.cycling, at(7, 40), at(8), 0, 5_000), visit(at(8), at(12), 5_000), way(.walking, at(12), at(12, 10), 5_000, 5_600),
        gap(at(12, 10), at(13)), visit(at(13), at(17), 5_000), way(.cycling, at(17), at(17, 20), 5_000, 0), visit(at(17, 20), at(18), 0),
    ]
}

@Suite struct DayListTests {
    private typealias Day = MadeDay

    @Test func theNewestIsFirstAndEveryRowHasItsLeg() {
        let list = Day.list(Day.busy, now: Day.at(18, 30))
        #expect(list.rows.map(\.sort) == [.visit, .journey, .visit, .missing, .journey, .visit, .journey, .visit])
        #expect(list.rows.map(\.leg) == [7, 6, 5, 4, 3, 2, 1, 0])
        #expect(list.line.legs.count == 8 && list.journal.entries.count == 8)
        #expect(Set(list.rows.map(\.id)).count == 8)
        #expect(list.rows.allSatisfy { list.row(leg: $0.leg)?.id == $0.id && list.row($0.id) == $0 })
        #expect(list.rows[0].title == "Home" && list.rows[1].title == "Cycling" && list.rows[2].place?.second == "EC1V London")
        #expect(list.rows[1].distance == Words.trip(5_000) && list.rows[1].length == "20 min" && list.rows[1].lines.count == 1)
        #expect(list.journal.stops.map(\.number) == [1, 2, 3, 4] && list.journal.stops.map(\.isLast) == [false, false, false, true])
    }

    @Test func whatGoesOnHasNoEnd() {
        let now = Day.at(18, 30), list = Day.list(Day.busy, now: now), zone = Day.calendar.timeZone
        let newest = list.rows[0], oldest = list.rows[7]
        #expect(newest.times == .since && newest.isCurrent && newest.end == now && newest.length == "1 h 10 min")
        #expect(newest.time == "Since \(Words.recent(Day.at(17, 20), now: now, zone))")
        #expect(oldest.times == .until && oldest.clock == nil && oldest.time == "Until \(Words.recent(Day.at(7, 40), now: now, zone))")
        #expect(list.rows[1].times == .between && !list.rows[1].isCurrent)
        #expect(list.isLive && !list.isQuiet)
    }

    @Test func oneWordForADayAtOnePlace() {
        let today = Day.list([Day.visit(Day.at(0), Day.at(9))], now: Day.at(9, 2))
        #expect(today.rows.map(\.time) == ["All day"] && today.isQuiet)
        // After the last news nobody can say that.
        let silent = Day.list([Day.visit(Day.at(0), Day.at(9))], now: Day.at(12), ending: .lastSeen(Day.at(9)))
        #expect(silent.rows[0].time.hasPrefix("Last seen ") && silent.rows[0].end == Day.at(9) && !silent.rows[0].isCurrent)
    }

    @Test func aPauseEndsWhatIsKnown() {
        let list = Day.list(Day.busy, now: Day.at(20), ending: .paused(Day.at(17, 50)))
        #expect(list.rows[0].end == Day.at(17, 50) && list.rows[0].time.contains(", paused ") && !list.isLive)
    }

    @Test func aJourneyGoesOnOnlyWhileItIsSeen() {
        let entries = Array(Day.busy.prefix(2))
        let live = Day.list(entries, now: Day.at(8, 1))
        #expect(live.rows[0].isCurrent && live.rows[0].times == .since && live.rows[0].end == Day.at(8, 1))
        let silent = Day.list(entries, now: Day.at(9), ending: .lastSeen(Day.at(8)))
        #expect(silent.rows[0].times == .between && silent.rows[0].end == Day.at(8))
    }

    @Test func aFinishedDayRunsToMidnight() {
        let list = Day.list(Day.busy, now: Day.at(9, day: 30), ending: .paused(Day.at(8, day: 30)))
        #expect(list.span.isFinished && !list.isLive && list.ending == .now)
        #expect(list.rows[0].end == Day.at(0, day: 30) && list.rows[0].times == .since && !list.rows[0].isCurrent)
        // Someone who was still on the way isn't said to have gone on until midnight.
        let away = Day.list(Array(Day.busy.prefix(7)), now: Day.at(9, day: 30))
        #expect(away.rows[0].sort == .missing && away.rows[0].start == Day.at(17, 20) && away.rows[0].end == Day.at(0, day: 30))
        #expect(away.rows[1].end == Day.at(17, 20))
    }

    @Test func shortSilencesAreNotRows() throws {
        let list = Day.list([
            Day.visit(Day.at(0), Day.at(8)), Day.gap(Day.at(8), Day.at(8, 3)), Day.visit(Day.at(8, 3), Day.at(9), 30),
            Day.way(.walking, Day.at(9), Day.at(9, 10), 0, 800), Day.gap(Day.at(9, 10), Day.at(9, 11)), Day.way(.walking, Day.at(9, 11), Day.at(9, 20), 850, 1_500),
            Day.visit(Day.at(9, 20), Day.at(10), 1_500),
        ], now: Day.at(10))
        #expect(list.rows.map(\.sort) == [.visit, .journey, .visit])
        #expect(list.rows[2].start == Day.at(0) && list.rows[2].end == Day.at(9))
        let meters = try #require(list.rows[1].meters)
        #expect(abs(meters - 1_450) < 1)
        // One journey, but no line across what nobody saw.
        #expect(list.rows[1].lines.count == 2)
    }

    @Test func silencesInARowCountTogether() {
        let list = Day.list([Day.visit(Day.at(0), Day.at(8)), Day.gap(Day.at(8), Day.at(8, 3)), Day.gap(Day.at(8, 3), Day.at(8, 6), .notRecording),
                             Day.visit(Day.at(8, 6), Day.at(9))], now: Day.at(9))
        #expect(list.rows.map(\.sort) == [.visit, .missing, .visit])
        #expect(list.rows[1].title == "No location" && list.rows[1].length == "6 min" && list.rows[1].lines.isEmpty && list.rows[1].distance == nil)
    }

    @Test func twoPlacesAcrossAShortSilenceStayTwo() {
        let list = Day.list([Day.visit(Day.at(0), Day.at(8)), Day.gap(Day.at(8), Day.at(8, 3)), Day.visit(Day.at(8, 3), Day.at(9), 900)], now: Day.at(9))
        #expect(list.rows.map(\.sort) == [.visit, .visit])
    }

    @Test func aJourneyAfterASilenceBeginsWhereItWasSeen() {
        let list = Day.list([Day.visit(Day.at(0), Day.at(8)), Day.gap(Day.at(8), Day.at(10)), Day.way(.walking, Day.at(10), Day.at(10, 20), 3_000, 2_000)], now: Day.at(10, 20))
        #expect(abs(list.line.legs[2].meters[0] - 3_000) < 30)
    }

    @Test func rowsKeepTheirIdsWhileTheDayGrows() {
        let morning = Day.list(Array(Day.busy.prefix(3)), now: Day.at(9))
        // A late point moves the start of the ride, and the day goes on.
        var later = Day.busy
        later[0] = Day.visit(Day.at(0), Day.at(7, 38))
        later[1] = Day.way(.cycling, Day.at(7, 38), Day.at(8), 0, 5_000)
        let evening = Day.list(later, now: Day.at(18, 30), after: morning)
        #expect(morning.rows.map(\.id) == evening.rows.suffix(3).map(\.id))
        #expect(Set(evening.rows.map(\.id)).count == 8)
        // Another day has nothing to do with it.
        let fresh = Day.list(later, now: Day.at(18, 30))
        #expect(fresh.rows[6].id != morning.rows[1].id)
    }

    @Test func aDayWithoutAPlaceIsEmpty() {
        #expect(Day.list([], now: Day.at(9)).isEmpty)
        #expect(Day.list([Day.gap(Day.at(0), Day.at(8))], now: Day.at(9)).isEmpty)
        #expect(!Day.list([], now: Day.at(9)).isLive)
    }

    @Test func aMinuteBelongsToARow() {
        let list = Day.list(Day.busy, now: Day.at(18, 30))
        #expect(list.row(at: Day.at(12, 5))?.movement == .walking)
        #expect(list.row(at: Day.at(23))?.leg == 7 && list.row(at: Day.at(3))?.leg == 0)
        let walk = list.rows[4]
        #expect(list.later(than: walk.id)?.sort == .missing && list.earlier(than: walk.id)?.sort == .visit)
        #expect(list.later(than: list.rows[0].id) == nil && list.earlier(than: list.rows[7].id) == nil)
    }

    @Test func aDayIsNotAlways24Hours() {
        let autumn = DaySpan(Date(timeIntervalSince1970: 1_792_929_600), now: .distantFuture, calendar: Day.calendar)
        #expect(autumn.end.timeIntervalSince(autumn.start) == 25 * 3600 && autumn.limit == autumn.end)
    }
}
