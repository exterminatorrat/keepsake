import Foundation
import KeepsakeSync
import Testing
@testable import KeepsakeTracking

@Suite struct InviteCodeTests {
    @Test func typingForgivesWhatLooksAlike() {
        #expect(InviteCode(field: "abcd-2345").letters == "ABCD2345")
        #expect(InviteCode(field: " k e e p 24 68 ").letters == "KEEP2468")
        #expect(InviteCode(field: "oOiIlL").letters == "001111")
        // The server never uses a U, and nothing else is a letter of a code.
        #expect(InviteCode(field: "aub!c é").letters == "ABC")
        #expect(InviteCode(field: "ＡＢＣＤ２３４５").letters == "ABCD2345")
    }

    @Test func nothingAfterTheEighthCounts() {
        let code = InviteCode(field: "ABCD 2345 6")
        #expect(code.letters == "ABCD2345" && code.isComplete && code.code == "ABCD2345" && code.spaced == "ABCD 2345")
        let part = InviteCode(field: "ABCD 2")
        #expect(!part.isComplete && part.code == nil && part.spaced == "ABCD 2" && part.places == ["A", "B", "C", "D", "2", nil, nil, nil])
        #expect(part.spoken == "A, B, C, D, 2. 5 of 8 filled" && code.spoken == "A, B, C, D, 2, 3, 4, 5")
        #expect(InviteCode().places.count == 8 && InviteCode() == InviteCode(field: ""))
    }

    @Test func aTapGoesBackToOneLetter() {
        var code = InviteCode(field: "KEEP2")
        #expect(code.put("o", at: 5) && code.letters == "KEEP20" && !code.put("!", at: 6) && !code.put("u", at: 6))
        // Over a letter it takes its place.
        #expect(code.put("x", at: 1) && code.letters == "KXEP20")
        code.remove(before: 2)
        #expect(code.letters == "KEP20")
        code.remove(before: 0)
        #expect(code.letters == "KEP20")
        var full = InviteCode(field: "KEEP2468")
        #expect(!full.put("9", at: 8) && full.letters == "KEEP2468")
    }

    @Test(arguments: [
        "Join Sample Family on Keepsake. Tap Join with a code and type ABCD 2345.", "Join TEAM 2026 on Keepsake. Tap Join with a code and type ABCD 2345.",
        "Join “Sample Family” on Keepsake with this code: ABCD 2345",
        "Join “TEAM 2026” on Keepsake with this code: ABCD 2345",
        "ABCD2345", "ABCD 2345\n", "abcd-2345", "A B C D 2 3 4 5", "ABCD–2345",
        "the code is abcd 2345, see you", "Keepsake is an app. Use ABCD 2345 to come in, works until 3 Jan, 9:41",
        "CODE ABCD 2345", "Call 0171 2345 6789 or type ABCD2345.",
    ])
    func aCodeIsFoundInAnyMessage(_ message: String) {
        #expect(InviteCode(pasted: message)?.letters == "ABCD2345")
    }

    @Test func aCodeWithoutDigitsIsFoundToo() {
        #expect(InviteCode(pasted: "Here is the code: KEEP SAFE")?.letters == "KEEPSAFE")
        #expect(InviteCode(pasted: "Keepsake")?.letters == "KEEPSAKE")
    }

    @Test(arguments: ["", "Hello", "Come and join us on Keepsake tonight", "Call 0171 2345 6789 please", "ABCD 234", "https://example.com/"])
    func wordsAreNotCodes(_ message: String) {
        #expect(InviteCode(pasted: message) == nil)
    }

    @Test func aMessageInTheFieldIsReadAsOne() {
        #expect(InviteCode(field: "Join “Sample Family” on Keepsake with this code: ABCD 2345").letters == "ABCD2345")
    }

    @Test @MainActor func itSaysHowLongItWorks() {
        let zone = SampleFamily.zone, invite = GroupInvite(code: "KEEP2468", expiresAt: Date(timeIntervalSince1970: 1_798_969_260))
        let end = "\(Words.shortDay(invite.expiresAt, zone).replacing(",", with: "")), \(Words.time(invite.expiresAt, zone))"
        #expect(invite.until(now: invite.expiresAt - 60, zone: zone) == "Works until \(end)")
        #expect(!end.contains("2027") && !invite.isOver(now: invite.expiresAt - 60))
        #expect(invite.until(now: invite.expiresAt, zone: zone).hasPrefix("Worked until") && invite.isOver(now: invite.expiresAt))
    }
}

@Suite struct JoinAnswerTests {
    private let group = UUID()

    @Test func everyAnswerHasItsSentence() {
        #expect(JoinAnswer(JoinResult.joined(group)) == .joined(group) && JoinAnswer(JoinResult.joined(group)).sentence() == nil)
        let already = JoinAnswer(JoinResult.alreadyMember(group))
        #expect(already.group == group && already.sentence("Sample Family") == "You’re already in Sample Family" && already.button("Sample Family") == "Open Sample Family")
        #expect(already.sentence() == "You’re already in this group")
        #expect(JoinAnswer(JoinResult.invalidCode).sentence() == "This code doesn’t work.\nCheck it, or ask for a new one.")
        #expect(JoinAnswer(JoinResult.tooManyAttempts).sentence() == "Too many tries. Wait an hour, then try again.")
        #expect(JoinAnswer(JoinResult.groupFull).sentence() == "This group is full.")
        #expect(JoinAnswer(JoinResult.tooManyGroups).sentence() == GroupProblem.tooManyGroups.message)
        #expect(JoinAnswer(JoinResult.invalidCode).isAboutTheCode && !JoinAnswer(JoinResult.groupFull).isAboutTheCode)
    }

    @Test func whatWasNotAnsweredSaysNothingAboutTheCode() {
        #expect(JoinAnswer(SyncFailure.unreachable) == .notAsked(.offline))
        #expect(JoinAnswer(SyncFailure.signInNeeded) == .notAsked(.signInNeeded))
        #expect(JoinAnswer(SyncFailure.refused(code: "KSL01")) == .nameNeeded)
        // A busy server isn't an hour's wait, and a refusal isn't news about a group.
        #expect(JoinAnswer(SyncFailure.slowDown(5)).sentence() == GroupProblem.failed.message)
        #expect(JoinAnswer(SyncFailure.refused(code: "KSL99")).sentence() == GroupProblem.failed.message)
        #expect(JoinAnswer(GroupProblem.expiredCode) == .wrongCode && JoinAnswer(GroupProblem.offline).group == nil)
    }

    @Test @MainActor func aSourceWithoutAnAnswerStillKnowsItsGroups() async {
        let family = SampleFamily(now: Date(timeIntervalSince1970: 1_790_671_260))
        #expect(await family.answer(to: "ABCD2345") == .notAsked(.notSetUp))
    }
}

@Suite struct SignInWordsTests {
    @Test(arguments: [
        ("", EmailSlip.nothing), ("  \n", .nothing), ("nora", .noAt), ("nora.example.com", .noAt), ("@example.com", .noAt), ("a@b@example.com", .noAt),
        ("nora@example", .noEnding), ("nora@", .noEnding), ("nora@example.", .noEnding), ("nora lee@example.com", .space), ("nora@example..com", .other),
    ])
    func eachSlipHasItsSentence(_ typed: String, _ slip: EmailSlip) {
        #expect(EmailSlip(typed) == slip)
        #expect(!slip.sentence.isEmpty)
    }

    @Test func aGoodAddressPasses() {
        #expect(EmailSlip(" Nora@Example.com ") == nil)
        #expect(EmailSlip.noEnding.sentence == "The end is missing, like .com.")
    }

    @Test func theFormsWordsBecomeTheDesigns() {
        #expect(SignInWords.sentence(AppServiceError.usedLink.message) == SignInWords.linkTooOld)
        #expect(SignInWords.sentence(AppServiceError.tooManyEmails.message) == SignInWords.tooManyEmails)
        #expect(SignInWords.sentence(AppServiceError.offline.message) == "You’re offline. Try again when you have a connection.")
        #expect(SignInWords.sentence(nil) == nil)
    }

    @Test func theNextEmailWaitsAMinute() {
        let sent = Date(timeIntervalSince1970: 1_790_671_260), wait = ResendWait(end: sent + ResendWait.length)
        #expect(wait.title(now: sent) == "Send again in 1:00" && wait.title(now: sent + 18) == "Send again in 0:42" && wait.title(now: sent + 50.5) == "Send again in 0:10")
        #expect(wait.title(now: sent + 60) == "Send again" && wait.isOver(now: sent + 60) && !wait.isOver(now: sent + 59.9))
        #expect(wait.seconds(now: sent - 0.2) == 60 && wait.seconds(now: sent - 86_400) == 0)
        #expect(wait.spoken(now: sent + 18) == "Send again, in 42 seconds" && wait.spoken(now: sent + 59) == "Send again, in 1 second")
        #expect(ResendWait(end: nil).isOver(now: sent))
    }
}

@Suite struct ShareQuestionTests {
    private func group(_ name: String = "Sample Family", isTrip: Bool = false, days: Int? = 7) -> SharingGroup {
        SharingGroup(id: UUID(), name: name, memberCount: 5, isTrip: isTrip, historyDays: days)
    }

    private func ask(_ group: SharingGroup, _ reason: ShareQuestion.Reason = .joined, isSharing: Bool = false, elsewhere: Bool = false, asked: [String] = []) -> ShareQuestion? {
        ShareQuestion(group, after: reason, isSharing: isSharing, sharesElsewhere: elsewhere, asked: asked)
    }

    @Test func aFamilyAndATripOpenDifferentDays() throws {
        let family = try #require(ask(group())), trip = try #require(ask(group("Alps", isTrip: true, days: nil), .made))
        #expect(family.title == "You’re in Sample Family" && family.now == "Nobody can see where you are yet.")
        #expect(family.offer == "If you share, they see where you are and your last 7 days. Pause any time.")
        #expect(trip.title == "Alps is ready" && trip.offer == "If you share, everyone who joins sees where you are and every day of the trip. Pause any time.")
        #expect(ShareQuestion.offer(isTrip: false, days: 0).contains("not your past days"))
    }

    @Test func nobodyIsOnlySaidWhenItIsTrue() throws {
        let question = try #require(ask(group(), elsewhere: true))
        #expect(question.now == "Sample Family can’t see where you are yet.")
    }

    @Test func aGroupIsAskedAboutOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "ShareQuestionTests.\(UUID())")), family = group(), other = group()
        #expect(ask(family, isSharing: true) == nil)
        SharesAsked.add(family.id, for: "nora", in: defaults)
        SharesAsked.add(family.id, for: "nora", in: defaults)
        let asked = SharesAsked.saved(for: "nora", in: defaults)
        #expect(asked.count == 1 && ask(family, asked: asked) == nil && ask(other, asked: asked) != nil)
        // Somebody else on the same iPhone has their own answer.
        #expect(SharesAsked.saved(for: "leon", in: defaults).isEmpty)
    }
}

@Suite struct EntryStepTests {
    private let you = Account.Phase.signedIn(AccountIdentity(id: AccountID(rawValue: UUID()), email: "nora@example.com"))

    private func needed(_ phase: Account.Phase, form: AuthStep = .email, name: String = "Nora", hasTried: Bool = true, isLoaded: Bool = true, hasGroup: Bool = true) -> EntryStep? {
        EntryStep.needed(phase, form: form, name: name, hasTried: hasTried, isLoaded: isLoaded, hasGroup: hasGroup)
    }

    @Test func aNameAndAGroupOpenTheApp() {
        #expect(needed(you) == nil)
        #expect(needed(you, hasGroup: false) == .alone)
        #expect(needed(you, name: "", hasGroup: false) == .name)
    }

    @Test func nobodyIsAskedForWhatTheServerMayKnow() {
        #expect(needed(you, name: "", hasTried: false, isLoaded: false) == .waiting && needed(you, hasTried: false, isLoaded: false) == .waiting)
        // Without a connection the map still opens for someone who has a name.
        #expect(needed(you, isLoaded: false, hasGroup: false) == nil)
    }

    @Test func signingInComesFirst() {
        #expect(needed(.signedOut) == .email && needed(.signedOut, form: .code) == .mail)
        #expect(needed(.checking) == .waiting && needed(.notSetUp, name: "", isLoaded: false, hasGroup: false) == nil)
    }
}
