import Foundation

public enum GroupKind: String, Codable, Sendable { case standing, trip }

public struct GroupSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let kind: GroupKind
    public let endedAt: Date?
    public let role: String
    /// Nil until this person has chosen a name for the group.
    public let displayName: String?
    /// How many past days this person shows the group. Nil means everything they shared.
    public let historyDays: Int?
    public let sharing: Bool
    public let memberCount: Int

    enum CodingKeys: String, CodingKey {
        case id, name, kind, role, sharing
        case endedAt = "ended_at"
        case displayName = "display_name"
        case historyDays = "history_days"
        case memberCount = "member_count"
    }
}

public struct GroupSnapshot: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Sendable {
        public let id: UUID
        public let name: String
        public let kind: GroupKind
        public let endedAt: Date?

        enum CodingKeys: String, CodingKey {
            case id, name, kind
            case endedAt = "ended_at"
        }
    }

    public struct Location: Codable, Equatable, Sendable {
        public let latitude: Double
        public let longitude: Double
        public let horizontalAccuracy: Double
        public let speed: Double?
        public let course: Double?
        public let stationary: Bool
        public let quality: String?
        public let movement: String?
        public let observedAt: Date
        public let receivedAt: Date

        enum CodingKeys: String, CodingKey {
            case latitude, longitude, speed, course, stationary, quality, movement
            case horizontalAccuracy = "horizontal_accuracy"
            case observedAt = "observed_at"
            case receivedAt = "received_at"
        }
    }

    public struct Device: Codable, Equatable, Sendable {
        public let batteryLevel: Double?
        public let batteryCharging: Bool?
        public let lowPower: Bool?
        public let lastContactAt: Date

        enum CodingKeys: String, CodingKey {
            case batteryLevel = "battery_level"
            case batteryCharging = "battery_charging"
            case lowPower = "low_power"
            case lastContactAt = "last_contact_at"
        }
    }

    public struct Member: Codable, Equatable, Identifiable, Sendable {
        /// `waiting` means switched on, with nothing received since.
        public enum Sharing: String, Codable, Sendable { case on, waiting, off }

        public var id: UUID { userID }
        public let userID: UUID
        public let displayName: String?
        public let role: String
        public let isYou: Bool
        public let sharing: Sharing
        public let historyDays: Int?
        public let location: Location?
        public let device: Device?

        enum CodingKeys: String, CodingKey {
            case role, sharing, location, device
            case userID = "user_id"
            case displayName = "display_name"
            case isYou = "is_you"
            case historyDays = "history_days"
        }
    }

    public let group: Group
    /// Measure every age against this, not against the phone's own clock.
    public let serverTime: Date
    public let members: [Member]

    enum CodingKeys: String, CodingKey {
        case group, members
        case serverTime = "server_time"
    }
}

public struct Invite: Codable, Equatable, Sendable {
    public let code: String
    public let expiresAt: Date

    enum CodingKeys: String, CodingKey {
        case code
        case expiresAt = "expires_at"
    }
}

public enum JoinResult: Equatable, Sendable {
    case joined(UUID), alreadyMember(UUID)
    case invalidCode, tooManyAttempts, groupFull, tooManyGroups
}

/// Everything the screens ask the server for. Turning sharing on or off goes through `SyncEngine` instead,
/// because that has to work without a connection.
public struct Groups: Sendable {
    let account: UUID
    let server: Server
    let tokens: any TokenSource
    let outbox: Outbox
    let engine: SyncEngine

    public init(account: UUID, server: Server, tokens: any TokenSource, outbox: Outbox, engine: SyncEngine) {
        self.account = account
        self.server = server
        self.tokens = tokens
        self.outbox = outbox
        self.engine = engine
    }

    private struct Nothing: Encodable {}
    private struct GroupBody: Encodable { let p_group_id: UUID }
    private struct Outcome: Decodable {
        let outcome: String
        let group_id: UUID?
    }

    private func call<Reply: Decodable>(_ function: String, _ body: some Encodable & Sendable) async throws -> Reply {
        try Server.decode(try await data(function, body))
    }

    private func data(_ function: String, _ body: some Encodable & Sendable) async throws -> Data {
        try await authorized(tokens, as: account) { [server] in try await server.data(function, body, token: $0) }
    }

    private func perform(_ function: String, _ body: some Encodable & Sendable) async throws {
        let _: Outcome = try await call(function, body)
    }

    /// Reads an answer and keeps it for the next time there is no connection.
    private func remembering<Reply: Decodable>(_ key: String, _ function: String, _ body: some Encodable & Sendable) async throws -> Reply {
        let data = try await data(function, body)
        let reply: Reply = try Server.decode(data)
        try? await outbox.remember(data, key: key, account: account)
        return reply
    }

    private func last<Reply: Decodable>(_ key: String) async -> Reply? {
        guard let data = try? await outbox.remembered(key, account: account) else { return nil }
        return try? Server.decode(data)
    }

    public func all() async throws -> [GroupSummary] {
        let revision = await outbox.sharingRevision
        let groups: [GroupSummary] = try await remembering("groups", "my_groups", Nothing())
        await engine.learned(groups, account: account, since: revision)
        return groups
    }

    public func lastKnown() async -> [GroupSummary]? { await last("groups") }

    public func snapshot(of group: UUID) async throws -> GroupSnapshot {
        do {
            return try await remembering("snapshot-\(group)", "group_snapshot", GroupBody(p_group_id: group))
        } catch SyncFailure.refused(let code) {
            // No longer in this group, so its people don't stay on this phone either.
            try? await outbox.forget("snapshot-\(group)", account: account)
            throw SyncFailure.refused(code: code)
        }
    }

    /// The last answer, for opening the map without a connection. Show its age.
    public func lastSnapshot(of group: UUID) async -> GroupSnapshot? { await last("snapshot-\(group)") }

    private struct DayBody: Encodable {
        struct After: Codable {
            let observed_at: String
            let id: UUID
        }
        let p_group_id: UUID
        let p_user_id: UUID
        let p_from: Date
        let p_to: Date
        let p_after: After?
    }

    private struct DayPage: Decodable {
        let points: [LocationPoint]
        let next: DayBody.After?
    }

    /// What one person let this group see between two times, at most 48 hours apart, oldest first.
    public func day(of person: UUID, in group: UUID, from: Date, to: Date) async throws -> [LocationPoint] {
        var points: [LocationPoint] = []
        var after: DayBody.After?
        repeat {
            let page: DayPage = try await call("member_day",
                DayBody(p_group_id: group, p_user_id: person, p_from: from, p_to: to, p_after: after))
            points += page.points
            after = page.next
            try Task.checkCancellation()
        } while after != nil
        return points
    }

    private struct CreateBody: Encodable {
        let p_operation_id: UUID
        let p_name: String
        let p_kind: GroupKind
        let p_display_name: String
    }

    /// Use the same `operation` when trying again, so a lost answer can't create the group twice.
    /// Returns nil when this person is already in as many groups as allowed.
    public func create(_ name: String, kind: GroupKind, displayName: String, operation: UUID) async throws -> UUID? {
        let reply: Outcome = try await call("create_group",
            CreateBody(p_operation_id: operation, p_name: name, p_kind: kind, p_display_name: displayName))
        return reply.group_id
    }

    /// Stops all sharing in the trip, for everyone. Can't be undone.
    public func endTrip(_ group: UUID) async throws {
        try await perform("end_trip", GroupBody(p_group_id: group))
        _ = try? await all()
    }

    /// Replaces the group's previous code.
    public func invite(to group: UUID) async throws -> Invite {
        try await call("create_group_invite", GroupBody(p_group_id: group))
    }

    public func cancelInvite(to group: UUID) async throws {
        try await perform("cancel_group_invite", GroupBody(p_group_id: group))
    }

    private struct JoinBody: Encodable {
        let p_code: String
        let p_display_name: String
    }

    /// Joining shares nothing. Sharing is a separate choice.
    public func join(code: String, displayName: String) async throws -> JoinResult {
        let reply: Outcome = try await call("join_group", JoinBody(p_code: code, p_display_name: displayName))
        switch (reply.outcome, reply.group_id) {
        case ("joined", let group?): return .joined(group)
        case ("already_member", let group?): return .alreadyMember(group)
        case ("invalid_code", _): return .invalidCode
        case ("too_many_attempts", _): return .tooManyAttempts
        case ("group_full", _): return .groupFull
        case ("too_many_groups", _): return .tooManyGroups
        default: throw SyncFailure.unexpectedReply
        }
    }

    public func leave(_ group: UUID) async throws {
        try await perform("leave_group", GroupBody(p_group_id: group))
        try? await outbox.forget("snapshot-\(group)", account: account)
        _ = try? await all()
    }

    private struct RemoveBody: Encodable {
        let p_group_id: UUID
        let p_user_id: UUID
    }

    public func remove(_ person: UUID, from group: UUID) async throws {
        try await perform("remove_group_member", RemoveBody(p_group_id: group, p_user_id: person))
    }

    private struct NameBody: Encodable {
        let p_group_id: UUID
        let p_display_name: String
    }

    public func setDisplayName(_ name: String, in group: UUID) async throws {
        try await perform("set_display_name", NameBody(p_group_id: group, p_display_name: name))
    }

    private struct HistoryBody: Encodable {
        let p_group_id: UUID
        let p_days: Int?

        enum CodingKeys: CodingKey { case p_group_id, p_days }

        // Nil has to be written out: it means "everything", not "left out".
        func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(p_group_id, forKey: .p_group_id)
            try values.encode(p_days, forKey: .p_days)
        }
    }

    /// 0, 1, 7 or 30 past days, or nil for everything shared.
    public func shareHistory(days: Int?, with group: UUID) async throws {
        try await perform("set_history_sharing", HistoryBody(p_group_id: group, p_days: days))
    }
}
