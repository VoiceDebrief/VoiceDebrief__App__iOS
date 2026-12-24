import Foundation

/// A device without Apple's speech model still records and keeps the audio. It gets no transcript, so no
/// debrief either, and the screens say so instead of offering what can never work. Pure, so it is tested.
enum SpeechReach {
    /// A recording needs a language only where it can be transcribed.
    static func canRecord(localeId: String, canTranscribe: Bool) -> Bool {
        !canTranscribe || !localeId.isEmpty
    }

    static func headline(device: String) -> String { "This \(device) cannot transcribe" }

    static func message(device: String) -> String {
        "Apple's speech model is not available on it. Recordings are kept here as audio, with no transcript and no debrief, and are not saved to a vault by themselves."
    }

    /// Where the live words would be.
    static let noLiveWords = "No live words here. The recording is being kept."

    /// On a note that was not transcribed, in place of "Transcribe now".
    static func noteLine(device: String) -> String {
        "This \(device) cannot transcribe it. The recording is kept: play it here, or share it from the menu with three dots."
    }
}
