import Foundation

/// Someone's saved days: your own from this iPhone, other people's from what they share.
@MainActor
protocol SavedHistory: AnyObject {
    /// One local day in full, or an error. A partial day would look like missing time.
    func journal(on day: Date, calendar: Calendar) async throws -> DayJournal
}

/// Days that are read a page of saved points at a time.
@MainActor
protocol PagedHistory: SavedHistory {
    /// True before the first recording, when there is no store to read yet.
    var hasNoStore: Bool { get }
    func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage
}

extension TrackingService: SavedHistory {
    func journal(on day: Date, calendar: Calendar = .current) async throws -> DayJournal {
        DayJournal(try await self.day(containing: day, calendar: calendar))
    }
}

extension PagedHistory {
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
