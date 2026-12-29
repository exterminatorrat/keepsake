import Darwin
import Foundation

enum PilotProfileError: Error {
    case unavailable
    case recoveryDisabled
}

struct PilotDiagnostic: Error, Equatable, Sendable {
    enum Stage: String, Equatable, Sendable {
        case bundle, support, claimCheck = "claim-check"
        case reserveClaim = "reserve-claim", reserveRoot = "reserve-root", ownerProof = "owner-proof"
        case accountCreate = "account-create", accountOpen = "account-open"
        case controlRead = "control-read", begin, append, stop, boundRecheck = "bound-recheck"
    }

    enum Reason: String, Equatable, Sendable {
        case unknown, configuration, path, collision, owner, protection, backup, capacity, lock, integrity, io, closed
        case claimOnly = "claim-only", rootOnly = "root-only", outcomeUncertain = "outcome-uncertain"
    }

    let stage: Stage
    let reason: Reason
    var code: String { "\(stage.rawValue)/\(reason.rawValue)" }

    init(stage: Stage, reason: Reason) {
        self.stage = stage
        self.reason = reason
    }

    init(stage: Stage, error: any Error) {
        if let diagnostic = error as? Self {
            self = diagnostic
        } else if let error = error as? RouteStoreError {
            self.init(stage: stage, reason: Self.reason(for: error))
        } else if let error = error as? CapturePersistenceError {
            switch error {
            case .unavailable(let underlying), .notCommitted(let underlying):
                self.init(stage: stage, reason: Self.reason(for: underlying))
            case .invalidControlState:
                self.init(stage: stage, reason: .integrity)
            case .outcomeUncertain:
                self.init(stage: stage, reason: .outcomeUncertain)
            default:
                self.init(stage: stage, reason: .unknown)
            }
        } else {
            self.init(stage: stage, reason: .unknown)
        }
    }

    static func at<T>(_ stage: Stage, _ operation: () throws -> T) throws -> T {
        do {
            return try operation()
        } catch {
            throw Self(stage: stage, error: error)
        }
    }

    private static func reason(for error: RouteStoreError) -> Reason {
        switch error {
        case .unsafePath: .path
        case .destinationExists: .collision
        case .ownerMismatch: .owner
        case .protectionFailed: .protection
        case .backupExclusionFailed: .backup
        case .insufficientSpace: .capacity
        case .lockUnavailable: .lock
        case .manifestMissing, .invalidManifest, .incompleteAccountStore, .unsupportedSchema, .corruptDatabase: .integrity
        case .writeFailed: .io
        case .storeClosed: .closed
        case .commitOutcomeUncertain: .outcomeUncertain
        default: .unknown
        }
    }
}

struct PilotNamespace: Sendable {
    enum Profile: String, Sendable {
        case pilot = "RecorderPilot-v1"
        case tracking = "LocalTracking-v1"
    }

    static let localProfileID = UUID(uuid: (0x54, 0x7A, 0x11, 0x0F, 0x17, 0xE1, 0x4A, 0x65,
                                          0x88, 0x5C, 0x26, 0x0C, 0xD9, 0xD9, 0xDC, 0xBC))

    let support: URL
    let profileID: UUID
    let seams: RouteStoreSeams
    let profile: Profile

    init(support: URL, profileID: UUID = PilotNamespace.localProfileID, seams: RouteStoreSeams = RouteStoreSeams(),
         profile: Profile = .pilot) {
        self.support = support
        self.profileID = profileID
        self.seams = seams
        self.profile = profile
    }

    init(systemApplicationSupport support: URL, trustedAlias: String = "/var",
         canonicalAncestor: String = "/private/var") throws {
        guard support.isFileURL, support.host == nil || support.host == "" || support.host == "localhost" else {
            throw RouteStoreError.unsafePath
        }
        let path = support.path
        guard path.hasPrefix(trustedAlias + "/") else {
            self.init(support: support)
            return
        }

        guard let resolved = realpath(trustedAlias, nil) else {
            throw RouteStoreError.unsafePath
        }
        defer { Darwin.free(resolved) }
        guard String(cString: resolved) == canonicalAncestor else {
            throw RouteStoreError.unsafePath
        }

        let canonicalPath = canonicalAncestor + String(path.dropFirst(trustedAlias.count))
        let canonicalSupport = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        guard canonicalSupport.path == canonicalPath else {
            throw RouteStoreError.unsafePath
        }
        self.init(support: canonicalSupport)
    }

    var root: URL { support.appendingPathComponent(profile.rawValue, isDirectory: true) }
    var claim: URL { support.appendingPathComponent(profile.rawValue + ".owner") }
    private var ownerBytes: Data { Data(profileID.uuidString.lowercased().utf8) }

    func hasClaim() throws -> Bool {
        try PilotDiagnostic.at(.claimCheck) {
            try RouteStoreFiles.validateOwnedDirectory(support, requirePrivate: false)
            let claimed = try exists(claim)
            guard claimed == (try exists(root)) else {
                throw PilotDiagnostic(stage: .claimCheck, reason: claimed ? .claimOnly : .rootOnly)
            }
            return claimed
        }
    }

    @concurrent
    func reserve() async throws -> BoundPilotStore {
        guard try !hasClaim() else { throw PilotDiagnostic(stage: .reserveClaim, reason: .collision) }
        try PilotDiagnostic.at(.reserveClaim) {
            try RouteStoreFiles.writeNewFile(ownerBytes, at: claim, readOnly: true, seams: seams)
        }
        _ = try PilotDiagnostic.at(.reserveRoot) {
            try RouteStoreFiles.prepareNewRoot(root, seams: seams)
        }
        let verify = try PilotDiagnostic.at(.ownerProof) { try makeVerifier() }
        let store = try PilotDiagnostic.at(.accountCreate) {
            try AccountCaptureStore.createNew(for: profileID, in: root, seams: seams)
        }
        return BoundPilotStore(store: store, verify: verify)
    }

    @concurrent
    func openClaimed() async throws -> BoundPilotStore {
        let verify = try PilotDiagnostic.at(.ownerProof) { try makeVerifier() }
        let store = try PilotDiagnostic.at(.accountOpen) {
            try AccountCaptureStore.openExisting(for: profileID, in: root, seams: seams)
        }
        return BoundPilotStore(store: store, verify: verify)
    }

    private func makeVerifier() throws -> @Sendable () throws -> Void {
        let rootIdentity = try RouteStoreFiles.captureIdentity(at: root, directory: true)
        let claimIdentity = try RouteStoreFiles.captureIdentity(at: claim, directory: false)
        let verify: @Sendable () throws -> Void = { [self] in
            try RouteStoreFiles.verifyProtection(at: root, directory: true, seams: seams)
            try RouteStoreFiles.verifyIdentity(at: root, matches: rootIdentity, directory: true)
            try RouteStoreFiles.verifyProtection(at: claim, directory: false, seams: seams)
            try RouteStoreFiles.validateOwnedRegularFile(claim, requirePrivate: true, requireReadOnly: true)
            guard try RouteStoreFiles.readStableRegularFile(at: claim, maximumBytes: 36).data == ownerBytes else {
                throw PilotDiagnostic(stage: .ownerProof, reason: .owner)
            }
            try RouteStoreFiles.verifyIdentity(at: claim, matches: claimIdentity, directory: false)
        }
        try verify()
        return verify
    }

    private func exists(_ url: URL) throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) == 0 { return true }
        guard errno == ENOENT else { throw PilotProfileError.unavailable }
        return false
    }
}

struct BoundPilotStore: Sendable {
    let store: AccountCaptureStore
    let verify: @Sendable () throws -> Void
}
