#if DEBUG && targetEnvironment(simulator)
import Foundation
import Observation

/// Lets `Simulation/two-phones.sh` use the real app on two simulators as two people. The script writes one command
/// a line into a file, and reads back what this phone's screens are given. Every command calls what the buttons call.
@MainActor
enum SimulatorFamilyTest {
    private static let commands = URL.documentsDirectory.appending(path: "family-commands")
    static let isOn = FileManager.default.fileExists(atPath: commands.path)
    private static var isRunning = false
    /// The group the commands are about, which is also the one on the map. The first one unless told otherwise.
    private static var name: String?
    static let shown = Shown()

    @Observable @MainActor
    final class Shown { var group: SharingGroup.ID? }

    private static func group(_ sharing: Sharing) -> SharingGroup? { sharing.groups.first { $0.name == name } ?? sharing.groups.first }

    private struct Seen: Encodable {
        struct Member: Encodable {
            let name: String, sharing: String, isLive: Bool, latitude: Double?, longitude: Double?, movement: String, seenAt: Double?
        }

        let at: Double, phase: String, name: String?, sync: String, waiting: Int, group: String?, isTrip: Bool?, isSharing: Bool?
        let members: [Member], tracker: String, recorded: Int64
    }

    static func run(_ sharing: Sharing, _ tracker: TrackingService) async {
        guard isOn, !isRunning else { return }
        isRunning = true
        var done = UserDefaults.standard.integer(forKey: "familyCommands")
        while true {
            let lines = ((try? String(contentsOf: commands, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            if lines.count > done {
                let answer: String
                do { answer = try await perform(lines[done], sharing) } catch { answer = "error \(error)" }
                done += 1
                UserDefaults.standard.set(done, forKey: "familyCommands")
                try? "\(done) \(answer)".write(to: .documentsDirectory.appending(path: "family-answer"), atomically: true, encoding: .utf8)
            }
            write(sharing, tracker)
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private static func perform(_ line: String, _ sharing: Sharing) async throws -> String {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        let group = group(sharing)
        func shown() throws -> SharingGroup.ID { if let group { group.id } else { throw GroupProblem.notAllowed } }
        switch parts[0] {
        case "email":
            await sharing.you.sendCode(to: value)
            return sharing.you.form.errorMessage ?? "\(sharing.you.form.step)"
        case "code":
            await sharing.you.check(value)
            return sharing.you.form.errorMessage ?? "ok"
        case "use":
            name = value
            shown.group = sharing.groups.first { $0.name == value }?.id
        case "name": try await sharing.rename(value)
        case "family": return try await sharing.create(value, isTrip: false).uuidString
        case "trip": return try await sharing.create(value, isTrip: true).uuidString
        case "invite": return try await sharing.invite(to: shown(), renew: false).code
        case "join": return try await sharing.join(value).uuidString
        case "share": sharing.setSharing(value == "on", with: try shown())
        case "history": try await sharing.shareHistory(days: value == "off" ? 0 : 7, with: shown())
        case "end": try await sharing.endTrip(shown())
        case "leave": try await sharing.leave(shown())
        case "signout": try await sharing.signOut()
        case "day":
            // What this phone can read of the other person's day: journeys, and stretches without any point.
            guard let group, let other = sharing.people(in: group.id).first, let days = sharing.history(of: other.id, in: group.id) else { return "hidden" }
            let entries = try await days.journal(on: .now, calendar: .current).entries
            let journeys = entries.filter { if case .journey = $0.kind { true } else { false } }.count
            let gaps = entries.filter { if case .gap = $0.kind { true } else { false } }.count
            return "\(journeys) \(gaps)"
        default: return "unknown"
        }
        return "ok"
    }

    private static func write(_ sharing: Sharing, _ tracker: TrackingService) {
        let group = group(sharing)
        let now = Date.now
        let (sync, waiting): (String, Int) = switch sharing.sync {
        case .localOnly: ("local", 0)
        case .upToDate: ("current", 0)
        case .offline(let waiting): ("offline", waiting)
        case .sending(let waiting): ("sending", waiting)
        case .needsSignIn(let waiting): ("needsSignIn", waiting)
        }
        let phase = switch sharing.you.phase {
        case .notSetUp: "notSetUp"
        case .checking: "checking"
        case .signedOut: "signedOut"
        case .signedIn: "signedIn"
        }
        let seen = Seen(
            at: now.timeIntervalSince1970, phase: phase, name: sharing.you.name, sync: sync, waiting: waiting,
            group: group?.name, isTrip: group?.isTrip, isSharing: group.map { sharing.isSharing(with: $0.id) },
            members: group.map { sharing.people(in: $0.id) }?.map {
                .init(name: $0.name, sharing: "\($0.sharing)", isLive: $0.isLive(now: now), latitude: $0.position?.point.latitude,
                      longitude: $0.position?.point.longitude, movement: $0.movement.rawValue, seenAt: $0.position?.seenAt.timeIntervalSince1970)
            } ?? [],
            tracker: "\(tracker.state)", recorded: Int64(tracker.source.metrics.stored)
        )
        try? JSONEncoder().encode(seen).write(to: .documentsDirectory.appending(path: "family-seen.json"), options: .atomic)
    }
}
#endif
