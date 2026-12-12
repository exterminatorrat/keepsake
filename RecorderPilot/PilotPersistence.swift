import Foundation

enum PilotCaptureEvent: Sendable {
    case received
    case saved(count: Int, observedAt: Date, confirmedAt: Date)
    case profileUnavailable(PilotDiagnostic)
}

struct PilotPersistence: LocalCapturePersistence {
    let bound: BoundPilotStore
    let now: @Sendable () -> Date
    let report: @MainActor @Sendable (PilotCaptureEvent) -> Void

    func readControl() async throws -> CaptureControlSnapshot {
        try await checked(.controlRead) { try await bound.store.persistence.readControl() }
    }

    func beginRecording(
        recordingID: UUID, expectedControlRevision: Int64, operationID: UUID
    ) async throws -> CaptureControlReceipt {
        try await checked(.begin) {
            try await bound.store.persistence.beginRecording(
                recordingID: recordingID, expectedControlRevision: expectedControlRevision, operationID: operationID
            )
        }
    }

    func appendBatch(
        _ samples: [RouteSample], epoch: CaptureEpoch, operationID: UUID, now: Date
    ) async throws -> CaptureBatchReceipt {
        let receipt = try await checked(.append) {
            await report(.received)
            try await verify()
            return try await bound.store.persistence.appendBatch(
                samples, epoch: epoch, operationID: operationID, now: now
            )
        }
        let storedIDs = Set(receipt.items.filter { $0.disposition == .stored }.map(\.sampleID))
        if let latest = samples.filter({ storedIDs.contains($0.id) }).map(\.observedAt).max() {
            await report(.saved(count: storedIDs.count, observedAt: latest, confirmedAt: self.now()))
        }
        return receipt
    }

    func stopRecording(
        epoch: CaptureEpoch, expectedControlRevision: Int64, operationID: UUID
    ) async throws -> CaptureControlReceipt {
        try await checked(.stop) {
            try await bound.store.persistence.stopRecording(
                epoch: epoch, expectedControlRevision: expectedControlRevision, operationID: operationID
            )
        }
    }

    func clearHistory(expectedControlRevision: Int64, operationID: UUID) async throws -> CaptureClearReceipt {
        throw PilotProfileError.recoveryDisabled
    }

    func lookupReceipt(operationID: UUID) async throws -> CaptureReceiptLookup {
        throw PilotProfileError.recoveryDisabled
    }

    func reconcileSamples(_ samples: [RouteSample], epoch: CaptureEpoch) async throws -> [CaptureSampleReconciliation] {
        throw PilotProfileError.recoveryDisabled
    }

    private func checked<T: Sendable>(_ stage: PilotDiagnostic.Stage, _ operation: () async throws -> T) async throws -> T {
        try await verify()
        let result: T
        do {
            result = try await operation()
        } catch let error as CapturePersistenceError {
            switch error {
            case .unavailable, .notCommitted:
                await report(.profileUnavailable(PilotDiagnostic(stage: stage, error: error)))
            default:
                break
            }
            throw error
        }
        try await verify()
        return result
    }

    private func verify() async throws {
        do {
            try bound.verify()
        } catch {
            await report(.profileUnavailable(PilotDiagnostic(stage: .boundRecheck, error: error)))
            throw PilotProfileError.unavailable
        }
    }
}
