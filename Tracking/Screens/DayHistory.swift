import Foundation

/// The only thing the screens need from the tracker's store.
@MainActor
protocol SavedHistory: AnyObject {
    /// True before the first recording, when there is no store to read yet.
    var hasNoStore: Bool { get }
    func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage
}

extension TrackingService: SavedHistory {
    var hasNoStore: Bool { state == .permissionRequired || (state == .off && !canClear) }
}

extension SavedHistory {
    /// Reads one local day in full, or throws. A partial day would look like missing time.
    func journal(on day: Date, calendar: Calendar = .current) async throws -> DayJournal {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return .empty }
        for attempt in 0... {
            do {
                var items: [CaptureSampleEnvelope] = []
                var cursor: CapturePageCursor?
                repeat {
                    try Task.checkCancellation()
                    let page = try await history(from: interval.start, to: interval.end, cursor: cursor)
                    items += page.items
                    cursor = page.nextCursor
                } while cursor != nil
                let saved = items
                return await Task.detached(priority: .userInitiated) { DayJournal(saved) }.value
            } catch CapturePersistenceError.cursorInvalidated where attempt < 2 {
                // Expired records were removed while reading. Start over, never join two snapshots.
                continue
            } catch RouteStoreError.storeClosed where hasNoStore {
                return .empty
            }
        }
        return .empty
    }
}
