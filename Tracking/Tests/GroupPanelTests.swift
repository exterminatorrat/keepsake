import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

@Suite struct GroupPlanTests {
    /// The numbers of the boards, counted from the panel's upper edge.
    @Test func sixPeopleStandWhereTheyWereDrawn() {
        let plan = GroupPlan(width: 402, count: 6)
        #expect((0..<6).map { plan.row($0, .middle) } == [58, 126, 194, 262, 330, 398])
        #expect((0..<6).map { plan.row($0, .full) } == [80, 168, 256, 344, 432, 520])
        // With the row for someone new it ends above the tabs.
        #expect(plan.row(6, .full) + 60 == 668)
        #expect(plan.textWidth == 306)
        #expect(plan.face(0, .low) == CGPoint(x: 16, y: 68))
        #expect(plan.face(0, .middle) == CGPoint(x: 16, y: 68))
        #expect(plan.face(0, .full) == CGPoint(x: 16, y: 88))
        #expect(plan.words(0, .middle) == 71)
        #expect(plan.words(0, .full) == 91)
        // The line of the day stands 74 below the top of its row, and is 12 high.
        #expect(plan.day(0) + 12 == 154)
        #expect(abs(plan.stripPitch - 73.4) < 0.01)
    }

    @Test func twoPeopleShareTheWidth() {
        let plan = GroupPlan(width: 402, count: 2)
        #expect(plan.isPair)
        #expect(plan.face(1, .low) == CGPoint(x: 209, y: 84))
        #expect(plan.name(0, .low, width: 44) == CGPoint(x: 86, y: 91))
        #expect(plan.nameScale(44) == 1)
    }

    @Test func fiveFacesReachFromEdgeToEdge() {
        let plan = GroupPlan(width: 402, count: 5)
        #expect(plan.face(4, .low).x + GroupPlan.stripFace == 386)
        #expect(plan.stripWidth == 402)
    }

    @Test func aNameStaysUnderItsFace() {
        let plan = GroupPlan(width: 402, count: 5), width: CGFloat = 60
        let left = plan.name(2, .low, width: width).x
        #expect(abs(left + width * plan.nameScale(width) / 2 - (plan.face(2, .low).x + 28)) < 0.001)
        // A long one gets smaller before it reaches the next.
        #expect(plan.nameScale(100) * 100 <= plan.stripPitch - 4 + 0.001)
    }

    @Test func aLongPlaceMovesEveryoneBelowIt() {
        let plan = GroupPlan(width: 402, count: 3, long: [1])
        #expect((0..<4).map { plan.row($0, .middle) } == [58, 126, 214, 282])
        #expect(plan.day(1) - plan.row(1, .full) == 82)
    }

    @Test func largeTextTakesTheWholeWidth() {
        let plan = GroupPlan(width: 402, scale: 1.3, count: 3, isStacked: true)
        #expect(plan.row(0, .middle) == 56)
        #expect(abs(plan.row(1, .middle) - plan.row(0, .middle) - 100) < 0.001)
    }

    @Test func thePanelIsHalfwayBetweenItsHeights() {
        let heights = Panel.Heights(low: 611, middle: 432, full: 118)
        #expect(PanelPhase(top: 700, heights: heights).value == 0)
        #expect(PanelPhase(top: 432, heights: heights).value == 1)
        #expect(PanelPhase(top: 275, heights: heights).value == 1.5)
        #expect(PanelPhase(top: 90, heights: heights).value == 2)
        #expect(PanelFade.strip.opacity(PanelPhase(top: 521.5, heights: heights)) == 0)
        #expect(PanelFade.list.opacity(PanelPhase(top: 521.5, heights: heights)) == 0)
        #expect(PanelFade.day.opacity(PanelPhase(top: 275, heights: heights)) == 0)
    }
}

@Suite @MainActor struct PersonFactTests {
    private let now = Date(timeIntervalSince1970: 1_790_671_260)
    private let here = DayJournal.Point(latitude: 51.4872, longitude: -0.1697)

    private func person(_ name: String, movement: Movement = .stationary, sharing: Person.Sharing = .on, battery: Int? = 80, seen minutes: Double = 1, isYou: Bool = false) -> Person {
        let seen = now.addingTimeInterval(-minutes * 60)
        return Person(id: UUID(), name: name, isYou: isYou, sharing: sharing, pausedAt: sharing == .paused ? now.addingTimeInterval(-4260) : nil, movement: movement,
                      position: sharing == .on ? .init(point: here, accuracy: 10, seenAt: seen) : nil, batteryPercent: battery,
                      lastConnected: seen, timeZone: SampleFamily.zone, look: 0)
    }

    private func fact(_ person: Person, you: DayJournal.Point? = nil) -> PersonFact {
        PersonFact(person, journal: nil, places: [SavedPlace(name: "Home", kind: .home, point: here)], roads: RoadNames { _ in "King’s Road" }, you: you, now: now)
    }

    @Test func pausedSaysSinceWhenAndNoMore() {
        let fact = fact(person("Ines", sharing: .paused))
        #expect(fact.place == "Sharing paused")
        #expect(fact.state.hasPrefix("Since "))
        #expect(fact.distance == nil)
        #expect(fact.badge == .paused && fact.isDashed && !fact.isWarning)
    }

    @Test func aLowBatteryIsTheOneWarning() {
        let fact = fact(person("Otto", battery: 9))
        #expect(fact.short == "Battery 9%" && fact.state == "Battery 9%")
        #expect(fact.isWarning)
        #expect(!self.fact(person("Otto", battery: 21)).isWarning)
    }

    @Test func movingCountsMoreThanTheBattery() {
        let fact = fact(person("Nora", movement: .walking, battery: 9))
        #expect(fact.short == "Walking" && fact.badge == .walking && !fact.isWarning)
    }

    @Test func atHomeIsCalledHome() {
        #expect(fact(person("Leon")).place == "Home")
        #expect(fact(person("Leon"), you: here).distance == "Nearby")
        #expect(fact(person("You", isYou: true), you: here).distance == nil)
    }

    @Test func whoeverMovesComesFirstAndYouLast() {
        let you = person("You", movement: .walking, isYou: true), nora = person("Nora", movement: .walking)
        let leon = person("Leon"), paul = person("Paul", seen: 30), ines = person("Ines", sharing: .paused)
        #expect([you, ines, leon, paul, nora].inOrder(now: now).map(\.name) == ["Nora", "Leon", "Ines", "Paul", "You"])
    }

    @Test func nobodyChangesPlacesUnderAFinger() {
        let order = PeopleOrder(), leon = person("Leon")
        var nora = person("Nora")
        #expect(order.arrange([leon, nora], now: now, isHeld: false).map(\.name) == ["Leon", "Nora"])
        nora = Person(id: nora.id, name: "Nora", sharing: .on, movement: .walking, position: nora.position, lastConnected: now, look: 0)
        #expect(order.arrange([leon, nora], now: now, isHeld: true).map(\.name) == ["Leon", "Nora"])
        #expect(order.arrange([leon, nora], now: now, isHeld: false).map(\.name) == ["Nora", "Leon"])
    }

    @Test func theNewsGetsShorterWhenItMust() {
        let moving = ["Nora", "Vera", "Leon"].map { person($0, movement: .walking) }
        #expect([person("Otto")].headlines(now: now) == ["Everyone is still"])
        #expect(Array(moving[..<1]).headlines(now: now).first == "Nora is on the move")
        #expect(Array(moving[..<2]).headlines(now: now) == ["Nora and Vera are on the move", "2 on the move"])
        #expect(moving.headlines(now: now) == ["3 on the move"])
    }
}
