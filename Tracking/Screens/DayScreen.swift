import MapKit
import SwiftUI

/// One day you can recall: its map first, then what happened, oldest first.
struct DayScreen: View {
    let history: any SavedHistory
    /// Nil on someone else's day.
    let tracker: TrackingService?
    let person: String?
    let isSample: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var day: Date
    @State private var journal: DayJournal?
    @State private var failed = false
    @State private var attempt = 0
    @State private var selected: Int?
    @State private var camera = MapCameraPosition.automatic

    private static let keptDays = 90

    init(history: any SavedHistory, tracker: TrackingService? = nil, person: String? = nil, isSample: Bool = false) {
        self.history = history
        self.tracker = tracker
        self.person = person
        self.isSample = isSample
        _day = State(initialValue: Calendar.current.startOfDay(for: .now))
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var earliest: Date { Calendar.current.date(byAdding: .day, value: -Self.keptDays, to: today) ?? today }

    var body: some View {
        VStack(spacing: 0) {
            map.frame(maxHeight: typeSize.isAccessibilitySize ? 220 : 340)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    content
                }
                .padding(20)
            }
            .background(KeepsakeColor.surface)
        }
        .background(KeepsakeColor.surface)
        .navigationTitle(person.map { "\($0)’s day" } ?? "Your day")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Load(day: day, state: tracker?.state, attempt: attempt)) { await load() }
    }

    // MARK: Map

    private var map: some View {
        Map(position: $camera) {
            JourneyLines(journeys: journal?.journeys ?? [])
            ForEach(journal?.stops ?? [], id: \.number) { stop in
                Annotation("Stop \(stop.number)", coordinate: stop.point.coordinate) {
                    Text("\(stop.number)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(KeepsakeColor.ink)
                        .frame(width: 28, height: 28)
                        .background(KeepsakeColor.surface, in: .circle)
                        .overlay { Circle().stroke(KeepsakeColor.accent, lineWidth: 3) }
                        .accessibilityLabel("Stop \(stop.number)")
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(emphasis: .muted))
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(day, format: .dateTime.weekday(.wide).month(.wide).day())
                .font(.title2.bold())
                .foregroundStyle(KeepsakeColor.ink)
                .accessibilityAddTraits(.isHeader)
            if isSample { SampleTag() }
            HStack(spacing: 8) {
                step(-1, symbol: "chevron.left", label: "Previous day").disabled(day <= earliest)
                DatePicker("Day", selection: $day, in: earliest...today, displayedComponents: .date).labelsHidden()
                step(1, symbol: "chevron.right", label: "Next day").disabled(day >= today)
            }
            .padding(.vertical, 8)
            if let summary, !summary.totals.isEmpty { DaySummaryView(summary: summary).padding(.bottom, 12) }
        }
    }

    private var summary: DaySummary? { journal.map(DaySummary.init) }

    private func step(_ days: Int, symbol: String, label: String) -> some View {
        Button {
            guard let next = Calendar.current.date(byAdding: .day, value: days, to: day) else { return }
            day = min(max(Calendar.current.startOfDay(for: next), earliest), today)
        } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    // MARK: Timeline

    @ViewBuilder private var content: some View {
        if failed {
            ContentUnavailableView {
                Label("Couldn’t read this day", systemImage: "exclamationmark.triangle")
            } description: {
                Text(person == nil ? "Your history is still on this iPhone." : "Check your connection.")
            } actions: {
                Button("Try again") { attempt += 1 }.buttonStyle(PillButtonStyle())
            }
        } else if let journal {
            if journal.entries.isEmpty {
                ContentUnavailableView(
                    "Nothing recorded", systemImage: "map",
                    description: Text(emptyText)
                )
            } else {
                ForEach(journal.entries) { entry in
                    Divider().overlay(KeepsakeColor.divider)
                    row(entry)
                }
            }
        } else {
            ProgressView("Reading this day").frame(maxWidth: .infinity).padding(40)
        }
    }

    private var emptyText: String {
        if let person { return "\(person) has nothing to show for this day." }
        return day == today ? "Your day fills in while Keepsake is recording."
            : "Keepsake wasn’t recording, or this day is older than \(Self.keptDays) days."
    }

    private func row(_ entry: DayJournal.Entry) -> some View {
        let words = self.words(entry)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return Button { focus(entry) } label: {
            layout {
                Text(Words.time(entry.start))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(KeepsakeColor.secondary)
                    .frame(minWidth: 68, alignment: .leading)
                badge(entry, symbol: words.symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.title).font(.body.weight(.semibold)).foregroundStyle(KeepsakeColor.ink)
                    Text(words.detail).font(.footnote).foregroundStyle(KeepsakeColor.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(selected == entry.id ? KeepsakeColor.accentTint : .clear, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isGap(entry))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Words.time(entry.start)). \(words.title). \(words.detail)")
        .accessibilityAddTraits(isGap(entry) ? [] : .isButton)
        .accessibilityHint(isGap(entry) ? "" : "Shows it on the map")
    }

    private func badge(_ entry: DayJournal.Entry, symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(color(entry))
            .frame(width: 40, height: 40)
            .background(isGap(entry) ? .clear : KeepsakeColor.badge, in: .circle)
            .overlay {
                if isGap(entry) {
                    Circle().stroke(KeepsakeColor.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
            }
    }

    private func color(_ entry: DayJournal.Entry) -> Color {
        switch entry.kind {
        case .stop: KeepsakeColor.accent
        case .journey(let journey): journey.movement.color
        case .gap: KeepsakeColor.secondary
        }
    }

    private func isGap(_ entry: DayJournal.Entry) -> Bool {
        if case .gap = entry.kind { return true }
        return false
    }

    private func words(_ entry: DayJournal.Entry) -> (title: String, detail: String, symbol: String) {
        let duration = Words.duration(entry.duration)
        switch entry.kind {
        case .stop(let stop):
            guard stop.isLast else { return ("Stop \(stop.number)", "Stayed \(duration)", "mappin") }
            let here = day == today && (tracker == nil || tracker?.state == .recording)
            return ("Stop \(stop.number)", here ? "Here since \(Words.time(entry.start))" : "Last place recorded", "mappin")
        case .journey(let journey):
            return (journey.movement.journeyTitle, "\(Words.distance(journey.meters)) · \(duration)", journey.movement.symbol)
        case .gap(.notRecording):
            return ("Not recording for \(duration)", "Recording was off", "pause")
        case .gap(let reason):
            let why = switch reason {
            case .signalLost: "Signal was lost"
            case .interrupted: "Recording was interrupted"
            case .noUpdates, .notRecording: "No points arrived"
            }
            return ("No location for \(duration)", why, "location.slash")
        }
    }

    private func focus(_ entry: DayJournal.Entry) {
        let points: [DayJournal.Point]
        switch entry.kind {
        case .stop(let stop): points = [stop.point]
        case .journey(let journey): points = Array(journey.lines.joined())
        case .gap: return
        }
        selected = selected == entry.id ? nil : entry.id
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            camera = selected == nil ? .automatic : Self.position(for: points)
        }
    }

    private static func position(for points: [DayJournal.Point]) -> MapCameraPosition {
        let rect = points.reduce(MKMapRect.null) {
            $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize(width: 0, height: 0)))
        }
        // At least 400 m across, so a single stop keeps the streets around it.
        let minimum = 400 * MKMapPointsPerMeterAtLatitude(points.first?.latitude ?? 0)
        let width = max(minimum, rect.width * 1.4)
        let height = max(minimum, rect.height * 1.4)
        return .rect(MKMapRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
    }

    // MARK: Work

    private struct Load: Equatable {
        let day: Date
        let state: TrackingService.State?
        let attempt: Int
    }

    private func load() async {
        journal = nil
        selected = nil
        failed = false
        camera = .automatic
        guard tracker?.state != .checking || history !== tracker else { return }
        do {
            let result = try await history.journal(on: day)
            try Task.checkCancellation()
            journal = result
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
