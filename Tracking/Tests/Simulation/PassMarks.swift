import Foundation

/// Set before the first scored run. "Owed" seconds are those in which the app existed and the phone gave it
/// permission, signal and space, so nothing but the tracker stood in the way. What iOS or the person took away
/// is reported beside them and never hidden.
enum PassMarks {
    /// Moving seconds with a saved point within a minute of them.
    static let coveredOverall = 0.99, coveredWorstRun = 0.97
    /// While moving, the family sees a point no older than a minute.
    static let freshWhileMoving = 0.95
    /// After a launch, an unlock, returned access or space: seconds until the next saved point.
    static let recovery95 = 120.0, recoveryWorst = 600.0
    /// After iOS itself launched the app: seconds until the next saved point.
    static let launchToPoint95 = 30.0
    /// After iOS closed the app: from the moment the person is 500 m away until the next saved point.
    static let closedMedian = 120.0, closed95 = 360.0
    /// Trips the timeline shows while the person stayed in one building.
    static let falseTripsPerDay = 0.1, falseMetresPerDay = 200.0
    static let rightLabel = 0.95, rightLabelWithoutMotion = 0.85
    static let wheelsOrFeet = 0.97, wheelsOrFeetWithoutMotion = 0.90
    static let distanceErrorMedian = 0.05, distanceError95 = 0.15
    static let restingError95 = 100.0
    /// These may never happen.
    static let lostPoints = 0, repeatedPoints = 0, pointsOutOfOrder = 0, pointsAfterStop = 0, inventedTrips = 0
}
