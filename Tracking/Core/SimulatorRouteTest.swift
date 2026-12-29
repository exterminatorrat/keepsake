#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Lets `Simulation/simulator-routes.sh` drive the real app in Apple's simulator. A file marks the test, because
/// a launch by iOS brings no arguments. The simulator can't protect files, so here alone the store takes that on trust.
@MainActor
enum SimulatorRouteTest {
    static let isOn = FileManager.default.fileExists(atPath: URL.documentsDirectory.appending(path: "route-test").path)

    static func tracker() -> TrackingService {
        guard isOn else { return TrackingService() }
        return TrackingService(openArchive: { create in
            let protection: @Sendable (URL) throws -> FileProtectionType? = { _ in .completeUntilFirstUserAuthentication }
            let seams = RouteStoreSeams(
                protectAndVerify: { try RouteStoreFiles.protectAndVerify($0, as: $1, readProtection: protection) },
                readProtection: protection
            )
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            return try await TrackingArchive.open(
                PilotNamespace(support: support, seams: seams, profile: .tracking), create: create
            )
        })
    }

    /// Stands in for the tap on Start.
    static func opened(_ tracker: TrackingService, _ log: PhoneTestLog) async {
        guard isOn else { return }
        log.begin()
        // The app is still reading its storage when it opens. Start counts only after that, as for a person.
        for _ in 0..<20 where tracker.state != .recording && tracker.state != .permissionRequired {
            await tracker.restore()
            await tracker.start()
            try? await Task.sleep(for: .milliseconds(500))
        }
        log.screen("State \(tracker.state)")
    }
}
#endif
