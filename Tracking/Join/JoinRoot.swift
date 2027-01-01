import SwiftUI

/// Getting in, then the map. A build without a server goes straight to the map and only records.
struct JoinRoot: View {
    let tracker: TrackingService
    let activities: Activities
    let sharing: Sharing

    /// There is nothing to show before the first answer.
    private var isWaiting: Bool {
        switch sharing.you.phase {
        case .checking: true
        case .signedIn: !sharing.hasTried || sharing.you.name == nil && !sharing.isLoaded
        case .signedOut, .notSetUp: false
        }
    }

    var body: some View {
        EntryRoot(tracker: tracker, activities: activities, account: sharing.you, isLoaded: sharing.isLoaded, hasTried: sharing.hasTried)
            .task(id: isWaiting) {
                while isWaiting, !Task.isCancelled {
                    await sharing.refresh()
                    try? await Task.sleep(for: .seconds(3))
                }
            }
    }
}
