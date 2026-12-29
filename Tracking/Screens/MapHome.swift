import MapKit
import SwiftUI
import UIKit

enum Screen: Hashable {
    case yourDay
    case person(Person.ID, SharingGroup.ID)
    case day(Person)
}

/// The first screen: the map, your own recording, the people you share with and your day so far.
struct MapHome: View {
    let tracker: TrackingService
    let people: any PeopleSource
    let history: any SavedHistory

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("askedForAlways") private var askedForAlways = false
    @State private var path: [Screen]
    @State private var camera = MapCameraPosition.automatic
    @State private var framed = false
    @State private var today: DayJournal?
    @State private var todayFailed = false
    @State private var earlier: RouteSample?
    @State private var groupID: SharingGroup.ID?
    @State private var showControls = false
    @State private var wantsStart = false
    @State private var panelHeight: CGFloat = 0

    init(tracker: TrackingService, people: any PeopleSource, history: any SavedHistory, path: [Screen] = []) {
        self.tracker = tracker
        self.people = people
        self.history = history
        _path = State(initialValue: path)
    }

    private var selected: SharingGroup? { people.groups.first { $0.id == groupID } ?? people.groups.first }

    private var you: RouteSample? {
        guard let latest = tracker.source.latest else { return today?.lastSample ?? earlier }
        guard let saved = today?.lastSample, saved.observedAt > latest.observedAt else { return latest }
        return saved
    }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { proxy in
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let group = selected.map { people.people(in: $0.id, near: you?.point, now: context.date) } ?? []
                    map(group, now: context.date)
                        .overlay(alignment: .topTrailing) { controlsButton }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            panel(group, now: context.date, limit: proxy.size.height * 0.62)
                        }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .yourDay: DayScreen(history: history, tracker: tracker)
                case .person(let id, let group):
                    PersonScreen(people: people, group: group, id: id, you: you?.point) { path.append(.day($0)) }
                case .day(let person):
                    if let theirs = people.day(of: person) {
                        DayScreen(history: theirs, person: person.name, isSample: people.isSample)
                    } else {
                        ContentUnavailableView("This day isn’t shared", systemImage: "person.slash")
                    }
                }
            }
        }
        .tint(KeepsakeColor.accent)
        .sheet(isPresented: $showControls) { RecordingControls(tracker: tracker) }
        .task(id: Refresh(state: tracker.state, active: phase == .active, visible: path.isEmpty)) { await refresh() }
        .onChange(of: you?.id) { frameMap() }
        .onChange(of: tracker.permission) { continueStart() }
        .onChange(of: phase) { continueStart() }
    }

    // MARK: Map

    private func map(_ group: [Person], now: Date) -> some View {
        Map(position: $camera) {
            JourneyLines(journeys: today?.journeys ?? [])
            ForEach(group) { person in
                if let position = person.position {
                    if !person.isLive(now: now) {
                        MapCircle(center: position.point.coordinate, radius: position.accuracy)
                            .foregroundStyle(KeepsakeColor.quietFill.opacity(0.15))
                            .stroke(KeepsakeColor.quietFill, lineWidth: 1)
                    }
                    Annotation(person.name, coordinate: position.point.coordinate) {
                        Button { open(person) } label: { PersonPin(person: person, now: now) }
                            .buttonStyle(.plain)
                    }
                    .annotationTitles(.hidden)
                }
            }
            if let you {
                Annotation("You", coordinate: you.point.coordinate) {
                    YourPin(fresh: tracker.state == .recording && isFresh(you, now: now))
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(emphasis: .muted))
        .mapControls { MapCompass() }
    }

    /// Resting phones go quiet, so an old point at rest is still where you are.
    private func isFresh(_ sample: RouteSample, now: Date) -> Bool {
        sample.tracking?.movement == .stationary || now.timeIntervalSince(sample.observedAt) < DayJournal.minimumGap
    }

    private func frameMap() {
        guard !framed, let you else { return }
        framed = true
        camera = .region(MKCoordinateRegion(center: you.point.coordinate, latitudinalMeters: 1_600, longitudinalMeters: 1_600))
    }

    private var controlsButton: some View {
        Button { showControls = true } label: {
            Image(systemName: "gearshape")
                .font(.body.weight(.semibold))
                .foregroundStyle(KeepsakeColor.ink)
                .frame(width: 48, height: 48)
                .background(KeepsakeColor.surface, in: .circle)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        }
        .padding(16)
        .accessibilityLabel("Recording details")
    }

    // MARK: Panel

    private func panel(_ group: [Person], now: Date, limit: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                yourRow(now: now)
                Divider().overlay(KeepsakeColor.divider)
                peopleRow(group, now: now)
                Divider().overlay(KeepsakeColor.divider)
                todayRow
            }
            .padding(20)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(panelHeight, limit))
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                .fill(KeepsakeColor.surface)
                .shadow(color: .black.opacity(0.12), radius: 12, y: -4)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func status(now: Date) -> RecordingStatus {
        let source = tracker.source
        return RecordingStatus(RecordingStatus.Input(
            state: tracker.state, permission: tracker.permission, precise: tracker.precise,
            unavailable: source.unavailable, lastSaved: source.metrics.lastSave ?? you?.observedAt,
            lastPrecise: source.metrics.lastUsableObservation, movement: you?.tracking?.movement ?? .unknown,
            quality: you?.tracking?.quality, conserving: you?.tracking?.conservingPower ?? false,
            askedForAlways: askedForAlways, sync: people.sync
        ), now: now)
    }

    private func yourRow(now: Date) -> some View {
        let status = self.status(now: now)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                Text("You")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(fill(status.tone), in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.title).font(.headline).foregroundStyle(KeepsakeColor.ink)
                    Text(status.detail).font(.subheadline.weight(.medium)).foregroundStyle(text(status.tone))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("You. \(status.title). \(status.detail)")
            if let action = status.action {
                Button(action.title) { perform(action) }.buttonStyle(PillButtonStyle())
            }
        }
    }

    private func fill(_ tone: RecordingStatus.Tone) -> Color {
        switch tone {
        case .good: KeepsakeColor.accentFill
        case .attention: KeepsakeColor.attentionFill
        case .off: KeepsakeColor.quietFill
        }
    }

    private func text(_ tone: RecordingStatus.Tone) -> Color {
        switch tone {
        case .good: KeepsakeColor.accent
        case .attention: KeepsakeColor.attention
        case .off: KeepsakeColor.secondary
        }
    }

    @ViewBuilder private var groupTitle: some View {
        if people.groups.count > 1 {
            Menu {
                Picker("Group", selection: Binding(get: { selected?.id }, set: { groupID = $0 })) {
                    ForEach(people.groups) { Text($0.name).tag(Optional($0.id)) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(selected?.name ?? "People").font(.headline)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).accessibilityHidden(true)
                }
                .foregroundStyle(KeepsakeColor.ink)
                .frame(minHeight: 44)
            }
        } else {
            Text(selected?.name ?? "People").font(.headline).foregroundStyle(KeepsakeColor.ink)
        }
    }

    private func peopleRow(_ group: [Person], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                groupTitle
                Spacer()
                if people.isSample { SampleTag() }
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(group) { person in
                        Button { open(person) } label: {
                            VStack(spacing: 4) {
                                Initial(person: person, size: 48, now: now)
                                Text(person.name).font(.subheadline.weight(.semibold)).foregroundStyle(KeepsakeColor.ink)
                                Text(person.detail(now: now)).font(.caption).foregroundStyle(KeepsakeColor.secondary)
                            }
                            .lineLimit(1)
                            .frame(minWidth: 64)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("\(person.name), \(person.detail(now: now))\(people.isSample ? ", sample" : "")")
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let selected {
                Toggle(isOn: Binding(
                    get: { people.isSharing(with: selected.id) },
                    set: { people.setSharing($0, with: selected.id) }
                )) {
                    Text("Share my location").font(.subheadline.weight(.semibold)).foregroundStyle(KeepsakeColor.ink)
                }
                .accessibilityHint("Only \(selected.name) is affected")
            }
        }
    }

    private var todayRow: some View {
        Button { path.append(.yourDay) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your day").font(.headline).foregroundStyle(KeepsakeColor.ink)
                    Text(todaySummary).font(.subheadline).foregroundStyle(KeepsakeColor.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(KeepsakeColor.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens your activity history")
    }

    private var todaySummary: String {
        guard let today else { return todayFailed ? "Couldn’t read today. Open to try again" : "Reading your day" }
        return today.entries.isEmpty ? "Nothing recorded yet today" : DaySummary(today).line
    }

    // MARK: Work

    private struct Refresh: Equatable {
        let state: TrackingService.State
        let active: Bool
        let visible: Bool
    }

    private func refresh() async {
        // The store opens during this check, and the state change runs this again.
        guard tracker.state != .checking || history !== tracker else { return }
        var stored: Int?
        while !Task.isCancelled, phase == .active, path.isEmpty {
            // Re-read only after something new was saved. The loop ends when the screen is left.
            if stored != tracker.source.metrics.stored || todayFailed {
                stored = tracker.source.metrics.stored
                do {
                    today = try await history.journal(on: .now)
                    todayFailed = false
                    if today?.lastSample == nil { await findLastPosition() }
                    frameMap()
                } catch {
                    if !Task.isCancelled { todayFailed = true }
                }
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// A phone resting since last night has saved nothing today, but it still has a last position.
    private func findLastPosition() async {
        guard earlier == nil, let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now) else { return }
        earlier = try? await history.journal(on: yesterday).lastSample
    }

    private func perform(_ action: RecordingStatus.Action) {
        switch action {
        case .start:
            wantsStart = true
            start()
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .verifyStop: Task { await tracker.stop() }
        case .checkStorage: Task { await tracker.restore() }
        }
    }

    private func open(_ person: Person) {
        if let selected { path.append(.person(person.id, selected.id)) }
    }

    private func start() {
        if tracker.permission == .whileInUse { askedForAlways = true }
        Task { await tracker.start() }
    }

    /// One tap on Start carries through both permission questions. iOS asks each only once.
    private func continueStart() {
        guard wantsStart, phase == .active else { return }
        switch tracker.permission {
        case .always:
            wantsStart = false
            start()
        case .whileInUse where !askedForAlways: start()
        // The answer can arrive after the app is active again, so the tap stays pending.
        case .notDetermined, .whileInUse: break
        case .denied, .restricted: wantsStart = false
        }
    }
}
