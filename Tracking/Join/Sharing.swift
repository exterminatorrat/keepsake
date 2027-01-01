import Foundation
import KeepsakeSync
import Observation

/// The real people in your groups, and your own places on their way to them.
///
/// Everything it knows is kept on this iPhone too, so the map opens without a connection and says how old it is.
@Observable @MainActor
final class Sharing: PeopleSource {
    /// Made once per launch and kept through a sign-out, because places saved meanwhile still belong in the queue.
    private struct Link {
        let outbox: Outbox
        let engine: SyncEngine
        let phone: PhoneSync
    }

    private struct SignInTokens: TokenSource {
        let service: any SignInService

        func accessToken(for account: UUID, refresh: Bool) async throws -> String {
            do { return try await service.accessToken(for: AccountID(rawValue: account), refresh: refresh) }
            catch AppServiceError.signInNeeded { throw SyncFailure.signInNeeded }
        }
    }

    private static let liveInterval = Duration.seconds(5)
    private static let listInterval: TimeInterval = 60

    let you: Account
    @ObservationIgnored private let tracker: TrackingService
    @ObservationIgnored private let server: Server?
    @ObservationIgnored private var link: Link?
    @ObservationIgnored private var api: Groups?
    @ObservationIgnored private var listeners: [Task<Void, Never>] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var days: [String: RemoteDays] = [:]
    @ObservationIgnored private var invites: [SharingGroup.ID: GroupInvite] = Sharing.savedInvites() { didSet { Sharing.save(invites) } }
    @ObservationIgnored private var listedAt = Date.distantPast
    /// A create whose answer got lost is asked for again under the same id, so it can't happen twice.
    @ObservationIgnored private var creating: (name: String, isTrip: Bool, id: UUID)?

    private(set) var groups: [SharingGroup] = []
    /// The first list from the server or this iPhone has arrived.
    private(set) var isLoaded = false
    private(set) var refreshedAt: Date?
    private var members: [SharingGroup.ID: [Person]] = [:]
    private var shared: Set<SharingGroup.ID> = []
    private var queue = KeepsakeSync.SyncStatus()
    /// Misses in a row. One lost request is not yet a lost connection.
    private var misses = 0

    let now: Date? = nil

    init(account: Account, tracker: TrackingService, server: Server?) {
        you = account
        self.tracker = tracker
        self.server = server
    }

    static func make(tracker: TrackingService, info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> Sharing {
        do {
            let configuration = try BackendConfiguration(info: info)
            let cache = try AccountGroupCache(namespace: configuration.namespace)
            let latch = LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json"))
            let backend = SupabaseBackend(configuration: configuration, cache: cache, latch: latch)
            let server = Server(url: configuration.url, publishableKey: configuration.publishableKey, fetch: PlainRequests.fetch())
            return Sharing(account: Account(service: backend), tracker: tracker, server: server)
        } catch {
            return Sharing(account: Account(service: nil), tracker: tracker, server: nil)
        }
    }

    // MARK: Opening

    /// Call at every launch, also one by iOS in the background, and whenever the app comes to the front.
    /// Does only what is still missing, so calling it again is free.
    func open() async {
        if let opening { return await opening.value }
        let task = Task { await openOnce() }
        opening = task
        await task.value
        opening = nil
    }

    private func openOnce() async {
        await you.open()
        guard let identity = you.identity, let server, let service = you.service else { return }
        guard api == nil else { link?.phone.wake(.opened); return }
        do {
            let tokens = SignInTokens(service: service)
            let link = try self.link ?? makeLink(server, tokens)
            self.link = link
            listen(to: link)
            try await link.engine.signedIn(as: identity.id.rawValue)
            let api = Groups(account: identity.id.rawValue, server: server, tokens: tokens, outbox: link.outbox, engine: link.engine)
            self.api = api
            if let known = await api.lastKnown() { await show(known) }
            for group in groups {
                if let snapshot = await api.lastSnapshot(of: group.id) { show(snapshot, measured: false) }
            }
            link.phone.wake(.opened)
            await refresh()
        } catch {
            // The queue can't be opened before the first unlock. The next call tries again.
        }
    }

    private func makeLink(_ server: Server, _ tokens: SignInTokens) throws -> Link {
        let outbox = try OutboxFolder.open()
        let engine = SyncEngine(outbox: outbox, feed: TrackerFeed(tracker: tracker), server: server, tokens: tokens, device: PhoneSync.device)
        return Link(outbox: outbox, engine: engine, phone: PhoneSync(engine: engine))
    }

    private func listen(to link: Link) {
        guard listeners.isEmpty else { return }
        let saved = tracker.savedEvents()
        listeners = [
            Task {
                for await event in saved {
                    if case .cleared(let time) = event { await link.engine.historyCleared(at: time) } else { link.phone.wake(.routine) }
                }
            },
            Task { [weak self] in
                for await status in await link.engine.statuses() {
                    guard let self else { return }
                    if queue != status { queue = status }
                    if status.state == .needsSignIn { await signInMayBeOver() }
                }
            },
        ]
    }

    private func signInMayBeOver() async {
        await you.confirm()
        guard you.identity == nil else { return }
        forget()
    }

    /// Clears what the screens show. The queue stays, and goes on once the same person signs in again.
    private func forget() {
        api = nil
        groups = []
        members = [:]
        days = [:]
        invites = [:]
        shared = []
        refreshedAt = nil
        isLoaded = false
        misses = 0
        listedAt = .distantPast
    }

    // MARK: What the screens read

    var account: YourAccount? {
        you.identity.map { YourAccount(email: $0.email ?? "", name: you.name ?? "") }
    }

    var sync: SyncStatus {
        guard you.identity != nil else { return .localOnly }
        if misses > 1 { return .offline(waiting: queue.waiting) }
        return switch queue.state {
        case .signedOut, .storageProblem: .localOnly
        case .upToDate: .upToDate
        case .waitingForConnection: .offline(waiting: queue.waiting)
        case .sending, .waitingForServer: .sending(waiting: queue.waiting)
        case .needsSignIn: .needsSignIn(waiting: queue.waiting)
        }
    }

    func people(in group: SharingGroup.ID) -> [Person] { members[group] ?? [] }

    func knows(_ group: SharingGroup.ID) -> Bool { members[group] != nil }

    /// Saved places aren't on the server yet.
    func places(in group: SharingGroup.ID) -> [SavedPlace] { [] }

    func road(near point: DayJournal.Point) -> String? { nil }

    func isSharing(with group: SharingGroup.ID) -> Bool { shared.contains(group) }

    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)? {
        guard let api, let member = members[group]?.first(where: { $0.id == person }), member.showsDays else { return nil }
        let key = "\(group) \(person)"
        if let known = days[key] { return known }
        let history = RemoteDays { from, to in
            try await api.day(of: person, in: group, from: from, to: to)
        } seen: { [weak self] in
            self?.members[group]?.first { $0.id == person }?.position?.seenAt
        }
        days[key] = history
        return history
    }

    // MARK: Your choice

    func setSharing(_ sharing: Bool, with group: SharingGroup.ID) {
        guard let link else { return }
        if sharing { shared.insert(group) } else { shared.remove(group) }
        Task {
            do {
                try await link.engine.setSharing(sharing, group: group)
                // Otherwise a phone at rest would say nothing until it moves.
                if sharing { _ = await tracker.freshFix() }
                link.phone.wake(.opened)
            } catch {
                // The choice wasn't kept, so the switch goes back to what is true.
                if let kept = try? await link.engine.sharedGroups() { shared = kept }
            }
        }
    }

    // MARK: Staying current

    func watch(_ group: SharingGroup.ID) async {
        while !Task.isCancelled {
            if Date.now.timeIntervalSince(listedAt) > Self.listInterval { await refresh() }
            if groups.contains(where: { $0.id == group }) { await look(at: group) }
            try? await Task.sleep(for: Self.liveInterval)
        }
    }

    func refresh() async {
        guard let api else { return await open() }
        do {
            let list = try await api.all()
            reached()
            listedAt = .now
            await show(list)
        } catch {
            // A list is known, so this can wait its turn. Without one it is the only thing that matters.
            if isLoaded { listedAt = .now }
            missed(error)
        }
        // Someone who asks to try again means everything, also what waits to be sent.
        if case .waitingForConnection = queue.state, misses == 0 { link?.phone.wake(.opened) }
    }

    /// One after the other, which is soon enough for a list that already shows what this iPhone knew.
    func lookAround() async {
        for group in groups.map(\.id) where !Task.isCancelled { await look(at: group) }
    }

    /// The first answer about your groups may never come without a connection.
    var hasTried: Bool { isLoaded || misses > 0 }

    private func look(at group: SharingGroup.ID) async {
        guard let api else { return }
        do {
            let snapshot = try await api.snapshot(of: group)
            guard !Task.isCancelled else { return }
            reached()
            show(snapshot, measured: true)
            // The trip just ended. The list takes it off the map.
            if snapshot.group.endedAt != nil { await refresh() }
        } catch SyncFailure.refused {
            // No longer in this group, or the trip is over. The list knows which.
            members[group] = nil
            await refresh()
        } catch { missed(error) }
    }

    /// The server answered. After misses that is the first sign of the connection, so what waits goes out now.
    private func reached() {
        refreshedAt = .now
        guard misses > 0 else { return }
        misses = 0
        // A group may have changed in the meantime.
        listedAt = .distantPast
        link?.phone.wake(.opened)
    }

    private func missed(_ error: any Error) {
        switch error {
        case is CancellationError: break
        case SyncFailure.signInNeeded: Task { await signInMayBeOver() }
        case SyncFailure.unreachable, SyncFailure.unexpectedReply: if !Task.isCancelled { misses += 1 }
        default: break
        }
    }

    private func show(_ list: [GroupSummary]) async {
        // An ended trip keeps its days for later, but nobody sees each other in it anymore.
        let open = list.filter { $0.endedAt == nil }
        let next = open.map {
            SharingGroup(id: $0.id, name: $0.name, memberCount: $0.memberCount, isTrip: $0.kind == .trip,
                         isOwner: $0.role == "owner", historyDays: $0.historyDays)
        }
        if groups != next { groups = next }
        members = members.filter { group, _ in next.contains { $0.id == group } }
        // Includes switches the server hasn't heard about yet.
        let kept = try? await link?.engine.sharedGroups()
        let now = kept ?? Set(open.filter(\.sharing).map(\.id))
        if shared != now { shared = now }
        if you.name == nil, let name = open.compactMap(\.displayName).first { you.setName(name) }
        if !isLoaded { isLoaded = true }
    }

    private func show(_ snapshot: GroupSnapshot, measured: Bool) {
        // Ages are shown by this phone's clock. If that one is wrong, the server's times move with it.
        let ahead = measured ? snapshot.serverTime.timeIntervalSinceNow : 0
        let shift = abs(ahead) > 30 ? -ahead : 0
        let next = snapshot.members.filter { !$0.isYou }.enumerated().map { index, member in
            Person(
                id: member.userID, name: member.displayName ?? "Someone", sharing: Person.Sharing(member.sharing),
                movement: member.location?.movement.flatMap(Movement.init(rawValue:)) ?? (member.location?.stationary == true ? .stationary : .unknown),
                position: member.sharing == .off ? nil : member.location.map {
                    .init(point: .init(latitude: $0.latitude, longitude: $0.longitude), accuracy: $0.horizontalAccuracy,
                          seenAt: $0.observedAt.addingTimeInterval(shift))
                },
                batteryPercent: member.device?.batteryLevel.map { Int(($0 * 100).rounded()) },
                lastConnected: member.device?.lastContactAt.addingTimeInterval(shift),
                look: index % PersonColor.others.count, isOwner: member.role == "owner", showsDays: member.historyDays != 0,
                historyDays: member.historyDays
            )
        }
        if members[snapshot.group.id] != next { members[snapshot.group.id] = next }
    }

    // MARK: Groups

    private func ask<Answer>(_ question: (Groups) async throws -> Answer) async throws -> Answer {
        if api == nil { await open() }
        guard let api else { throw you.phase == .notSetUp ? GroupProblem.notSetUp : .offline }
        do { return try await question(api) } catch {
            if case SyncFailure.signInNeeded = error { Task { await signInMayBeOver() } }
            throw GroupProblem(error)
        }
    }

    func create(_ name: String, isTrip: Bool) async throws -> SharingGroup.ID {
        let id = if let creating, creating.name == name, creating.isTrip == isTrip { creating.id } else { UUID() }
        creating = (name, isTrip, id)
        let yourName = you.name ?? ""
        let made = try await ask { try await $0.create(name, kind: isTrip ? .trip : .standing, displayName: yourName, operation: id) }
        creating = nil
        guard let made else { throw GroupProblem.tooManyGroups }
        await refresh()
        return made
    }

    func join(_ code: String) async throws -> SharingGroup.ID {
        let yourName = you.name ?? ""
        switch try await ask({ try await $0.join(code: code, displayName: yourName) }) {
        case .joined(let group), .alreadyMember(let group):
            await refresh()
            await look(at: group)
            return group
        case .invalidCode: throw GroupProblem.expiredCode
        case .tooManyAttempts: throw GroupProblem.tooManyAttempts
        case .groupFull: throw GroupProblem.groupFull
        case .tooManyGroups: throw GroupProblem.tooManyGroups
        }
    }

    /// The same as `join`, with everything the server said. Only it knows whether you were in the group before.
    func answer(to code: String) async -> JoinAnswer {
        let yourName = you.name ?? ""
        do {
            // Read here, because `ask` has fewer words for it. Only a sign-in that ended has to go through there.
            let answer = try await ask { api -> JoinAnswer in
                do {
                    return JoinAnswer(try await api.join(code: code, displayName: yourName))
                } catch {
                    if case SyncFailure.signInNeeded = error { throw error }
                    return JoinAnswer(error)
                }
            }
            if let group = answer.group {
                await refresh()
                await look(at: group)
            }
            return answer
        } catch { return JoinAnswer(error) }
    }

    /// The server keeps only a fingerprint of a code, so a code someone already has can be shown again only from here.
    func invite(to group: SharingGroup.ID, renew: Bool) async throws -> GroupInvite {
        if !renew, let known = invites[group], known.expiresAt > .now.addingTimeInterval(3600) { return known }
        let made = try await ask { try await $0.invite(to: group) }
        let invite = GroupInvite(code: made.code, expiresAt: made.expiresAt)
        invites[group] = invite
        return invite
    }

    func leave(_ group: SharingGroup.ID) async throws {
        try await ask { try await $0.leave(group) }
        await refresh()
    }

    func remove(_ person: Person.ID, from group: SharingGroup.ID) async throws {
        try await ask { try await $0.remove(person, from: group) }
        members[group]?.removeAll { $0.id == person }
        // Whoever was removed may still know the old code, so the server ended it.
        invites[group] = nil
        days["\(group) \(person)"] = nil
        await refresh()
    }

    func endTrip(_ group: SharingGroup.ID) async throws {
        try await ask { try await $0.endTrip(group) }
        await refresh()
    }

    func shareHistory(days: Int?, with group: SharingGroup.ID) async throws {
        try await ask { try await $0.shareHistory(days: days, with: group) }
        await refresh()
    }

    func rename(_ name: String) async throws {
        guard let name = Account.cleanName(name) else { throw GroupProblem.failed }
        for group in groups { try await ask { try await $0.setDisplayName(name, in: group.id) } }
        you.setName(name)
    }

    /// Recording goes on. What was not sent yet waits for this account and nobody else.
    func signOut() async throws {
        try await link?.engine.signedOut()
        try await you.signOut()
        forget()
    }
}

/// Codes outlive the app being closed, and end by themselves after two days.
private extension Sharing {
    static func savedInvites() -> [SharingGroup.ID: GroupInvite] {
        UserDefaults.standard.data(forKey: "invites").flatMap { try? JSONDecoder().decode([SharingGroup.ID: GroupInvite].self, from: $0) } ?? [:]
    }

    static func save(_ invites: [SharingGroup.ID: GroupInvite]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(invites.filter { $0.value.expiresAt > .now }), forKey: "invites")
    }
}

extension Person.Sharing {
    init(_ sharing: GroupSnapshot.Member.Sharing) {
        self = switch sharing {
        case .on: .on
        case .waiting: .waiting
        case .off: .paused
        }
    }
}

extension GroupProblem {
    init(_ error: any Error) {
        self = switch error {
        case let problem as GroupProblem: problem
        case SyncFailure.unreachable, SyncFailure.unexpectedReply: .offline
        case SyncFailure.signInNeeded: .signInNeeded
        case SyncFailure.refused: .notAllowed
        case SyncFailure.slowDown: .tooManyAttempts
        case is URLError: .offline
        default: .failed
        }
    }
}
