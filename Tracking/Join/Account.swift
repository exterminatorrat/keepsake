import Foundation
import Observation

/// Signing in with a code sent by email, and knowing who is signed in.
protocol SignInService: IdentityService {
    func storedAccount() async throws -> AccountIdentity?
    func accessToken(for account: AccountID, refresh: Bool) async throws -> String
}

extension SupabaseBackend: SignInService {}

/// Who uses this iPhone. Recording never depends on it: without an account, days simply stay here.
@Observable @MainActor
final class Account {
    enum Phase: Equatable {
        /// This build has no server address, so it only records.
        case notSetUp
        /// The keychain can't be read until the first unlock after a restart.
        case checking
        case signedOut
        case signedIn(AccountIdentity)
    }

    private(set) var phase: Phase
    private(set) var form = AuthScreenState()
    /// What your groups call you. Asked once, right after the first sign-in.
    private(set) var name: String?

    @ObservationIgnored let service: (any SignInService)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isConfirming = false

    init(service: (any SignInService)?, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        phase = service == nil ? .notSetUp : .checking
    }

    var identity: AccountIdentity? { if case .signedIn(let identity) = phase { identity } else { nil } }

    // MARK: Opening

    /// Believes what this iPhone remembers, so the map opens at once and works without a connection.
    func open() async {
        guard let service, identity == nil else { return }
        do {
            if let stored = try await service.storedAccount() { return signedIn(stored) }
            // Nobody is signed in. A sign-out that was cut short is finished first.
            if let left = try await service.restore() { signedIn(left) } else if phase != .signedOut { phase = .signedOut }
        } catch {
            // The storage can't be read yet. That says nothing about the sign-in, so ask again later.
        }
    }

    /// Asks the server whether the sign-in still counts. Only a clear no signs out.
    func confirm() async {
        guard let service, identity != nil, !isConfirming else { return }
        isConfirming = true
        defer { isConfirming = false }
        do {
            if let answer = try await service.restore() { return signedIn(answer) }
            phase = .signedOut
            form = AuthScreenState(errorMessage: AppServiceError.signInNeeded.message)
        } catch {
            // No answer, so nothing changed.
        }
    }

    private func signedIn(_ identity: AccountIdentity) {
        guard phase != .signedIn(identity) else { return }
        name = defaults.string(forKey: Self.nameKey(identity))
        form = AuthScreenState()
        phase = .signedIn(identity)
    }

    // MARK: Signing in

    func sendCode(to typed: String, now: Date = .now) async {
        guard let service, !form.isWorking else { return }
        guard let email = AuthInput.normalizedEmail(typed) else {
            form.errorMessage = "Check the email address."
            return
        }
        form.email = email
        await work {
            try await service.sendEmailCode(to: email)
            form.step = .code
            form.resendAvailableAt = now.addingTimeInterval(60)
        }
    }

    func check(_ typed: String) async {
        guard let service, !form.isWorking else { return }
        // Supabase sends six digits, or as many as ten where the project asks for more.
        let code = typed.filter { !$0.isWhitespace }
        guard (6...10).contains(code.count), code.allSatisfy({ ("0"..."9").contains($0) }) else {
            form.errorMessage = "Enter the whole code from the email."
            return
        }
        await work { signedIn(try await service.verifyEmailCode(code, email: form.email)) }
    }

    func useAnotherEmail() { form = AuthScreenState(email: form.email) }

    private func work(_ action: () async throws -> Void) async {
        form.isWorking = true
        form.errorMessage = nil
        do { try await action() } catch {
            form.errorMessage = (error as? AppServiceError)?.message ?? GroupProblem.failed.message
        }
        form.isWorking = false
    }

    // MARK: You

    private static func nameKey(_ identity: AccountIdentity) -> String { "yourName.\(identity.id.rawValue)" }

    /// The name your groups accept: one to forty characters without line breaks.
    static func cleanName(_ typed: String) -> String? {
        let name = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...40).contains(name.unicodeScalars.count),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return name
    }

    func setName(_ name: String) {
        guard let identity else { return }
        self.name = name
        defaults.set(name, forKey: Self.nameKey(identity))
    }

    /// Forgets the sign-in here even when the server can't be told.
    func signOut() async throws {
        guard let service, let identity else { return }
        try service.prepareForSignOut(account: identity.id)
        do { try await service.signOutOnThisDevice() } catch AppServiceError.remoteSignOutUnconfirmed {}
        defaults.removeObject(forKey: Self.nameKey(identity))
        name = nil
        form = AuthScreenState()
        phase = .signedOut
    }
}
