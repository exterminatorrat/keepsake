import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

/// The ground of a whole day, and a finger on it.
@Suite struct DayWholeTests {
    private typealias Day = MadeDay
    private let frame = DayGround.Frame(width: 402, base: 338, rise: 56)
    private let evening = Day.list(Day.busy, now: Day.at(18, 30)), finished = Day.list(Day.busy, now: Day.at(9, day: 30))

    /// Twelve errands by bike within a morning, more than a screen has room for.
    private var crowded: DayList {
        var entries = [Day.visit(Day.at(0), Day.at(7))]
        for index in 0..<12 {
            let start = Day.at(7).addingTimeInterval(Double(index) * 1_200), isOut = index % 2 == 0
            entries.append(Day.way(.cycling, start, start + 360, isOut ? 0 : 900, isOut ? 900 : 0))
            entries.append(Day.visit(start + 360, start + 1_200, isOut ? 900 : 0))
        }
        return Day.list(entries, now: Day.at(11))
    }

    private func follow(_ ground: DayGround, to right: CGFloat) {
        #expect(ground.parts.first?.from == 0 && abs((ground.parts.last?.to ?? 0) - right) < 0.01)
        for (a, b) in zip(ground.parts, ground.parts.dropFirst()) {
            #expect(abs(a.to - b.from) < 0.01 && a.to >= a.from && a.end == b.start && a.leg + 1 == b.leg)
        }
    }

    // MARK: The ground

    @Test func todayEndsAtNowAndAFinishedDayAtTheEdge() {
        let today = DayGround(evening, in: frame), past = DayGround(finished, in: frame)
        follow(today, to: frame.now)
        follow(past, to: frame.width)
        #expect(today.pieces.last?.isCurrent == true && !today.isFinished)
        #expect(past.pieces.allSatisfy { !$0.isCurrent } && past.isFinished && past.end == .here)
        #expect(today.parts.count == 8 && past.parts.count == 8)
        // Six in the morning is at the left edge of both.
        #expect(today.x(of: Day.at(6)) == 0 && past.x(of: Day.at(6)) == 0 )
        #expect(abs((past.x(of: Day.at(0, day: 30)) ?? 0) - frame.width) < 0.01)
    }

    @Test func everyJourneyHasThreeWholeMarks() {
        for list in [evening, finished] {
            let ground = DayGround(list, in: frame)
            for piece in ground.pieces where piece.way != .still && !piece.isMissing { #expect(piece.width >= DayGround.marks(piece.way) - 0.01) }
        }
        #expect([DayLine.Way.walking, .running, .cycling, .driving, .unknown].map(DayGround.marks) == [22, 30, 30, 18, 24])
    }

    @Test func visitsShareWhatIsLeftByTheirLength() {
        let widths = DayGround.shared([200, 2, 100, 1, 100], least: [16, 49, 16, 24, 16], isStop: [true, false, true, false, true])
        #expect(widths[1] == 49 && widths[3] == 24 && abs(widths.reduce(0, +) - 403) < 0.01)
        #expect(abs(widths[0] - 2 * widths[2]) < 0.01 && widths[2] == widths[4])
        // A short one stops giving at its least, and the others give a little more.
        let few = DayGround.shared([380, 10, 10], least: [16, 10, 49], isStop: [true, true, false])
        #expect(few[1] == 10 && few[2] == 49 && abs(few[0] - 341) < 0.01)
        // Without enough room everything still ends at the edge.
        #expect(abs(DayGround.shared([10, 10], least: [16, 49], isStop: [true, false]).reduce(0, +) - 20) < 0.01)
    }

    @Test func missingTimeIsFlatAndSaysSo() throws {
        let ground = DayGround(evening, in: frame), missing = try #require(ground.pieces.first { $0.isMissing })
        #expect(ground.pieces.count(where: \.isMissing) == 1 && missing.legs == 4..<5)
        #expect(Set(missing.points.map(\.y)).count == 1 && missing.from.y == max(ground.pieces[3].to.y, ground.pieces[5].from.y))
        // What came before stands where it was seen, and not where the silence ended.
        #expect(ground.pieces[3].to.y != missing.from.y)
        // It is not a departure, so its hour stands beside the cut.
        #expect(ground.marks.map(\.date) == [Day.at(7, 40), Day.at(12), Day.at(12, 10), Day.at(17)])
        #expect(ground.marks.map(\.isBefore) == [false, false, true, false] && ground.marks[2].middle(30) == missing.from.x - 21)
    }

    @Test func theFarthestPlaceIsTheHighest() {
        let ground = DayGround(evening, in: frame), heights = ground.pieces.flatMap { $0.points.map(\.y) }
        #expect(abs((heights.min() ?? 0) - (frame.base - frame.rise)) < 0.01)
        #expect(abs((heights.max() ?? 0) - frame.base) < 0.01)
    }

    @Test func aCrowdedDayStillHasAPlaceForEveryLeg() {
        let ground = DayGround(crowded, in: frame)
        follow(ground, to: frame.now)
        #expect(ground.parts.map(\.leg) == Array(0..<25))
        #expect(ground.pieces.count < 25 && ground.pieces.count(where: { $0.way == .cycling }) > 3)
        // Each of them is wide enough for a finger.
        #expect(ground.parts.allSatisfy { $0.width >= DayGround.share - 0.01 })
        #expect((0..<25).allSatisfy { ground.piece(of: $0) != nil })
        #expect(ground.pieces.allSatisfy { piece in piece.points.allSatisfy { $0.x >= -0.01 && $0.x <= frame.end + 0.01 } })
    }

    @Test func someoneOnTheWayIsSeenComingFromBehindTheFigure() throws {
        let list = Day.list(Array(Day.busy.prefix(2)), now: Day.at(7, 42)), ground = DayGround(list, figure: .cycling, in: frame)
        let ride = try #require(ground.pieces.last)
        #expect(ride.isCurrent && abs(ride.to.x - (402 - Figure.cycling.inset - DayGround.air)) < 0.01)
        #expect(ride.width >= DayGround.marks(.cycling) - 0.01)
        #expect(abs((ground.parts.last?.to ?? 0) - frame.now) < 0.01)
    }

    @Test func afterTheLastNewsComesPaleGround() {
        let list = Day.list(Day.busy, now: Day.at(20), ending: .lastSeen(Day.at(17, 50)))
        let ground = DayGround(list, in: frame)
        guard case .lastSeen(let ring) = ground.end else { Issue.record("No ring"); return }
        #expect(ring.x <= frame.now - DayGround.gap + 0.01 && ring.x == ground.parts.last?.to)
    }

    @Test func aQuietDayHasNoHours() {
        let list = Day.list([Day.visit(Day.at(0), Day.at(23))], now: Day.at(9, day: 30)), ground = DayGround(list, in: frame)
        #expect(list.isQuiet && ground.marks.isEmpty && ground.pieces.count == 1)
        #expect(abs((ground.x(of: Day.at(12)) ?? 0) - 134) < 0.01)
    }

    @Test func anHourAtTheEdgeIsLeftOut() {
        let list = Day.list([Day.visit(Day.at(0), Day.at(23, 30)), Day.way(.walking, Day.at(23, 30), Day.at(23, 50), 0, 900), Day.visit(Day.at(23, 50), Day.at(0, day: 30), 900)],
                            now: Day.at(9, day: 30))
        let ground = DayGround(list, in: frame)
        #expect(ground.marks.map(\.date) == [Day.at(23, 30)])
        #expect(ground.hours(now: 48, width: { _ in 36 }).count == 1 && ground.hours(now: 48, width: { _ in 80 }).isEmpty)
    }

    @Test func nothingToShowIsFlatGround() {
        let ground = DayGround(Day.list([], now: Day.at(9, day: 30)), in: frame)
        #expect(ground.pieces.isEmpty && ground.parts.isEmpty && ground.isFinished && ground.level == frame.base)
        #expect(ground.leg(at: 100) == nil && ground.date(at: 100) == nil && ground.stand()?.y == frame.base)
    }

    @Test func aLaneIsTrueToTheClock() throws {
        let ground = DayGround(lane: evening, in: frame, from: Day.at(6))
        follow(ground, to: frame.now)
        #expect(ground.parts.count == 8 && ground.pieces.count == 8)
        let noon = try #require(ground.x(of: Day.at(12)))
        #expect(abs(noon - frame.now * 6 / 12.5) < 0.01)
        let back = try #require(ground.date(at: noon + 0.001))
        #expect(abs(back.timeIntervalSince(Day.at(12))) < 1)
    }

    @Test func aLaneShowsTheWayOfSomeoneWhoJustLeft() throws {
        // Seven minutes on the bike are only a few points wide, and the face would hide them.
        let entries = [Day.visit(Day.at(0), Day.at(7)), Day.way(.walking, Day.at(7), Day.at(7, 20), 0, 900), Day.visit(Day.at(7, 20), Day.at(12), 900), Day.way(.cycling, Day.at(12), Day.at(12, 7), 900, 2_000)]
        let ground = DayGround(lane: Day.list(entries, now: Day.at(12, 7)), in: frame, from: Day.at(6)), ride = try #require(ground.pieces.last)
        #expect(ride.isCurrent && ride.way == .cycling && abs(ride.width - DayGround.behindFace) < 0.01 && abs(ride.to.x - frame.now) < 0.01)
        #expect(abs(ground.pieces[2].to.x - ride.from.x) < 0.01 && ground.pieces[2].to.y == ride.from.y)
        // The hours stay where they are in every other lane.
        #expect(abs((ground.x(of: Day.at(10)) ?? 0) - frame.now * 240 / 367) < 0.01)
        #expect(abs((ground.parts.last?.width ?? 0) - frame.now * 7 / 367) < 0.01)
    }

    // MARK: The finger

    @Test func aFingerFindsEveryLeg() {
        for list in [evening, finished, crowded] {
            let ground = DayGround(list, in: frame)
            for part in ground.parts where part.width > 0 { #expect(ground.leg(at: part.middle) == part.leg) }
            #expect(ground.leg(at: -50) == 0 && ground.leg(at: 999) == ground.parts.last?.leg)
        }
    }

    @Test func aFingerOnABorderDoesNotFlicker() throws {
        let ground = DayGround(evening, in: frame), border = try #require(ground.part(of: 2)).from
        #expect(ground.leg(at: border - 1) == 1 && ground.leg(at: border + 1) == 2)
        // Whoever is chosen stays so a little way past the border, on both sides of it.
        #expect(ground.leg(at: border + 5, chosen: 1) == 1 && ground.leg(at: border - 5, chosen: 2) == 2)
        #expect(ground.leg(at: border + 7, chosen: 1) == 2 && ground.leg(at: border - 7, chosen: 2) == 1)
        // A leg that is gone doesn't hold on to anything.
        #expect(ground.leg(at: border + 1, chosen: 99) == 2)
    }

    @Test func everyLegCanBeReachedFromItsNeighbor() {
        for list in [evening, crowded] {
            let ground = DayGround(list, in: frame)
            var chosen = 0, seen: [Int] = [0]
            for x in stride(from: CGFloat(0), through: frame.now, by: 0.5) {
                guard let leg = ground.leg(at: x, chosen: chosen), leg != chosen else { continue }
                chosen = leg
                seen.append(leg)
            }
            #expect(seen == ground.parts.map(\.leg))
        }
    }

    @Test func legsHaveNeighbors() {
        let ground = DayGround(evening, in: frame)
        #expect(ground.leg(1, from: 3) == 4 && ground.leg(-1, from: 3) == 2)
        #expect(ground.leg(-1, from: 0) == nil && ground.leg(1, from: 7) == nil && ground.leg(1, from: 99) == nil)
        #expect(evening.row(-1, from: evening.rows[4].id)?.leg == 2)
        #expect(evening.row(at: ground.parts[3].middle, on: ground)?.movement == .walking)
    }

    @Test func aTapFindsWhatIsNarrow() throws {
        let ground = DayGround(evening, in: frame), walk = try #require(ground.part(of: 3)), work = try #require(ground.part(of: 2))
        #expect(walk.width < DayGround.touch && work.width > 2 * DayGround.touch)
        #expect(ground.tapped(at: walk.middle) == 3 && ground.tapped(at: walk.middle - 15) == 3 && ground.tapped(at: walk.middle - 17) == 2)
        #expect(ground.tapped(at: work.middle) == 2)
        #expect(DayGround(Day.list([], now: Day.at(9, day: 30)), in: frame).tapped(at: 10) == nil)
    }

    @Test func theFigureStandsOnTheGround() throws {
        let ground = DayGround(evening, in: frame), past = DayGround(finished, in: frame)
        #expect(ground.stand() == CGPoint(x: frame.now, y: ground.level))
        #expect(ground.stand(on: 7) == ground.stand())
        let work = try #require(ground.part(of: 2))
        #expect(ground.stand(on: 2) == CGPoint(x: work.middle, y: ground.pieces[2].from.y))
        // Beside the top of a slope and not on it.
        let ride = try #require(ground.part(of: 1)), feet = try #require(ground.stand(on: 1, width: 20))
        #expect(feet.y == ground.pieces[1].to.y && feet.x == (ride.to + ride.middle) / 2)
        #expect(ground.stand(on: 4) == nil)
        #expect(past.stand()?.x == frame.now)
        for width in [CGFloat(28.8), 94.4] {
            #expect((0..<8).compactMap { past.stand(on: $0, width: width)?.x }.allSatisfy { $0 - width / 2 >= 9.9 && $0 + width / 2 <= frame.width - 15.9 })
        }
    }

    @Test func nobodyStandsOnTheLastSlope() {
        let list = Day.list([Day.visit(Day.at(0), Day.at(19)), Day.way(.walking, Day.at(19), Day.at(22), 0, 900), Day.visit(Day.at(22), Day.at(0, day: 30), 900)], now: Day.at(9, day: 30))
        let ground = DayGround(list, in: frame), last = ground.parts[2]
        #expect(last.from > 340 && ground.stand()?.x == last.from + 18)
    }
}
