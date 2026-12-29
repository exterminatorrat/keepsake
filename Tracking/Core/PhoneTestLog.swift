#if DEBUG
import Foundation
import Observation
import UIKit

/// Writes the day down, one line for each thing that happens.
@Observable @MainActor
final class PhoneTestLog {
    static let marks = [PhoneTestSummary.closing, "Life360 up to date", "Life360 behind", "Got in a vehicle", "Got out"]

    private(set) var isOn: Bool
    private let url: URL
    private var listening: Task<Void, Never>?
    private weak var tracker: TrackingService?

    init(url: URL = .applicationSupportDirectory.appending(path: "phone-test.jsonl")) {
        self.url = url
        isOn = FileManager.default.fileExists(atPath: url.path)
    }

    /// Call it first thing at launch.
    func attach(_ tracker: TrackingService) {
        self.tracker = tracker
        guard isOn else { return }
        listen()
        write(.launch, "")
    }

    func begin() {
        guard !isOn else { return }
        FileManager.default.createFile(
            atPath: url.path, contents: nil,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        var file = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        isOn = true
        listen()
        write(.screen, PhoneTestSummary.opened)
    }

    func erase() {
        listening?.cancel()
        listening = nil
        tracker?.onNote = nil
        try? FileManager.default.removeItem(at: url)
        isOn = false
    }

    func mark(_ text: String) { write(.mark, text) }
    func screen(_ text: String) { write(.screen, text) }

    var file: URL { url }

    func entries() -> [PhoneTestEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        // The app may have been closed halfway through a line.
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(PhoneTestEntry.self, from: Data($0)) }
    }

    private func listen() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        guard let tracker else { return }
        tracker.onNote = { [weak self] note in
            switch note {
            case .woke(let kind): self?.write(.wake, "\(kind)")
            case .state(let state): self?.write(.state, "\(state)")
            case .phone(let lowPower, let refresh):
                self?.write(.power, lowPower ? "Low Power Mode on" : "Low Power Mode off")
                self?.write(.refresh, refresh ? "Background App Refresh on" : "Background App Refresh off")
            }
        }
        listening = Task { [weak self] in
            for await event in tracker.savedEvents() {
                guard let self, !Task.isCancelled else { return }
                if case .saved = event, let point = tracker.source.latest { write(.point, "", point) }
            }
        }
    }

    private var isBackground: Bool { UIApplication.shared.applicationState == .background }

    private func write(_ kind: PhoneTestEntry.Kind, _ text: String, _ point: RouteSample? = nil) {
        guard isOn, let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        let device = UIDevice.current
        let entry = PhoneTestEntry(
            at: .now, kind: kind, text: text,
            battery: device.batteryLevel < 0 ? nil : Double(device.batteryLevel),
            charging: device.batteryState == .charging || device.batteryState == .full,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, background: isBackground,
            latitude: point?.latitude, longitude: point?.longitude, accuracy: point?.horizontalAccuracy,
            moving: point.map { $0.tracking.map { $0.movement != .stationary && $0.movement != .unknown } ?? false }
        )
        guard let line = try? JSONEncoder().encode(entry) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + [0x0A])
    }
}
#endif
