import Darwin
import Foundation

enum PilotProfileError: Error {
    case unavailable
    case recoveryDisabled
}

struct PilotNamespace: Sendable {
    static let localProfileID = UUID(uuid: (0x54, 0x7A, 0x11, 0x0F, 0x17, 0xE1, 0x4A, 0x65,
                                          0x88, 0x5C, 0x26, 0x0C, 0xD9, 0xD9, 0xDC, 0xBC))

    let support: URL
    let profileID: UUID
    let seams: RouteStoreSeams

    init(support: URL, profileID: UUID = PilotNamespace.localProfileID, seams: RouteStoreSeams = RouteStoreSeams()) {
        self.support = support
        self.profileID = profileID
        self.seams = seams
    }

    var root: URL { support.appendingPathComponent("RecorderPilot-v1", isDirectory: true) }
    var claim: URL { support.appendingPathComponent("RecorderPilot-v1.owner") }
    private var ownerBytes: Data { Data(profileID.uuidString.lowercased().utf8) }

    func hasClaim() throws -> Bool {
        try RouteStoreFiles.validateOwnedDirectory(support, requirePrivate: false)
        let claimed = try exists(claim)
        guard claimed == (try exists(root)) else { throw PilotProfileError.unavailable }
        return claimed
    }

    @concurrent
    func reserve() async throws -> BoundPilotStore {
        guard try !hasClaim() else { throw PilotProfileError.unavailable }
        try RouteStoreFiles.writeNewFile(ownerBytes, at: claim, readOnly: true, seams: seams)
        _ = try RouteStoreFiles.prepareNewRoot(root, seams: seams)
        let verify = try makeVerifier()
        let store = try AccountCaptureStore.createNew(for: profileID, in: root, seams: seams)
        return BoundPilotStore(store: store, verify: verify)
    }

    @concurrent
    func openClaimed() async throws -> BoundPilotStore {
        let verify = try makeVerifier()
        let store = try AccountCaptureStore.openExisting(for: profileID, in: root, seams: seams)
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
                throw PilotProfileError.unavailable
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
