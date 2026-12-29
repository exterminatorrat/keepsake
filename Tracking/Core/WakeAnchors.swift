import CoreLocation
import Foundation

struct WakeEvent {
    enum Kind { case significantChange, visit, leftArea }

    let kind: Kind
    let location: CLLocation?
}

/// Things that iOS watches for us while the app is not running. Each one can launch the app again.
@MainActor
protocol WakeAnchoring: AnyObject {
    var onWake: ((WakeEvent) -> Void)? { get set }
    /// Safe to call often. `nil` keeps the area that is already watched.
    func arm(around center: CLLocationCoordinate2D?)
    func disarm()
}

/// Significant changes, visits and one circle around the last known place. They carry no route detail.
/// They only bring the app back so that the real stream can continue.
@MainActor
final class CoreLocationWakeAnchors: NSObject, WakeAnchoring, CLLocationManagerDelegate {
    private nonisolated static let area = "keepsake.last-place"
    private static let radius: CLLocationDistance = 200

    private let manager = CLLocationManager()
    private var isArmed = false
    var onWake: ((WakeEvent) -> Void)?

    /// Create it during launch: iOS hands over the event that launched the app only once a delegate exists.
    override init() {
        super.init()
        manager.delegate = self
    }

    func arm(around center: CLLocationCoordinate2D?) {
        if !isArmed {
            isArmed = true
            if CLLocationManager.significantLocationChangeMonitoringAvailable() {
                manager.startMonitoringSignificantLocationChanges()
            }
            manager.startMonitoringVisits()
        }
        guard let center, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let region = CLCircularRegion(
            center: center, radius: min(Self.radius, manager.maximumRegionMonitoringDistance), identifier: Self.area
        )
        region.notifyOnEntry = false
        region.notifyOnExit = true
        manager.startMonitoring(for: region)
    }

    /// Also clears what an earlier run of the app left behind.
    func disarm() {
        isArmed = false
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopMonitoringVisits()
        for region in manager.monitoredRegions where region.identifier == Self.area {
            manager.stopMonitoring(for: region)
        }
    }

    private nonisolated func wake(_ kind: WakeEvent.Kind, _ location: CLLocation?) {
        MainActor.assumeIsolated { onWake?(WakeEvent(kind: kind, location: location)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        wake(.significantChange, locations.last)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        // A visit is reported long after it began, and its centre is a guess. It is only a reason to look.
        wake(.visit, nil)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == Self.area else { return }
        wake(.leftArea, manager.location)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
