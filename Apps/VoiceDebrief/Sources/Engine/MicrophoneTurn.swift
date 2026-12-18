import Foundation

/// Whose turn it is to listen, or to speak. One part of the app uses the audio at a time (the owner,
/// 15 November 2026: "one listener for the whole app"): a text field's dictation, the Lab's control
/// centre (L02), its live labels (L04), and anything that speaks aloud (L05 Talk back), so that nothing
/// starts listening in the middle of an answer. Each takes the turn before it starts and gives it back
/// when it stops, however it stops. A voice note being recorded is kept apart by each one's own check, and
/// it always wins: a holder that says how to stop is stopped when a recording starts (`takeBackForRecording`).
@MainActor
final class MicrophoneTurn {
    static let shared = MicrophoneTurn()

    /// Who holds the turn now, if anyone.
    private(set) var holder: UUID?

    init() {}

    /// How to stop each holder that said, for a voice note that needs the microphone.
    private var stoppers: [UUID: @MainActor () async -> Void] = [:]

    /// Takes the turn for `who`; true if it is now theirs (or already was). `stop`, if given, is how to make
    /// `who` let go when a voice note starts recording.
    func take(_ who: UUID, stop: (@MainActor () async -> Void)? = nil) -> Bool {
        if holder == nil || holder == who {
            holder = who
            if let stop { stoppers[who] = stop }
            return true
        }
        return false
    }

    /// Gives the turn back, if `who` holds it; anyone else giving it back changes nothing.
    func giveBack(_ who: UUID) {
        if holder == who {
            holder = nil
            stoppers[who] = nil
        }
    }

    /// A voice note is about to record: whoever holds the turn is stopped first, and waited for, so the
    /// recorder never shares the input with another listener (the pattern behind the silent notes). A
    /// holder that gave no way to stop loses the turn all the same, and its own checks keep it from going on.
    func takeBackForRecording() async {
        guard let who = holder else { return }
        if let stop = stoppers[who] { await stop() }
        if holder == who { holder = nil }
        stoppers[who] = nil
    }

    static let busy = "Something else in the app is listening or speaking. Stop it first."
}
