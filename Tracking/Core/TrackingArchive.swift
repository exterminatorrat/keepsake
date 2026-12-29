import Darwin
import Foundation

struct TrackingIntent: Codable, Equatable, Sendable {
    let recordingID: UUID
    let startedAt: Date
}

actor TrackingArchive: LocalCapturePersistence, LocalCaptureHistoryReading {
    private let namespace: PilotNamespace
    private var binding: BoundPilotStore
    private var spareURL: URL { namespace.root.appendingPathComponent("spare.space") }
    private var intentURL: URL { namespace.root.appendingPathComponent("recording.intent") }

    private init(namespace: PilotNamespace, binding: BoundPilotStore) {
        self.namespace = namespace
        self.binding = binding
    }

    @concurrent
    static func local(create: Bool) async throws -> TrackingArchive? {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let canonical = try PilotNamespace(systemApplicationSupport: support).support
        let namespace = PilotNamespace(
            support: canonical,
            profileID: UUID(uuid: (0x4a, 0xac, 0x12, 0x9a, 0x3e, 0x45, 0x44, 0x98,
                                   0xb9, 0xec, 0x8d, 0xdf, 0xb1, 0xf9, 0x71, 0x08)),
            profile: .tracking
        )
        return try await open(namespace, create: create)
    }

    @concurrent
    static func open(_ namespace: PilotNamespace, create: Bool) async throws -> TrackingArchive? {
        guard namespace.profile == .tracking else { throw RouteStoreError.ownerMismatch }
        let claimed = try namespace.hasClaim()
        guard claimed || create else { return nil }
        let binding = try await claimed ? namespace.openClaimed() : namespace.reserve()
        return TrackingArchive(namespace: namespace, binding: binding)
    }

    func reopen() async throws -> any LocalCapturePersistence {
        try binding.verify()
        await binding.store.close()
        binding = try await namespace.openClaimed()
        return self
    }

    func close() async { await binding.store.close() }

    func intent() throws -> TrackingIntent? {
        try binding.verify()
        var info = stat()
        guard lstat(intentURL.path, &info) == 0 else {
            guard errno == ENOENT else { throw RouteStoreError.unsafePath }
            return nil
        }
        try RouteStoreFiles.verifyProtection(at: intentURL, directory: false, seams: namespace.seams)
        try RouteStoreFiles.validateOwnedRegularFile(intentURL, requirePrivate: true, requireReadOnly: true)
        let data = try RouteStoreFiles.readStableRegularFile(at: intentURL, maximumBytes: 256).data
        return try JSONDecoder().decode(TrackingIntent.self, from: data)
    }

    func enable(_ intent: TrackingIntent) async throws {
        let control = try await readControl()
        guard control.activeEpoch == nil else { throw CapturePersistenceError.activeRecordingMismatch }
        try disable()
        try RouteStoreFiles.writeNewFile(JSONEncoder().encode(intent), at: intentURL, readOnly: true, seams: namespace.seams)
        try RouteStoreFiles.synchronizeDirectory(namespace.root)
        guard try self.intent() == intent else { throw CapturePersistenceError.invalidControlState }
        holdSpare()
    }

    // MARK: A full phone

    /// A few days of points. Photos and downloads can fill a phone in the middle of a trip.
    private static let spareBytes = 8 << 20
    private static let roomyBytes = 100 << 20

    /// Sets space aside while there is plenty, so recording can go on for a while when there is none.
    private func holdSpare() {
        guard !FileManager.default.fileExists(atPath: spareURL.path),
              let free = try? namespace.root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
              free >= Self.roomyBytes else { return }
        do { try RouteStoreFiles.writeNewFile(Data(count: Self.spareBytes), at: spareURL, readOnly: false, seams: namespace.seams) }
        catch { unlink(spareURL.path) }
    }

    /// Runs a save again on the space set aside if the phone is full.
    private func saving<T: Sendable>(_ operation: (RouteStore) async throws -> T) async throws -> T {
        do { return try await checked(operation) } catch CapturePersistenceError.notCommitted(.insufficientSpace) {
            guard unlink(spareURL.path) == 0 else { throw CapturePersistenceError.notCommitted(.insufficientSpace) }
            return try await checked(operation)
        }
    }

    func disable() throws {
        try binding.verify()
        guard unlink(intentURL.path) == 0 else {
            guard errno == ENOENT else { throw RouteStoreError.writeFailed }
            return
        }
        try RouteStoreFiles.synchronizeDirectory(namespace.root)
    }

    private func checked<T: Sendable>(_ operation: (RouteStore) async throws -> T) async throws -> T {
        let current = binding
        try current.verify()
        let result = try await operation(current.store.persistence)
        try current.verify()
        guard current.store.persistence === binding.store.persistence else { throw RouteStoreError.storeClosed }
        return result
    }

    func readControl() async throws -> CaptureControlSnapshot {
        try await checked { try await $0.readControl() }
    }

    func beginRecording(
        recordingID: UUID, expectedControlRevision: Int64, operationID: UUID
    ) async throws -> CaptureControlReceipt {
        guard try intent()?.recordingID == recordingID else { throw CapturePersistenceError.activeRecordingMismatch }
        return try await saving {
            try await $0.beginRecording(
                recordingID: recordingID, expectedControlRevision: expectedControlRevision, operationID: operationID
            )
        }
    }

    func appendBatch(
        _ samples: [RouteSample], epoch: CaptureEpoch, operationID: UUID, now: Date
    ) async throws -> CaptureBatchReceipt {
        try await saving { try await $0.appendBatch(samples, epoch: epoch, operationID: operationID, now: now) }
    }

    func stopRecording(
        epoch: CaptureEpoch, expectedControlRevision: Int64, operationID: UUID
    ) async throws -> CaptureControlReceipt {
        try await saving {
            try await $0.stopRecording(
                epoch: epoch, expectedControlRevision: expectedControlRevision, operationID: operationID
            )
        }
    }

    func lookupReceipt(operationID: UUID) async throws -> CaptureReceiptLookup {
        try await checked { try await $0.lookupReceipt(operationID: operationID) }
    }

    func reconcileSamples(_ samples: [RouteSample], epoch: CaptureEpoch) async throws -> [CaptureSampleReconciliation] {
        try await checked { try await $0.reconcileSamples(samples, epoch: epoch) }
    }

    func readPage(
        interval: CapturePageInterval, now: Date, limit: Int, cursor: CapturePageCursor?
    ) async throws -> CapturePage {
        try await checked { try await $0.readPage(interval: interval, now: now, limit: limit, cursor: cursor) }
    }

    func readSaved(after sequence: Int64, limit: Int, now: Date) async throws -> CaptureSavedPage {
        try await checked { try await $0.readSaved(after: sequence, limit: limit, now: now) }
    }

    func readLastSaved(before date: Date, now: Date) async throws -> CaptureSampleEnvelope? {
        try await checked { try await $0.readLastSaved(before: date, now: now) }
    }

    func clearHistory(expectedControlRevision: Int64, operationID: UUID) async throws -> CaptureClearReceipt {
        try await checked {
            try await $0.clearHistory(expectedControlRevision: expectedControlRevision, operationID: operationID)
        }
    }

    func prune(now: Date) async throws -> Bool {
        holdSpare()
        let receipt = try await checked {
            try await $0.pruneHistory(now: now, limit: CapturePersistenceLimits.maximumPruneRows, operationID: UUID())
        }
        return receipt.hasMore
    }
}
