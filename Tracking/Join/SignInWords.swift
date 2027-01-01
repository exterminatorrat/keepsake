import Foundation

/// What is wrong with an email address, in one plain sentence, for the moment the button is tapped.
enum EmailSlip: Equatable, Sendable {
    case nothing, noAt, noEnding, space, other

    var sentence: String {
        switch self {
        case .nothing: "Type your email first."
        case .noAt: "An email has an @ in the middle."
        case .noEnding: "The end is missing, like .com."
        case .space: "An email has no spaces."
        case .other: "Check the email address."
        }
    }

    /// Nil when the address can be sent to the server, by the same rule that `Account` sends it by.
    init?(_ typed: String) {
        guard AuthInput.normalizedEmail(typed) == nil else { return nil }
        let email = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        self = if email.isEmpty { .nothing }
            else if email.contains(where: \.isWhitespace) { .space }
            else if parts.count != 2 || parts[0].isEmpty { .noAt }
            else if !parts[1].contains(".") || parts[1].hasSuffix(".") { .noEnding }
            else { .other }
    }
}

/// What stands under the field while someone signs in.
enum SignInWords {
    /// Used or old: the server doesn't say which of the two.
    static let linkTooOld = "This link was already used or is too old.\nSend a new email."
    static let tooManyEmails = "That’s a lot of emails. Try again in an hour."
    /// After a tap on Paste.
    static let nothingCopied = "There is no link on the clipboard."

    /// The words for a message that `Account` keeps in its form. Anything else is already a sentence.
    static func sentence(_ message: String?) -> String? {
        switch message {
        case AppServiceError.usedLink.message: linkTooOld
        case AppServiceError.tooManyEmails.message: tooManyEmails
        case AppServiceError.offline.message: GroupProblem.offline.message
        default: message
        }
    }
}

/// The minute between two emails.
struct ResendWait: Equatable, Sendable {
    static let length: TimeInterval = 60
    /// When the next email can be sent. Nil when nothing was sent yet.
    let end: Date?

    /// Whole seconds that are left. It never waits much longer than a minute, also when the clock was set back.
    func seconds(now: Date) -> Int {
        guard let end else { return 0 }
        let left = end.timeIntervalSince(now)
        return left > 0 && left < 2 * Self.length ? Int(min(Self.length, left).rounded(.up)) : 0
    }

    func isOver(now: Date) -> Bool { seconds(now: now) == 0 }

    /// "Send again in 0:42", and "Send again" once it can be tapped.
    func title(now: Date) -> String {
        let left = seconds(now: now)
        return left == 0 ? "Send again" : "Send again in \(left / 60):\(left % 60 < 10 ? "0" : "")\(left % 60)"
    }

    func spoken(now: Date) -> String {
        let left = seconds(now: now)
        return left == 0 ? "Send again" : "Send again, in \(left) \(left == 1 ? "second" : "seconds")"
    }
}
