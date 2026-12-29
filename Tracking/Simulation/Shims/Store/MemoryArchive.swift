import CoreLocation
import Foundation

// Stands in for the SQLite store, which needs Apple's systems. It keeps the same rules for order, repeats,
// receipts and faults. The Mac tests run the same simulation on the real store.

enum RouteStoreFaultPoint: String, Hashable, Sendable {
    case beforeTransactionWrite, beforeTransactionCommit, afterTransactionCommit
}

enum RouteStoreError: Error, Equatable, Sendable {
    case storeClosed, unreadableSource, insufficientSpace, writeFailed, commitOutcomeUncertain
}

enum SampleIngestResult: Codable, Equatable, Sendable { case stored, duplicate, outOfOrder, invalid, expired }

struct TrackingIntent: Codable, Equatable, Sendable {
    let recordingID: UUID
    let startedAt: Date
}

/// What is on the phone's disk. It outlives the app.
final class MemoryDisk: @unchecked Sendable {
    fileprivate struct State {
        var intent: TrackingIntent?
        var revision: Int64 = 0
        var active: CaptureEpoch?
        var control: CaptureControlReceipt?
        var clear: CaptureClearReceipt?
        var deletion: Int64 = 0
        var cleared: Int64 = 0
        var sequence: Int64 = 0
        var rows: [CaptureSampleEnvelope] = []
        var ids: Set<UUID> = []
        var prints: Set<RouteSampleFingerprint> = []
        var receipts: [UUID: CaptureReceipt] = [:]
        var receiptOrder: [UUID] = []
    }

    fileprivate var state = State()
    fileprivate var isClaimed = false
    fileprivate var openID: UUID?
    /// Space set aside for a full phone, as the real archive keeps it.
    private(set) var hasSpare = false
    let fault: @Sendable (RouteStoreFaultPoint) throws -> Void

    init(fault: @escaping @Sendable (RouteStoreFaultPoint) throws -> Void) { self.fault = fault }

    var rows: [CaptureSampleEnvelope] { state.rows }
    /// The app ended, so its lock is gone.
    func release() { openID = nil }
    func holdSpare() { hasSpare = true }
    func freeSpare() -> Bool {
        defer { hasSpare = false }
        return hasSpare
    }
}

actor TrackingArchive: LocalCapturePersistence {
    private let disk: MemoryDisk
    private var openID: UUID

    private init(_ disk: MemoryDisk, _ openID: UUID) {
        self.disk = disk
        self.openID = openID
    }

    static func local(create: Bool) async throws -> TrackingArchive? { nil }

    @concurrent
    static func open(_ disk: MemoryDisk, create: Bool) async throws -> TrackingArchive? {
        guard disk.isClaimed || create else { return nil }
        guard disk.openID == nil else { throw RouteStoreError.storeClosed }
        disk.isClaimed = true
        let id = UUID()
        disk.openID = id
        return TrackingArchive(disk, id)
    }

    func reopen() async throws -> any LocalCapturePersistence {
        openID = UUID()
        disk.openID = openID
        return self
    }

    func close() async { if disk.openID == openID { disk.openID = nil } }

    func intent() throws -> TrackingIntent? { try read { $0.intent } }

    func enable(_ intent: TrackingIntent) async throws {
        guard try read({ $0.active }) == nil else { throw CapturePersistenceError.activeRecordingMismatch }
        disk.state.intent = intent
        disk.holdSpare()
    }

    func disable() throws { disk.state.intent = nil }

    private func read<T>(_ body: (MemoryDisk.State) throws -> T) throws -> T {
        guard disk.openID == openID else { throw CapturePersistenceError.unavailable(.storeClosed) }
        return try body(disk.state)
    }

    private func write<T>(_ id: UUID, _ body: (inout MemoryDisk.State) throws -> T) throws -> T {
        guard disk.openID == openID else { throw CapturePersistenceError.notCommitted(.storeClosed) }
        do {
            do { try disk.fault(.beforeTransactionWrite) } catch RouteStoreError.insufficientSpace where disk.freeSpare() {
                try disk.fault(.beforeTransactionWrite)
            }
            // Changed in place, because copying months of rows for each save would take most of the run.
            let result = try body(&disk.state)
            return result
        } catch let error as RouteStoreError {
            throw CapturePersistenceError.notCommitted(error)
        }
    }

    private func beforeCommit() throws { try disk.fault(.beforeTransactionCommit) }

    private func afterCommit(_ id: UUID) throws {
        do { try disk.fault(.afterTransactionCommit) } catch {
            disk.openID = nil
            throw CapturePersistenceError.outcomeUncertain(id)
        }
    }

    func readControl() async throws -> CaptureControlSnapshot {
        try read {
            CaptureControlSnapshot(
                revision: $0.revision, activeEpoch: $0.active, lastControlReceipt: $0.control,
                deletionRevision: $0.deletion, clearedThroughSequence: $0.cleared, lastClearReceipt: $0.clear
            )
        }
    }

    private func known(_ id: UUID, _ digest: String) throws -> CaptureReceipt? {
        guard let receipt = disk.state.receipts[id] else { return nil }
        let same = switch receipt {
        case .control(let value): value.commandDigest
        case .batch(let value): value.commandDigest
        case .clear(let value): value.commandDigest
        case .prune(let value): value.commandDigest
        }
        guard same == digest else { throw CapturePersistenceError.operationConflict }
        return receipt
    }

    private static func keep(_ receipt: CaptureReceipt, _ id: UUID, in state: inout MemoryDisk.State) {
        state.receipts[id] = receipt
        state.receiptOrder.append(id)
        if state.receiptOrder.count > CapturePersistenceLimits.maximumReceiptCount {
            state.receipts[state.receiptOrder.removeFirst()] = nil
        }
    }

    func beginRecording(
        recordingID: UUID, expectedControlRevision: Int64, operationID: UUID
    ) async throws -> CaptureControlReceipt {
        guard try intent()?.recordingID == recordingID else { throw CapturePersistenceError.activeRecordingMismatch }
        let digest = CaptureCommandDigest.begin(recordingID: recordingID, expectedControlRevision: expectedControlRevision)
        if case .control(let receipt) = try known(operationID, digest) { return receipt }
        let receipt = try write(operationID) { state in
            guard state.revision == expectedControlRevision else { throw CapturePersistenceError.staleControlRevision }
            guard state.active.map({ $0.recordingID == recordingID }) ?? true else {
                throw CapturePersistenceError.activeRecordingMismatch
            }
            try beforeCommit()
            state.revision += 1
            let epoch = CaptureEpoch(recordingID: recordingID, revision: state.revision)
            let receipt = CaptureControlReceipt(
                operationID: operationID, kind: .begin, epoch: epoch, controlRevision: state.revision, commandDigest: digest
            )
            state.active = epoch
            state.control = receipt
            Self.keep(.control(receipt), operationID, in: &state)
            return receipt
        }
        try afterCommit(operationID)
        return receipt
    }

    func appendBatch(
        _ samples: [RouteSample], epoch: CaptureEpoch, operationID: UUID, now: Date
    ) async throws -> CaptureBatchReceipt {
        let digest = CaptureCommandDigest.batch(epoch: epoch, input: try CaptureBatchInput(samples: samples))
        if case .batch(let receipt) = try known(operationID, digest) { return receipt }
        let receipt = try write(operationID) { state in
            guard state.active == epoch else { throw CapturePersistenceError.staleEpoch }
            try beforeCommit()
            var items: [CaptureSampleResult] = []
            for sample in samples {
                let result: SampleIngestResult = if !sample.isValid || sample.observedAt > now.addingTimeInterval(60)
                    || sample.recordingID != epoch.recordingID { .invalid }
                else if sample.observedAt < now.addingTimeInterval(-90 * 86_400) { .expired }
                else if state.ids.contains(sample.id) || state.prints.contains(sample.fingerprint) { .duplicate }
                else if let last = state.rows.last, sample.observedAt <= last.sample.observedAt { .outOfOrder }
                else { .stored }
                if result == .stored {
                    state.sequence += 1
                    state.rows.append(CaptureSampleEnvelope(sample: sample, epoch: epoch, sequence: state.sequence))
                    state.ids.insert(sample.id)
                    state.prints.insert(sample.fingerprint)
                }
                items.append(CaptureSampleResult(sampleID: sample.id, disposition: result))
            }
            let receipt = CaptureBatchReceipt(operationID: operationID, epoch: epoch, commandDigest: digest, items: items)
            Self.keep(.batch(receipt), operationID, in: &state)
            return receipt
        }
        try afterCommit(operationID)
        return receipt
    }

    func stopRecording(
        epoch: CaptureEpoch, expectedControlRevision: Int64, operationID: UUID
    ) async throws -> CaptureControlReceipt {
        let digest = CaptureCommandDigest.stop(epoch: epoch, expectedControlRevision: expectedControlRevision)
        if case .control(let receipt) = try known(operationID, digest) { return receipt }
        let receipt = try write(operationID) { state in
            guard state.revision == expectedControlRevision else { throw CapturePersistenceError.staleControlRevision }
            guard state.active == epoch else { throw CapturePersistenceError.staleEpoch }
            try beforeCommit()
            state.revision += 1
            let receipt = CaptureControlReceipt(
                operationID: operationID, kind: .stop, epoch: epoch, controlRevision: state.revision, commandDigest: digest
            )
            state.active = nil
            state.control = receipt
            Self.keep(.control(receipt), operationID, in: &state)
            return receipt
        }
        try afterCommit(operationID)
        return receipt
    }

    func clearHistory(expectedControlRevision: Int64, operationID: UUID) async throws -> CaptureClearReceipt {
        throw CapturePersistenceError.invalidHistoryRequest
    }

    func lookupReceipt(operationID: UUID) async throws -> CaptureReceiptLookup {
        try read { $0.receipts[operationID].map { .found($0) } ?? .unavailable }
    }

    func reconcileSamples(_ samples: [RouteSample], epoch: CaptureEpoch) async throws -> [CaptureSampleReconciliation] {
        try read { state in
            samples.map { sample in
                let row = state.rows.reversed().first { $0.sample.id == sample.id }
                return CaptureSampleReconciliation(
                    sampleID: sample.id,
                    match: row.map { $0.sample == sample && $0.epoch == epoch ? .matching : .conflicting } ?? .absentOrExpired
                )
            }
        }
    }

    /// First row that isn't before `date`. Rows are always in time order.
    private static func index(of date: Date, in rows: [CaptureSampleEnvelope]) -> Int {
        var low = 0, high = rows.count
        while low < high {
            let middle = (low + high) / 2
            if rows[middle].sample.observedAt < date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    func readPage(
        interval: CapturePageInterval, now: Date, limit: Int, cursor: CapturePageCursor?
    ) async throws -> CapturePage {
        try read { state in
            guard limit <= CapturePersistenceLimits.maximumPageRows else { throw CapturePersistenceError.invalidHistoryRequest }
            var from = Self.index(of: interval.start, in: state.rows)
            if let cursor {
                guard cursor.storeOpenID == openID, cursor.deletionRevision == state.deletion else {
                    throw CapturePersistenceError.cursorInvalidated
                }
                from = Self.index(of: cursor.lastObservedAt, in: state.rows) + 1
            }
            let to = Self.index(of: interval.end, in: state.rows)
            guard from < to else { return CapturePage(items: [], encodedPayloadBytes: 0, nextCursor: nil) }
            let items = Array(state.rows[from..<min(to, from + limit)])
            let next = from + limit < to ? CapturePageCursor(
                storeOpenID: openID, interval: interval, queryNow: now, highWaterSequence: state.sequence,
                deletionRevision: state.deletion, lastObservedAt: items.last!.sample.observedAt, lastSequence: items.last!.sequence
            ) : nil
            return CapturePage(items: items, encodedPayloadBytes: 0, nextCursor: next)
        }
    }

    func readSaved(after sequence: Int64, limit: Int, now: Date) async throws -> CaptureSavedPage {
        try read { state in
            let items = Array(state.rows.lazy.filter { $0.sequence > sequence }.prefix(limit))
            return CaptureSavedPage(items: items, lastSequence: state.sequence, clearedThroughSequence: state.cleared)
        }
    }

    func readLastSaved(before date: Date, now: Date) async throws -> CaptureSampleEnvelope? {
        try read { state in
            let index = Self.index(of: date, in: state.rows)
            return index > 0 ? state.rows[index - 1] : nil
        }
    }

    func prune(now: Date) async throws -> Bool {
        if (try? disk.fault(.beforeTransactionWrite)) != nil { disk.holdSpare() }
        return false
    }
}

extension TrackingArchive: LocalCaptureHistoryReading {}

protocol LocalCaptureHistoryReading: Sendable {
    func readPage(interval: CapturePageInterval, now: Date, limit: Int, cursor: CapturePageCursor?) async throws -> CapturePage
}

/// Only named by older code that the tracker doesn't use.
struct RouteLoadResult: Sendable {}

actor RouteRepository {
    func load() async throws -> RouteLoadResult { RouteLoadResult() }
    func append(_ sample: RouteSample, now: Date) async throws -> SampleIngestResult { .invalid }
    func clear() async throws {}
}
