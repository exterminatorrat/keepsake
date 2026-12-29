import Foundation

/// A made-up day that ends at a given place: a walk, a drive, three stops and one lost signal.
///
/// It stands in for a sample person's day. In debug builds, `-sampleDay map`, `day` or `person`
/// also shows it as your own on public Lisbon streets, for pictures. It never touches the store.
@MainActor
final class SampleDay: SavedHistory {
    let hasNoStore = false
    private let end: DayJournal.Point
    private let recording = UUID()

    private let until: Date

    init(endingAt end: DayJournal.Point, until: Date) {
        self.end = end
        self.until = until
    }

    #if DEBUG
    static let requestedScreen = UserDefaults.standard.string(forKey: "sampleDay")
    static let lisbon = SampleDay(endingAt: DayJournal.Point(latitude: 38.7253, longitude: -9.1500), until: .distantFuture)
    #endif

    func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage {
        let items = Calendar.current.isDateInToday(from) ? samples(from: from).filter { $0.sample.observedAt < min(to, until) } : []
        return CapturePage(items: items, encodedPayloadBytes: 0, nextCursor: nil)
    }

    private func samples(from midnight: Date) -> [CaptureSampleEnvelope] {
        let square = end.moved(north: -1_948, east: 1_164)
        let plaza = end.moved(north: -1_269, east: 920)
        let avenue = end.moved(north: -1_035, east: 721)
        var items: [CaptureSampleEnvelope] = []

        func add(_ minute: Double, _ place: DayJournal.Point, _ movement: Movement, _ marker: TrackingEvidence.Break? = nil) {
            let observed = midnight.addingTimeInterval(minute * 60)
            var sample = RouteSample(
                recordingID: recording, observedAt: observed, latitude: place.latitude, longitude: place.longitude,
                horizontalAccuracy: 6, isStationary: movement == .stationary
            )
            sample.tracking = TrackingEvidence(
                receivedAt: observed, quality: .precise, movement: movement, confidence: .high,
                motionAssisted: false, breakBefore: marker, background: false, conservingPower: false
            )
            items.append(CaptureSampleEnvelope(
                sample: sample, epoch: CaptureEpoch(recordingID: recording, revision: 1), sequence: Int64(items.count + 1)
            ))
        }

        func rest(_ place: DayJournal.Point, from start: Double, to end: Double) {
            for minute in stride(from: start, to: end, by: 4) { add(minute, place, .stationary, .timeGap) }
        }

        func move(_ a: DayJournal.Point, _ b: DayJournal.Point, from start: Double, to end: Double,
                  _ movement: Movement, _ marker: TrackingEvidence.Break? = nil) {
            let steps = Int((end - start) * 4)
            for step in 0...steps {
                let part = Double(step) / Double(steps)
                let place = DayJournal.Point(latitude: a.latitude + (b.latitude - a.latitude) * part,
                                             longitude: a.longitude + (b.longitude - a.longitude) * part)
                add(start + (end - start) * part, place, movement, step == 0 ? marker : nil)
            }
        }

        rest(square, from: 540, to: 580)
        move(square, plaza, from: 580, to: 592, .walking)
        rest(plaza, from: 593, to: 640)
        move(plaza, avenue, from: 640, to: 645, .walking)
        move(avenue, end, from: 668, to: 675, .automotive, .signalLoss)
        rest(end, from: 676, to: 730)
        return items
    }
}
