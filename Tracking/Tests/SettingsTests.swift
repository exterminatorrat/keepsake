import Foundation
import Testing
@testable import KeepsakeTracking

private func someone(_ sharing: Person.Sharing = .on) -> Person { Person(id: UUID(), name: "Sam", sharing: sharing) }

@Suite struct GroupFactsTests {
    @Test func countsYouAndWhoeverShares() {
        let facts = GroupFacts(memberCount: 4, others: [someone(), someone(.waiting), someone(.paused)], youShare: true)
        #expect(facts.line == "3 of 4 sharing")
        #expect(facts.spoken("School") == "School, 3 of 4 sharing")
    }

    @Test func saysWhenItIsOnlyYou() {
        #expect(GroupFacts(memberCount: 3, others: [someone(.paused), someone(.paused)], youShare: true).line == "Only you’re sharing")
        #expect(GroupFacts(memberCount: 1, others: [], youShare: true).line == "Just you so far")
    }

    @Test func yourOwnPauseComesFirst() {
        let facts = GroupFacts(memberCount: 3, others: [someone(), someone()], youShare: false, lastAnswer: "9:12")
        #expect(facts.line == "You’re paused")
        #expect(facts.spoken("Close Friends") == "Close Friends, you’re paused, 3 people")
    }

    @Test func knowsOnlyTheNumberBeforeAnyoneIsRead() {
        #expect(GroupFacts(memberCount: 6, others: nil, youShare: true).line == "6 people")
    }

    @Test func saysHowOldItIsWithoutAConnection() {
        #expect(GroupFacts(memberCount: 2, others: [someone()], youShare: true, lastAnswer: "9:12").line == "2 of 2 sharing at 9:12")
    }

    @Test func someoneNewCountsBeforeTheListIsReadAgain() {
        #expect(GroupFacts(memberCount: 2, others: [someone(), someone()], youShare: true).people == 3)
    }
}

@Suite struct GroupsOpenedTests {
    private let groups = ["A", "B", "C"].map { SharingGroup(id: UUID(), name: $0, memberCount: 2) }

    @Test func lastOpenedComesFirst() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        #expect(GroupsOpened.sort(groups, opened: GroupsOpened.saved(in: defaults)).map(\.name) == ["A", "B", "C"])
        GroupsOpened.add(groups[1].id, in: defaults)
        GroupsOpened.add(groups[2].id, in: defaults)
        GroupsOpened.add(groups[1].id, in: defaults)
        #expect(GroupsOpened.saved(in: defaults).count == 2)
        #expect(GroupsOpened.sort(groups, opened: GroupsOpened.saved(in: defaults)).map(\.name) == ["B", "C", "A"])
    }
}

@Suite struct ReachTests {
    private let a = UUID(), b = UUID(), c = UUID()

    private func shares(_ others: [UUID]?, _ name: String = "Sample Family", sharing: Bool = true, days: Int? = 7, count: Int = 3) -> Reach.Group {
        Reach.Group(name: name, isSharing: sharing, historyDays: days, others: others, memberCount: count)
    }

    @Test func countsEveryoneOnce() {
        let reach = Reach(groups: [shares([a, b]), shares([b, c], "School")], access: .always)
        #expect(reach == Reach(groups: [shares([a, b, c])], access: .whileOpen))
        #expect(reach.sentence == "3 people can see you")
        #expect(reach.picture == .faces)
        #expect(Reach(groups: [shares([a])], access: .always).sentence == "1 person can see you")
    }

    @Test func usesTheNumberOfAGroupThatIsNotHereYet() {
        #expect(Reach(groups: [shares([a]), shares(nil, "School", count: 5)], access: .always).count == 5)
    }

    @Test func aPauseStillLeavesPastDays() {
        let one = Reach(groups: [shares([a], sharing: false)], access: .always)
        #expect(one.sentence == "Nobody can see you live")
        #expect(one.line == "Sample Family can still open your last 7 days.")
        #expect(one.picture == .paused)
        let two = Reach(groups: [shares([a], sharing: false), shares([b], "School", sharing: false, days: nil)], access: .always)
        #expect(two.line == "2 groups can still open your past days.")
        let none = Reach(groups: [shares([a], sharing: false, days: 0)], access: .always)
        #expect(none.sentence == "Nobody can see you" && none.line == nil)
    }

    @Test func withoutAccessNobodySeesYou() {
        let reach = Reach(groups: [shares([a])], access: .off)
        #expect(reach.sentence == "Nobody can see you live")
        #expect(reach.picture == .needsAccess)
    }

    @Test func beingAloneIsNotAPause() {
        #expect(Reach(groups: [], access: .always).line == "You aren’t in a group yet.")
        #expect(Reach(groups: [shares([], count: 1)], access: .always).line == "Nobody else has joined yet.")
    }

    @Test func saysHowMuchOfThePastIsOpen() {
        #expect(Reach.past("School", days: 0) == nil)
        #expect(Reach.past("School", days: 1) == "School can still open today.")
        #expect(Reach.past("School", days: nil) == "School can still open every day you’ve shared.")
    }
}

@Suite struct SharedDaysTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = 2
        return calendar
    }()
    private let today = Date(timeIntervalSince1970: 1_798_710_060)

    @Test func fiveWeeksEndWithThisOne() {
        let weeks = SharedDays.weeks(today: today, calendar: calendar)
        #expect(weeks.count == 5 && weeks.allSatisfy { $0.count == 7 })
        #expect(calendar.component(.day, from: weeks[0][0]) == 30)
        #expect(calendar.component(.day, from: weeks[4][3]) == 31)
        // The 30th of November only fills the first week.
        #expect(SharedDays.title(today: today, calendar: calendar) == "December")
        #expect(SharedDays.title(today: calendar.date(byAdding: .day, value: 14, to: today)!, calendar: calendar) == "December to January")
    }

    @Test(arguments: [(0, 0), (1, 1), (7, 7), (30, 30), (nil, 32)] as [(Int?, Int)])
    func marksAsManyDaysAsChosen(_ days: Int?, _ count: Int) {
        let marked = SharedDays.weeks(today: today, calendar: calendar).joined().filter { SharedDays.isShared($0, days: days, today: today, calendar: calendar) }
        #expect(marked.count == count)
    }
}

@Suite struct MapLookTests {
    @Test func isRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        #expect(MapLook.saved(in: defaults) == MapLook(style: .standard, traffic: false, places: true))
        let look = MapLook(style: .automatic, traffic: true, places: false)
        look.save(in: defaults)
        #expect(MapLook.saved(in: defaults) == look)
    }

    @Test func automaticDoesNotFlickerAtTheBorder() {
        #expect(MapLook.Style.automatic.showsPhotos(from: 399, now: false))
        #expect(!MapLook.Style.automatic.showsPhotos(from: 500, now: false))
        #expect(MapLook.Style.automatic.showsPhotos(from: 500, now: true))
        #expect(!MapLook.Style.automatic.showsPhotos(from: 601, now: true))
        #expect(MapLook.Style.satellite.showsPhotos(from: 90_000, now: false))
        #expect(!MapLook.Style.standard.showsPhotos(from: 10, now: true))
    }
}

@Suite struct TodayRowTests {
    @MainActor @Test func tellsTheNewestThreeFirst() async throws {
        let now = Date(timeIntervalSince1970: 1_798_710_060), zone = SampleFamily.zone
        let samples = SampleDay(person: SampleFamily.hannah, now: now, isBusy: true).samples(on: now)
        let journal = DayJournal(samples)
        let rows = TodayRow.rows(journal, now: now, zone: zone) { _ in "Near here" }
        #expect(rows.count == 3)
        #expect(rows.map(\.isStop) == [true, false, true])
        #expect(rows[0].detail.hasPrefix("Since"))
        #expect(rows[1].title.hasPrefix("Walked"))
        #expect(rows[2].detail.hasPrefix("Until"))
    }
}
