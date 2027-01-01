import Foundation
import KeepsakeSync

/// What the server said to a code, and what a screen may make of it.
enum JoinAnswer: Equatable, Sendable {
    case joined(SharingGroup.ID)
    /// Nothing changed, they were in it before.
    case alreadyIn(SharingGroup.ID)
    /// Wrong, too old or switched off. The server answers all three alike, so nobody can find out which codes exist.
    case wrongCode
    /// Its own limit on codes: ten in an hour.
    case tooManyCodes
    case groupFull
    case tooManyGroups
    /// The name you go by is missing, or groups don't take it.
    case nameNeeded
    /// Nothing is known about the code, because the question didn't get through or the answer didn't.
    case notAsked(GroupProblem)

    init(_ result: JoinResult) {
        self = switch result {
        case .joined(let group): .joined(group)
        case .alreadyMember(let group): .alreadyIn(group)
        case .invalidCode: .wrongCode
        case .tooManyAttempts: .tooManyCodes
        case .groupFull: .groupFull
        case .tooManyGroups: .tooManyGroups
        }
    }

    /// Why there is no result.
    init(_ error: any Error) {
        self = switch error {
        case SyncFailure.refused(code: "KSL01"): .nameNeeded
        // The server as a whole is busy, which has nothing to do with how many codes someone tried.
        case SyncFailure.slowDown: .notAsked(.failed)
        default: Self(GroupProblem(error))
        }
    }

    init(_ problem: GroupProblem) {
        self = switch problem {
        case .expiredCode: .wrongCode
        case .tooManyAttempts: .tooManyCodes
        case .groupFull: .groupFull
        case .tooManyGroups: .tooManyGroups
        case .notSetUp, .offline, .signInNeeded, .notAllowed, .failed: .notAsked(problem)
        }
    }

    /// The group to open. Nil when there is none.
    var group: SharingGroup.ID? {
        switch self {
        case .joined(let group), .alreadyIn(let group): group
        default: nil
        }
    }

    /// Whether the letters themselves are wrong, which turns the field red. They stay for everything else, to be sent again.
    var isAboutTheCode: Bool { self == .wrongCode }

    /// The sentence over the code, and the page's own name for a group you are in already. Nil after joining, where the next page speaks.
    /// `name` is the group's, which is known as soon as the list of groups has arrived.
    func sentence(_ name: String? = nil) -> String? {
        switch self {
        case .joined: nil
        case .alreadyIn: "You’re already in \(name ?? "this group")"
        case .wrongCode: "This code doesn’t work.\nCheck it, or ask for a new one."
        case .tooManyCodes: "Too many tries. Wait an hour, then try again."
        case .groupFull: "This group is full."
        case .tooManyGroups: GroupProblem.tooManyGroups.message
        case .nameNeeded: "Groups can’t use your name as it is. Change it, then try again."
        case .notAsked(let problem):
            // Nobody knows whether anything about a group has changed.
            problem == .notAllowed ? GroupProblem.failed.message : problem.message
        }
    }

    /// The button that goes with it: "Open Sample Family"
    func button(_ name: String? = nil) -> String? {
        if case .alreadyIn = self { "Open \(name ?? "group")" } else { nil }
    }
}

extension PeopleSource {
    /// For a source that only has `join`. It may be wrong about who joined just now, but never about who was in the group before.
    func answer(byJoining code: String) async -> JoinAnswer {
        let before = Set(groups.map(\.id))
        do {
            let group = try await join(code)
            return before.contains(group) ? .alreadyIn(group) : .joined(group)
        } catch { return JoinAnswer(error) }
    }
}
