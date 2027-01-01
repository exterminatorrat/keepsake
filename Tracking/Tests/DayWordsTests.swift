import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

@Suite struct DayWordsTests {
    private typealias Day = MadeDay
    private let evening = Day.list(Day.busy, now: Day.at(18, 30)), finished = Day.list(Day.busy, now: Day.at(9, day: 30))

    @Test func theWholeDayNamesTwoWaysAtMost() {
        let header = DayHeader(evening, name: "Nora")
        #expect(header.day == "Today" && header.title == nil)
        #expect(header.distances.map(\.title) == ["Cycling", "Walking"])
        #expect(header.distances.map(\.text) == [Words.trip(10_000), Words.trip(600)])
        let more = Day.list(Array(Day.busy.dropLast()) + [Day.way(.automotive, Day.at(17, 20), Day.at(18), 0, 20_000)], now: Day.at(18, 30))
        #expect(DayHeader(more, name: "Nora").distances.map(\.movement) == [.automotive, .cycling])
    }

    @Test func aFinishedDayNamesItsLastPlace() {
        let header = DayHeader(finished, name: "Nora")
        #expect(header.day == "Yesterday" && header.title == "Home" && header.distances.count == 2)
        let away = Day.list(Array(Day.busy.prefix(7)), now: Day.at(9, day: 30))
        #expect(DayHeader(away, name: "Nora").title == nil)
    }

    @Test func oneLegSaysFromWhereToWhere() {
        let ride = DayHeader(evening.rows[6], in: evening)
        #expect(ride.title == "Cycling" && ride.second == "From Home to 12 Old Street" && ride.length == "20 min" && ride.distance == Words.trip(5_000))
        // Nobody saw where the walk ended.
        #expect(DayHeader(evening.rows[4], in: evening).second == "From 12 Old Street")
        let visit = DayHeader(evening.rows[5], in: evening)
        #expect(visit.title == "12 Old Street" && visit.second == "EC1V London" && visit.length == "4 h" && visit.distance == nil && visit.distances.isEmpty)
        let missing = DayHeader(evening.rows[3], in: evening)
        #expect(missing.title == "No location" && missing.second == nil && missing.length == "50 min")
    }

    @Test func aQuietDayIsSaidOnce() {
        let home = DayHeader(Day.list([Day.visit(Day.at(0), Day.at(22))], now: Day.at(9, day: 30)), name: "Nora")
        #expect(home.title == "Home" && home.time == "All day" && home.distances.isEmpty)
        // With a hole in the day nobody can say that she stayed.
        let holed = DayHeader(Day.list([Day.visit(Day.at(0), Day.at(9)), Day.gap(Day.at(9), Day.at(11)), Day.visit(Day.at(11), Day.at(12))], now: Day.at(12)), name: "Nora")
        #expect(holed.title == nil && holed.time == "No location for 2 h")
    }

    @Test func anEmptyDayNeverSaysWhy() {
        let past = DayHeader(Day.list([], now: Day.at(9, day: 30)), name: "Nora")
        #expect(past.title == "Nothing was shared on Tuesday" && past.second == "There is no location from Nora for this day.")
        #expect(DayHeader(Day.list([], now: Day.at(9, day: 30)), name: nil).title == "Nothing was recorded on Tuesday")
        #expect(DayHeader(Day.list([], now: Day.at(9)), name: "Nora").second == "There is no location from Nora today.")
    }

    @Test func daysHaveShortNames() {
        let zone = Day.calendar.timeZone
        #expect(Words.date(Day.at(23), now: Day.at(0, 5, day: 30), Day.calendar) == "Yesterday")
        #expect(Words.date(Day.at(9, day: 1), now: Day.at(9), Day.calendar) == Words.shortDay(Day.at(9, day: 1), zone))
        #expect(!Words.shortDay(Day.at(9), zone).contains("2026"))
        #expect(Words.weekday(Day.at(9, day: 23), now: Day.at(9), Day.calendar) == "Wednesday")
        #expect(Words.weekday(Day.at(9, day: 22), now: Day.at(9), Day.calendar) == Words.shortDay(Day.at(9, day: 22), zone))
    }
}

@Suite struct DaysOpenTests {
    private typealias Day = MadeDay

    private func open(_ days: Int?, joined: Date? = nil) -> DaysOpen { DaysOpen(days: days, joined: joined, now: Day.at(18), calendar: Day.calendar) }

    @Test func sevenDaysAreTodayAndSixBefore() {
        let week = open(7)
        #expect(week.isOpen(Day.at(23)) && week.isOpen(Day.at(0, day: 23)) && week.state(Day.at(12, day: 22)) == .tooOld && week.state(Day.at(1, day: 30)) == .ahead)
        #expect(week.first == Day.at(0, day: 23))
        #expect(week.line("Nora", group: "Sample Family") == "Nora shares 7 days with Sample Family.")
        #expect(open(1).line("Nora", group: "Sample Family") == "Nora shares 1 day with Sample Family.")
        #expect(week.day(-1, from: Day.at(12, day: 24)) == Day.at(0, day: 23) && week.day(-1, from: Day.at(12, day: 23)) == nil && week.day(1, from: Day.at(12)) == nil)
    }

    @Test func privateDaysLeaveToday() {
        let none = open(0)
        #expect(none.isOpen(Day.at(9)) && !none.isOpen(Day.at(9, day: 28)) && none.first == none.today)
        #expect(none.line("Ines", group: "Sample Family") == "Ines keeps past days private in Sample Family.")
    }

    @Test func everythingIsNinetyDays() {
        let all = open(nil)
        #expect(all.isOpen(Day.calendar.date(byAdding: .day, value: -89, to: Day.at(12))!))
        #expect(all.state(Day.calendar.date(byAdding: .day, value: -90, to: Day.at(12))!) == .tooOld)
        #expect(all.line("Nora", group: "Alps").contains("90 days"))
    }

    @Test func nothingWasSharedBeforeYouJoined() {
        let new = open(7, joined: Day.at(15, day: 27))
        #expect(new.isOpen(Day.at(1, day: 27)) && new.state(Day.at(12, day: 26)) == .beforeYou && new.state(Day.at(12, day: 2)) == .tooOld)
        #expect(new.first == Day.at(0, day: 27))
        #expect(new.line("Nora", group: "Sample Family") == "You joined on \(Words.plainDay(Day.at(12, day: 27), Day.calendar.timeZone)), so days start there.")
        // Long ago it no longer explains anything.
        #expect(open(7, joined: Day.at(15, day: 1)).line("Nora", group: "Sample Family").hasPrefix("Nora shares"))
        #expect(open(7, joined: Day.at(15)).line("Nora", group: "Sample Family") == "You joined today, so days start there.")
    }

    @Test func aPersonBringsTheirOwnNumber() {
        var nora = Person(id: UUID(), name: "Nora", sharing: .on, timeZone: Day.calendar.timeZone)
        nora.historyDays = 30
        #expect(DaysOpen(nora, now: Day.at(9)).days == 30)
        nora.showsDays = false
        #expect(DaysOpen(nora, now: Day.at(9)).days == 0)
        let you = DaysOpen(Person(id: UUID(), name: "You", isYou: true, sharing: .on, timeZone: Day.calendar.timeZone), joined: Day.at(9), now: Day.at(9))
        #expect(you.days == nil && you.joined == nil && you.isOpen(Day.at(9, day: 2)))
    }

    @Test func theWeekEndsToday() {
        let week = open(30)
        #expect(week.week(showing: Day.at(12)).first == Day.at(0, day: 23) && week.week(showing: Day.at(12, day: 23)).last == Day.at(0))
        #expect(week.week(showing: Day.at(12, day: 22)).last == Day.at(0, day: 22) && week.week(showing: Day.at(12, day: 22)).count == 7)
    }
}

@Suite struct RouteFitTests {
    private let size = CGSize(width: 402, height: 874), free = CGRect(x: 0, y: 118, width: 402, height: 314)

    @Test func theWholeRouteLiesInWhatIsFree() throws {
        let points = [CGPoint(x: 1_000, y: 5_000), CGPoint(x: 9_000, y: 6_000), CGPoint(x: 4_000, y: 20_000)]
        let fit = try #require(RouteFit(points, in: size, free: free, nearest: 1))
        for point in points.map(fit.place) { #expect(free.insetBy(dx: RouteFit.padding - 0.01, dy: RouteFit.padding - 0.01).contains(point)) }
        // One side fills it from edge to edge, and it isn't smaller than it has to be.
        #expect(abs(fit.place(points[2]).y - fit.place(points[0]).y - (314 - 2 * RouteFit.padding)) < 0.01)
        #expect(fit.spot == CGPoint(x: 201, y: 275))
        // The screen's corner is the region's.
        #expect(abs(fit.place(fit.region.origin).x) < 0.001 && abs(fit.place(fit.region.origin).y) < 0.001)
        #expect(abs(fit.region.width - 402 * fit.scale) < 0.01)
    }

    @Test func oneVisitIsNeverTooClose() throws {
        let fit = try #require(RouteFit([CGPoint(x: 7, y: 9)], in: size, free: free, nearest: 12))
        #expect(fit.scale == 12 && fit.place(CGPoint(x: 7, y: 9)) == CGPoint(x: 201, y: 275))
    }

    @Test func aCoveredMapStillHasOne() throws {
        let fit = try #require(RouteFit([.zero, CGPoint(x: 100, y: 100)], in: size, free: CGRect(x: 0, y: 900, width: 402, height: 10), nearest: 0.1))
        #expect(fit.spot == CGPoint(x: 201, y: 437) && fit.scale.isFinite)
        let narrow = try #require(RouteFit([.zero, CGPoint(x: 100, y: 100)], in: size, free: CGRect(x: 0, y: 100, width: 402, height: 40), nearest: 0.1))
        #expect(narrow.scale > 0 && narrow.scale.isFinite)
        #expect(RouteFit([CGPoint](), in: size, free: free, nearest: 1) == nil)
    }

    @Test func theDateLineIsCrossedTheShortWay() throws {
        let fit = try #require(RouteFit([CGPoint(x: RouteFit.world - 500, y: 0), CGPoint(x: 500, y: 0)], in: size, free: free, nearest: 1))
        #expect(fit.scale < 5)
    }

    @Test func rowsOfADayBecomeRegions() throws {
        let list = MadeDay.list(MadeDay.busy, now: MadeDay.at(18, 30))
        let day = try #require(RouteFit(list, in: size, free: free)), ride = try #require(RouteFit(list.rows[1], in: size, free: free))
        let walk = try #require(RouteFit(list.rows[4], in: size, free: free)), home = try #require(RouteFit(list.rows[0], in: size, free: free))
        #expect(day.scale > ride.scale && ride.scale > walk.scale && walk.scale >= home.scale)
        #expect(RouteFit(list.rows[3], in: size, free: free) == nil, "nothing is on the map for missing time")
        // The map that is there stands just as far away.
        let target = home.target()
        #expect(abs(target.fit.spread * MapTarget.scale - RouteFit.closest) < 0.001 && target.fit.spot == home.spot)
        #expect(abs(home.mapRect.width - Double(home.region.width)) < 0.01)
    }
}

@Suite @MainActor struct GroupDayTests {
    /// 9:41 AM in London, on the made-up family's busy day.
    private let now = Date(timeIntervalSince1970: 1_790_671_260)
    private let frame = DayGround.Frame(width: 402, base: 70, rise: 24)
    private var calendar: Calendar { MadeDay.calendar }

    @Test func lanesComeInOneByOne() async throws {
        let family = SampleFamily(now: now, isBusy: true), group = family.groups[0].id, members = family.people(in: group)
        let activities = Activities(people: family, yours: SampleDay(person: SampleFamily.you, now: now, isBusy: true))
        let before = GroupDay(members, in: group, on: now, activities: activities, frame: frame, calendar: calendar)
        #expect(before.lanes.count == members.count && before.lanes.allSatisfy { $0.state == .loading && $0.list == nil && $0.words.isEmpty })
        #expect(before.begin == MadeDay.calendar.date(bySettingHour: 6, minute: 0, second: 0, of: now))

        await activities.load(before.lanes[1].person, in: group, on: before.lanes[1].date)
        let one = GroupDay(members, in: group, on: now, activities: activities, frame: frame, calendar: calendar, after: before)
        #expect(one.lanes.map(\.state).filter { $0 == .ready }.count == 1 && one.lanes.map(\.id) == before.lanes.map(\.id))

        await one.load(activities, in: group)
        let all = GroupDay(members, in: group, on: now, activities: activities, frame: frame, calendar: calendar, after: one)
        #expect(all.lanes.allSatisfy { $0.state == .ready && !$0.words.isEmpty })
        #expect(all.lanes[1].list?.rows.map(\.id) == one.lanes[1].list?.rows.map(\.id))
        // The same minute is at the same place in every lane.
        let eight = try #require(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now))
        let places = all.lanes.compactMap { $0.ground.x(of: eight) }
        #expect(places.count == all.lanes.count && (places.max() ?? 0) - (places.min() ?? 0) < 0.01)
        let mark = try #require(all.hours.first { $0.date == eight } ?? all.hours.last)
        #expect(abs((all.lanes[0].ground.x(of: mark.date) ?? 0) - mark.x) < 0.01)
    }

    @Test func aPastDaySaysHowFar() async {
        let family = SampleFamily(now: now, isBusy: true), group = family.groups[0].id, yesterday = now.addingTimeInterval(-86_400)
        let activities = Activities(people: family, yours: SampleDay(person: SampleFamily.you, now: now, isBusy: true))
        let empty = GroupDay(family.people(in: group), in: group, on: yesterday, activities: activities, frame: frame, calendar: calendar)
        await empty.load(activities, in: group)
        let day = GroupDay(family.people(in: group), in: group, on: yesterday, activities: activities, frame: frame, calendar: calendar)
        #expect(day.isFinished && day.lanes.allSatisfy { $0.state == .ready && $0.ground.isFinished && !$0.words.isEmpty })
    }

    @Test func closedDaysHaveALaneThatSaysSo() {
        var ines = Person(id: UUID(), name: "Ines", sharing: .on), nora = Person(id: UUID(), name: "Nora", sharing: .on)
        ines.showsDays = false
        nora.look = 1
        let you = Person(id: UUID(), name: "You", isYou: true, sharing: .on)
        #expect(GroupDay.order([you, ines, nora], now: now).map(\.name) == ["Nora", "Ines", "You"])
        let family = SampleFamily(now: now), activities = Activities(people: family, yours: SampleDay(person: SampleFamily.you, now: now))
        let day = GroupDay([ines, nora], in: family.groups[0].id, on: now, activities: activities, frame: frame, calendar: calendar)
        #expect(day.lanes.map(\.state) == [.loading, .notShared] && day.lanes[1].words == "Days aren’t shared")
    }

    @Test func theDateIsTheSameEverywhere() throws {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let there = GroupDay.noon(of: MadeDay.at(20), by: calendar, for: tokyo)
        #expect(tokyo.component(.day, from: there) == 29 && tokyo.component(.hour, from: there) == 12)
    }

    @Test func hoursStandOnWholeHours() {
        let hours = GroupDay.hours(from: MadeDay.at(6), to: MadeDay.at(18), width: 360, calendar: calendar)
        #expect(hours.map(\.date) == [MadeDay.at(6), MadeDay.at(9), MadeDay.at(12), MadeDay.at(15)])
        #expect(hours.map(\.x) == [0, 90, 180, 270])
    }
}
