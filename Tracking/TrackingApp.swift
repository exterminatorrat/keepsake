import SwiftUI
import UIKit

@MainActor
final class TrackingAppDelegate: NSObject, UIApplicationDelegate {
    let tracker: TrackingService = {
        #if DEBUG
        if Demo.isStandalone { return Demo.makeTracker() }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        return SimulatorRouteTest.tracker()
        #else
        return TrackingService()
        #endif
    }()
    #if DEBUG
    private(set) lazy var phoneTest = PhoneTestLog()
    #endif
    private(set) lazy var sharing = Sharing.make(tracker: tracker)
    private(set) lazy var activities = Activities(people: sharing, yours: tracker)

    /// The tracker first: recording never waits for an account or a server.
    func open() async {
        guard !Demo.isOn else { return }
        await tracker.restore()
        await sharing.open()
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        guard !Demo.isOn else { return true }
        #if DEBUG
        phoneTest.attach(tracker)
        #endif
        let time = BackgroundTime("Verify local recording")
        Task {
            await open()
            await tracker.settle(within: 25)
            time.end()
        }
        return true
    }

    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        Task { await open() }
    }
}

@main
struct TrackingApp: App {
    @UIApplicationDelegateAdaptor(TrackingAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    @ViewBuilder private var root: some View {
        #if DEBUG
        if let name = Demo.screen {
            Demo.view(name, tracker: delegate.tracker)
        } else {
            JoinRoot(tracker: delegate.tracker, activities: delegate.activities, sharing: delegate.sharing)
        }
        #else
        JoinRoot(tracker: delegate.tracker, activities: delegate.activities, sharing: delegate.sharing)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if Demo.isStandalone { root } else { root.environment(delegate.phoneTest) }
                #else
                root
                #endif
            }
                .onOpenURL { link in
                    if !Demo.isOn { Task { await delegate.sharing.you.open(link: link) } }
                }
                .onChange(of: phase) { _, phase in
                    guard !Demo.isOn else { return }
                    #if DEBUG
                    if phase == .active { delegate.phoneTest.screen(PhoneTestSummary.opened) }
                    if phase == .background { delegate.phoneTest.screen("Left") }
                    #endif
                    if phase == .active { Task { await delegate.open() } }
                    #if DEBUG && targetEnvironment(simulator)
                    if phase == .active { Task { await SimulatorRouteTest.opened(delegate.tracker, delegate.phoneTest) } }
                    if phase == .active { Task { await SimulatorFamilyTest.run(delegate.sharing, delegate.tracker) } }
                    #endif
                }
        }
    }
}

private struct HistoryReport: View {
    let tracker: TrackingService
    @Environment(\.dismiss) private var dismiss
    @State private var days = 7
    @State private var report: TrackingReport?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            List {
                Picker("History", selection: $days) {
                    ForEach([7, 30, 90], id: \.self) { Text("\($0) days").tag($0) }
                }
                .pickerStyle(.segmented)
                if let report, report.days == days {
                    if report.saved == 0 {
                        Text("No saved observations in this period. Try a longer range.")
                    } else {
                        let text = report.text(build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–")
                        Section {
                            LabeledContent("Estimated trip segments", value: report.trips.formatted())
                            LabeledContent("Gaps near movement", value: report.gaps.formatted())
                            if report.gaps > 0 {
                                LabeledContent("Longest gap", value: "\(report.longestGap) s")
                            }
                            ShareLink(item: text) { Label("Share report", systemImage: "square.and.arrow.up") }
                        } footer: {
                            Text("Only the text below is shared. No coordinates, dates or device IDs.")
                        }
                        Section("Report preview") {
                            Text(text).font(.subheadline).textSelection(.enabled)
                        }
                        Section {
                            Text("A segment needs two precise moving observations no more than a minute apart. Stops and interruptions can split a trip. Gaps count only within a recording, not between sessions. Background delivery doesn’t prove the screen was locked.")
                        }
                    }
                } else if failed {
                    Text("Couldn’t read a consistent snapshot. No partial report was created.")
                    Button("Try again") { attempt += 1 }
                } else {
                    ProgressView("Reading saved history…")
                }
            }
            .navigationTitle("Tracking summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: [days, attempt]) {
                report = nil
                failed = false
                do {
                    let result = try await tracker.report(days: days)
                    try Task.checkCancellation()
                    report = result
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
    }
}

struct RecordingControls: View {
    let tracker: TrackingService
    @Environment(\.dismiss) private var dismiss
    @State private var showReport = false
    @State private var confirmClear = false
    @State private var clearError = false
    @Environment(\.openURL) private var openURL

    private var status: String {
        switch tracker.state {
        case .checking: "Checking previous recording"
        case .off: "Not recording"
        case .permissionRequired: "Allow Always access, then tap Start"
        case .starting: "Starting"
        case .recording: tracker.source.metrics.lastSave == nil ? "Waiting for first save" : "Recording on this iPhone"
        case .stopping: "Verifying Stop"
        case .interrupted: "Recording interrupted"
        case .unconfirmed: "Verification required"
        case .storageUnavailable: "Protected storage unavailable"
        }
    }

    var body: some View {
        if Demo.isStandalone {
            NavigationStack {
                Text("Recording is unavailable in Keepsake Demo.")
                    .navigationTitle("Recording")
                    .toolbar { Button("Done") { dismiss() } }
            }
        } else {
            recording
        }
    }

    private var recording: some View {
        NavigationStack {
            Form {
                Section {
                    Text(status).type(.row)
                    if let problem = tracker.problem { ProblemText(text: problem) }
                    if tracker.canStop {
                        Button(tracker.state == .unconfirmed ? "Verify Stop" : "Stop recording", role: .destructive) {
                            Task { await tracker.stop() }
                        }
                    } else if tracker.state == .storageUnavailable {
                        Button("Check storage") { Task { await tracker.restore() } }
                    } else if tracker.state == .off || tracker.state == .permissionRequired {
                        Button("Start persistent recording") { Task { await tracker.start() } }
                    }
                } footer: {
                    Text("Recording continues while locked and can resume after iOS interruptions. Only the groups you share with get your places. If iOS closes the app, it can start again once you move about 500 metres. Swiping the app away can leave a gap until you open it.")
                }
                Section {
                    Button { showReport = true } label: {
                        Label("View tracking summary", systemImage: "chart.bar")
                    }
                } footer: {
                    Text("Review saved trips and gaps on this iPhone, including earlier recordings.")
                }
                Section("Access") {
                    LabeledContent("Location", value: tracker.permission.title)
                    LabeledContent("Accuracy", value: tracker.precise ? "Precise" : "Reduced")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    if tracker.state == .recording {
                        Button("Enable motion recognition") { tracker.source.environment.enableMotion() }
                    }
                }
                Section("Since this recorder opened") {
                    let metrics = tracker.source.metrics
                    LabeledContent("Saved", value: metrics.stored.formatted())
                    LabeledContent("Confirmed in background", value: metrics.backgroundConfirmed.formatted())
                    LabeledContent("Redundant fixes skipped", value: metrics.redundant.formatted())
                    LabeledContent("Rejected fixes", value: metrics.rejected.formatted())
                    if let delay = metrics.firstUsableDelay {
                        LabeledContent("First usable save", value: "\(delay.formatted(.number.precision(.fractionLength(1)))) s")
                    }
                    if let p95 = metrics.p95MovingGap {
                        LabeledContent("Moving gap · p95", value: p95 > 600 ? ">600 s" : "\(p95) s")
                        LabeledContent("Longest moving gap", value: "\(metrics.worstMovingGap.formatted(.number.precision(.fractionLength(1)))) s")
                    }
                    LabeledContent("Resumptions", value: metrics.recoveries.formatted())
                    if let time = metrics.lastBackgroundConfirmation {
                        LabeledContent("Last background save", value: time.formatted(date: .abbreviated, time: .standard))
                    }
                    if tracker.source.unavailable { Text("Location unavailable") }
                    if let fix = tracker.source.latest, let info = fix.tracking {
                        LabeledContent("Observed", value: fix.observedAt.formatted(date: .abbreviated, time: .standard))
                        TimelineView(.periodic(from: .now, by: 10)) { context in
                            let stale = context.date.timeIntervalSince(fix.observedAt) > 60
                            LabeledContent("Last fix", value: stale ? "Stale" : info.quality.rawValue.capitalized)
                        }
                        LabeledContent("Movement at fix", value: "\(info.movement.rawValue.capitalized) · \(info.confidence.rawValue)")
                        LabeledContent("Accuracy", value: "±\(fix.horizontalAccuracy.formatted(.number.precision(.fractionLength(0)))) m")
                    }
                }
                #if DEBUG
                PhoneTestControls()
                #endif
                if tracker.canClear {
                    Section {
                        Button("Clear recording history", role: .destructive) { confirmClear = true }
                    } footer: {
                        Text("History stays on this iPhone for 90 days. Clearing it also takes what your groups can see of it away, as soon as this iPhone is online.")
                    }
                }
                if tracker.maintenanceFailed { Text("Storage cleanup is pending.") }
            }
            .scrollContentBackground(.hidden)
            .background(Design.Palette.canvas)
            .tint(Design.Palette.action)
            .navigationTitle("Recording")
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $showReport) { HistoryReport(tracker: tracker) }
            .confirmationDialog("Clear all your recordings?", isPresented: $confirmClear) {
                Button("Clear history", role: .destructive) {
                    Task {
                        do { try await tracker.clearHistory() }
                        catch { clearError = true }
                    }
                }
            }
            .alert("Could not verify deletion", isPresented: $clearError) {}
        }
    }
}

#if DEBUG
/// Carry the phone for a day, note what happens, read the answer. Not in the version people get.
private struct PhoneTestControls: View {
    @Environment(PhoneTestLog.self) private var log
    @State private var summary: String?
    @State private var confirmErase = false

    var body: some View {
        Section {
            if log.isOn {
                Menu("Note what is happening") {
                    ForEach(PhoneTestLog.marks, id: \.self) { mark in Button(mark) { log.mark(mark) } }
                }
                Button("Show result") { summary = PhoneTestSummary(log.entries()).text }
                if let summary {
                    Text(summary).font(.footnote).textSelection(.enabled)
                    ShareLink("Share result, no places", item: summary)
                }
                ShareLink("Share full log, with your real places", item: log.file)
                Button("Erase test", role: .destructive) { confirmErase = true }
            } else {
                Button("Begin phone test") { log.begin() }
            }
        } header: {
            Text("Phone test")
        } footer: {
            Text("Writes down wake-ups, gaps, battery and places in a file on this iPhone. It stays here until you share it. Tap \u{201C}\(PhoneTestSummary.closing)\u{201D} right before you swipe the app away.")
        }
        .confirmationDialog("Erase the phone test?", isPresented: $confirmErase) {
            Button("Erase test", role: .destructive) { summary = nil; log.erase() }
        }
    }
}
#endif
