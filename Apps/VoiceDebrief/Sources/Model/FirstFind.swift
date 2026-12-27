import Foundation

/// The rules that put what a first-time person came for in front of them, with no screen.

/// The one place under a note's words.
enum UnderNote: Equatable, Sendable {
    /// "Send to someone": there is somebody to send to.
    case send
    /// "Email this": there is nobody, and Email is offered for the note.
    case email
    case nothing

    /// `offersSend` is true also for a note still being made, which is sent when it is ready. An email is
    /// never queued, so "Email this" waits for a finished note with words and something Email takes.
    static func of(_ note: Note, offersSend: Bool, anyone: Bool, beingMade: Bool) -> UnderNote {
        if anyone { return offersSend ? .send : .nothing }
        let hasWords = note.run.transcript?.isEmpty == false
        return !beingMade && !note.processing && hasWords && EmailRules.hasSomething(note) ? .email : .nothing
    }
}

/// Voice notes handed to Record to be shown.
struct SharedIn: Equatable, Sendable {
    var ids: [String] = []
    /// They waited under the welcome, which is now closing.
    var welcomeClosing = false
}

/// What Record shows when voice notes shared from another app are taken in as the app opens.
enum SharedArrival: Equatable, Sendable {
    case stay
    case note(String)
    /// Several came at once: the list, because the newest one alone would hide that there are others.
    case notes

    /// Only from Record's own first page, and never over anything: a recording (or one starting) always
    /// comes first, and a page, a sheet or a question that is open stays. The welcome that is closing may
    /// still count as presented, and is not in the way: its button said this would open.
    static func opens(_ shared: SharedIn, recording: Bool, pageOpen: Bool, covered: Bool) -> SharedArrival {
        let inTheWay = covered && !shared.welcomeClosing
        guard !recording, !pageOpen, !inTheWay, let first = shared.ids.first else { return .stay }
        return shared.ids.count == 1 ? .note(first) : .notes
    }
}
