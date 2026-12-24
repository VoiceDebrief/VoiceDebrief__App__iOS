import UIKit

/// The time iOS lets the app go on for after it has left the screen. A protocol so that a test can stand in.
@MainActor
protocol BackgroundTime {
    /// Nil when iOS gives none. `expired` is called if the time runs out before `end`.
    func begin(expired: @escaping @MainActor @Sendable () -> Void) -> Int?
    func end(_ task: Int)
}

struct SystemBackgroundTime: BackgroundTime {
    func begin(expired: @escaping @MainActor @Sendable () -> Void) -> Int? {
        let task = UIApplication.shared.beginBackgroundTask(withName: "vd.finish-note") {
            // iOS calls this on the main thread.
            MainActor.assumeIsolated { expired() }
        }
        return task == .invalid ? nil : task.rawValue
    }

    func end(_ task: Int) {
        UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: task))
    }
}

/// One background task, held while there is work, and ended exactly once: when the work is done, or in its
/// expiry handler. It only asks iOS for time. It cannot promise that the work finishes in it: what does not
/// is picked up as before, when the app is next in front or opened.
@MainActor
final class BackgroundHold {
    var time: any BackgroundTime = SystemBackgroundTime()
    /// Told when the time runs out with work still to do.
    var onRanOut: (@MainActor () -> Void)?
    /// The time ran out and the app has not been in front since: no more is asked for.
    private(set) var ranOut = false
    private var held: Int?
    /// Goes up with each task asked for, so that a late expiry of an earlier one ends nothing.
    private var asked = 0

    var isHeld: Bool { held != nil }

    func work(_ busy: Bool) {
        guard busy else {
            release()
            return
        }
        guard held == nil, !ranOut else { return }
        asked += 1
        let mine = asked
        held = time.begin { [weak self] in self?.expire(mine) }
    }

    /// The app is in front again: time may be asked for again.
    func appIsBack() { ranOut = false }

    private func expire(_ task: Int) {
        guard task == asked, held != nil else { return }
        ranOut = true
        release()
        onRanOut?()
    }

    private func release() {
        guard let task = held else { return }
        held = nil
        time.end(task)
    }
}

/// The screen is kept on while anything asks for it. One owner, so that one part finishing does not let the
/// screen lock while another still needs it.
@MainActor
enum ScreenAwake {
    private static var reasons: Set<String> = []

    static func set(_ reason: String, _ on: Bool) {
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
