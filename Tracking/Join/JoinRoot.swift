import SwiftUI

/// Sign in, say who you are, then the map. A build without a server goes straight to the map and only records.
struct JoinRoot: View {
    let tracker: TrackingService
    let activities: Activities
    let sharing: Sharing
    @State private var isLate = false

    private var isWaiting: Bool {
        switch sharing.you.phase {
        case .checking: true
        case .signedIn: sharing.you.name == nil && !sharing.isLoaded
        case .signedOut, .notSetUp: false
        }
    }

    var body: some View {
        Group {
            switch sharing.you.phase {
            case .notSetUp: MapHome(tracker: tracker, activities: activities)
            case .signedOut:
                SignInScreen(form: sharing.you.form, sendCode: { await sharing.you.sendCode(to: $0) },
                             check: { await sharing.you.check($0) }, useAnotherEmail: sharing.you.useAnotherEmail)
            case .checking: loading
            case .signedIn(let identity):
                if sharing.you.name != nil { MapHome(tracker: tracker, activities: activities).id(identity.id) }
                else if sharing.hasTried { NameScreen(name: "", isNew: true) { try await sharing.rename($0) } }
                else { loading }
            }
        }
        .task(id: isWaiting) {
            while isWaiting, !Task.isCancelled {
                await sharing.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var loading: some View {
        LoadBlock(what: "your account", retry: isLate ? { Task { await sharing.refresh() } } : nil)
            .page(Design.Palette.canvas)
            .frame(maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { isLate = true }
            }
    }
}
