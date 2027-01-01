import CoreGraphics
import Foundation
import MapKit
import SwiftUI
import Testing
@testable import KeepsakeTracking

@Suite struct DayWordsTests {
    private typealias Day = MadeDay
    private let evening = Day.list(Day.busy, now: Day.at(18, 30)), finished = Day.list(Day.busy, now: Day.at(9, day: 30))

    @Test func theWholeDayHasOneDistanceAndEveryWayItsTotal() {
        #expect(DayHeader(past: finished).distance == Words.trip(10_600))
        let totals = DayTotal.all(evening.journal)
        #expect(totals.map(\.title) == ["Cycling", "Walking", "No location"] && totals.map(\.value) == ["40 min", "10 min", "50 min"])
        #expect(totals.map(\.distance) == [Words.trip(10_000), Words.trip(600), nil] && totals.map(\.isMissing) == [false, false, true])
        // The longest time first, and only three of them.
        let more = Day.list(Array(Day.busy.dropLast()) + [Day.way(.automotive, Day.at(17, 20), Day.at(18, 20), 0, 20_000)], now: Day.at(18, 30))
        #expect(DayTotal.all(more.journal).map(\.title) == ["In a car", "Cycling", "Walking"])
    }

    @Test func aFinishedDayNamesItsLastPlace() {
        let header = DayHeader(past: finished), zone = Day.calendar.timeZone
        #expect(header.day == Words.shortDay(Day.at(12), zone) && header.title == "Home" && !header.isLive)
        #expect(header.state == "From \(finished.clock(Day.at(17, 20))) to midnight")
        #expect(DayHeader(past: finished, zone: "Frankfurt").state.hasSuffix("to midnight, Frankfurt time"))
        // Nobody saw where they went after that.
        let away = DayHeader(past: Day.list(Array(Day.busy.prefix(7)), now: Day.at(9, day: 30)))
        #expect(away.title == "12 Old Street" && away.state == "No location after \(finished.clock(Day.at(17, 20)))")
        let gone = DayHeader(past: Day.list(Array(Day.busy.prefix(5)), now: Day.at(9, day: 30)))
        #expect(gone.state.hasPrefix("No location after"))
    }

    @Test func oneLegSaysFromWhereToWhere() {
        func clock(_ hour: Int, _ minute: Int = 0) -> String { evening.clock(Day.at(hour, minute)) }
        let ride = DayHeader(evening.rows[6], in: evening)
        #expect(ride.title == "Cycling to 12 Old Street" && ride.state == "20 min, \(Words.trip(5_000)), from Home" && ride.day == "\(clock(7, 40)) to \(clock(8))" && ride.distance == nil)
        // Nobody saw where the walk ended.
        let walk = DayHeader(evening.rows[4], in: evening)
        #expect(walk.title == "Walking" && walk.state.hasSuffix("from 12 Old Street"))
        let visit = DayHeader(evening.rows[5], in: evening)
        #expect(visit.title == "12 Old Street" && visit.state == "4 h" && visit.distance == nil)
        let missing = DayHeader(evening.rows[3], in: evening)
        #expect(missing.title == "No location" && missing.second == nil && missing.state == "50 min")
        #expect(DayHeader(evening.rows[0], in: evening).day == "since \(clock(17, 20))" && DayHeader(finished.rows[0], in: finished).day == "\(finished.clock(Day.at(17, 20))) to midnight")
    }

    @Test func aQuietDayIsSaidOnce() {
        let home = DayHeader(past: Day.list([Day.visit(Day.at(0), Day.at(22))], now: Day.at(9, day: 30)))
        #expect(home.title == "Home" && home.state == "Here all day" && home.distance == nil)
        // With a hole in the day nobody can say that she stayed.
        let holed = Day.list([Day.visit(Day.at(0), Day.at(9)), Day.gap(Day.at(9), Day.at(11)), Day.visit(Day.at(11), Day.at(23, 59))], now: Day.at(9, day: 30))
        #expect(DayHeader(past: holed).state.hasPrefix("From") && DayTotal.all(holed.journal).map(\.words) == ["No location"])
    }

    @Test func anEmptyDayNeverSaysWhy() {
        let past = DaySpan(Day.at(12), now: Day.at(9, day: 30), calendar: Day.calendar), today = DaySpan(Day.at(12), now: Day.at(9), calendar: Day.calendar)
        let hers = DayHeader(past, DayHeader.empty(past, name: "Nora"))
        #expect(hers.title == "Nothing was shared on Tuesday" && hers.state.isEmpty && hers.day == Words.shortDay(Day.at(12), Day.calendar.timeZone))
        #expect(DayHeader.empty(past, name: nil).title == "Nothing was recorded on Tuesday")
        #expect(DayHeader.empty(today, name: "Nora").title == "Nothing yet today" && DayHeader.empty(today, name: "Nora").line.isEmpty)
        #expect(DayHeader.failed(past, isOffline: true).title == "Tuesday isn’t on this iPhone yet" && DayHeader.failed(past, isOffline: false).line.isEmpty)
    }

    @Test func daysHaveShortNames() {
        let zone = Day.calendar.timeZone
        #expect(DayHeader.day(DaySpan(Day.at(9), now: Day.at(23), calendar: Day.calendar)) == "Today")
        #expect(DayHeader.day(DaySpan(Day.at(23), now: Day.at(0, 5, day: 30), calendar: Day.calendar)) == Words.shortDay(Day.at(9), zone))
        #expect(!Words.shortDay(Day.at(9), zone).contains("2026"))
        #expect(Words.weekday(Day.at(9, day: 23), now: Day.at(9), Day.calendar) == "Wednesday")
        #expect(Words.weekday(Day.at(9, day: 22), now: Day.at(9), Day.calendar) == Words.shortDay(Day.at(9, day: 22), zone))
        #expect(Words.clock(of: "Frankfurt am Main") == "Frankfurt" && Words.clock(of: "New York") == "New York")
    }
}

/// The week on the boards, from the saved points to the words.
@Suite @MainActor struct DayDetailTests {
    private func detail(_ kind: SampleDays.Kind = .usual, _ id: UUID = SampleFamily.nora, ago: Int = 0, scale: CGFloat = 1, after old: DayDetail? = nil) async throws -> DayDetail {
        let people = SampleDays(kind), group = people.groups[0], activities = Activities(people: people, yours: people.yours), now = SampleDays.evening
        let person = try #require(people.people(in: group.id).first { $0.id == id }), date = now.addingTimeInterval(-86_400 * Double(ago))
        if kind != .slow { await activities.load(person, in: group.id, on: date) }
        let king = try #require(people.yours.samples(on: now).last?.sample.point)
        let you = Person(id: Activities.you, name: "You", isYou: true, sharing: .on, position: .init(point: king, accuracy: 10, seenAt: now), timeZone: SampleFamily.zone), members = [person, you]
        let today = ago > 0 ? nil : PersonDetail(person, members: members, activities: activities, group: group.id, width: 402, textScale: scale, now: now, status: nil)
        let offline = kind == .offline ? GroupPanel.Offline(since: people.refreshedAt) : nil
        return DayDetail(person, on: date, today: today, members: members, activities: activities, group: group, width: 402, textScale: scale, now: now, offline: offline, after: old)
    }

    /// The time as the day itself writes it, wherever this iPhone is.
    private func clock(_ day: DayDetail, _ hour: Int, _ minute: Int) -> String {
        day.list.clock(day.span.start.addingTimeInterval(Double(hour * 60 + minute) * 60))
    }

    private let stage = Stage(size: CGSize(width: 402, height: 874), insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0))

    @Test func todayGoesOnWithTheWordsOfThePanel() async throws {
        let day = try await detail()
        #expect(day.list.rows.count == 11 && day.header.day == "Today" && abs(day.list.journal.meters - 13_300) < 200 && day.header.distance == Words.trip(day.list.journal.meters))
        #expect(day.header.title == "Near Albert Bridge Road" && day.header.state.hasPrefix("Still since \(clock(day, 16, 10)), ") && day.header.state.hasSuffix(" away") && day.header.isLive)
        #expect(day.totals.map(\.value) == ["42 min", "34 min", "24 min"] && day.totals.map(\.title) == ["Walking", "In a car", "Running"])
        let walk = day.words(5)
        #expect(walk.day == "\(clock(day, 9, 50)) to \(clock(day, 10, 8))" && walk.title == "Walking to Old Church Street" && walk.state.hasPrefix("18 min, ") && walk.state.hasSuffix("from Royal Hospital Road"))
        #expect(day.words(6).title == "Near Old Church Street" && day.words(10).day == "since \(clock(day, 16, 10))")
        #expect(day.heights(stage, isWhole: true) == Panel.Heights(low: 677, middle: 432, full: 118) && day.heights(stage, isWhole: false).middle == 432)
    }

    @Test func aPastDayEndsAtMidnight() async throws {
        let busy = try await detail(ago: 1)
        #expect(busy.list.rows.count == 17 && abs(busy.list.journal.meters - 16_300) < 300 && busy.header.state == "From \(clock(busy, 19, 19)) to midnight" && busy.totals.first?.value == "1 h 30 min")
        let missing = try await detail(ago: 2)
        #expect(missing.list.rows.contains { $0.sort == .missing && $0.length == "42 min" } && missing.totals.last?.isMissing == true)
        let quiet = try await detail(ago: 3)
        #expect(quiet.isQuiet && quiet.header.state == "Here all day" && quiet.heights(stage, isWhole: true) == Panel.Heights(low: 514, middle: 514, full: 514))
    }

    @Test func aDayThatIsNotThereIsLower() async throws {
        let empty = try await detail(ago: 4), failed = try await detail(.offline, ago: 5), closed = try await detail(.usual, SampleFamily.ines)
        // One line under the name, or two, and then only as much room as above it.
        #expect(empty.state == .nothing && empty.heights(stage, isWhole: true).middle == 681)
        #expect(failed.state == .failed && failed.heights(stage, isWhole: true).middle == 583 && failed.header.title == "Saturday isn’t on this iPhone yet")
        #expect(closed.state == .closed && closed.heights(stage, isWhole: true).middle == 661)
        #expect(closed.header.title == "Ines’s past days are private" && closed.header.state == "You can still see where they are now.")
        // None of them moves the map.
        #expect([empty, failed, closed].allSatisfy { $0.target(nil, stage: stage, isWhole: true) == nil })
    }

    @Test func waitingKeepsTheSizeOfTheDayBefore() async throws {
        let far = try await detail(.away, SampleFamily.leon, ago: 2)
        #expect(far.plan.height == 297 && far.heights(stage, isWhole: true).middle == 412 && far.header.state == "From \(clock(far, 15, 30)) to midnight, Frankfurt time")
        let waiting = try await detail(.slow, ago: 1, after: far)
        #expect(waiting.state == .loading && waiting.plan == far.plan && waiting.heights(stage, isWhole: true) == far.heights(stage, isWhole: true))
    }

    @Test func offlineSaysWhenItWas() async throws {
        let day = try await detail(.offline)
        #expect(day.header.state == "Offline, last update \(clock(day, 15, 20))" && day.header.isOld && abs(day.list.journal.meters - 9_200) < 200 && day.list.rows.count == 9)
    }

    @Test func largeTextMakesRoom() async throws {
        let day = try await detail(scale: 1.3)
        #expect(day.plan.height == 338 && day.plan.base == 268 && day.heights(stage, isWhole: false).middle == 361)
        #expect(day.totalsAreListed(stage) && day.heights(stage, isWhole: true).middle == 453)
    }

    @Test func theFaceIsWhereTheyWere() async throws {
        let map = try await detail().map
        #expect(map.ways.count == 5 && map.rings.count == 6)
        let middle = try #require(map.face(on: 5)), start = try #require(map.rings.first?.point), now = try #require(map.face)
        #expect((200..<1_000).contains(middle.meters(to: start)) && abs(now.meters(to: start) - 887) < 30)
        // A finger on a ring means the visit, and beside everything nothing.
        #expect(map.leg(at: MKMapPoint(now.coordinate), reach: 100) == 10)
        #expect(map.leg(at: MKMapPoint(now.moved(east: 4, north: 0).coordinate), reach: 100) == nil)
        #expect(MapDay.middle([[MadeDay.out(0), MadeDay.out(100)], [MadeDay.out(100), MadeDay.out(400)]]).map { abs($0.meters(to: MadeDay.out(200))) < 1 } == true)
    }
}

@Suite struct DayPlanTests {
    @Test func theGroundFoldsAroundWhereTheDayBegan() {
        let fold = GroundFold(from: 222, to: 116, scale: 0.7)
        #expect(fold.y(222, 0) == 222 && fold.y(222, 1) == 116 && abs(fold.y(182, 1) - 88) < 0.001 && abs(fold.drop(222) + 106) < 0.001)
    }

    @Test @MainActor func monthsBeginOnTheRightDay() {
        var calendar = MadeDay.calendar
        calendar.firstWeekday = 2
        let week = DaysOpen(days: 7, now: MadeDay.at(18), calendar: calendar), september = DayCalendar.weeks(week, back: 0)
        // The first of September 2026 is a Tuesday.
        #expect(september.count == 5 && september[0].count == 7 && september[0][1] == MadeDay.at(0, day: 1) && september.last?.last == MadeDay.at(0, day: 30))
        #expect(DayCalendar.months(week) == 1 && DayCalendar.months(DaysOpen(days: 30, now: MadeDay.at(18), calendar: calendar)) == 2)
        calendar.firstWeekday = 1
        #expect(DayCalendar.weeks(DaysOpen(days: 7, now: MadeDay.at(18), calendar: calendar), back: 0)[0][2] == MadeDay.at(0, day: 1))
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
    private let size = CGSize(width: 402, height: 874), free = CGRect(x: 32, y: 120, width: 338, height: 244)

    @Test func theWholeRouteLiesInWhatIsFree() throws {
        let points = [CGPoint(x: 1_000, y: 5_000), CGPoint(x: 9_000, y: 6_000), CGPoint(x: 4_000, y: 20_000)]
        let fit = try #require(RouteFit(points, in: size, free: free, nearest: 1))
        for point in points.map(fit.place) { #expect(free.insetBy(dx: -0.01, dy: -0.01).contains(point)) }
        // One side fills it from edge to edge, and it isn't smaller than it has to be.
        #expect(abs(fit.place(points[2]).y - fit.place(points[0]).y - 244) < 0.01)
        #expect(fit.spot == CGPoint(x: 201, y: 242))
        // The screen's corner is the region's.
        #expect(abs(fit.place(fit.region.origin).x) < 0.001 && abs(fit.place(fit.region.origin).y) < 0.001)
        #expect(abs(fit.region.width - 402 * fit.scale) < 0.01)
    }

    @Test func oneVisitIsNeverTooClose() throws {
        let fit = try #require(RouteFit([CGPoint(x: 7, y: 9)], in: size, free: free, nearest: 12))
        #expect(fit.scale == 12 && fit.place(CGPoint(x: 7, y: 9)) == CGPoint(x: 201, y: 242))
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
        #expect(abs(target.fit.spread * MapTarget.scale * free.width - RouteFit.visit) < 1 && target.fit.spot == home.spot)
    }

    @Test func theFaceHasRoomToo() throws {
        // At the very top of the route, where its picture would be cut off or lie under Back.
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 1_000, y: 10_000)], fit = try #require(RouteFit(points, in: size, free: free, face: points[0], nearest: 1)), tip = fit.place(points[0])
        #expect(tip.y - RouteFit.face.height >= free.minY - 0.01 && tip.x - 22 >= free.minX - 0.01 && fit.place(points[1]).y <= free.maxY + 0.01)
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
        #expect(before.lanes.count == members.count && before.lanes.allSatisfy { $0.state == .loading && $0.list == nil && $0.words.all.isEmpty })
        #expect(before.begin == MadeDay.calendar.date(bySettingHour: 6, minute: 0, second: 0, of: now))

        await activities.load(before.lanes[1].person, in: group, on: before.lanes[1].date)
        let one = GroupDay(members, in: group, on: now, activities: activities, frame: frame, calendar: calendar, after: before)
        #expect(one.lanes.map(\.state).filter { $0 == .ready }.count == 1 && one.lanes.map(\.id) == before.lanes.map(\.id))

        await one.load(activities, in: group)
        let all = GroupDay(members, in: group, on: now, activities: activities, frame: frame, calendar: calendar, after: one)
        #expect(all.lanes.allSatisfy { $0.state == .ready && !$0.words.all.isEmpty })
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
        #expect(day.isFinished && day.lanes.allSatisfy { $0.state == .ready && $0.ground.isFinished && !$0.words.all.isEmpty })
    }

    @Test func closedDaysHaveALaneThatSaysSo() {
        var ines = Person(id: UUID(), name: "Ines", sharing: .on), nora = Person(id: UUID(), name: "Nora", sharing: .on)
        ines.showsDays = false
        nora.look = 1
        let you = Person(id: UUID(), name: "You", isYou: true, sharing: .on)
        #expect(GroupDay.order([you, ines, nora]).map(\.name) == ["Ines", "Nora", "You"])
        let family = SampleFamily(now: now), activities = Activities(people: family, yours: SampleDay(person: SampleFamily.you, now: now))
        let day = GroupDay([ines, nora], in: family.groups[0].id, on: now, activities: activities, frame: frame, calendar: calendar)
        #expect(day.lanes.map(\.state) == [.notShared, .loading] && day.lanes[0].words.all == "Days aren’t shared")
    }

    @Test func theDateIsTheSameEverywhere() throws {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let there = GroupDay.noon(of: MadeDay.at(20), by: calendar, for: tokyo)
        #expect(tokyo.component(.day, from: there) == 29 && tokyo.component(.hour, from: there) == 12)
    }

    @Test func hoursStandOnWholeHours() {
        let hours = GroupDay.hours(from: MadeDay.at(6), to: MadeDay.at(18), width: 360, calendar: calendar)
        #expect(hours.map(\.date) == [MadeDay.at(6), MadeDay.at(10), MadeDay.at(14)])
        #expect(hours.map(\.x) == [0, 120, 240])
        // The last one would touch Now.
        #expect(GroupDay.hours(from: MadeDay.at(6), to: MadeDay.at(14, 20), width: 360, calendar: calendar).count == 2)
    }
}
