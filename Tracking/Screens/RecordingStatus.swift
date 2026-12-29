import Foundation

/// How much of this iPhone's history has reached the backend. The upload queue will supply it.
enum SyncStatus: Equatable, Sendable {
    case localOnly
    case upToDate
    case sending(waiting: Int)
    case offline(waiting: Int)
    case needsSignIn(waiting: Int)
}

/// The words on your own row. One place for every tracker state, so no screen invents its own.
struct RecordingStatus: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case good, attention, off }
    enum Action: Equatable, Sendable {
        case start, openSettings, verifyStop, checkStorage

        var title: String {
            switch self {
            case .start: "Start"
            case .openSettings: "Settings"
            case .verifyStop: "Verify"
            case .checkStorage: "Try again"
            }
        }
    }

    struct Input: Sendable {
        var state: TrackingService.State
        var permission: LocationAuthorization = .always
        var precise = true
        var unavailable = false
        var lastSaved: Date?
        var lastPrecise: Date?
        var movement: Movement = .unknown
        var quality: TrackingEvidence.Quality?
        var conserving = false
        var askedForAlways = false
        var sync: SyncStatus = .localOnly
    }

    let title: String
    let detail: String
    let tone: Tone
    let action: Action?

    private init(_ title: String, _ detail: String, _ tone: Tone, _ action: Action? = nil) {
        self.title = title
        self.detail = detail
        self.tone = tone
        self.action = action
    }

    init(_ input: Input, now: Date) {
        switch input.state {
        case .checking: self.init("Checking", "Looking for an earlier recording", .off)
        case .off: self.init("Not recording", "Nothing is saved while this is off", .off, .start)
        case .permissionRequired: self = Self.permission(input)
        case .starting: self.init("Starting", "Waiting for your first point", .good)
        case .recording: self = Self.recording(input, now: now)
        case .interrupted:
            if input.permission != .always {
                self.init("Location is off", "Choose Always to keep recording", .attention, .openSettings)
            } else {
                let saved = input.lastSaved.map { "Last saved \(Self.age($0, now: now))" } ?? "It resumes when iOS allows"
                self.init("Recording interrupted", saved, .attention)
            }
        case .stopping: self.init("Stopping", "Making sure everything is saved", .off)
        case .unconfirmed: self.init("Check your recording", "The last stop isn’t confirmed", .attention, .verifyStop)
        case .storageUnavailable: self.init("Storage is locked", "Unlock your iPhone, then try again", .attention, .checkStorage)
        }
    }

    private static func permission(_ input: Input) -> Self {
        switch input.permission {
        case .always: Self("Ready to record", "Check that Location Services are on", .off, .start)
        case .notDetermined: Self("Allow location", "Choose Always to keep your days", .attention, .start)
        case .whileInUse:
            Self("Always access needed", "It keeps recording while your phone is locked", .attention,
                 input.askedForAlways ? .openSettings : .start)
        case .denied, .restricted: Self("Location is off", "Choose Always to keep your days", .attention, .openSettings)
        }
    }

    private static func recording(_ input: Input, now: Date) -> Self {
        guard input.precise else {
            return Self("Approximate only", "Turn on Precise Location to draw routes", .attention, .openSettings)
        }
        guard let saved = input.lastSaved else { return Self("Recording", "Waiting for your first point", .good) }
        if input.unavailable || input.quality == .weak {
            let last = input.lastPrecise.map { "last good point \(age($0, now: now))" } ?? "no good point yet"
            return Self("Weak signal", "Recording · \(last)", .attention)
        }
        let still = input.movement == .stationary
        // Silence is normal at rest. While moving, it means points are missing.
        if !still, now.timeIntervalSince(saved) > DayJournal.minimumGap {
            return Self("No new points", "Recording · saved \(age(saved, now: now))", .attention)
        }
        return Self(input.movement.title, detail(input, saved: saved, now: now), .good)
    }

    private static func detail(_ input: Input, saved: Date, now: Date) -> String {
        switch input.sync {
        case .offline(let count) where count > 0: return "Offline · \(points(count)) waiting to send"
        case .offline: return "Offline · recording on this iPhone"
        case .needsSignIn: return "Recording · sign in to share again"
        // A short queue is normal between uploads. Only a real backlog is worth a word.
        case .sending(let count) where count > 20: return "Recording · sending \(points(count))"
        case .localOnly, .upToDate, .sending: break
        }
        return "\(input.conserving ? "Saving battery" : "Recording") · saved \(age(saved, now: now))"
    }

    private static func points(_ count: Int) -> String { count == 1 ? "1 point" : "\(count.formatted()) points" }

    /// "just now", "4 min ago", "3 h ago", "2 d ago". Never a future time.
    static func age(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86400: return "\(Int(seconds / 3600)) h ago"
        default: return "\(Int(seconds / 86400)) d ago"
        }
    }
}

extension Movement {
    var title: String {
        switch self {
        case .unknown: "Recording"
        case .stationary: "Staying put"
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .automotive: "In a vehicle"
        }
    }

    var journeyTitle: String {
        switch self {
        case .unknown, .stationary: "On the move"
        case .walking: "Walk"
        case .running: "Run"
        case .cycling: "Bike ride"
        case .automotive: "Drive"
        }
    }

    var symbol: String {
        switch self {
        case .unknown: "arrow.triangle.turn.up.right.diamond"
        case .stationary: "mappin"
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .cycling: "bicycle"
        case .automotive: "car"
        }
    }
}
