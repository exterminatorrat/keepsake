import Foundation
import KeepsakeSync
import Testing
@testable import KeepsakeTracking

/// The parts between the tracker, the sign-in and the queue.
@MainActor
struct JoinTests {
    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
    private let ana = AccountIdentity(id: AccountID(rawValue: UUID()), email: "ana@example.com")

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "JoinTests.\(UUID())")! }

    @Test func aBuildWithoutAServerOnlyRecords() async {
        let sharing = Sharing.make(tracker: TrackingService(), info: ["KeepsakeSupabaseURL": "", "KeepsakeSupabasePublishableKey": ""])
        #expect(sharing.you.phase == .notSetUp)
        await sharing.open()
        #expect(sharing.you.phase == .notSetUp && sharing.sync == .localOnly && sharing.groups.isEmpty)
        await #expect(throws: GroupProblem.notSetUp) { _ = try await sharing.create("Family", isTrip: false) }
    }

    @Test func signingInAsksForTheRightThings() async {
        let service = FakeSignIn(ana)
        let you = Account(service: service, defaults: defaults())
        await you.open()
        #expect(you.phase == .signedOut)
        await you.sendCode(to: "not an address")
        #expect(you.form.step == .email && you.form.errorMessage != nil && service.sent.isEmpty)
        await you.sendCode(to: " Ana@Example.com ")
        #expect(you.form.step == .code && service.sent.count == 1)
        await you.check("12")
        #expect(you.identity == nil && you.form.errorMessage != nil)
        await you.check("000000")
        #expect(you.identity == nil && you.form.errorMessage != nil && !you.form.isWorking)
        await you.check("123 456 ")
        #expect(you.phase == .signedIn(ana) && you.name == nil)
    }

    private let tapped = URL(string: "keepsake://sign-in?code=good")!

    @Test func tappingTheLinkSignsIn() async {
        let service = FakeSignIn(ana)
        let you = Account(service: service, defaults: defaults())
        await you.open()
        await you.sendCode(to: "ana@example.com")
        await you.open(link: URL(string: "keepsake://sign-in?code=bad")!)
        #expect(you.phase == .signedOut && you.form.step == .code && you.form.errorMessage == AppServiceError.usedLink.message)
        await you.open(link: URL(string: "keepsake://elsewhere?code=good")!)
        #expect(you.phase == .signedOut && service.links.count == 1)
        await you.open(link: tapped)
        #expect(you.phase == .signedIn(ana) && you.form == AuthScreenState())
        await you.open(link: tapped)
        #expect(service.links.count == 2, "a second tap changes nothing")
    }

    @Test func aLinkCanBeWhatOpensTheApp() async {
        let service = FakeSignIn(ana), defaults = defaults()
        let before = Account(service: service, defaults: defaults)
        await before.open()
        await before.sendCode(to: "ana@example.com")
        let you = Account(service: service, defaults: defaults)
        #expect(you.phase == .checking)
        async let opening: Void = you.open()
        await you.open(link: tapped)
        await opening
        #expect(you.phase == .signedIn(ana))
        // Later launches don't ask for a link any more.
        try? await you.signOut()
        let after = Account(service: service, defaults: defaults)
        await after.open()
        #expect(after.phase == .signedOut && after.form == AuthScreenState())
    }

    @Test func thePageThatTakesTheLinkIsStillThereAfterReadingTheEmail() async {
        let service = FakeSignIn(ana), defaults = defaults()
        let you = Account(service: service, defaults: defaults)
        await you.open()
        await you.sendCode(to: "ana@example.com")
        let again = Account(service: service, defaults: defaults)
        await again.open()
        #expect(again.form.step == .code && again.form.email == "ana@example.com" && again.form.resendAvailableAt != nil)
        again.useAnotherEmail()
        let other = Account(service: service, defaults: defaults)
        await other.open()
        #expect(other.form.step == .email)
        await other.sendCode(to: "ana@example.com", now: .now.addingTimeInterval(-3700))
        let late = Account(service: service, defaults: defaults)
        await late.open()
        #expect(late.form.step == .email, "its link is too old by now")
    }

    @Test func aPastedLinkSignsIn() async {
        let service = FakeSignIn(ana)
        let you = Account(service: service, defaults: defaults())
        await you.open()
        await you.sendCode(to: "ana@example.com")
        await you.check("https://example.com/verify?token=bad")
        #expect(you.identity == nil && you.form.errorMessage == AppServiceError.usedLink.message)
        await you.check(" https://example.com/verify?token=good ")
        #expect(you.phase == .signedIn(ana) && service.links.count == 2)
    }

    @Test func noMoreEmailsStillLeadsToWhereTheLastLinkGoes() async {
        let service = FakeSignIn(ana)
        service.isOutOfEmails = true
        let you = Account(service: service, defaults: defaults())
        await you.open()
        await you.sendCode(to: "ana@example.com")
        #expect(you.form.step == .code && you.form.errorMessage == AppServiceError.tooManyEmails.message && you.form.resendAvailableAt == nil)
    }

    @Test func aTappedLinkOutlastsAConnectionThatComesBack() async {
        let service = FakeSignIn(ana)
        let you = Account(service: service, defaults: defaults())
        await you.open()
        service.lostRequests = 1
        await you.open(link: tapped)
        #expect(you.phase == .signedIn(ana) && service.links.count == 2)
    }

    @Test func theNameAndSignInSurviveOpeningAgainWithoutAConnection() async {
        let service = FakeSignIn(ana), defaults = defaults()
        service.stored = ana
        let you = Account(service: service, defaults: defaults)
        await you.open()
        you.setName("Ana")
        service.isOffline = true
        let again = Account(service: service, defaults: defaults)
        await again.open()
        await again.confirm()
        #expect(again.phase == .signedIn(ana) && again.name == "Ana")
    }

    @Test func lockedStorageIsNotASignOut() async {
        let service = FakeSignIn(ana)
        service.stored = ana
        service.isLocked = true
        let you = Account(service: service, defaults: defaults())
        await you.open()
        #expect(you.phase == .checking)
        service.isLocked = false
        await you.open()
        #expect(you.phase == .signedIn(ana))
    }

    @Test func onlyAClearNoFromTheServerSignsOut() async {
        let service = FakeSignIn(ana)
        service.stored = ana
        let you = Account(service: service, defaults: defaults())
        await you.open()
        service.stored = nil
        await you.confirm()
        #expect(you.phase == .signedOut && you.form.errorMessage != nil)
    }

    @Test func namesAreCleanedTheWayTheServerWantsThem() {
        #expect(Account.cleanName("  Ana \n Maria ") == "Ana Maria")
        #expect(Account.cleanName(" \n ") == nil)
        #expect(Account.cleanName(String(repeating: "a", count: 41)) == nil)
        #expect(Account.cleanName(String(repeating: "a", count: 40)) != nil)
    }

    private func sample(_ second: Double, _ movement: Movement, meters: Double, marker: TrackingEvidence.Break? = nil) -> RouteSample {
        let time = start.addingTimeInterval(second)
        var sample = RouteSample(recordingID: UUID(), observedAt: time, latitude: meters / 111_320, longitude: 0, horizontalAccuracy: 6,
                                 speed: 10, speedAccuracy: 1, isStationary: movement == .stationary)
        sample.tracking = TrackingEvidence(receivedAt: time, quality: .precise, movement: movement, confidence: .high, motionAssisted: true,
                                           breakBefore: marker, background: true, conservingPower: false)
        return sample
    }

    /// Ten minutes at rest, a ten minute drive, then rest again.
    private var drive: [RouteSample] {
        [sample(0, .stationary, meters: 0), sample(590, .stationary, meters: 0, marker: .timeGap)]
            + stride(from: 600.0, through: 1200, by: 10).map { sample($0, .automotive, meters: ($0 - 600) * 14) }
            + [sample(1210, .stationary, meters: 8400), sample(1800, .stationary, meters: 8400, marker: .timeGap)]
    }

    @Test func aPlaceKeepsItsEvidenceOnTheWayToSomeoneElse() throws {
        let mine = drive[5]
        let theirs = try #require(RemoteDays.samples([TrackerFeed.point(mine)]).first?.sample)
        #expect(theirs.id == mine.id && theirs.observedAt == mine.observedAt && theirs.point == mine.point)
        #expect(theirs.tracking?.movement == .automotive && theirs.tracking?.quality == .precise)
        let guessed = RouteSample(recordingID: UUID(), observedAt: start, latitude: 0, longitude: 0, horizontalAccuracy: 6, speed: 40,
                                  speedAccuracy: 30, isStationary: false)
        #expect(TrackerFeed.point(guessed).speed == nil)
    }

    @Test func someoneElsesDayReadsLikeTheirOwn() async throws {
        let points = drive.map(TrackerFeed.point)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var asked: [Date] = []
        var latest = start.addingTimeInterval(900)
        var clock = start.addingTimeInterval(900)
        let days = RemoteDays { from, to in
            asked.append(from)
            return points.filter { $0.observedAt >= from && $0.observedAt < to && $0.observedAt <= clock }
        } seen: { latest } now: { clock }

        let early = try await days.journal(on: start, calendar: calendar)
        _ = try await days.journal(on: start, calendar: calendar)
        #expect(asked.count == 1, "nothing new, so nothing to ask")

        clock = start.addingTimeInterval(1140)
        latest = clock
        let later = try await days.journal(on: start, calendar: calendar)
        #expect(asked.count == 2 && asked[1] > asked[0], "only the newest minutes are read again")
        #expect(drives(early) == 1 && drives(later) == 1)

        clock = start.addingTimeInterval(1900)
        let whole = RemoteDays { _, _ in points } seen: { clock } now: { clock }
        let step = try await days.journal(on: start, calendar: calendar)
        let once = try await whole.journal(on: start, calendar: calendar)
        #expect(step.entries.count == once.entries.count, "reading it in steps gives the same day")
    }

    private func drives(_ journal: DayJournal) -> Int {
        journal.entries.filter { if case .journey(let journey) = $0.kind { journey.movement == .automotive } else { false } }.count
    }

    @Test func codesAreEasyToReadOut() {
        #expect(GroupInvite(code: "ABCD2345", expiresAt: start).spaced == "ABCD 2345")
    }
}

private final class FakeSignIn: SignInService, @unchecked Sendable {
    var stored: AccountIdentity?
    var sent: [String] = []
    var isOffline = false
    var isLocked = false
    var isOutOfEmails = false
    var lostRequests = 0
    var links: [String] = []
    private let person: AccountIdentity

    init(_ person: AccountIdentity) { self.person = person }

    func storedAccount() async throws -> AccountIdentity? {
        if isLocked { throw AppServiceError.localStorage }
        return stored
    }

    func restore() async throws -> AccountIdentity? {
        if isOffline { throw AppServiceError.offline }
        return stored
    }

    func accessToken(for account: AccountID, refresh: Bool) async throws -> String { "token" }

    func sendEmailCode(to email: String) async throws {
        if isOutOfEmails { throw AppServiceError.tooManyEmails }
        sent.append(email)
    }

    func signIn(with link: String, email: String) async throws -> AccountIdentity {
        links.append(link)
        if lostRequests > 0 {
            lostRequests -= 1
            throw AppServiceError.offline
        }
        guard link.contains("=good") else { throw AppServiceError.usedLink }
        stored = person
        return person
    }

    func verifyEmailCode(_ code: String, email: String) async throws -> AccountIdentity {
        guard code == "123456" else { throw AppServiceError.rejected("That code didn’t work.") }
        stored = person
        return person
    }

    func signOutOnThisDevice() async throws { stored = nil }
    func prepareForSignOut(account: AccountID?) throws {}
}
