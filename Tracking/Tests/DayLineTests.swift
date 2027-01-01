import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

@Suite struct DayLineTests {
    private let start = Date(timeIntervalSince1970: 1_790_640_000)
    private let size = CGSize(width: 400, height: 40)

    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func leg(_ way: DayLine.Way, _ from: Double, _ to: Double, _ meters: [Double]) -> DayLine.Leg {
        .init(way: way, start: at(from), end: at(to), meters: meters, place: way == .still ? .init(latitude: 0, longitude: 0) : nil)
    }

    /// Two hours at home, twenty minutes by car to a place a kilometer away.
    private var outAndStay: DayLine {
        DayLine(legs: [leg(.still, 0, 120, [0, 0]), leg(.driving, 120, 140, [0, 1000]), leg(.still, 140, 180, [1000, 1000])])
    }

    @Test func timeIsEvenAndHeightIsDistance() {
        let drawing = outAndStay.drawing(in: size, from: start, now: at(200))
        #expect(drawing.strokes.map(\.way) == [.still, .driving, .still])
        #expect(drawing.strokes[0].points == [CGPoint(x: 0, y: 40), CGPoint(x: 240, y: 40)])
        #expect(drawing.strokes[1].points == [CGPoint(x: 240, y: 40), CGPoint(x: 280, y: 0)])
        // Still there, so the line goes on to now.
        #expect(drawing.end == CGPoint(x: 400, y: 0))
        #expect(!drawing.isOpen)
        #expect(drawing.stops.map(\.width) == [240, 120])
    }

    @Test func onlyTheLegUnderWayGetsRoom() throws {
        let day = DayLine(legs: [leg(.still, 0, 100, [0, 0]), leg(.walking, 100, 101, [0, 500]), leg(.still, 101, 198, [500, 500]),
                                 leg(.walking, 198, 200, [500, 800])])
        let drawing = day.drawing(in: size, from: start, now: at(200), currentMinimum: 44)
        let widths = drawing.strokes.map { $0.points.last!.x - $0.points[0].x }
        #expect(abs(widths[3] - 44) < 0.001)
        #expect(abs(widths.reduce(0, +) - 400) < 0.001)
        // Everything before shrinks alike. The short walk isn't widened.
        #expect(abs(widths[0] / widths[1] - 100) < 0.001)
        #expect(widths[1] < 2)
        #expect(drawing.strokes.map(\.isCurrent) == [false, false, false, true])
        #expect(try #require(drawing.end).x == 400)
    }

    @Test func aLongLegUnderWayKeepsItsTrueWidth() {
        let day = DayLine(legs: [leg(.still, 0, 100, [0, 0]), leg(.walking, 100, 200, [0, 800])])
        let drawing = day.drawing(in: size, from: start, now: at(200), currentMinimum: 44)
        #expect(drawing.strokes[1].points[0].x == 200)
    }

    @Test func someoneWhoIsStillNeverGetsExtraRoom() {
        let drawing = outAndStay.drawing(in: size, from: start, now: at(142), currentMinimum: 44)
        #expect(drawing.strokes[2].points[1].x - drawing.strokes[2].points[0].x < 6)
    }

    @Test func lastSeenEndsInARingAndFineDots() {
        let drawing = outAndStay.drawing(in: size, from: start, now: at(200), ending: .lastSeen(at(180)))
        #expect(drawing.isOpen)
        #expect(drawing.end == CGPoint(x: 360, y: 0))
        #expect(drawing.strokes.last == .init(way: .unknown, points: [CGPoint(x: 360, y: 0), CGPoint(x: 400, y: 0)]))
    }

    @Test func pausedStopsThereAndSaysNothingMore() {
        let drawing = outAndStay.drawing(in: size, from: start, now: at(200), ending: .paused(at(130)))
        #expect(drawing.strokes.map(\.way) == [.still, .driving])
        #expect(drawing.end?.x == 260)
        #expect(drawing.isPaused && !drawing.isOpen)
    }

    @Test func aShortStrollStaysNearlyFlat() {
        let day = DayLine(legs: [leg(.still, 0, 50, [0, 0]), leg(.walking, 50, 100, [0, 100])])
        #expect(day.drawing(in: size, from: start, now: at(100)).end?.y == 30)
    }

    @Test func nothingKnownDrawsNothing() {
        #expect(DayLine(.empty).drawing(in: size, from: start, now: at(10)) == .init())
        #expect(outAndStay.drawing(in: .zero, from: start, now: at(10)) == .init())
        #expect(outAndStay.drawing(in: size, from: start, now: start) == .init())
    }

    @Test func theHoursStartBeforeAnyoneLeaves() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.startOfDay(for: start)
        let now = midnight.addingTimeInterval(9.7 * 3600)
        func line(_ hour: Double) -> DayLine {
            DayLine(legs: [.init(way: .walking, start: midnight.addingTimeInterval(hour * 3600), end: now, meters: [0, 10], place: nil)])
        }
        let early = DayHours([line(8), line(7.5)], now: now, width: 300, calendar: calendar)
        // At least three hours, from a full hour on.
        #expect(early.start == midnight.addingTimeInterval(6 * 3600))
        #expect(early.marks.first?.x == 0)
        #expect(early.marks.allSatisfy { $0.x < 251 })
        let long = DayHours([line(0.2)], now: now, width: 300, calendar: calendar)
        #expect(long.start == midnight)
        #expect(long.marks.count <= 4)
    }

    /// The made-up morning, from stored points to a line.
    @MainActor @Test func aRealDayComesBackToWhereItBegan() async throws {
        let morning = Date(timeIntervalSince1970: 1_790_671_260)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = SampleFamily.zone
        let journal = try await SampleDay(person: SampleFamily.leon, now: morning, isBusy: true).journal(on: morning, calendar: calendar)
        let line = DayLine(journal)
        #expect(line.legs.map(\.way) == [.still, .walking, .still, .walking, .still])
        #expect(line.legs[0].meters[0] < 1)
        #expect(line.legs[2].meters[0] > 300)
        #expect(line.legs[4].meters[0] < 20)
        // Each leg begins where the last one ended.
        for (a, b) in zip(line.legs, line.legs.dropFirst()) { #expect(abs(a.meters.last! - b.meters[0]) < 20) }
    }
}
