import Foundation
import Security
import Supabase

typealias BackendFetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

struct BackendConfiguration: Sendable {
    let url: URL
    let publishableKey: String
    let namespace: String
    static let sessionKey = "keepsake.auth.session.v1"

    init(info: [String: Any]) throws {
        guard let rawURL = info["KeepsakeSupabaseURL"] as? String,
              let url = URL(string: rawURL), url.scheme == "https" || Self.isTestServer(url),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let key = info["KeepsakeSupabasePublishableKey"] as? String,
              key.hasPrefix("sb_publishable_"), key.count > "sb_publishable_".count,
              !key.contains(where: { $0.isWhitespace }),
              let bundle = info["CFBundleIdentifier"] as? String, !bundle.contains("$("),
              let environment = info["KeepsakeEnvironment"] as? String,
              !environment.isEmpty, environment.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }) else {
            throw AppServiceError.configurationUnavailable
        }
        self.url = url
        publishableKey = key
        let port = url.port.map { $0 == 443 ? "" : ".port-\($0)" } ?? ""
        namespace = "\(bundle).\(environment).\(host.lowercased())\(port)"
    }

    /// A server on the same Mac, for tests in the simulator. No other build accepts an address without encryption.
    private static func isTestServer(_ url: URL) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        url.scheme == "http" && url.host == "127.0.0.1"
        #else
        false
        #endif
    }
}

/// The sign-in in the keychain. It can be read once the iPhone was unlocked after a restart, and never leaves this iPhone.
///
/// Supabase's own store reports an entry that isn't there as an error. On a new iPhone nothing is there yet, and that is
/// something else than storage that can't be read.
struct SignInKeychain: AuthLocalStorage {
    struct Failure: Error, Equatable { let status: OSStatus }

    let service: String

    private func entry(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key]
    }

    func retrieve(key: String) throws -> Data? {
        var query = entry(key), found: CFTypeRef?
        query[kSecReturnData] = true
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Failure(status: status) }
        return data
    }

    func store(key: String, value: Data) throws {
        let content: [CFString: Any] = [kSecValueData: value, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(entry(key) as CFDictionary, content as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(entry(key).merging(content) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func remove(key: String) throws {
        let status = SecItemDelete(entry(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

/// The link in Supabase's sign-in email, on its way back into the app or copied out of the email.
enum SignInLink: Equatable, Sendable {
    /// Where the link leads once it is opened. The project's list of redirect URLs has to hold exactly this.
    static let home = URL(string: "keepsake://sign-in")!

    /// It was opened, and came back with a code that only the iPhone that asked for the email can use, for five minutes.
    case opened(code: String)
    /// It is still as it was in the email, so it works on any iPhone, once.
    case unopened(hash: String, type: EmailOTPType)
    /// It was opened, and the server turned it down because it was used before or is too old.
    case refused

    /// Nil for anything that isn't such a link. `server` is the project's own address.
    init?(_ text: String, server: URL) {
        let words = text.split { $0.isWhitespace || "<>\"".contains($0) }
        guard let word = words.first(where: { $0.contains("://") }), let link = URLComponents(string: String(word)) else { return nil }
        self.init(link, server: server, isWrapped: false)
    }

    private init?(_ link: URLComponents, server: URL, isWrapped: Bool) {
        let isHome = link.scheme?.lowercased() == Self.home.scheme
        guard isHome ? link.host == Self.home.host : ["http", "https"].contains(link.scheme?.lowercased()) else { return nil }
        let query = link.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }

        if link.host?.lowercased() == server.host?.lowercased(), link.port == server.port, link.path == "/auth/v1/verify" {
            guard let hash = value("token_hash") ?? value("token"), let type = value("type").flatMap(EmailOTPType.init(rawValue:)),
                  [.signup, .magiclink, .email].contains(type) else { return nil }
            self = .unopened(hash: hash, type: type)
            return
        }
        // Some mail apps send every link through an address of their own, with the real one inside.
        if !isHome, !isWrapped {
            for item in query {
                if let inside = item.value.flatMap(URLComponents.init(string:)), let found = Self(inside, server: server, isWrapped: true) {
                    self = found
                    return
                }
            }
        }
        if value("error") != nil { self = .refused } else if let code = value("code") { self = .opened(code: code) } else { return nil }
    }
}

extension AppServiceError {
    static let usedLink = rejected("This link was already used or is too old. Ask for a new email.")
    static let linkFromElsewhere = rejected("This link is from another iPhone or an older email. Ask for a new one here.")
    static let linkForSomeoneElse = rejected("This link is for another email address.")
    static let unknownLink = rejected("This isn’t the link from Keepsake’s email. Copy it again, without opening it.")
    static let tooManyEmails = rejected("No more emails for now. Use the newest one you have, or try again later.")
}

struct AuthCredentialStore: Sendable {
    let storage: any AuthLocalStorage
    static let markerKey = "keepsake.auth.local-signout.v1"
    private static let secretKey = BackendConfiguration.sessionKey + "-code-verifier"
    private static let earlierSecretsKey = "keepsake.auth.earlier-secrets.v1"
    static let ownedKeys = [BackendConfiguration.sessionKey, secretKey, earlierSecretsKey, "supabase.session"]

    /// What proves that this iPhone asked for an email, one for each time it asked, newest first.
    ///
    /// Supabase's client keeps only the newest. But when the server refuses to send another email, the one before it still
    /// counts, and depending on the account it wants the proof of either.
    func secrets() throws -> [String] {
        do {
            let newest = try storage.retrieve(key: Self.secretKey).map { String(decoding: $0, as: UTF8.self) }
            let earlier = try storage.retrieve(key: Self.earlierSecretsKey).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            return (newest.map { [$0] } ?? []) + earlier.filter { $0 != newest }
        } catch { throw AppServiceError.localStorage }
    }

    /// Call before asking for an email, which replaces the newest one.
    func keepSecrets() throws {
        do { try storage.store(key: Self.earlierSecretsKey, value: JSONEncoder().encode(Array(secrets().prefix(9)))) }
        catch { throw AppServiceError.localStorage }
    }

    func use(secret: String) throws {
        do { try storage.store(key: Self.secretKey, value: Data(secret.utf8)) } catch { throw AppServiceError.localStorage }
    }

    func forgetSecrets() throws {
        do { for key in [Self.secretKey, Self.earlierSecretsKey] { try storage.remove(key: key) } } catch { throw AppServiceError.localStorage }
    }

    func isLocked() throws -> Bool {
        do { return try storage.retrieve(key: Self.markerKey) != nil }
        catch { throw AppServiceError.localStorage }
    }

    private struct Marker: Codable { let accountID: UUID? }

    func lock(accountID: UUID? = nil) throws {
        do {
            if try isLocked(), try lockedAccount() != nil || accountID == nil { return }
            try storage.store(key: Self.markerKey, value: JSONEncoder().encode(Marker(accountID: accountID)))
            guard try isLocked() else { throw AppServiceError.localStorage }
        } catch { throw AppServiceError.localStorage }
    }

    func lockedAccount() throws -> AccountID? {
        do {
            guard let data = try storage.retrieve(key: Self.markerKey) else { return nil }
            return try JSONDecoder().decode(Marker.self, from: data).accountID.map { AccountID(rawValue: $0) }
        } catch { throw AppServiceError.localStorage }
    }

    func clearCredentials() throws {
        do {
            for key in Self.ownedKeys { try storage.remove(key: key) }
            for key in Self.ownedKeys {
                guard try storage.retrieve(key: key) == nil else { throw AppServiceError.localStorage }
            }
        } catch { throw AppServiceError.localStorage }
    }

    func unlock() throws {
        do {
            try storage.remove(key: Self.markerKey)
            guard try !isLocked() else { throw AppServiceError.localStorage }
        } catch { throw AppServiceError.localStorage }
    }

    func storedSession() throws -> Session? {
        do {
            guard let data = try storage.retrieve(key: BackendConfiguration.sessionKey) else { return nil }
            return try JSONDecoder().decode(Session.self, from: data)
        } catch { throw AppServiceError.localStorage }
    }
}

actor SupabaseBackend: IdentityService, IdentityEventSource, GroupService {
    private struct Clients: Sendable {
        let auth: AuthClient
        let databaseURL: URL
        let publishableKey: String
        let fetch: BackendFetch

        init(configuration: BackendConfiguration, storage: any AuthLocalStorage, fetch: @escaping BackendFetch) {
            databaseURL = configuration.url.appendingPathComponent("rest/v1")
            publishableKey = configuration.publishableKey
            self.fetch = fetch
            auth = AuthClient(configuration: .init(
                url: configuration.url.appendingPathComponent("auth/v1"),
                headers: ["apikey": configuration.publishableKey],
                storageKey: BackendConfiguration.sessionKey,
                localStorage: storage,
                logger: nil,
                fetch: fetch,
                autoRefreshToken: false,
                emitLocalSessionAsInitialSession: false
            ))
        }

        func database(session: Session) -> PostgrestClient {
            PostgrestClient(url: databaseURL, headers: [
                "apikey": publishableKey, "Authorization": "Bearer \(session.accessToken)"
            ], logger: nil, fetch: fetch, retryEnabled: false)
        }
    }

    private let server: URL
    private let client: Clients
    private let credentials: AuthCredentialStore
    private let cache: any AccountGroupCaching
    private let latch: LocalSignOutLatch
    private let effects = SerializedEffects()
    private var events: AsyncStream<Void>?
    private var registration: (any AuthStateChangeListenerRegistration)?

    init(configuration: BackendConfiguration, cache: any AccountGroupCaching, latch: LocalSignOutLatch, storage: (any AuthLocalStorage)? = nil,
         fetch: @escaping BackendFetch = { try await URLSession.shared.data(for: $0) }) {
        server = configuration.url
        self.cache = cache
        self.latch = latch
        let storage = storage ?? SignInKeychain(service: configuration.namespace)
        credentials = AuthCredentialStore(storage: storage)
        client = Clients(configuration: configuration, storage: storage, fetch: fetch)
    }

    nonisolated func prepareForSignOut(account: AccountID?) throws {
        try latch.lock(account: account)
        try credentials.lock(accountID: account?.rawValue)
    }

    private func serialized<T: Sendable>(_ operation: @escaping @Sendable (Clients, AuthCredentialStore, LocalSignOutLatch) async throws -> T) async throws -> T {
        let client = client
        let credentials = credentials
        let latch = latch
        let effect = await effects.submit { try await operation(client, credentials, latch) }
        return try await effect.value
    }

    func changes() async throws -> AsyncStream<Void> {
        if let events { return events }
        let pair = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let handle = try await serialized { client, credentials, latch in
            guard try latch.read() == nil, try !credentials.isLocked() else { throw AppServiceError.localStorage }
            return await client.auth.onAuthStateChange { _, _ in pair.continuation.yield(()) }
        }
        registration = handle
        events = pair.stream
        return pair.stream
    }

    func restore() async throws -> AccountIdentity? {
        let cache = cache
        return try await serialized { client, credentials, latch in
            let marker = try latch.read()
            if try marker != nil || credentials.isLocked() {
                let account = try marker?.account ?? credentials.lockedAccount()
                    ?? (try? credentials.storedSession()).map { AccountID(rawValue: $0.user.id) }
                try latch.lock(account: account)
                try credentials.lock(accountID: account?.rawValue)
                _ = try? await client.auth.signOut(scope: .local)
                try credentials.clearCredentials()
                if let account { try cache.invalidate(account) }
                try credentials.unlock()
                try latch.unlock()
                return nil
            }
            let stored = try credentials.storedSession()
            do { return Self.identity(try await client.auth.session) }
            catch AuthError.sessionMissing {
                if stored != nil { throw AppServiceError.localStorage }
                return nil
            } catch {
                if Self.isConnectionError(error), let stored { return Self.identity(stored) }
                if Self.isOver(error) {
                    try credentials.lock(accountID: stored?.user.id)
                    try latch.lock(account: stored.map { AccountID(rawValue: $0.user.id) })
                    _ = try? await client.auth.signOut(scope: .local)
                    try credentials.clearCredentials()
                    if let account = try credentials.lockedAccount() { try cache.invalidate(account) }
                    try credentials.unlock()
                    try latch.unlock()
                    return nil
                }
                throw Self.safeError(error)
            }
        }
    }

    /// Whoever this phone is signed in as, without asking the server. Nil after a sign-out.
    func storedAccount() async throws -> AccountIdentity? {
        try await serialized { _, credentials, latch in
            guard try latch.read() == nil, try !credentials.isLocked() else { return nil }
            return try credentials.storedSession().map(Self.identity)
        }
    }

    /// A token for this account, renewed first when it is old or `refresh` says the server refused it.
    /// Throws `signInNeeded` only when nothing but signing in again can help.
    func accessToken(for account: AccountID, refresh: Bool) async throws -> String {
        try await serialized { client, credentials, latch in
            guard try latch.read() == nil, try !credentials.isLocked() else { throw AppServiceError.signInNeeded }
            // Storage that can't be read yet throws here, and says nothing about the sign-in.
            guard try credentials.storedSession() != nil else { throw AppServiceError.signInNeeded }
            do {
                let session = refresh ? try await client.auth.refreshSession() : try await client.auth.session
                guard session.user.id == account.rawValue else { throw AppServiceError.signInNeeded }
                return session.accessToken
            } catch {
                throw Self.isOver(error) ? AppServiceError.signInNeeded : Self.safeError(error)
            }
        }
    }

    func sendEmailCode(to email: String) async throws {
        try await serialized { client, credentials, latch in
            guard try latch.read() == nil, try !credentials.isLocked() else { throw AppServiceError.localStorage }
            try credentials.keepSecrets()
            do { try await client.auth.signInWithOTP(email: email, redirectTo: SignInLink.home, shouldCreateUser: true) }
            catch { throw Self.safeError(error) }
        }
    }

    func verifyEmailCode(_ code: String, email: String) async throws -> AccountIdentity {
        try await serialized { client, credentials, latch in
            guard try latch.read() == nil, try !credentials.isLocked() else { throw AppServiceError.localStorage }
            do {
                return try Self.accepted(try await client.auth.verifyOTP(email: email, token: code, type: .email).session, credentials)
            } catch { throw Self.safeError(error) }
        }
    }

    /// Signs in with the link from the email, tapped or pasted, in place of typing a code. `email` is the address it was sent to.
    func signIn(with link: String, email: String) async throws -> AccountIdentity {
        let server = server
        return try await serialized { client, credentials, latch in
            guard try latch.read() == nil, try !credentials.isLocked() else { throw AppServiceError.localStorage }
            guard let link = SignInLink(link, server: server) else { throw AppServiceError.unknownLink }
            do {
                switch link {
                case .refused: throw AppServiceError.usedLink
                case .opened(let code): return try Self.accepted(try await Self.exchange(code, client, credentials), credentials)
                case .unopened(let hash, let type):
                    let session = try await client.auth.verifyOTP(tokenHash: hash, type: type).session
                    // An unopened link works for whoever holds it, so one that someone else sent must not sign in as them.
                    if let session, session.user.email?.lowercased() != email.lowercased() {
                        try latch.lock(account: nil)
                        try credentials.lock()
                        _ = try? await client.auth.signOut(scope: .local)
                        try credentials.clearCredentials()
                        try credentials.unlock()
                        try latch.unlock()
                        throw AppServiceError.linkForSomeoneElse
                    }
                    return try Self.accepted(session, credentials)
                }
            } catch let error as AuthError where ["otp_expired", "flow_state_not_found", "flow_state_expired"].contains(error.errorCode.rawValue) {
                throw AppServiceError.usedLink
            } catch { throw Self.safeError(error) }
        }
    }

    /// Trades the code of an opened link for a session. The server doesn't use the code up when the proof is the wrong one.
    private static func exchange(_ code: String, _ client: Clients, _ credentials: AuthCredentialStore) async throws -> Session {
        let secrets = try credentials.secrets()
        do {
            for secret in secrets {
                try credentials.use(secret: secret)
                do { return try await client.auth.exchangeCodeForSession(authCode: code) }
                catch let error as AuthError where error.errorCode.rawValue == "bad_code_verifier" { continue }
            }
            throw AppServiceError.linkFromElsewhere
        } catch {
            if let newest = secrets.first { try credentials.use(secret: newest) }
            throw error
        }
    }

    /// Signed in only once the keychain holds the same session.
    private static func accepted(_ session: Session?, _ credentials: AuthCredentialStore) throws -> AccountIdentity {
        guard let session, !session.isExpired, let stored = try credentials.storedSession(),
              stored.user.id == session.user.id, stored.refreshToken == session.refreshToken else { throw AppServiceError.localStorage }
        try? credentials.forgetSecrets()
        return identity(session)
    }

    func signOutOnThisDevice() async throws {
        let cache = cache
        try await serialized { client, credentials, latch in
            let account = try latch.read()?.account ?? credentials.lockedAccount()
                ?? (try? credentials.storedSession()).map { AccountID(rawValue: $0.user.id) }
            try latch.lock(account: account)
            try credentials.lock(accountID: account?.rawValue)
            var remoteFailed = false
            do { try await client.auth.signOut(scope: .local) }
            catch { remoteFailed = true }
            try credentials.clearCredentials()
            if let account { try cache.invalidate(account) }
            try credentials.unlock()
            try latch.unlock()
            if remoteFailed { throw AppServiceError.remoteSignOutUnconfirmed }
        }
    }

    func loadSoloGroup(for context: AccountContext) async throws -> SoloGroup? {
        try await serialized { client, credentials, latch in
            let database = try await Self.authorize(client, credentials, latch, context)
            do { return try await Self.readGroup(database, account: context.accountID) }
            catch { throw Self.safeError(error) }
        }
    }

    func createSoloGroup(_ intent: GroupCreateIntent, for context: AccountContext) async throws -> SoloGroup {
        try await serialized { client, credentials, latch in
            let database = try await Self.authorize(client, credentials, latch, context)
            guard GroupNameInput.normalize(intent.normalizedName) == intent.normalizedName else { throw AppServiceError.rejected("Use a valid group name.") }
            struct Parameters: Encodable { let p_operation_id: UUID; let p_name: String }
            struct Response: Decodable { let outcome: String; let group: GroupRow }
            do {
                let response: Response = try await database.rpc("create_solo_group", params: Parameters(p_operation_id: intent.operationID, p_name: intent.normalizedName)).execute().value
                guard ["created", "replayed"].contains(response.outcome) else { throw AppServiceError.invalidResponse }
                let group = try response.group.domain(account: context.accountID)
                guard let confirmed = try await Self.readGroup(database, account: context.accountID), confirmed == group else { throw AppServiceError.invalidResponse }
                return confirmed
            } catch let error as PostgrestError {
                if error.code == "KSG01" { throw AppServiceError.rejected("Use a group name of 1–80 characters without control characters.") }
                if error.code == "KSG02" { throw AppServiceError.groupExists }
                throw AppServiceError.outcomeUncertain
            } catch { throw AppServiceError.outcomeUncertain }
        }
    }

    private static func authorize(_ client: Clients, _ credentials: AuthCredentialStore, _ latch: LocalSignOutLatch, _ context: AccountContext) async throws -> PostgrestClient {
        guard try latch.read() == nil, try !credentials.isLocked() else { throw AppServiceError.localStorage }
        do {
            let session = try await client.auth.session
            guard try latch.read() == nil, try !credentials.isLocked(),
                  !session.isExpired, session.user.id == context.accountID.rawValue else { throw AppServiceError.invalidResponse }
            return client.database(session: session)
        } catch { throw safeError(error) }
    }

    private struct GroupRow: Decodable {
        let id: UUID
        let owner_id: UUID
        let name: String
        let created_at: Date

        func domain(account: AccountID) throws -> SoloGroup {
            guard owner_id == account.rawValue, GroupNameInput.normalize(name) == name else { throw AppServiceError.invalidResponse }
            return SoloGroup(id: GroupID(rawValue: id), ownerID: account, name: name, createdAt: created_at)
        }
    }

    private struct MemberRow: Decodable {
        let group_id: UUID
        let user_id: UUID
        let role: String
    }

    private static func readGroup(_ client: PostgrestClient, account: AccountID) async throws -> SoloGroup? {
        let rows: [GroupRow] = try await client.from("groups").select("id,owner_id,name,created_at").eq("owner_id", value: account.rawValue.uuidString).limit(2).execute().value
        guard rows.count <= 1 else { throw AppServiceError.invalidResponse }
        guard let row = rows.first else { return nil }
        let members: [MemberRow] = try await client.from("group_members").select("group_id,user_id,role").eq("group_id", value: row.id.uuidString).limit(2).execute().value
        guard members.count == 1, let member = members.first,
              member.user_id == account.rawValue, member.group_id == row.id, member.role == "owner" else { throw AppServiceError.invalidResponse }
        return try row.domain(account: account)
    }

    private static func identity(_ session: Session) -> AccountIdentity {
        AccountIdentity(id: AccountID(rawValue: session.user.id), email: session.user.email)
    }

    /// The server ended this session, so renewing it can never work again.
    private static func isOver(_ error: any Error) -> Bool {
        guard let error = error as? AuthError else { return false }
        return ["refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired", "user_banned"]
            .contains(error.errorCode.rawValue)
    }

    private static func isConnectionError(_ error: any Error) -> Bool { error is URLError }

    private static func safeError(_ error: any Error) -> AppServiceError {
        if let error = error as? AppServiceError { return error }
        if isConnectionError(error) { return .offline }
        if let error = error as? AuthError {
            if ["otp_expired", "invalid_credentials"].contains(error.errorCode.rawValue) { return .invalidCode }
            if error.errorCode.rawValue == "email_address_not_authorized" { return .rejected("Keepsake can’t send email to this address yet. Its email sender still has to be set up.") }
            if error.errorCode.rawValue == "over_email_send_rate_limit" { return .tooManyEmails }
            if error.errorCode.rawValue == "over_request_rate_limit" { return .rejected("Too many requests. Wait a little before trying again.") }
        }
        return .rejected("The service could not complete this request. Check your connection and app configuration, then retry.")
    }
}

actor SerializedEffects {
    private var tail: Task<Void, Never>?

    func submit<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) -> Task<T, Error> {
        let previous = tail
        let task = Task {
            await previous?.value
            return try await operation()
        }
        tail = Task { _ = await task.result }
        return task
    }
}
