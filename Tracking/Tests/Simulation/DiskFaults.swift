import Foundation
@testable import KeepsakeTracking

/// Trouble a disk can give, at the exact steps where the store writes.
final class DiskFaults: @unchecked Sendable {
    var isFull = false
    /// Whether the archive still holds its spare space. Once it lets go, a full phone has room for some more saves.
    var holdsSpare: () -> Bool = { false }
    private var room = 0
    private var held = false
    private var next: RouteStoreFaultPoint?
    private var crash: (() -> Void)?

    func crash(at point: RouteStoreFaultPoint, _ body: @escaping () -> Void) {
        next = point
        crash = body
    }

    func check(_ point: RouteStoreFaultPoint) throws {
        if point == .beforeTransactionWrite {
            let holds = holdsSpare()
            // 7 of the 8 MB are usable, at an assumed 2 KB for each save.
            if held && !holds { room = 3500 }
            held = holds
            if isFull {
                guard !holds, room > 0 else { throw RouteStoreError.insufficientSpace }
                room -= 1
            }
        }
        guard point == next else { return }
        next = nil
        crash?()
        throw RouteStoreError.writeFailed
    }
}
