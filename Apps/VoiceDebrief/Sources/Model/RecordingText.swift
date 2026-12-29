import CoreGraphics
import Foundation

/// What of the recording screen can stay pinned.
enum RecordingLayout {
    /// The least page height, in points, that holds the pinned header, the pinned buttons and a few lines of
    /// words. A 375 by 667 phone has less.
    static let roomNeeded: CGFloat = 600

    /// True when only the buttons (and the silent-microphone bar) should be pinned. A height of 0 is one not
    /// yet measured.
    static func cramped(pageHeight: CGFloat, typing: Bool, accessibilitySize: Bool, compactHeight: Bool,
                        largeText: Bool, silent: Bool, paused: Bool = false) -> Bool {
        if typing || accessibilitySize || compactHeight { return true }
        let needed = roomNeeded + (largeText ? 80 : 0) + (silent ? 110 : 0)
            // Paused: a second row of buttons, and the sentence saying nothing is being recorded.
            + (paused ? 100 : 0)
        return pageHeight > 0 && pageHeight < needed
    }
}

/// Whether the page follows the newest words. It does until the person scrolls by hand, and again once they
/// bring the end of the words back into view. The page's own scrolling changes nothing.
struct LiveFollow: Equatable {
    private(set) var following = true
    private var endInView = true
    /// The end of the words has been out of view since the person took over: seeing it again is coming back.
    private var lostSight = false

    /// The person is dragging the page.
    mutating func dragged() {
        following = false
        if !endInView { lostSight = true }
    }

    /// The end of the words came into view or left it.
    mutating func endOfWords(inView: Bool) {
        endInView = inView
        if !inView, !following { lostSight = true }
    }

    /// The page has come to rest. A small drag that never lost the end of the words does not count as coming
    /// back, or the next word would pull the page from where the person put it.
    mutating func settled() {
        guard !following, lostSight, endInView else { return }
        following = true
        lostSight = false
    }
}

/// The words and numbers on the recording screen.
enum RecordingText {
    /// The words that finish by voice. "Send" is said only where stopping does send.
    static func spokenHint(for receiver: String?) -> String {
        receiver == nil
            ? String(localized: "Say \"stop recording\" at the end, then pause. Headphone play/pause also finishes.")
            : String(localized: "Say \"send this now\" or \"stop recording\" at the end, then pause. Headphone play/pause also finishes.")
    }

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
        if paused { return String(localized: "Paused") }
        return silent ? String(localized: "Recording, but no sound") : String(localized: "record.recording", defaultValue: "Recording")
    }
}
