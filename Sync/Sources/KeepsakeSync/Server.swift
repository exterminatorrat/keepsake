import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why something didn't reach the server, sorted by what to do next.
public enum SyncFailure: Error, Equatable, Sendable {
    /// No connection, a dropped one, or one that took too long.
    case unreachable
    /// Something answered, but not the way our server does. A hotel's sign-in page does this.
    case unexpectedReply
    /// The server is having trouble or has no room.
    case unavailable
    case slowDown(TimeInterval?)
    case tooLarge
    case signInNeeded
    /// The server understood and said no. The code is one of ours, such as KSL04.
    case refused(code: String)
}

public struct RecordReply: Decodable, Equatable, Sendable {
    public enum Status: String, Sendable {
        case stored, duplicate, expired, deleted, future, invalid
        case notShared = "not_shared"
    }

    public struct Result: Decodable, Equatable, Sendable {
        public let id: UUID?
        /// Nil when a newer server uses a word this version doesn't know.
        public let status: Status?

        init(id: UUID?, status: Status?) {
            self.id = id
            self.status = status
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decodeIfPresent(String.self, forKey: .id).flatMap(UUID.init(uuidString:))
            status = Status(rawValue: try values.decode(String.self, forKey: .status))
        }

        enum CodingKeys: CodingKey { case id, status }
    }

    public let results: [Result]
    public let serverTime: Date

    enum CodingKeys: String, CodingKey {
        case results
        case serverTime = "server_time"
    }
}

public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

/// Gives a valid access token for one account. Throws `SyncFailure.signInNeeded` when that isn't possible
/// without the person, and any other error when it only failed for now.
public protocol TokenSource: Sendable {
    func accessToken(for account: UUID, refresh: Bool) async throws -> String
}

/// Calls the database functions over HTTPS. Holds no secrets: the publishable key is meant to be public.
public struct Server: Sendable {
    let url: URL
    let publishableKey: String
    let fetch: Fetch

    public init(url: URL, publishableKey: String, fetch: @escaping Fetch) {
        self.url = url
        self.publishableKey = publishableKey
        self.fetch = fetch
    }

    func data(_ function: String, _ body: some Encodable, token: String) async throws -> Data {
        var request = URLRequest(url: url.appendingPathComponent("rest/v1/rpc/\(function)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = try ServerJSON.encoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let data: Data, response: URLResponse
        do { (data, response) = try await fetch(request) } catch { throw SyncFailure.unreachable }
        guard let http = response as? HTTPURLResponse else { throw SyncFailure.unexpectedReply }
        guard http.statusCode != 200 else { return data }
        throw Self.failure(http, data)
    }

    func call<Reply: Decodable>(_ function: String, _ body: some Encodable, token: String) async throws -> Reply {
        try Self.decode(try await data(function, body, token: token))
    }

    static func decode<Reply: Decodable>(_ data: Data) throws -> Reply {
        do { return try ServerJSON.decoder().decode(Reply.self, from: data) } catch { throw SyncFailure.unexpectedReply }
    }

    private struct Problem: Decodable { let code: String? }

    private static func failure(_ response: HTTPURLResponse, _ body: Data) -> SyncFailure {
        let code = (try? JSONDecoder().decode(Problem.self, from: body))?.code
        switch response.statusCode {
        case 401: return .signInNeeded
        case 413: return .tooLarge
        case 429: return .slowDown(response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        case _ where code == "KSL06": return .tooLarge
        case _ where code?.hasPrefix("KS") == true: return .refused(code: code!)
        case 300..<400: return .unexpectedReply
        // Includes 402, when the project is over its limits, and 404, when the database isn't set up yet.
        default: return .unavailable
        }
    }

    // MARK: Sending

    private struct RecordBody: Encodable {
        let p_points: [LocationPoint]
        let p_device: DeviceState?
    }

    func record(_ points: [LocationPoint], device: DeviceState?, token: String) async throws -> RecordReply {
        try await call("record_locations", RecordBody(p_points: points, p_device: device), token: token)
    }

    private struct SharingBody: Encodable {
        let p_group_id: UUID
        let p_sharing: Bool
        let p_at: Date
    }

    private struct DeleteBody: Encodable {
        let p_from: Date?
        let p_to: Date
    }

    private struct Outcome: Decodable { let outcome: String }

    func perform(_ action: Outbox.Command.Action, token: String) async throws {
        let _: Outcome = switch action {
        case .sharing(let group, let on, let at):
            try await call("set_sharing", SharingBody(p_group_id: group, p_sharing: on, p_at: at), token: token)
        case .deleteHistory(let from, let to):
            try await call("delete_location_history", DeleteBody(p_from: from, p_to: to), token: token)
        }
    }
}

/// Runs one request as one account, renewing an expired sign-in once.
func authorized<Reply: Sendable>(
    _ tokens: any TokenSource, as account: UUID, _ request: @Sendable (String) async throws -> Reply
) async throws -> Reply {
    func token(refresh: Bool) async throws -> String {
        do {
            let token = try await tokens.accessToken(for: account, refresh: refresh)
            // Last guard against sending one person's locations as somebody else.
            guard subject(of: token) == account else { throw SyncFailure.signInNeeded }
            return token
        } catch let failure as SyncFailure {
            throw failure
        } catch {
            throw SyncFailure.unreachable
        }
    }
    do {
        return try await request(try await token(refresh: false))
    } catch SyncFailure.signInNeeded {
        return try await request(try await token(refresh: true))
    }
}

/// The account a token was issued to. Not a security check: the server does that.
func subject(of token: String) -> UUID? {
    struct Claims: Decodable { let sub: String }
    let parts = token.split(separator: ".")
    guard parts.count == 3 else { return nil }
    var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    text += String(repeating: "=", count: (4 - text.count % 4) % 4)
    guard let data = Data(base64Encoded: text), let claims = try? JSONDecoder().decode(Claims.self, from: data) else { return nil }
    return UUID(uuidString: claims.sub)
}
