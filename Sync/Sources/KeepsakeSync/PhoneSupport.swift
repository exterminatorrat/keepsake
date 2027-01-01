#if os(iOS)
import Foundation
import Network
import UIKit

// This file needs a phone or simulator. The Linux tests don't build it.

/// Creates the queue's folder so that it opens while the phone is locked and stays out of backups.
public enum OutboxFolder {
    public static func open() throws -> Outbox {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = support.appendingPathComponent("Sync", isDirectory: true)
        // Readable from the first unlock after a restart, because locations arrive with the screen locked.
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: protection)
        try FileManager.default.setAttributes(protection, ofItemAtPath: folder.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return try Outbox.open(at: folder.appendingPathComponent("queue.sqlite"))
    }
}

/// Requests that wait for nothing, keep nothing on disk and never follow a redirect with the sign-in attached.
public enum PlainRequests {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }

    public static func fetch() -> Fetch {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        return { try await session.data(for: $0) }
    }
}

/// Connects the queue to the phone: the connection, the app opening, the battery and iOS's background time.
/// Keep one for as long as the app runs.
@MainActor
public final class PhoneSync {
    private let engine: SyncEngine
    private let monitor = NWPathMonitor()
    /// The Wi-Fi or mobile connection in use, or nil without one.
    private var connection: String?

    public init(engine: SyncEngine) {
        self.engine = engine
        UIDevice.current.isBatteryMonitoringEnabled = true
        monitor.pathUpdateHandler = { [weak self] path in
            let connection = path.status == .satisfied ? path.availableInterfaces.first?.name ?? "" : nil
            Task { @MainActor in self?.connectionChanged(to: connection) }
        }
        monitor.start(queue: .main)
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.wake(.opened) }
        }
    }

    /// Also when Wi-Fi gives way to mobile data, because a request on the old one would only time out.
    private func connectionChanged(to new: String?) {
        defer { connection = new }
        if new != nil, new != connection { wake(.connection) }
    }

    /// Call when the tracker saves something, and whenever iOS starts or wakes the app.
    /// Asks iOS for enough time to finish one round, in case the app is in the background.
    public func wake(_ reason: SyncEngine.Reason = .routine) {
        let engine = engine
        let time = BackgroundTime()
        let work = Task {
            await engine.wake(reason)
            await engine.finishCurrentRound()
            time.end()
        }
        time.begin { work.cancel() }
    }

    public static func device() async -> DeviceState {
        let device = UIDevice.current
        return DeviceState(
            batteryLevel: device.batteryLevel < 0 ? nil : Double(device.batteryLevel),
            batteryCharging: device.batteryState == .unknown ? nil : device.batteryState != .unplugged,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }
}

@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    private var ended = false

    func begin(onExpiry: @escaping @MainActor () -> Void) {
        guard !ended else { return }
        id = UIApplication.shared.beginBackgroundTask(withName: "Keepsake sync") { [weak self] in
            MainActor.assumeIsolated {
                onExpiry()
                self?.end()
            }
        }
    }

    func end() {
        ended = true
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
