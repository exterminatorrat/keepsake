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

    @Test func cameraArcZoomsFromCurrentDistanceAndConvergesOnDestination() throws {
        let arc = try #require(MapFlight.arc(hop: 10_000_000, destination: 4_000))
        let distances = (0...24).map { arc.distance(from: 3_000, to: 4_000, at: Double($0) / 24) }
        #expect(distances[0] == 3_000)
        #expect(abs(distances[12] - arc.altitude) < 0.01)
        #expect(distances[24] == 4_000)
        #expect(zip(distances[0..<12], distances[1...12]).allSatisfy { $0 < $1 })
        #expect(zip(distances[12..<24], distances[13...24]).allSatisfy { $0 > $1 })
        #expect(MapFlight.routeFraction(at: 0) == 0)
        #expect(MapFlight.routeFraction(at: 0.5) == 0.5)
        #expect(MapFlight.routeFraction(at: 1) == 1)
        #expect(abs(MapFlight.longitude(from: 178, to: -178, fraction: 0.5)) == 180)
        #expect(MapFlight.longitude(from: 178, to: -178, fraction: 1) == -178)
    }

    @Test func onlyTheDestinationAndDeparturePrecedeOrdinaryPins() {
        let destination = MapFlight.pinOrder(isSelected: true, isDeparture: false)
        let departure = MapFlight.pinOrder(isSelected: false, isDeparture: true)
        let ordinary = MapFlight.pinOrder(isSelected: false, isDeparture: false)
        #expect(destination > departure)
        #expect(departure > ordinary)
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

    @Test func lowerLeftBadgeClearsAttributionDuringSheetTravel() throws {
        let viewport = CGRect(x: 0, y: 100, width: 390, height: 310)
        let legal = MapEdgeLayout.attribution(atFloor: 410, actualMapFloor: 434)
        let badges = MapEdgeLayout.badges(for: [CGPoint(x: -60, y: 650)], in: viewport, avoiding: [legal])
        let badge = try #require(badges[0])
        let touch = CGRect(x: badge.target.x - 22, y: badge.target.y - 22, width: 44, height: 44)
        #expect(viewport.contains(touch))
        #expect(!touch.intersects(legal))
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
