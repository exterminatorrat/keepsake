import Foundation
import Testing
@testable import KeepsakeTracking

@MainActor
struct MemberRingSlotsTests {
    @Test func groupSlotsSurviveRenamesAndListReordering() throws {
        let suite = "MemberRingSlotsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let group = UUID()
        let people = (0..<7).map { Person(id: UUID(), name: "Person \($0)", sharing: .on) }
        let first = MemberRingSlots(group: group, orderedPeople: people, defaults: defaults)
        #expect(people.map { first.values[$0.id.uuidString] } == [0, 1, 2, 3, 4, 5, 0])

        let renamed = Person(id: people[2].id, name: "Renamed", sharing: .on)
        let reordered = [renamed] + people.filter { $0.id != renamed.id }.reversed()
        let reloaded = MemberRingSlots(group: group, orderedPeople: reordered, defaults: defaults)
        #expect(reloaded.values == first.values)

        let otherGroup = MemberRingSlots(group: UUID(), orderedPeople: reordered, defaults: defaults)
        #expect(otherGroup.values[renamed.id.uuidString] == 0)
    }

    @Test func aNewMemberReceivesTheFirstAvailableSlot() throws {
        let suite = "MemberRingSlotsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let group = UUID()
        let people = (0..<6).map { Person(id: UUID(), name: "Person \($0)", sharing: .on) }
        _ = MemberRingSlots(group: group, orderedPeople: people, defaults: defaults)
        let newcomer = Person(id: UUID(), name: "New person", sharing: .on)
        let updated = MemberRingSlots(group: group, orderedPeople: Array(people.dropFirst()) + [newcomer], defaults: defaults)
        #expect(updated.values[newcomer.id.uuidString] == 0)
        #expect(updated.values[people[1].id.uuidString] == 1)
    }
}
