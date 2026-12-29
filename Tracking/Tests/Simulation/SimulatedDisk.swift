import Foundation
import Synchronization
@testable import KeepsakeTracking

/// The app's real protected store in a temporary folder, with faults on demand.
@MainActor
final class SimulatedDisk {
    private let faults: DiskFaults
    private let fixture: Fixture
    private nonisolated let archives = Mutex<[TrackingArchive]>([])

    init() throws {
        let faults = DiskFaults()
        self.faults = faults
        let fixture = try Fixture { try faults.check($0) }
        self.fixture = fixture
        let spare = fixture.namespace.root.appendingPathComponent("spare.space").path
        faults.holdsSpare = { FileManager.default.fileExists(atPath: spare) }
    }

    var isFull: Bool {
        get { faults.isFull }
        set { faults.isFull = newValue }
    }

    func failNextSave(_ point: RouteStoreFaultPoint, _ crash: @escaping () -> Void) { faults.crash(at: point, crash) }

    nonisolated func open(create: Bool) async throws -> TrackingArchive? {
        let archive = try await TrackingArchive.open(fixture.namespace, create: create)
        if let archive { archives.withLock { $0.append(archive) } }
        return archive
    }

    /// iOS lets go of the files of an app that ended.
    func released(_ time: SimulatedTime) {
        let open = archives.withLock { archives in
            defer { archives = [] }
            return archives
        }
        Task { for archive in open { await archive.close() } }
        time.settle()
    }

    /// Everything on the disk, read by a new copy of the app.
    func rows(_ time: SimulatedTime) -> [CaptureSampleEnvelope] {
        var rows: [CaptureSampleEnvelope] = []
        time.use {
            Task {
                guard let archive = try? await open(create: false) else { return }
                while let page = try? await archive.readSaved(after: rows.last?.sequence ?? 0, limit: 256, now: time.date),
                      !page.items.isEmpty { rows += page.items }
            }
            time.settle()
            released(time)
        }
        return rows
    }

    func remove() { fixture.remove() }
}
