import Foundation
@testable import KeepsakeTracking

/// The same seed always gives the same numbers, on every machine.
struct SimulatedRandom: RandomNumberGenerator {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
    mutating func whole(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.upperBound - range.lowerBound + 1))
    }
    mutating func chance(_ probability: Double) -> Bool { unit() < probability }
    mutating func pick<T>(_ values: [T]) -> T { values[whole(0...(values.count - 1))] }
    mutating func normal(_ mean: Double = 0, _ deviation: Double = 1) -> Double {
        mean + deviation * (-2 * log(max(unit(), 1e-300))).squareRoot() * cos(2 * .pi * unit())
    }
    /// Most values near `median`, now and then a much larger one.
    mutating func skewed(median: Double, spread: Double) -> Double { median * exp(normal(0, spread)) }
    mutating func waiting(mean: Double) -> Double { -mean * log(max(unit(), 1e-300)) }
}

private typealias EnqueueOriginal = @convention(thin) (UnownedJob) -> Void
private typealias EnqueueHook = @convention(thin) (UnownedJob, EnqueueOriginal) -> Void
private typealias MainOriginal = @convention(thin) () -> UnownedSerialExecutor
private typealias MainHook = @convention(thin) (MainOriginal) -> UnownedSerialExecutor

/// Takes the place of the main thread while a simulation runs.
private final class SimulatedMain: SerialExecutor {
    static let shared = SimulatedMain()
    func enqueue(_ job: consuming ExecutorJob) { SimulatedTime.running?.add(UnownedJob(job), main: true) }
    func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) }
    func checkIsolated() {}
}

/// Runs every task of the tracker on this thread, one after another, on a clock that jumps forward.
/// A day takes seconds, and the same seed always runs the same steps in the same order.
/// Only work that starts on this thread is taken over, so other tests in the same process aren't touched.
final class SimulatedTime: @unchecked Sendable {
    private struct Sleeper {
        let due: Double
        let order: Int
        let continuation: UnsafeContinuation<Void, any Error>
    }

    nonisolated(unsafe) fileprivate static var running: SimulatedTime?
    private nonisolated(unsafe) static let hooks = (
        global: hook("swift_task_enqueueGlobal_hook", as: EnqueueHook?.self),
        main: hook("swift_task_getMainExecutor_hook", as: MainHook?.self)
    )

    /// Places the Swift runtime leaves for tests and debuggers to step in.
    private static func hook<T>(_ name: String, as type: T.Type) -> UnsafeMutablePointer<T> {
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), name) else { fatalError("No \(name) in this Swift runtime") }
        return symbol.assumingMemoryBound(to: type)
    }

    private nonisolated(unsafe) let thread = pthread_self()
    private var jobs: [(job: UnownedJob, main: Bool)] = []
    private var head = 0
    private var sleepers: [Int: Sleeper] = [:]
    private var order = 0
    private let origin = ContinuousClock.now
    /// Seconds since the run began. It never jumps back, also when someone changes the clock.
    private(set) var elapsed = 0.0
    var start: Date
    /// What someone, or the network, did to the phone's clock.
    var clockShift = 0.0
    /// The app crashed in the middle of something. Not one more step of it may run.
    var isHalted = false
    /// The app is gone, but what it handed to the disk still runs to its end. Nothing of it reaches the app.
    private var isLeaving = false

    init(start: Date) { self.start = start }

    var date: Date { start.addingTimeInterval(elapsed + clockShift) }

    func date(at second: Double) -> Date { start.addingTimeInterval(second + clockShift) }

    var clock: TrackingClock {
        TrackingClock(
            date: { [self] in date },
            instant: { [self] in origin.advanced(by: .seconds(elapsed)) },
            sleep: { [self] in try await sleep($0) }
        )
    }

    private func sleep(_ duration: Duration) async throws {
        order += 1
        let id = order
        let parts = duration.components
        let due = elapsed + Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        try await withTaskCancellationHandler {
            try await withUnsafeThrowingContinuation { (continuation: UnsafeContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    sleepers[id] = Sleeper(due: due, order: id, continuation: continuation)
                }
            }
        } onCancel: {
            sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Everything the block starts, directly or later, belongs to the simulation.
    func use<T>(_ body: () throws -> T) rethrows -> T {
        precondition(Self.running == nil, "One simulation at a time")
        Self.running = self
        _ = SimulatedMain.shared
        let before = (Self.hooks.global.pointee, Self.hooks.main.pointee)
        Self.hooks.global.pointee = { job, original in
            guard let time = SimulatedTime.here else { return original(job) }
            time.add(job, main: false)
        }
        Self.hooks.main.pointee = { original in
            SimulatedTime.here == nil ? original() : SimulatedMain.shared.asUnownedSerialExecutor()
        }
        defer {
            Self.hooks.global.pointee = before.0
            Self.hooks.main.pointee = before.1
            Self.running = nil
        }
        return try body()
    }

    /// The running simulation, if this is its thread.
    private static var here: SimulatedTime? {
        guard let running, pthread_equal(running.thread, pthread_self()) != 0 else { return nil }
        return running
    }

    fileprivate func add(_ job: UnownedJob, main: Bool) {
        if isLeaving && main { return }
        jobs.append((job, main))
    }

    /// Runs what is ready now.
    func settle() {
        while head < jobs.count, !isHalted {
            let next = jobs[head]
            head += 1
            if head > 4096 {
                jobs.removeFirst(head)
                head = 0
            }
            if next.main {
                next.job.runSynchronously(on: SimulatedMain.shared.asUnownedSerialExecutor())
            } else {
                next.job.runSynchronously(on: globalConcurrentExecutor.asUnownedTaskExecutor())
            }
        }
        guard !isHalted else { return }
        jobs.removeAll(keepingCapacity: true)
        head = 0
    }

    /// Moves to `second`. Timers fire on the way, but only in an app that iOS lets run.
    func advance(to second: Double, awake: Bool) {
        if awake {
            while !isHalted, let next = sleepers.values.filter({ $0.due <= second }).min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) {
                elapsed = max(elapsed, next.due)
                sleepers[next.order] = nil
                next.continuation.resume()
                settle()
            }
        }
        elapsed = max(elapsed, second)
    }

    /// The app is gone: nothing it had planned happens any more.
    func forgetEverything() {
        isHalted = false
        sleepers.removeAll()
        jobs = jobs[head...].filter { !$0.main }
        head = 0
        isLeaving = true
        settle()
        isLeaving = false
    }
}
