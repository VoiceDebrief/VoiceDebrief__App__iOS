import Foundation

/// The words and numbers on the recording screen.
enum RecordingText {
    /// The large timer: "00:42", and "1:02:03" from an hour up. Seconds actually recorded, not counting pauses.
    static func timer(_ seconds: TimeInterval) -> String {
        Timecode.format(ms: Int(max(0, seconds) * 1000))
    }

    /// What VoiceOver is given as the time: in steps of ten seconds while recording, so that a focused timer is
    /// not read out every second, and exact once paused, when it stands still.
    static func spokenSeconds(_ seconds: TimeInterval, paused: Bool) -> TimeInterval {
        let whole = max(0, seconds).rounded(.down)
        return paused ? whole : (whole / 10).rounded(.down) * 10
    }

    /// The state, in words as well as colour.
    static func status(paused: Bool, silent: Bool) -> String {
        if paused { return "Paused" }
        return silent ? "Recording, but no sound" : "Recording"
    }
}
