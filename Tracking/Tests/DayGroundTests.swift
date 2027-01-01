import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

@MainActor
struct DayGroundTests {
    private let frame = DayGround.Frame(width: 402, base: 222, rise: 40)
    private let here = DayJournal.Point(latitude: 51.5, longitude: -0.17)
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 29, hour: hour, minute: minute))!
    }

    private func still(_ start: Date, _ end: Date, _ meters: Double = 0) -> DayLine.Leg { .init(way: .still, start: start, end: end, meters: [meters], place: here) }
    private func way(_ way: DayLine.Way, _ start: Date, _ end: Date, _ meters: [Double]) -> DayLine.Leg { .init(way: way, start: start, end: end, meters: meters, place: nil) }

    private var nora: DayLine {
        DayLine(legs: [
            still(at(0, 0), at(6, 40)), way(.cycling, at(6, 40), at(6, 58), [0, 2_600]), still(at(6, 58), at(7, 55), 2_600),
            way(.driving, at(7, 55), at(8, 10), [2_600, 1_000]), still(at(8, 10), at(9, 29), 1_000), way(.walking, at(9, 29), at(9, 41), [1_000, 1_900]),
        ])
    }

    private func ground(_ line: DayLine, now: Date, ending: DayLine.Ending = .now, figure: Figure = .walking) -> DayGround {
        DayGround(line, now: now, ending: ending, figure: figure, in: frame, calendar: calendar)
    }

    @Test func theDayStandsWhereTheDesignPutsIt() {
        let ground = ground(nora, now: at(9, 41))
        #expect(ground.marks.map { $0.x.rounded() } == [64, 185, 292])
        #expect(ground.pieces.last?.isCurrent == true)
        // The line stops behind the figure, never under it.
        #expect(ground.pieces.last!.points.last!.x == 402 - Figure.walking.inset - DayGround.air)
    }

    @Test func widthsFillTheGroundAndKeepTheirLeast() {
        let widths = DayGround.widths([300, 2, 40, 14], least: [16, 14, 16, 96], isStop: [true, false, true, false])
        #expect(abs(widths.reduce(0, +) - 356) < 0.01)
        #expect(widths[1] >= 14 && widths[3] >= 96)
        // The nearest earlier stop gives way first, and only then the one before it.
        #expect(widths[2] == 16)
        #expect(widths[0] < 300)
    }

    @Test func anyDayFitsFromEdgeToEdge() {
        var legs: [DayLine.Leg] = [still(at(0, 0), at(7, 0))], start = at(7, 0)
        for index in 0..<24 {
            legs.append(way(index % 3 == 0 ? .driving : .walking, start, start + 240, [0, 900]))
            legs.append(still(start + 240, start + 1_500, 900))
            start += 1_500
        }
        let ground = ground(DayLine(legs: legs), now: start, figure: .standing)
        #expect(ground.pieces.allSatisfy { piece in piece.points.allSatisfy { $0.x >= -0.01 && $0.x <= frame.end + 0.01 } })
        #expect(ground.pieces.count < legs.count)
        #expect(zip(ground.marks, ground.marks.dropFirst()).allSatisfy { $0.x <= $1.x })
    }

    @Test func fartherIsHigherButNeverOutOfTheScene() {
        let ground = ground(nora, now: at(9, 41)), heights = ground.pieces.flatMap { $0.points.map(\.y) }
        #expect(heights.min() == frame.base - frame.rise)
        #expect(heights.max() == frame.base)
        // A quarter of the way out is half as high.
        let near = self.ground(DayLine(legs: [still(at(0, 0), at(7, 0)), way(.walking, at(7, 0), at(7, 20), [0, 500]), still(at(7, 20), at(8, 0), 500),
                                             way(.driving, at(8, 0), at(8, 30), [500, 2_000]), still(at(8, 30), at(9, 41), 2_000)]), now: at(9, 41), figure: .standing)
        #expect(abs(near.pieces[2].points[0].y - (frame.base - frame.rise / 2)) < 0.01)
    }

    @Test func afterTheLastNewsNothingIsDrawn() {
        let line = DayLine(legs: [still(at(0, 0), at(7, 42)), way(.driving, at(7, 42), at(8, 7), [0, 3_900]), still(at(8, 7), at(9, 23), 3_900)])
        let ground = ground(line, now: at(9, 41), ending: .lastSeen(at(9, 23)), figure: .standing)
        guard case .lastSeen(let ring) = ground.end else { Issue.record("No ring"); return }
        #expect(ring.x.rounded() == 284)
        #expect(ground.pieces.flatMap(\.points).allSatisfy { $0.x <= ring.x + 0.01 })
    }

    @Test func aPauseCutsTheGround() {
        let line = DayLine(legs: [still(at(0, 0), at(6, 45)), way(.cycling, at(6, 45), at(7, 11), [0, 4_200]), still(at(7, 11), at(8, 30), 4_200)])
        guard case .paused(let cut) = ground(line, now: at(9, 41), ending: .paused(at(8, 30)), figure: .standing).end else { Issue.record("No cut"); return }
        #expect(abs(cut.x - 241.6) < 1)
        // Nobody's day is needed to say that they paused.
        guard case .paused(let bare) = ground(DayLine(legs: []), now: at(9, 41), ending: .paused(at(8, 30)), figure: .standing).end else { Issue.record("No cut"); return }
        #expect(bare.x > 0 && bare.x < frame.now)
    }

    @Test func aLabelThatDoesNotFitIsLeftOut() {
        let wide = DayGround.Stop(place: here, from: CGPoint(x: 100, y: 200), width: 120), narrow = DayGround.Stop(place: here, from: CGPoint(x: 100, y: 200), width: 16)
        #expect(DayGround.holds(wide, name: 56))
        #expect(!DayGround.holds(narrow, name: 56))
    }

    @Test func aFingerDecidesWhoIsNext() {
        #expect(PageTurn.step(-90, 0) == 1)
        #expect(PageTurn.step(90, 0) == -1)
        #expect(PageTurn.step(-60, -100) == 0)
        #expect(PageTurn.step(-30, -900) == 1)
        // A finger that turned around wants to stay.
        #expect(PageTurn.step(-150, 700) == 0)
    }

    @Test func theRowOfPeopleEndsAtBothEnds() {
        let people = ["A", "B"].map { Person(id: UUID(), name: $0, sharing: .on) }, turn = PageTurn()
        turn.open(people[0].id, in: people)
        turn.carry(-201, from: 0, width: 402)
        #expect(turn.at == 0.5)
        turn.carry(201, from: 0, width: 402)
        #expect(abs(turn.at + 1 / 6) < 0.001)
    }

    @Test @MainActor func oneNameIsSaidOnceForTwoStopsInARow() {
        #expect(PersonDetail.once(["Chelsea", "Chelsea", "Home"], widths: [40, 90, 30]) == [nil, "Chelsea", "Home"])
        #expect(PersonDetail.once(["Home", "Park", "Home"], widths: [40, 40, 40]) == ["Home", "Park", "Home"])
        #expect(PersonDetail.once([nil, nil], widths: [40, 40]) == [nil, nil])
    }
}
