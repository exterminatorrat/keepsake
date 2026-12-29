import CoreLocation
import Foundation
@testable import KeepsakeTracking

/// What iOS does where Apple's words and developers' reports disagree, or where Apple says nothing.
struct SystemRules: Sendable {
    /// Apple's 2016 guide and a 2023 talk say iOS brings the app back after the person swiped it away. Some developers
    /// see that, others saw no launch in a 30 km drive on iOS 26.4. Every swipe is tested both ways.
    var launchesAfterSwipe = true
    /// Apple's 2016 guide: with Background App Refresh off, iOS doesn't launch the app or tell it about movement.
    var needsBackgroundRefresh = true
    /// Low Power Mode switches Background App Refresh off (Apple). Whether that also stops wakes is an assumption.
    var lowPowerStopsWakes = false
    /// Whether the background session keeps the app running when fixes stop without a reason. Apple doesn't say.
    var sessionOutlivesSilence = false
}

/// A scripted iPhone. It follows Apple's documented rules for when an app runs, sleeps, is closed and is woken.
@MainActor
final class SimulatedPhone {
    enum Happening: Sendable, Equatable {
        case open(seconds: Int)
        case swipeAway, systemEnds, crashDuringSave(afterCommit: Bool)
        case lowPower(Bool), backgroundRefresh(Bool), battery(Double)
        case dies, starts(unlockAfter: Int, launchedBeforeUnlock: Bool)
        case permission(LocationAuthorization), precise(Bool), servicesOff(Bool), motion(Bool)
        case streamSilent(stubborn: Int), streamFails, streamRefused(seconds: Int)
        case diskFull(Bool), clock(Double), stop
    }

    let time: SimulatedTime
    let days: SimulatedDays
    let rules: SystemRules
    let disk: SimulatedDisk
    private var random: SimulatedRandom
    private var receiver: SimulatedReceiver

    // The phone
    private(set) var second = 0
    private(set) var isOn = true
    private(set) var isUnlockedSinceStart = true
    private(set) var isLowPower = false
    private(set) var refreshAllowed = true
    private(set) var battery = 0.8
    private(set) var authorization = LocationAuthorization.always
    private(set) var isPrecise = true
    private(set) var servicesOn = true
    private(set) var motionAllowed: Bool
    let startedWithMotion: Bool
    private var unlockAt: Int?
    private var lowPowerSpacing = 1

    // The app
    private(set) var app: App?
    private(set) var wasSwiped = false
    private var foregroundUntil = -1
    private var awakeUntil = -1.0
    private var awake: [Int: Double] = [:]
    private var tokens = 0
    var isForeground: Bool { app != nil && second < foregroundUntil }
    private(set) var stoppedByPerson = false

    // What iOS watches for us, also while the app is closed
    var watchesMovement = false
    var area: (place: TrackCoordinate, outside: Int)?
    private var lastChange: (x: Float, y: Float, at: Int)
    private var stillSince = 0
    private var toldArrival = true
    private var due: [(at: Int, kind: WakeEvent.Kind)] = []

    // The location stream
    private var stream: Stream?
    private var opened = 0
    private var firstFix = 0
    private var restsAfter = 180
    private var isResting = false
    private var resumesAt: Int?
    private var silent = false
    private var refusedUntil = -1
    private var stubbornUntil = -1
    private var lastDelivery = -1000

    // Motion chip
    private var activity: (movement: Movement, strong: Bool, since: Int) = (.stationary, true, 0)
    private var nextActivity: (movement: Movement, strong: Bool, at: Int)?
    private var lastTruth = Movement.stationary

    // What the run found out
    struct Log {
        var launches: [(second: Int, reason: String)] = []
        var ends: [Int] = []
        var wakes = 0
        var peakStreams = 0
        /// Seconds in which the tracker had all it needs to record. Only these count against it.
        var owed: [Bool] = []
        /// Seconds in which the app existed at all.
        var alive: [Bool] = []
        /// Seconds in which iOS could have brought the app back, had there been movement.
        var wakeable: [Bool] = []
        /// Points the tracker says it saved, over all the app's lives.
        var claimed = 0
        /// Moments after which the tracker should have been back: a wake, a launch, a repaired disk and so on.
        var chances: [(second: Int, what: String)] = []
        var shifts: [(second: Int, total: Double)] = [(0, 0)]
        var storedAfterStop = 0
        var stopSecond: Int?
    }
    private(set) var log = Log()
    private var crash: Bool?
    /// Prints what happens and how the tracker stands after it.
    var isTracing = false
    private func trace(_ what: @autoclosure () -> String) {
        guard isTracing else { return }
        let state = app.map { "\($0.service.state) saved \($0.service.source.metrics.stored) \($0.service.problem ?? "")" } ?? "no app"
        print("    \(second / 86_400)d \(second % 86_400 / 3600)h\(second % 3600 / 60)m\(second % 60)s \(what()): \(state)")
    }

    @MainActor
    final class App {
        let service: TrackingService
        let permission: SimulatedPermission
        let surroundings: SimulatedSurroundings
        let anchors: SimulatedAnchors
        var pendingPermissionChange = false

        init(phone: SimulatedPhone) {
            permission = SimulatedPermission(phone)
            surroundings = SimulatedSurroundings(phone)
            anchors = SimulatedAnchors(phone)
            let open = phone.archiveOpener()
            service = TrackingService(
                observer: LocationAuthorizationObserver(authorizationClient: permission, servicesStatusSource: permission.status),
                upstream: SimulatedUpstream(phone), platform: SimulatedPlatform(),
                openArchive: open, anchors: anchors, environment: surroundings, clock: phone.time.clock,
                servicesEnabled: { [weak phone] in phone?.servicesOn ?? false },
                foreground: { [weak phone] in phone?.isForeground ?? false }
            )
        }
    }

    init(seed: UInt64, days: SimulatedDays, rules: SystemRules, motionAllowed: Bool, start: Date) throws {
        time = SimulatedTime(start: start)
        self.days = days
        self.rules = rules
        self.motionAllowed = motionAllowed
        startedWithMotion = motionAllowed
        random = SimulatedRandom(seed ^ 0xF0E)
        receiver = SimulatedReceiver(seed: seed)
        disk = try SimulatedDisk()
        lastChange = (days.moments[0].x, days.moments[0].y, 0)
        lowPowerSpacing = random.pick([1, 1, 2, 5])
        log.alive.reserveCapacity(days.moments.count)
        log.owed.reserveCapacity(days.moments.count)
    }

    private var truth: TrueMoment { days.moments[min(second, days.moments.count - 1)] }

    // MARK: Running

    /// Installs the app, starts a recording and plays every second of the days.
    func play(_ happenings: [(at: Int, what: Happening)]) {
        var waiting = happenings.sorted { $0.at < $1.at }[...]
        time.use {
            foregroundUntil = 60
            launch("first open")
            let service = app!.service
            Task { await service.start() }
            time.settle()
            for now in 0..<days.moments.count {
                second = now
                while let next = waiting.first, next.at <= now {
                    waiting.removeFirst()
                    happen(next.what)
                    time.settle()
                    trace("\(next.what)")
                }
                tick()
                let running = isRunning
                time.advance(to: Double(now + 1), awake: running)
                time.settle()
                if crash == true { end("crash") }
                log.alive.append(app != nil)
                log.wakeable.append(isOn && iosMayWake && !stoppedByPerson)
                log.owed.append(
                    app != nil && isOn && isUnlockedSinceStart && servicesOn && authorization == .always && isPrecise
                        && !stoppedByPerson && SimulatedReceiver.hasSignal(truth.place)
                        && now >= refusedUntil && (!silent || (now >= stubbornUntil && running))
                )
            }
            // The days are over. What was saved is read from the disk, as after a relaunch.
            let closings = log.ends.count
            end("the days are over")
            log.ends.removeLast(log.ends.count - closings)
        }
    }

    /// iOS lets an app run on screen, while fixes arrive, and for a short time it granted.
    private var isRunning: Bool {
        guard app != nil, isOn else { return false }
        return isForeground || Double(second) < awakeUntil || awake.values.contains { $0 > Double(second) }
            || (stream != nil && !isResting && (rules.sessionOutlivesSilence || second - lastDelivery < 10))
    }

    private func tick() {
        guard isOn else { return }
        if let unlockAt, second >= unlockAt {
            self.unlockAt = nil
            isUnlockedSinceStart = true
            chance("unlock")
            if let app { Task { await app.service.restore() } }
            time.settle()
        }
        feelMotion()
        watchForMovement()
        for event in due where event.at <= second { wake(event.kind) }
        due.removeAll { $0.at <= second }
        if let app, app.pendingPermissionChange, isRunning {
            app.pendingPermissionChange = false
            app.permission.onChange?()
            time.settle()
        }
        deliver()
    }

    private func chance(_ what: String) { log.chances.append((second, what)) }

    // MARK: The app's life

    private func launch(_ reason: String) {
        guard isOn, app == nil else { return }
        log.launches.append((second, reason))
        chance("launch: " + reason)
        awakeUntil = Double(second) + 10
        let app = App(phone: self)
        self.app = app
        let done = app.surroundings.stayAwake("Verify local recording")
        Task {
            await app.service.restore()
            await app.service.settle(within: 25)
            done()
        }
        time.settle()
    }

    private func end(_ why: String) {
        crash = nil
        guard let app else { return }
        log.ends.append(second)
        log.claimed += app.service.source.metrics.stored
        time.forgetEverything()
        stream = nil
        foregroundUntil = -1
        awake.removeAll()
        awakeUntil = -1
        self.app = nil
        disk.released(time)
        // Reports that were on their way to the app wait with iOS and come with the next launch.
    }

    private func open(for seconds: Int) {
        guard isOn, isUnlockedSinceStart else { return }
        wasSwiped = false
        foregroundUntil = second + seconds
        if app == nil { launch("opened") }
        if let app { Task { await app.service.restore() } }
        time.settle()
    }

    fileprivate func stayAwake() -> @MainActor () -> Void {
        tokens += 1
        let id = tokens
        awake[id] = Double(second) + 30
        return { [weak self] in self?.awake[id] = nil }
    }

    func archiveOpener() -> @Sendable (Bool) async throws -> TrackingArchive? {
        let disk = disk
        return { [weak self] create in
            guard await self?.isUnlockedSinceStart == true else { throw RouteStoreError.unreadableSource }
            return try await disk.open(create: create)
        }
    }

    private func happen(_ what: Happening) {
        switch what {
        case .open(let seconds): open(for: seconds)
        case .swipeAway:
            end("swiped")
            wasSwiped = true
        case .systemEnds: if !isForeground { end("iOS") }
        case .crashDuringSave(let afterCommit):
            guard app != nil else { return }
            disk.failNextSave(afterCommit ? .afterTransactionCommit : .beforeTransactionCommit) { [weak self] in
                MainActor.assumeIsolated {
                    self?.crash = true
                    self?.time.isHalted = true
                }
            }
        case .lowPower(let on):
            isLowPower = on
            app?.surroundings.onChange?()
        case .backgroundRefresh(let on):
            refreshAllowed = on
            app?.surroundings.onChange?()
        case .battery(let level): battery = level
        case .dies:
            end("battery")
            isOn = false
            due.removeAll()
        case .starts(let unlockAfter, let early):
            isOn = true
            isUnlockedSinceStart = false
            unlockAt = second + unlockAfter
            wasSwiped = false
            if early { launch("before unlock") }
        case .permission(let value):
            authorization = value
            permissionChanged()
        case .precise(let on):
            isPrecise = on
            if on { chance("precise back") }
            permissionChanged()
        case .servicesOff(let off):
            servicesOn = !off
            permissionChanged()
        case .motion(let on): motionAllowed = on
        case .streamSilent(let stubborn):
            silent = true
            stubbornUntil = second + stubborn
        case .streamFails: stream?.close()
        case .streamRefused(let seconds):
            refusedUntil = second + seconds
            stream?.close()
        case .diskFull(let full):
            disk.isFull = full
            if !full { chance("space again") }
        case .clock(let by):
            time.clockShift += by
            log.shifts.append((second, time.clockShift))
        case .stop:
            stoppedByPerson = true
            log.stopSecond = second
            foregroundUntil = second + 20
            if let app { Task { await app.service.stop() } }
        }
    }

    private func permissionChanged() {
        if authorization == .always && servicesOn { chance("access back") }
        app?.pendingPermissionChange = true
    }

    // MARK: Wakes

    private func watchForMovement() {
        if truth.speed < 0.1 {
            if second - stillSince >= 420, !toldArrival {
                toldArrival = true
                if watchesMovement { due.append((second + random.whole(60...600), .visit)) }
            }
        } else if !truth.pottering {
            if second - stillSince >= 420, watchesMovement { due.append((second + random.whole(120...600), .visit)) }
            stillSince = second
            toldArrival = false
        }
        guard watchesMovement else { return }
        let moved = hypot(truth.x - lastChange.x, truth.y - lastChange.y)
        if moved >= 500, second - lastChange.at >= 300, SimulatedReceiver.hasSignal(truth.place) {
            lastChange = (truth.x, truth.y, second)
            due.append((second + random.whole(3...60), .significantChange))
        }
        if var area, second % 5 == 0 {
            let here = days.coordinate(Double(truth.x), Double(truth.y))
            if here.distance(to: area.place) > 200 + 100 {
                area.outside += 5
                if area.outside >= 20 {
                    due.append((second + min(300, Int(random.waiting(mean: 70))), .leftArea))
                    self.area = nil
                } else {
                    self.area = area
                }
            } else {
                area.outside = 0
                self.area = area
            }
        }
    }

    private var iosMayWake: Bool {
        guard isUnlockedSinceStart, servicesOn, authorization == .always else { return false }
        if !refreshAllowed && rules.needsBackgroundRefresh && !isForeground { return false }
        if isLowPower && rules.lowPowerStopsWakes && !isForeground { return false }
        return !(app == nil && wasSwiped && !rules.launchesAfterSwipe)
    }

    private func wake(_ kind: WakeEvent.Kind) {
        guard iosMayWake else { return }
        if app == nil { launch("\(kind)") }
        guard let app else { return }
        log.wakes += 1
        chance("wake: \(kind)")
        awakeUntil = max(awakeUntil, Double(second) + 10)
        let location: CLLocation? = switch kind {
        case .visit: nil
        case .leftArea: receiver.last
        case .significantChange: SimulatedReceiver.hasSignal(truth.place) ? receiver.coarse(truth, in: days, date: time.date) : receiver.last
        }
        app.anchors.onWake?(WakeEvent(kind: kind, location: location))
        time.settle()
        trace("woken by \(kind)")
    }

    // MARK: The stream

    /// One `liveUpdates` sequence.
    @MainActor
    final class Stream {
        private var waiting: UnsafeContinuation<RecorderLocationUpdate?, Never>?
        private var buffer: [RecorderLocationUpdate] = []
        private(set) var isClosed = false

        func next() async -> RecorderLocationUpdate? {
            await withTaskCancellationHandler {
                await withUnsafeContinuation { continuation in
                    if isClosed || Task.isCancelled { return continuation.resume(returning: nil) }
                    if buffer.isEmpty { waiting = continuation } else { continuation.resume(returning: buffer.removeFirst()) }
                }
            } onCancel: {
                MainActor.assumeIsolated { close() }
            }
        }

        func push(_ update: RecorderLocationUpdate) {
            guard !isClosed else { return }
            if let waiting {
                self.waiting = nil
                waiting.resume(returning: update)
            } else {
                buffer.append(update)
            }
        }

        func close() {
            isClosed = true
            waiting?.resume(returning: nil)
            waiting = nil
        }
    }

    fileprivate func openStream() -> Stream {
        let new = Stream()
        log.peakStreams = max(log.peakStreams, stream.map { $0.isClosed ? 1 : 2 } ?? 1)
        if second < refusedUntil { new.close() }
        stream = new
        opened = second
        // Asked again, iOS usually answers. A stubborn fault stays for a while.
        if second >= stubbornUntil { silent = false }
        isResting = false
        resumesAt = nil
        firstFix = second + random.whole(1...6)
        restsAfter = random.whole(40...240)
        lastDelivery = second
        if !silent, let old = receiver.last, random.chance(0.3) {
            new.push(RecorderLocationUpdate(location: old, stationary: false))
        }
        return new
    }

    private func deliver() {
        guard let stream, !stream.isClosed, isOn, !silent else {
            if stream?.isClosed == true { self.stream = nil }
            _ = read()
            return
        }
        guard servicesOn, authorization == .always || (authorization == .whileInUse && isForeground) else {
            if second - lastDelivery >= 1, isRunning {
                stream.push(RecorderLocationUpdate(location: nil, stationary: false, authorizationDenied: true))
                lastDelivery = second
                time.settle()
            }
            return
        }
        if isResting {
            if truth.speed > 0.3, !truth.pottering || truth.speed > 1 || random.chance(0.02) {
                if resumesAt == nil {
                    let slow = isLowPower ? 2.0 : 1
                    let delay = random.chance(0.06) ? random.between(60, 200) : random.between(4, 40)
                    resumesAt = second + Int(delay * slow)
                }
            }
            guard let resumesAt, second >= resumesAt else { return }
            isResting = false
            self.resumesAt = nil
            restsAfter = random.whole(120...300)
            opened = second
        }
        // After the rest is over, or the first fix on the move would send the phone back to sleep.
        let still = second - max(opened, lastMoved) >= restsAfter
        guard second >= firstFix, let location = read() else {
            // Without any signal iOS says so once in a while, then goes quiet.
            if second - lastDelivery == 20, !SimulatedReceiver.hasSignal(truth.place) {
                push(RecorderLocationUpdate(location: nil, stationary: false, locationUnavailable: true))
            }
            return
        }
        push(RecorderLocationUpdate(location: location, stationary: still, accuracyLimited: !isPrecise))
        if still { isResting = true }
    }

    private var lastMoved = 0

    private func read() -> CLLocation? {
        if truth.speed >= 0.1 { lastMoved = second }
        return receiver.read(
            truth, in: days, second: second, date: time.date(at: Double(second)),
            options: .init(lowPower: isLowPower, precise: isPrecise, lowPowerSpacing: lowPowerSpacing)
        )
    }

    private func push(_ update: RecorderLocationUpdate) {
        lastDelivery = second
        stream?.push(update)
        time.settle()
    }

    // MARK: Motion

    private func feelMotion() {
        let now = truth.pottering ? Movement.walking : truth.speed < 0.1 && truth.movement != .automotive ? .stationary : truth.movement
        if now != lastTruth {
            lastTruth = now
            let delay = switch now {
            case .automotive: random.between(15, 100)
            case .cycling: random.between(20, 60)
            case .stationary: random.between(5, 40)
            default: random.between(4, 18)
            }
            var felt = now
            if random.chance(0.06) { felt = random.pick([.unknown, .stationary, .walking, .automotive]) }
            nextActivity = (felt, random.chance(0.75), second + Int(delay))
        } else if now == .automotive, nextActivity == nil, random.chance(1 / 700) {
            // Smooth rides sometimes feel like standing still, or like nothing at all.
            nextActivity = (random.pick([.unknown, .stationary, .automotive]), random.chance(0.4), second + 1)
        } else if now == .automotive, nextActivity == nil, activity.movement != .automotive, random.chance(1 / 60) {
            nextActivity = (.automotive, true, second + 1)
        }
        if let next = nextActivity, second >= next.at {
            nextActivity = nil
            activity = (next.movement, next.strong, second)
        }
        app?.surroundings.feel(activity, second: second, running: isRunning)
    }
}

// MARK: - The parts the tracker talks to

@MainActor
final class SimulatedSurroundings: TrackingSurroundings {
    private weak var phone: SimulatedPhone?
    var onChange: (() -> Void)?
    private var active = false
    private var hint: MotionHint?
    private var hintAt = -1
    private var askedAt = 0

    init(_ phone: SimulatedPhone) { self.phone = phone }

    var isBackground: Bool { !(phone?.isForeground ?? false) }
    var isLowPower: Bool { phone?.isLowPower ?? false }
    var canRefreshInBackground: Bool { phone.map { $0.refreshAllowed && !$0.isLowPower } ?? true }

    func stayAwake(_ reason: String) -> @MainActor () -> Void {
        guard let phone else { return {} }
        return phone.stayAwake()
    }

    func begin() {
        active = true
        enableMotion()
    }

    func end() {
        active = false
        hint = nil
    }

    func enableMotion() {
        hint = nil
        hintAt = -1
        askedAt = phone?.second ?? 0
    }

    func refreshMotion() { if active { enableMotion() } }

    func feel(_ activity: (movement: Movement, strong: Bool, since: Int), second: Int, running: Bool) {
        guard active, running, hintAt != activity.since, second > askedAt, let phone, phone.motionAllowed else { return }
        hintAt = activity.since
        hint = MotionHint(
            movement: activity.movement, confidence: activity.strong ? .high : .medium,
            since: phone.time.date(at: Double(activity.since))
        )
    }

    func conditions(precise: Bool) -> TrackingConditions {
        TrackingConditions(
            precise: precise, background: isBackground, lowPower: isLowPower,
            lowBattery: (phone?.battery ?? 1) <= 0.2, thermalPressure: false,
            motion: phone?.motionAllowed == true ? hint : nil
        )
    }
}

@MainActor
final class SimulatedPermission: LocationAuthorizationClient {
    final class Status: LocationServicesStatusSource, @unchecked Sendable {
        private weak var phone: SimulatedPhone?
        init(_ phone: SimulatedPhone?) { self.phone = phone }
        func servicesEnabled() async -> Bool { await phone?.servicesOn ?? false }
    }

    private weak var phone: SimulatedPhone?
    var onChange: (() -> Void)?
    var status: Status { Status(phone) }

    init(_ phone: SimulatedPhone) { self.phone = phone }

    var authorization: LocationAuthorization { phone?.authorization ?? .denied }
    var fullAccuracy: Bool { phone?.isPrecise ?? false }
    func requestWhenInUseAuthorization() {}
}

@MainActor
final class SimulatedAnchors: WakeAnchoring {
    private weak var phone: SimulatedPhone?
    var onWake: ((WakeEvent) -> Void)?

    init(_ phone: SimulatedPhone) { self.phone = phone }

    func arm(around center: CLLocationCoordinate2D?) {
        phone?.watchesMovement = true
        if let center {
            phone?.area = (TrackCoordinate(latitude: center.latitude, longitude: center.longitude), 0)
        }
    }

    func disarm() {
        phone?.watchesMovement = false
        phone?.area = nil
    }
}

@MainActor
final class SimulatedPlatform: RecorderRuntimePlatform {
    final class Handle: RecorderServiceSessionHandle, RecorderBackgroundActivityHandle {
        private var end: AsyncStream<Never>.Continuation?
        func invalidate() { end?.finish() }
        func collectDiagnostics(_ receive: @escaping @MainActor (RecorderServiceDiagnostic) async -> Void) async throws {
            let (stream, continuation) = AsyncStream<Never>.makeStream()
            end = continuation
            for await _ in stream {}
            // The real sequence ends only when the session does.
        }
    }

    func makeBackgroundActivityHandle() -> any RecorderBackgroundActivityHandle { Handle() }
    func makeServiceSessionHandle() -> any RecorderServiceSessionHandle { Handle() }
}

@MainActor
final class SimulatedUpstream: RecorderLocationUpdateSource {
    private weak var phone: SimulatedPhone?
    init(_ phone: SimulatedPhone) { self.phone = phone }

    func collect(_ receive: @escaping @MainActor (RecorderLocationUpdate) async -> Bool) async throws {
        guard let stream = phone?.openStream() else { return }
        defer { stream.close() }
        while let update = await stream.next() {
            guard await receive(update) else { return }
        }
    }
}
