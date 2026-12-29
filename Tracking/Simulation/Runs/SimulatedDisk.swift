import Foundation
@testable import KeepsakeTracking

/// The same face as the Mac tests' disk, on the stand-in store.
@MainActor
final class SimulatedDisk {
    private let faults = DiskFaults()
    private let memory: MemoryDisk

    init() throws {
        let faults = faults
        let memory = MemoryDisk { try faults.check($0) }
        self.memory = memory
        faults.holdsSpare = { [unowned memory] in memory.hasSpare }
    }

    var isFull: Bool {
        get { faults.isFull }
        set { faults.isFull = newValue }
    }

    func failNextSave(_ point: RouteStoreFaultPoint, _ crash: @escaping () -> Void) { faults.crash(at: point, crash) }
    nonisolated func open(create: Bool) async throws -> TrackingArchive? { try await TrackingArchive.open(memory, create: create) }
    func released(_ archives: [TrackingArchive], time: SimulatedTime) { memory.release() }
    func remove() {}
    func rows(_ time: SimulatedTime) -> [CaptureSampleEnvelope] { memory.rows }
}
