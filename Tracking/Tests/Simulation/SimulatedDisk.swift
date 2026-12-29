import Foundation
@testable import KeepsakeTracking

/// The app's real protected store in a temporary folder, with faults on demand.
@MainActor
final class SimulatedDisk: Sendable {
    private let faults: DiskFaults
    private let fixture: Fixture

    init() throws {
        let faults = DiskFaults()
        self.faults = faults
        fixture = try Fixture { try faults.check($0) }
    }

    var isFull: Bool {
        get { faults.isFull }
        set { faults.isFull = newValue }
    }

    func failNextSave(_ point: RouteStoreFaultPoint, _ crash: @escaping () -> Void) { faults.crash(at: point, crash) }
    nonisolated func open(create: Bool) async throws -> TrackingArchive? { try await TrackingArchive.open(fixture.namespace, create: create) }

    /// iOS lets go of the files of an app that ended.
    func released(_ archives: [TrackingArchive], time: SimulatedTime) {
        Task { for archive in archives { await archive.close() } }
        time.settle()
    }

    func remove() { fixture.remove() }
}
