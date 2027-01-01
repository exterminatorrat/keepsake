import CryptoKit
import Foundation
import Supabase
import Testing
@testable import Keepsake

struct SliceOneStorageTests {
    @Test func configurationRejectsPrivilegedOrMissingKeysAndUnsafeURLs() throws {
        let valid: [String: Any] = ["KeepsakeSupabaseURL": "https://test.example.invalid", "KeepsakeSupabasePublishableKey": "sb_publishable_TEST_ONLY", "KeepsakeEnvironment": "test", "CFBundleIdentifier": "com.example.keepsake.tests"]
        let configuration = try BackendConfiguration(info: valid)
        #expect(configuration.namespace == "com.example.keepsake.tests.test.test.example.invalid")
        for value in ["", "sb_secret_TEST_ONLY", "eyJ.TEST_ONLY", "$(MISSING)"] {
            var info = valid
            info["KeepsakeSupabasePublishableKey"] = value
            #expect(throws: AppServiceError.configurationUnavailable) { try BackendConfiguration(info: info) }
        }
        for value in ["http://test.example.invalid", "https://name:password@test.example.invalid", "https://test.example.invalid?key=value", "https://test.example.invalid/path"] {
            var info = valid
            info["KeepsakeSupabaseURL"] = value
            #expect(throws: AppServiceError.configurationUnavailable) { try BackendConfiguration(info: info) }
        }
    }

    @Test func namespacesChangeWithProjectEnvironmentAndAppIdentity() throws {
        let base: [String: Any] = ["KeepsakeSupabaseURL": "https://one.example.invalid", "KeepsakeSupabasePublishableKey": "sb_publishable_TEST_ONLY", "KeepsakeEnvironment": "test", "CFBundleIdentifier": "com.example.one"]
        let first = try BackendConfiguration(info: base)
        for (key, value) in [("KeepsakeSupabaseURL", "https://two.example.invalid"), ("KeepsakeSupabaseURL", "https://one.example.invalid:9443"), ("KeepsakeEnvironment", "development"), ("CFBundleIdentifier", "com.example.two")] {
            var info = base
            info[key] = value
            #expect(try BackendConfiguration(info: info).namespace != first.namespace)
        }
    }

    @Test func credentialRemovalIsScopedAndMarkerSurvivesFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = FixtureAuthStorage(root: root)
        for key in AuthCredentialStore.ownedKeys { try storage.store(key: key, value: Data([7])) }
        try storage.store(key: "unrelated", value: Data([9]))
        let credentials = AuthCredentialStore(storage: storage)
        let account = UUID()
        try credentials.lock(accountID: account)
        let failing = AuthCredentialStore(storage: FixtureAuthStorage(root: root, deniesRemoval: true))
        #expect(throws: AppServiceError.localStorage) { try failing.clearCredentials() }
        #expect(try credentials.isLocked())
        #expect(try credentials.lockedAccount()?.rawValue == account)
        try credentials.clearCredentials()
        for key in AuthCredentialStore.ownedKeys { #expect(try storage.retrieve(key: key) == nil) }
        #expect(try storage.retrieve(key: "unrelated") == Data([9]))
        try credentials.unlock()
        #expect(try !credentials.isLocked())
    }

    @Test func credentialReadErrorsNeverMeanSignedOut() {
        let credentials = AuthCredentialStore(storage: UnavailableAuthStorage())
        #expect(throws: AppServiceError.localStorage) { try credentials.isLocked() }
        #expect(throws: AppServiceError.localStorage) { try credentials.storedSession() }
        #expect(throws: AppServiceError.localStorage) { try credentials.lock() }
    }

    /// The real keychain, so this needs a signed build: `CODE_SIGN_IDENTITY=-` is enough in the simulator.
    @Test func aNewIPhoneHasNoSignInAndThatIsNoError() throws {
        let keychain = SignInKeychain(service: "test.\(UUID())"), other = SignInKeychain(service: "test.\(UUID())")
        let credentials = AuthCredentialStore(storage: keychain)
        #expect(try !credentials.isLocked())
        #expect(try credentials.storedSession() == nil)
        try credentials.clearCredentials()

        let account = UUID()
        try credentials.lock()
        try credentials.lock(accountID: account)
        #expect(try credentials.lockedAccount()?.rawValue == account)
        try keychain.store(key: BackendConfiguration.sessionKey, value: Data([1]))
        try keychain.store(key: BackendConfiguration.sessionKey, value: Data([2]))
        #expect(try keychain.retrieve(key: BackendConfiguration.sessionKey) == Data([2]))
        #expect(try other.retrieve(key: BackendConfiguration.sessionKey) == nil)
        try credentials.clearCredentials()
        try credentials.unlock()
        #expect(try keychain.retrieve(key: BackendConfiguration.sessionKey) == nil)
        #expect(try !credentials.isLocked())
    }

    @Test func cacheRejectsWrongOwnerSchemaAndCorruptBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = AccountID(rawValue: UUID())
        let other = AccountID(rawValue: UUID())
        let cache = AccountGroupCache(root: root)
        var record = AccountGroupRecord(accountID: account)
        record.pending = GroupCreateIntent(operationID: UUID(), normalizedName: "Café")
        try cache.write(record)
        #expect(try cache.read(for: account) == record)
        #expect(throws: AppServiceError.localStorage) { try record.validate(for: other) }
        let file = root.appendingPathComponent(account.rawValue.uuidString.lowercased()).appendingPathComponent("group.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["schema"] = 2
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        #expect(throws: AppServiceError.localStorage) { try cache.read(for: account) }
        try Data([0xff]).write(to: file)
        #expect(throws: AppServiceError.localStorage) { try cache.read(for: account) }
    }

    @Test func effectsAreSerializedAcrossSuspensionAndFailure() async throws {
        let queue = SerializedEffects()
        let gate = SliceGate<Void>()
        let log = EffectLog()
        let first: Task<Void, Error> = await queue.submit {
                await log.append(1)
                await gate.enter()
                await log.append(2)
                throw AppServiceError.invalidCode
        }
        await gate.waitUntilEntered()
        let second = await queue.submit { await log.append(3) }
        await gate.release(())
        _ = await first.result
        try await second.value
        #expect(await log.values == [1, 2, 3])
    }

    @Test func diskSignOutLatchSurvivesRelaunchWithoutKeychainAccess() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = AccountID(rawValue: UUID())
        let url = root.appendingPathComponent("signout.json")
        let first = LocalSignOutLatch(url: url)
        try first.lock(account: account)
        let relaunched = LocalSignOutLatch(url: url)
        #expect(try relaunched.read()?.account == account)
        try relaunched.lock(account: AccountID(rawValue: UUID()))
        #expect(try relaunched.read()?.account == account)
        try relaunched.unlock()
        #expect(try first.read() == nil)
    }

    @Test func corruptSignOutLatchFailsClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("signout.json")
        try Data([0xff]).write(to: url)
        #expect(throws: AppServiceError.localStorage) { try LocalSignOutLatch(url: url).read() }
    }

    @Test func malformedCredentialsCanBeRemovedAndRemovalFailureCanBeRetried() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = FixtureAuthStorage(root: root)
        try storage.store(key: BackendConfiguration.sessionKey, value: Data([0xff]))
        let cache = AccountGroupCache(root: root.appendingPathComponent("cache"))
        let backend = SupabaseBackend(configuration: try fixtureConfiguration(), cache: cache, latch: LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json")), storage: storage, fetch: { _ in throw URLError(.notConnectedToInternet) })
        try backend.prepareForSignOut(account: nil)
        let denial = root.appendingPathComponent("deny-removal")
        try Data([1]).write(to: denial)
        await #expect(throws: AppServiceError.localStorage) { try await backend.signOutOnThisDevice() }
        #expect(try AuthCredentialStore(storage: storage).isLocked())
        try FileManager.default.removeItem(at: denial)
        try await backend.signOutOnThisDevice()
        #expect(try storage.retrieve(key: BackendConfiguration.sessionKey) == nil)
        #expect(try !AuthCredentialStore(storage: storage).isLocked())
        #expect(try LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json")).read() == nil)
    }

    @Test func backendDrainsLateVerificationBeforeRemovingItsCredentials() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = FixtureAuthStorage(root: root)
        let gate = SliceGate<Void>()
        let transport = FixtureBackendTransport(verificationGate: gate)
        let cache = AccountGroupCache(root: root.appendingPathComponent("cache"))
        let backend = SupabaseBackend(configuration: try fixtureConfiguration(), cache: cache, latch: LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json")), storage: storage, fetch: { try await transport.fetch($0) })
        let verify = Task { try await backend.verifyEmailCode("123456", email: "slice@example.invalid") }
        await gate.waitUntilEntered()
        try backend.prepareForSignOut(account: nil)
        let signOut = Task { try await backend.signOutOnThisDevice() }
        await gate.release(())
        _ = await verify.result
        try await signOut.value
        #expect(try storage.retrieve(key: BackendConfiguration.sessionKey) == nil)
        #expect(try await backend.restore() == nil)
        #expect(await transport.paths == ["/auth/v1/verify", "/auth/v1/logout"])
    }

    @MainActor
    @Test func corruptAccountCacheCanBeSignedOutAndSameAccountCanSignInAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = FixtureAuthStorage(root: root)
        let cache = AccountGroupCache(root: root.appendingPathComponent("cache"))
        let account = AccountID(rawValue: FixtureBackendTransport.accountID)
        let corrupt = cache.root.appendingPathComponent(account.rawValue.uuidString.lowercased()).appendingPathComponent("group.json")
        try FileManager.default.createDirectory(at: corrupt.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0xff]).write(to: corrupt)
        let transport = FixtureBackendTransport()
        let backend = SupabaseBackend(configuration: try fixtureConfiguration(), cache: cache, latch: LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json")), storage: storage, fetch: { try await transport.fetch($0) })
        let session = AppSession(services: AppServices(identity: backend, groups: backend, cache: cache))
        await session.restore()
        await session.sendCode(to: "slice@example.invalid")
        await session.verifyCode("123456")
        #expect(session.group == .failed(message: AppServiceError.localStorage.message, offline: false))
        await session.signOut()
        #expect(session.phase == .signedOut)
        #expect(!FileManager.default.fileExists(atPath: corrupt.path))
        await session.sendCode(to: "slice@example.invalid")
        await session.verifyCode("123456")
        #expect(session.group == .noGroup)
    }

    @Test func interruptedCleanupPersistsDiscoveredAccountBeforeRemovingCredentials() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = FixtureAuthStorage(root: root)
        let cache = AccountGroupCache(root: root.appendingPathComponent("cache"))
        let account = AccountID(rawValue: FixtureBackendTransport.accountID)
        var record = AccountGroupRecord(accountID: account)
        record.pending = GroupCreateIntent(operationID: UUID(), normalizedName: "Retained")
        try cache.write(record)
        let denial = root.appendingPathComponent("deny-invalidation")
        let retryCache = RetryInvalidationCache(base: cache, denial: denial)
        let latch = LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json"))
        let transport = FixtureBackendTransport()
        let first = SupabaseBackend(configuration: try fixtureConfiguration(), cache: retryCache, latch: latch, storage: storage, fetch: { try await transport.fetch($0) })
        _ = try await first.verifyEmailCode("123456", email: "slice@example.invalid")
        try first.prepareForSignOut(account: nil)
        try Data([1]).write(to: denial)
        let recovery = SupabaseBackend(configuration: try fixtureConfiguration(), cache: retryCache, latch: latch, storage: storage, fetch: { try await transport.fetch($0) })
        await #expect(throws: AppServiceError.localStorage) { try await recovery.restore() }
        #expect(try storage.retrieve(key: BackendConfiguration.sessionKey) == nil)
        #expect(try latch.read()?.account == account)
        #expect(try AuthCredentialStore(storage: storage).lockedAccount() == account)
        try FileManager.default.removeItem(at: denial)
        let relaunched = SupabaseBackend(configuration: try fixtureConfiguration(), cache: retryCache, latch: latch, storage: storage, fetch: { try await transport.fetch($0) })
        #expect(try await relaunched.restore() == nil)
        #expect(try cache.read(for: account).pending == nil)
        #expect(try latch.read() == nil)
    }
}

/// Signing in with the link of Supabase's own email. What its server answers is checked by Sync/Tests/sign-in-links.py.
struct SignInLinkTests {
    private static let hash = "pkce_0123456789abcdef"
    private static let copied = "https://fixture.example.invalid/auth/v1/verify?token=\(hash)&type=magiclink&redirect_to=keepsake://sign-in"

    @Test func everyShapeOfTheLinkIsRead() {
        let server = URL(string: "https://fixture.example.invalid")!
        func read(_ text: String) -> SignInLink? { SignInLink(text, server: server) }
        let unopened = SignInLink.unopened(hash: Self.hash, type: .magiclink)
        #expect(read(Self.copied) == unopened)
        #expect(read("  <\(Self.copied)>\n") == unopened)
        #expect(read("Sign in: \(Self.copied) thanks") == unopened)
        #expect(read(Self.copied.replacingOccurrences(of: "magiclink", with: "signup")) == .unopened(hash: Self.hash, type: .signup))
        let wrapped = Self.copied.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        #expect(read("https://www.google.com/url?sa=D&q=\(wrapped)&ust=1") == unopened)
        #expect(read("https://eur01.safelinks.protection.outlook.com/?url=\(wrapped)&data=05") == unopened)
        #expect(read("keepsake://sign-in?code=abc-1") == .opened(code: "abc-1"))
        #expect(read("http://localhost:3000/?code=abc-1") == .opened(code: "abc-1"))
        let refused = "error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired"
        #expect(read("keepsake://sign-in?\(refused)#\(refused)") == .refused)
        #expect(read("http://localhost:3000/?\(refused)#\(refused)") == .refused)
        for other in ["", "123456", "https://example.com", "keepsake://elsewhere?code=abc-1", "mailto://a?code=1", "keepsake://sign-in", "keepsake://sign-in?code=",
                      Self.copied.replacingOccurrences(of: "fixture", with: "another"), Self.copied.replacingOccurrences(of: "magiclink", with: "recovery"),
                      Self.copied.replacingOccurrences(of: Self.hash, with: "")] {
            #expect(read(other) == nil, "\(other)")
        }
    }

    @Test func theEmailLeadsBackToTheAppThatAsked() async throws {
        let phone = try Phone { _ in (200, "{}") }
        try await phone.backend.sendEmailCode(to: "slice@example.invalid")
        let asked = try #require(await phone.server.requests.first)
        #expect(asked.path == "/auth/v1/otp" && asked.query["redirect_to"] == "keepsake://sign-in")
        #expect(asked.body["code_challenge_method"] == "s256" && asked.body["code_challenge"]?.isEmpty == false)
        #expect(try phone.credentials.secrets().count == 1)
    }

    @Test func aTappedLinkSignsInAlsoAfterTheAppWasClosed() async throws {
        let phone = try Phone { $0.path == "/auth/v1/token" ? (200, Self.session()) : (200, "{}") }
        try await phone.backend.sendEmailCode(to: "slice@example.invalid")
        let secret = try #require(try phone.credentials.secrets().first)
        let identity = try await phone.openedAgain().signIn(with: "keepsake://sign-in?code=abc-1", email: "")
        #expect(identity.email == "slice@example.invalid")
        let traded = try #require(await phone.server.requests.last)
        #expect(traded.query["grant_type"] == "pkce" && traded.body == ["auth_code": "abc-1", "code_verifier": secret])
        #expect(try phone.credentials.storedSession() != nil)
        #expect(try phone.credentials.secrets().isEmpty)
        #expect(try await phone.openedAgain().storedAccount() == identity)
    }

    @Test func aRefusedSecondEmailLeavesTheFirstLinkWorking() async throws {
        // For a known address the server wants the newest secret even though it refused to send, for a new one the earlier.
        for wantsNewest in [false, true] {
            let phone = try Phone { request in
                if request.path == "/auth/v1/otp" { return request.count == 1 ? (200, "{}") : (429, Self.refusal("over_email_send_rate_limit")) }
                let challenged = request.asked[wantsNewest ? 2 : 0]
                let fits = PKCECheck.challenge(request.body["code_verifier"] ?? "") == challenged
                return fits ? (200, Self.session()) : (400, Self.refusal("bad_code_verifier"))
            }
            try await phone.backend.sendEmailCode(to: "slice@example.invalid")
            for _ in 0..<2 {
                await #expect(throws: AppServiceError.tooManyEmails) { try await phone.backend.sendEmailCode(to: "slice@example.invalid") }
            }
            #expect(try phone.credentials.secrets().count == 3)
            _ = try await phone.openedAgain().signIn(with: "keepsake://sign-in?code=abc-1", email: "slice@example.invalid")
            #expect(try phone.credentials.storedSession() != nil)
        }
    }

    @Test func aLinkFromAnotherPhoneIsRefusedAndThisPhonesOwnStillWorks() async throws {
        let phone = try Phone { request in
            if request.path == "/auth/v1/otp" { return (200, "{}") }
            return request.body["auth_code"] == "mine" ? (200, Self.session()) : (400, Self.refusal("bad_code_verifier"))
        }
        await #expect(throws: AppServiceError.linkFromElsewhere) { try await phone.backend.signIn(with: "keepsake://sign-in?code=theirs", email: "") }
        #expect(await phone.server.requests.isEmpty, "nothing to prove it with, so nothing to ask")
        try await phone.backend.sendEmailCode(to: "slice@example.invalid")
        let secrets = try phone.credentials.secrets()
        await #expect(throws: AppServiceError.linkFromElsewhere) { try await phone.backend.signIn(with: "keepsake://sign-in?code=theirs", email: "") }
        #expect(try phone.credentials.secrets() == secrets && phone.credentials.storedSession() == nil)
        _ = try await phone.backend.signIn(with: "keepsake://sign-in?code=mine", email: "")
    }

    @Test func usedAndOldLinksSaySo() async throws {
        for (status, code, link) in [(403, "otp_expired", Self.copied), (404, "flow_state_not_found", "keepsake://sign-in?code=abc-1"),
                                     (422, "flow_state_expired", "keepsake://sign-in?code=abc-1"), (500, "", "keepsake://sign-in?error=access_denied&error_code=otp_expired")] {
            let phone = try Phone { $0.path == "/auth/v1/otp" ? (200, "{}") : (status, Self.refusal(code)) }
            try await phone.backend.sendEmailCode(to: "slice@example.invalid")
            await #expect(throws: AppServiceError.usedLink) { try await phone.backend.signIn(with: link, email: "slice@example.invalid") }
            #expect(try phone.credentials.storedSession() == nil)
            #expect(try phone.credentials.secrets().count == 1)
        }
        let phone = try Phone { _ in (200, "{}") }
        await #expect(throws: AppServiceError.unknownLink) { try await phone.backend.signIn(with: "https://example.com", email: "slice@example.invalid") }
    }

    @Test func aCopiedLinkSignsInWithoutEverHavingAskedHere() async throws {
        let phone = try Phone { _ in (200, Self.session()) }
        let identity = try await phone.backend.signIn(with: Self.copied, email: "Slice@Example.invalid")
        #expect(identity.email == "slice@example.invalid")
        let sent = try #require(await phone.server.requests.first)
        #expect(sent.path == "/auth/v1/verify" && sent.body == ["token_hash": Self.hash, "type": "magiclink"])
    }

    @Test func aCopiedLinkForAnotherAddressSignsNobodyIn() async throws {
        let phone = try Phone { $0.path == "/auth/v1/logout" ? (204, "") : (200, Self.session(email: "someone@example.invalid")) }
        await #expect(throws: AppServiceError.linkForSomeoneElse) { try await phone.backend.signIn(with: Self.copied, email: "slice@example.invalid") }
        #expect(try phone.credentials.storedSession() == nil)
        #expect(try await phone.openedAgain().restore() == nil)
        #expect(try !phone.credentials.isLocked())
    }

    @Test func aLinkWaitsForASignOutToFinish() async throws {
        let phone = try Phone { _ in (200, Self.session()) }
        try phone.backend.prepareForSignOut(account: nil)
        await #expect(throws: AppServiceError.localStorage) { try await phone.backend.signIn(with: Self.copied, email: "slice@example.invalid") }
        #expect(await phone.server.requests.isEmpty)
    }

    private static func refusal(_ code: String) -> String { #"{"code":"\#(code)","message":"test"}"# }
    private static func session(email: String = "slice@example.invalid") -> String {
        """
        {"access_token":"fixture-access-not-a-real-token","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"fixture-refresh-not-a-real-token","user":{"id":"77777777-7777-7777-7777-777777777777","aud":"authenticated","email":"\(email)","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}}
        """
    }

    private enum PKCECheck {
        static func challenge(_ secret: String) -> String {
            Data(SHA256.hash(data: Data(secret.utf8))).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
    }

    private struct Request: Sendable {
        let path: String, query: [String: String], body: [String: String]
        /// Which request to this path it is, and the challenges of every email asked for so far.
        var count = 0, asked: [String] = []
    }

    private actor Server {
        private(set) var requests: [Request] = []
        private let answer: @Sendable (Request) -> (Int, String)
        init(_ answer: @escaping @Sendable (Request) -> (Int, String)) { self.answer = answer }

        func fetch(_ sent: URLRequest) throws -> (Data, URLResponse) {
            let url = try #require(sent.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let body = sent.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            var request = Request(path: url.path, query: Dictionary(query.map { ($0.name, $0.value ?? "") }) { $1 }, body: body.compactMapValues { $0 as? String })
            requests.append(request)
            request.count = requests.count { $0.path == request.path }
            request.asked = requests.compactMap { $0.body["code_challenge"] }
            let (status, text) = answer(request)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json", "X-Supabase-Api-Version": "2024-01-01"])
            return (Data(text.utf8), try #require(response))
        }
    }

    /// One iPhone's storage, which outlives the app.
    private struct Phone {
        let server: Server
        let backend: SupabaseBackend
        let credentials: AuthCredentialStore
        private let root: URL

        init(_ answer: @escaping @Sendable (Request) -> (Int, String)) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            server = Server(answer)
            credentials = AuthCredentialStore(storage: FixtureAuthStorage(root: root))
            backend = try Self.open(root, server)
        }

        func openedAgain() throws -> SupabaseBackend { try Self.open(root, server) }

        private static func open(_ root: URL, _ server: Server) throws -> SupabaseBackend {
            let cache = AccountGroupCache(root: root.appendingPathComponent("cache"))
            return SupabaseBackend(configuration: try fixtureConfiguration(), cache: cache,
                                   latch: LocalSignOutLatch(url: cache.root.appendingPathComponent("local-signout.json")),
                                   storage: FixtureAuthStorage(root: root), fetch: { try await server.fetch($0) })
        }
    }
}

private struct RetryInvalidationCache: AccountGroupCaching {
    let base: AccountGroupCache
    let denial: URL
    func read(for account: AccountID) throws -> AccountGroupRecord { try base.read(for: account) }
    func write(_ record: AccountGroupRecord) throws { try base.write(record) }
    func invalidate(_ account: AccountID) throws {
        if FileManager.default.fileExists(atPath: denial.path) { throw AppServiceError.localStorage }
        try base.invalidate(account)
    }
}

private func fixtureConfiguration() throws -> BackendConfiguration {
    try BackendConfiguration(info: ["KeepsakeSupabaseURL": "https://fixture.example.invalid", "KeepsakeSupabasePublishableKey": "sb_publishable_TEST_ONLY", "KeepsakeEnvironment": "test", "CFBundleIdentifier": "com.example.keepsake.tests"])
}

private actor FixtureBackendTransport {
    static let accountID = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
    let verificationGate: SliceGate<Void>?
    private(set) var paths: [String] = []
    init(verificationGate: SliceGate<Void>? = nil) { self.verificationGate = verificationGate }

    func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        paths.append(url.path)
        let data: Data
        switch url.path {
        case "/auth/v1/verify":
            if let verificationGate { await verificationGate.enter() }
            data = Data("""
            {"access_token":"fixture-access-not-a-real-token","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"fixture-refresh-not-a-real-token","user":{"id":"77777777-7777-7777-7777-777777777777","aud":"authenticated","email":"slice@example.invalid","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}}
            """.utf8)
        case "/auth/v1/otp", "/auth/v1/logout": data = Data("{}".utf8)
        case "/rest/v1/groups": data = Data("[]".utf8)
        default: throw AppServiceError.invalidResponse
        }
        return (data, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])))
    }
}

private actor EffectLog {
    private(set) var values: [Int] = []
    func append(_ value: Int) { values.append(value) }
}

private struct FixtureAuthStorage: AuthLocalStorage {
    let root: URL
    var deniesRemoval = false
    func store(key: String, value: Data) throws { try value.write(to: root.appendingPathComponent(key), options: .atomic) }
    func retrieve(key: String) throws -> Data? {
        let url = root.appendingPathComponent(key)
        return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    }
    func remove(key: String) throws {
        if deniesRemoval || FileManager.default.fileExists(atPath: root.appendingPathComponent("deny-removal").path) { throw AppServiceError.localStorage }
        let url = root.appendingPathComponent(key)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

private struct UnavailableAuthStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws { throw AppServiceError.localStorage }
    func retrieve(key: String) throws -> Data? { throw AppServiceError.localStorage }
    func remove(key: String) throws { throw AppServiceError.localStorage }
}
