import SwiftUI
import UIKit

@main
@MainActor
struct RecorderPilotApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: RecorderPilotSession

    init() {
        _session = State(initialValue: RecorderPilotSession(
            namespace: {
                guard Bundle.main.bundleIdentifier?.hasSuffix(".keepsake-recorder-pilot") == true else {
                    throw PilotDiagnostic(stage: .bundle, reason: .configuration)
                }
                return try PilotDiagnostic.at(.support) {
                    let support = try FileManager.default.url(
                        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                    )
                    return try PilotNamespace(systemApplicationSupport: support)
                }
            },
            isForeground: { UIApplication.shared.applicationState == .active },
            isBackground: { UIApplication.shared.applicationState == .background },
            protectedDataAvailable: { UIApplication.shared.isProtectedDataAvailable },
            makeAuthorization: { LocationAuthorizationObserver() },
            makeLocationSource: { LiveRecorderLocationUpdateSource() },
            makePlatform: { CoreLocationRecorderRuntimePlatform() },
            servicesEnabled: { await SystemLocationServicesStatusSource().servicesEnabled() },
            now: { .now }
        ))
    }

    var body: some Scene {
        WindowGroup {
            Form {
                Section("Private recorder pilot") {
                    Text("Local pilot profile · No sign-in or sharing")
                    Text("One deliberate walk. Start while this screen is open, then tap Stop after unlocking.")
                }
                Section("Status") {
                    Text(session.phase.message)
                    if session.phase == .profileUnavailable, let diagnostic = session.profileDiagnostic {
                        LabeledContent("Diagnostic code", value: diagnostic.code)
                    }
                    if session.phase.canStop || session.phase == .stopping || session.phase == .stopped,
                       session.receivedCount > 0 {
                        LabeledContent("Fix callbacks received", value: session.receivedCount.formatted())
                        LabeledContent("Fixes confirmed saved", value: session.savedCount.formatted())
                    }
                    if let fix = session.lastSavedFixAt, let save = session.lastConfirmedSaveAt {
                        LabeledContent("Last saved fix observed") {
                            Text(fix, format: .dateTime.hour().minute().second())
                        }
                        LabeledContent("Last durable save confirmed") {
                            Text(save, format: .dateTime.hour().minute().second())
                        }
                    }
                    if let save = session.lastBackgroundSaveAt {
                        LabeledContent("Saves reported in background", value: session.backgroundSavedCount.formatted())
                        LabeledContent("Last background save confirmed") {
                            Text(save, format: .dateTime.hour().minute().second())
                        }
                    }
                }
                Section("Session controls") {
                    Button("Start") { Task { await session.start() } }
                        .disabled(!session.phase.canPrepare)
                    Button("Stop") { Task { await session.stop() } }
                        .disabled(!session.phase.canStop)
                    Button("Check previous session") { Task { await session.checkPrevious() } }
                        .disabled(!session.phase.canPrepare)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task { await session.foregroundBecameActive() }
                }
            }
        }
    }
}

private extension PilotPhase {
    var message: String {
        switch self {
        case .idle:
            "No capture is running. Check a previous session or tap Start."
        case .preparing:
            "Checking permission and the protected local profile."
        case .unlockRequired:
            "Protected data isn’t available. Unlock the phone before trying again."
        case .permissionRequested:
            "Allow While Using App, then tap Start again. Permission alone doesn’t start recording."
        case .permissionUnavailable:
            "This pilot needs While Using App permission. Nothing has started."
        case .servicesUnavailable:
            "Location Services aren’t ready. Check Settings, then try Start again."
        case .foregroundRequired:
            "Open the pilot before tapping Start."
        case .waiting:
            "Session started. Waiting for a location fix."
        case .received:
            "The pilot received a fix. See the confirmed save below; this doesn’t mean updates are continuous."
        case .stopping:
            "Stopping. Waiting for the store and location session to confirm."
        case .stopped:
            "Stop confirmed. This installation won’t start another pilot walk."
        case .interrupted:
            "Recording was interrupted. It won’t resume automatically. Tap Stop to close the previous session."
        case .uncertain:
            "The pilot couldn’t verify what was saved or stopped. Capture and results are blocked."
        case .profileUnavailable:
            "The protected pilot profile or store can’t be verified. Capture and results are blocked."
        }
    }
}
