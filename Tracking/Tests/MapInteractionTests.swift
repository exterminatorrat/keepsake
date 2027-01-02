import CoreGraphics
import Foundation
import Testing
@testable import KeepsakeTracking

struct MapInteractionTests {
    @Test(arguments: [(-1, 2), (1, 1), (-4, 2), (4, 1)])
    func pagingWraps(direction: Int, expected: Int) {
        #expect(MemberPaging.index(from: 0, by: direction, count: 3) == expected)
        #expect(MemberPaging.index(from: 0, by: direction, count: 1) == nil)
    }

    @Test func pagingCommitAndReversal() {
        #expect(MemberPaging.direction(translation: -55, velocity: 30, stride: 380) == 0)
        #expect(MemberPaging.direction(translation: -40, velocity: -700, stride: 380) == 1)
        #expect(MemberPaging.direction(translation: 130, velocity: 0, stride: 380) == -1)
        var pages = MemberPaging()
        pages.advance(1)
        #expect(pages.slot == 1)
        pages.advance(-1)
        #expect(pages.slot == 0)
    }

    @Test func supersededAndCancelledFlightsCannotWrite() {
        let old = MapFlight()
        let latest = MapFlight()
        #expect(old.isCurrent(old, cancelled: false))
        #expect(!old.isCurrent(latest, cancelled: false))
        #expect(!latest.isCurrent(latest, cancelled: true))
        #expect(!latest.isCurrent(nil, cancelled: false))
        #expect(MapFlight.arc(hop: 300, destination: 2_000) == nil)
        #expect(MapFlight.arc(hop: 5_000_000, destination: 2_000)?.altitude == 6_500_000)
        #expect(MapFlight.arc(hop: 5_000_000, destination: 2_000)?.travel == 1)
        #expect((MapFlight.arc(hop: 15_000, destination: 2_000)?.travel ?? 1) < 1)
    }

    @Test func edgeBadgesFollowBearingAndMerge() throws {
        let viewport = CGRect(x: 0, y: 100, width: 400, height: 300)
        let farLeft = CGPoint(x: -800, y: 250)
        let almostInView = CGPoint(x: 37, y: 250)
        let fullyInView = CGPoint(x: 120, y: 250)
        let farRight = CGPoint(x: 1_000, y: 250)
        let farUp = CGPoint(x: 200, y: -500)
        let badges = MapEdgeLayout.badges(for: [farLeft, almostInView, fullyInView, farRight, farUp], in: viewport, avoiding: [])
        let left = try #require(badges[0])
        let merging = try #require(badges[1])
        let right = try #require(badges[3])
        let top = try #require(badges[4])
        #expect(left.center.x == 14)
        #expect(left.target.x == 22)
        #expect(merging.compactness > 0 && merging.compactness < 1)
        #expect(badges[2] == nil)
        #expect(right.center.x == 386)
        #expect(top.center.y == 122)
    }

    @Test func nearbyBadgesAvoidRightControlsAndEachOther() throws {
        let viewport = CGRect(x: 0, y: 120, width: 390, height: 240)
        let controls = CGRect(x: 306, y: 206, width: 60, height: 80)
        let points = (0..<4).map { CGPoint(x: 700, y: 240 + $0) }
        let badges = try MapEdgeLayout.badges(for: points, in: viewport, avoiding: [controls]).map { try #require($0) }
        let targets = badges.map { CGRect(x: $0.target.x - 22, y: $0.target.y - 22, width: 44, height: 44) }
        for (index, target) in targets.enumerated() {
            #expect(viewport.contains(target))
            #expect(!controls.intersects(target))
            #expect(!targets.dropFirst(index + 1).contains(where: { $0.intersects(target) }))
        }
    }

    @Test func zoneGridLooksUpLandAndOmitsOcean() throws {
        let grid = try #require(TimeZoneGrid.bundled)
        #expect(grid.timeZone(latitude: 51.5074, longitude: -0.1278, accuracy: 15)?.identifier == "Europe/London")
        #expect(grid.timeZone(latitude: 35.6895, longitude: 139.6917, accuracy: 15)?.identifier == "Asia/Tokyo")
        #expect(grid.timeZone(latitude: 33.4484, longitude: -112.074, accuracy: 15)?.identifier == "America/Phoenix")
        #expect(grid.timeZone(latitude: 37.7749, longitude: -122.4194, accuracy: 15)?.identifier == "America/Los_Angeles")
        #expect(grid.timeZone(latitude: 0, longitude: -140, accuracy: 15) == nil)
        #expect(grid.timeZone(latitude: 200, longitude: 0, accuracy: 15) == nil)
    }

    @Test func localClockHonorsLocaleAndDaylightSaving() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let winter = Date(timeIntervalSince1970: 1_767_268_800)
        let summer = Date(timeIntervalSince1970: 1_783_000_800)
        let us = Locale(identifier: "en_US")
        let gb = Locale(identifier: "en_GB")
        let jan = try #require(RemoteClock(now: winter, zone: newYork, viewer: tokyo, locale: us))
        let july = try #require(RemoteClock(now: summer, zone: newYork, viewer: tokyo, locale: us))
        let july24Hour = try #require(RemoteClock(now: summer, zone: newYork, viewer: tokyo, locale: gb))
        #expect(jan.zone == "EST")
        #expect(july.zone == "EDT")
        #expect(jan.time.contains("AM") || jan.time.contains("PM"))
        #expect(!july24Hour.time.contains("AM") && !july24Hour.time.contains("PM"))
        #expect(RemoteClock(now: winter, zone: nil, viewer: tokyo, locale: us) == nil)
        #expect(RemoteClock(now: winter, zone: tokyo, viewer: tokyo, locale: us) == nil)
    }
}
