import SwiftUI

@main
@MainActor
struct KeepsakeApp: App {
    #if KEEPSAKE_EXPERIMENTAL_LOCAL_CAPTURE
    var body: some Scene {
        WindowGroup {
            LocalCaptureExperimentHost()
        }
    }
    #else
    @State private var session = AppSession(services: .production)

    var body: some Scene {
        WindowGroup {
            AppRootView(session: session)
        }
    }
    #endif
}
