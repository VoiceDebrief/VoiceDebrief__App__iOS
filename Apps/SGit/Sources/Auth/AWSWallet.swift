import Foundation
import Observation

/// The roles held right now (ux.aws.a's design 12, read-only for now): each with what it can do in one line, when
/// it ends, and Drop. Holds no credentials itself: a held role is its catalogue entry, session name and end. Nothing
/// fills it yet in a release build; the first real step (A2, A3) will.
@MainActor
@Observable
final class AWSWallet {
    struct Held: Identifiable, Equatable, Sendable {
        let role: AWSCatalogue.Role
        let sessionName: String
        let expires: Date
        var id: String { sessionName }

        /// Green for a look role; amber for anything that reads secrets or changes something.
        var isLook: Bool { role.risk == .look }
    }

    private(set) var held: [Held] = []
    private let now: @Sendable () -> Date

    init(held: [Held] = [], now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
        self.held = held.filter { !AWSWebIdentity.isForbidden($0.role) }
    }

    /// The roles still running, soonest to end first. A role the floor forbids is never listed.
    var current: [Held] {
        held.filter { $0.expires > now() }.sorted { $0.expires < $1.expires }
    }

    /// Whole minutes left, rounded up, so a role never shows 0 while it still works.
    static func minutesLeft(_ held: Held, at date: Date) -> Int {
        let seconds = held.expires.timeIntervalSince(date)
        return seconds <= 0 ? 0 : Int((seconds / 60).rounded(.up))
    }

    func drop(_ held: Held) {
        self.held.removeAll { $0.id == held.id }
    }

    func dropAll() { held.removeAll() }
}
