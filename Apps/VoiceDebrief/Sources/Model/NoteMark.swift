import Foundation

/// The one mark a note's row may carry (the design: "at most one mark: working, something wrong,
/// or saved to a vault"), in a word or two. Worked out from the note, never guessed.
enum NoteMark: Equatable, Sendable {
    /// Being transcribed, debriefed or sent now.
    case working(String)
    /// Kept, but not finished: interrupted, not transcribed, or no words found.
    case degraded(String)
    /// Something the person asked for did not happen: a send or a save to a vault.
    case failed(String)
    /// Saved into a vault; the vault's name, and whether the recording was too large to go with it.
    case inVault(String, withoutRecording: Bool = false)
    case none

    /// What "Saved to" means, said once wherever it is explained.
    static let savedExplanation = "An encrypted copy is in this vault. It is not shared with anyone else."

    static func explanation(withoutRecording: Bool) -> String {
        withoutRecording
            ? savedExplanation + " The recording is not in it, because it is too large: it is on this device."
            : savedExplanation
    }

    /// In order: what is happening now, then what went wrong, then what is unfinished, then where it is kept.
    static func of(_ note: Note, working: String?, recording: Bool = false) -> NoteMark {
        if recording { return .working(Note.recordingNow) }
        if let working, !working.isEmpty { return .working(working) }
        if note.sendProblem != nil { return .failed(note.pendingSend.map { String(localized: "Not sent to \($0.name)") } ?? String(localized: "Not sent")) }
        if note.saveProblem != nil { return .failed(String(localized: "Not saved to the vault")) }
        if note.processing { return .degraded(String(localized: "Interrupted")) }
        if note.transcriptFailure != nil { return .degraded(String(localized: "Not transcribed")) }
        if note.run.transcript == nil || note.run.transcript?.isEmpty == true { return .degraded(String(localized: "No words found")) }
        if let save = note.saves?.last { return .inVault(save.vaultName, withoutRecording: save.audioLeftOut == true) }
        return .none
    }
}
