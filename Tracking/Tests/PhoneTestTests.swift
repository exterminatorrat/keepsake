import Foundation
import Testing
@testable import KeepsakeTracking

struct PhoneTestTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(
        _ second: Double, _ kind: PhoneTestEntry.Kind, _ text: String = "", moving: Bool? = nil,
        battery: Double? = nil, background: Bool = true, lowPower: Bool = false
    ) -> PhoneTestEntry {
        var entry = PhoneTestEntry(at: start.addingTimeInterval(second), kind: kind, text: text)
        entry.moving = moving
        entry.battery = battery
        entry.background = background
        entry.lowPower = lowPower
        return entry
    }

    @Test func aSwipeIsFollowedUntilIOSStartsTheAppAgain() throws {
        let summary = PhoneTestSummary([
            entry(0, .launch), entry(1, .screen, PhoneTestSummary.opened, background: false),
            entry(10, .point, moving: true), entry(20, .point, moving: true),
            entry(25, .mark, PhoneTestSummary.closing), entry(27, .point, moving: true),
            entry(325, .launch), entry(326, .wake, "significantChange"), entry(330, .point, moving: true, lowPower: true),
        ])
        let back = try #require(summary.returns.first)
        #expect(back.relaunch == 300 && back.point == 305 && !back.openedByHand)
        #expect(summary.launches == ["by hand": 1, "by iOS": 1])
        #expect(summary.wakes == ["significantChange": 1])
        #expect(summary.gaps.map(\.seconds) == [303] && summary.gaps.first?.lowPower == true)
        #expect(summary.points == 4 && summary.lowPowerPoints == 1)
    }

    @Test func openingItByHandIsNotCountedAsARelaunch() throws {
        let summary = PhoneTestSummary([
            entry(0, .mark, PhoneTestSummary.closing), entry(4000, .launch),
            entry(4002, .screen, PhoneTestSummary.opened, background: false), entry(4005, .point, moving: false),
            entry(9000, .launch),
        ])
        let back = try #require(summary.returns.first)
        #expect(back.openedByHand && back.relaunch == nil && back.point == 4005)
    }

    @Test func aStillPhoneHasNoGapsAndChargingIsNotUse() {
        var plugged = entry(7200, .point, moving: false, battery: 0.9)
        plugged.charging = true
        let summary = PhoneTestSummary([
            entry(0, .point, moving: false, battery: 0.8), entry(3600, .point, moving: false, battery: 0.75), plugged,
            entry(7300, .mark, "Life360 behind"),
        ])
        #expect(summary.gaps.isEmpty)
        #expect(abs(summary.batteryUsed - 0.05) < 0.001 && summary.unpluggedHours == 1)
        #expect(summary.notes.first?.age == 100)
    }

    @MainActor
    @Test func theLogSurvivesAHalfWrittenLineAndLeavesNothingWhenErased() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "phone-test-\(UUID()).jsonl")
        let log = PhoneTestLog(url: url)
        #expect(!log.isOn)
        log.begin()
        log.mark("Got out")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"at":12"#.utf8))
        try handle.close()
        #expect(log.entries().map(\.text) == [PhoneTestSummary.opened, "Got out"])
        #expect(PhoneTestLog(url: url).isOn)
        log.erase()
        #expect(!log.isOn && !FileManager.default.fileExists(atPath: url.path))
    }
}
