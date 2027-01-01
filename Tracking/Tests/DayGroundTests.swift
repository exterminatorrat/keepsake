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

    /// The same day as it was recorded, with places as far north as the legs say.
    private func ground(_ line: DayLine, now: Date, ending: DayLine.Ending = .now, figure: Figure = .walking) -> DayGround {
        let entries = line.legs.map { leg in
            leg.way == .still ? MadeDay.visit(leg.start, leg.end, leg.meters[0])
                : MadeDay.way(leg.way == .walking ? .walking : leg.way == .driving ? .automotive : .cycling, leg.start, leg.end, leg.meters[0], leg.meters[leg.meters.count - 1])
        }
        return DayGround(MadeDay.list(entries, now: now, ending: ending), figure: figure, in: frame)
    }

    @Test func theDayStandsWhereTheDesignPutsIt() {
        let ground = ground(nora, now: at(9, 41))
        #expect(ground.marks.map { $0.x.rounded() } == [54, 161, 292])
        #expect(ground.pieces.last?.isCurrent == true)
        // The line stops behind the figure, never under it.
        #expect(ground.pieces.last!.points.last!.x == 402 - Figure.walking.inset - DayGround.air)
    }

    /// The days on the boards. What someone did until when, and where each piece begins and ends.
    private struct Board: CustomTestStringConvertible {
        let name: String
        let now: Date
        let legs: [(Movement?, Int, Int, Double)]
        let edges: [Double]
        var testDescription: String { name }
    }

    nonisolated private static let boards = [
        Board(name: "A day until now", now: MadeDay.at(17, 24), legs: [
            (.stationary, 5, 46, 0), (.running, 6, 10, 0), (.stationary, 6, 48, 1_295), (.walking, 7, 12, 0), (.stationary, 9, 50, 0), (.walking, 10, 8, 0),
            (.stationary, 11, 20, 993), (.automotive, 11, 30, 0), (.stationary, 15, 46, 2_813), (.automotive, 16, 10, 0), (.stationary, 17, 24, 887),
        ], edges: [0, 17.5, 47.5, 63.5, 85.5, 145.4, 167.4, 194.8, 212.8, 309.9, 327.9, 356]),
        Board(name: "A busy day that is over", now: MadeDay.at(17, 24, day: 30), legs: [
            (.stationary, 7, 35, 0), (.walking, 7, 47, 0), (.stationary, 8, 5, 646), (.automotive, 8, 22, 0), (.stationary, 12, 10, 2_813), (.walking, 12, 28, 0),
            (.stationary, 13, 5, 1_930), (.walking, 13, 23, 0), (.stationary, 16, 5, 2_813), (.automotive, 16, 17, 0), (.stationary, 16, 50, 993), (.walking, 17, 8, 0),
            (.stationary, 18, 20, 0), (.running, 18, 44, 0), (.stationary, 18, 55, 1_295), (.walking, 19, 19, 0), (.stationary, 24, 0, 0),
        ], edges: [0, 18.1, 40.1, 56.1, 74.1, 117.6, 139.6, 155.6, 177.6, 208.4, 226.4, 242.4, 264.4, 280.4, 310.4, 326.4, 348.4, 402]),
        Board(name: "Missing time", now: MadeDay.at(17, 24, day: 30), legs: [
            (.stationary, 8, 20, 0), (.walking, 8, 38, 0), (.stationary, 9, 10, 993), (.automotive, 9, 20, 0), (.stationary, 13, 10, 2_813), (nil, 13, 52, 0),
            (.stationary, 15, 30, 1_295), (.walking, 16, 0, 0), (.stationary, 24, 0, 0),
        ], edges: [0, 44.3, 66.3, 82.3, 100.3, 173.1, 197.1, 228.1, 250.1, 402]),
        Board(name: "Another city", now: MadeDay.at(17, 24, day: 30), legs: [
            (.stationary, 8, 5, 0), (.cycling, 8, 19, 0), (.stationary, 12, 40, 2_208), (.walking, 12, 58, 0), (.stationary, 15, 18, 2_813), (.automotive, 15, 30, 0),
            (.stationary, 24, 0, 3_762),
        ], edges: [0, 40.1, 70.1, 153.7, 175.7, 220.6, 238.6, 402]),
    ]

    @Test(arguments: boards) private func everyPieceIsAsWideAsOnItsBoard(_ board: Board) {
        var entries: [DayJournal.Entry] = [], start = MadeDay.at(0)
        for (index, leg) in board.legs.enumerated() {
            let end = MadeDay.at(leg.1, leg.2)
            func away(_ index: Int) -> Double { board.legs.indices.contains(index) ? board.legs[index].3 : 0 }
            switch leg.0 {
            case nil: entries.append(MadeDay.gap(start, end))
            case .stationary: entries.append(MadeDay.visit(start, end, leg.3))
            case let movement?: entries.append(MadeDay.way(movement, start, end, away(index - 1), away(index + 1)))
            }
            start = end
        }
        let ground = DayGround(MadeDay.list(entries, now: board.now), in: frame)
        let edges = [ground.parts[0].from] + ground.parts.map(\.to)
        #expect(edges.count == board.edges.count)
        #expect(zip(edges, board.edges).allSatisfy { abs(Double($0) - $1) <= 0.5 }, "\(edges)")
        // The line and the light under it are where the widths say.
        for (piece, part) in zip(ground.pieces, ground.parts) where !piece.isCurrent { #expect(abs(piece.from.x - part.from) < 0.01 && abs(piece.to.x - part.to) < 0.01) }
    }

    @Test func placesAreAsHighAsOnTheBoard() {
        let board = Self.boards[0]
        var entries: [DayJournal.Entry] = [], start = MadeDay.at(0)
        for leg in board.legs {
            let end = MadeDay.at(leg.1, leg.2)
            entries.append(leg.0 == .stationary ? MadeDay.visit(start, end, leg.3) : MadeDay.way(leg.0 ?? .unknown, start, end, 0, 0))
            start = end
        }
        let ground = DayGround(MadeDay.list(entries, now: board.now), in: frame)
        let heights = ground.pieces.filter { $0.way == .still }.map { Double($0.from.y) }
        #expect(zip(heights, [222, 194.9, 222, 198.2, 182, 199.5]).allSatisfy { abs($0 - $1) < 0.1 }, "\(heights)")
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
        #expect(ring.x.rounded() == 284 && ring.x == frame.now - DayGround.gap)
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
        #expect(DayGround.holds(wide, name: 56) && DayGround.holds(wide, name: 114))
        #expect(!DayGround.holds(narrow, name: 56) && !DayGround.holds(wide, name: 115))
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
