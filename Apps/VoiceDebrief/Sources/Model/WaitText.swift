import Foundation

/// The line on an agent card (Record screen, Live panel). "Sent" only means the lane server took the
/// encrypted note, so the card says when it was sent and that nobody has read it yet, with no running
/// count (the old "Waiting 16772m 16s" grew for days). Once an answer exists it says how long it took.
enum WaitText {
    /// The line shown while a note is worked on. The engine's own phrase stays as it is (other code
    /// compares it); the person reads a calmer one.
    static func working(_ engineText: String) -> String {
        engineText == "Writing the debrief" ? String(localized: "Writing your debrief...") : AppWords.shown(engineText)
    }

    /// On a note's card while its words are with the online service: the person came from "Get a summary".
    static let summaryDetail = String(localized: "A summary, decisions and tasks. The words, not the recording, are sent online. You can leave this screen.")

    static func writingSummary(_ engineText: String) -> String {
        engineText == "Writing the debrief" ? String(localized: "Writing your summary...") : AppWords.shown(engineText)
    }

    /// A second line, only while the debrief is written: what to expect, and where it is written.
    /// `tier` nil means that is not known, so nothing is said about it.
    static func workingDetail(_ engineText: String, tier: DebriefTier? = nil) -> String? {
        guard engineText == "Writing the debrief" else { return nil }
        let what = String(localized: "A summary, decisions and tasks.") + " "
        switch tier {
        case .online?: return what + "\(WorkPlaceText.transcriptSent) " + String(localized: "You can leave this screen.")
        case .apple?, .local?: return what + String(localized: "It is written on this device, and you can leave this screen.")
        default: return what + String(localized: "You can leave this screen.")
        }
    }

    static func line(sent: Date, answeredAt: Date?, connected: Bool = true, timeZone: TimeZone = .current) -> String {
        if let answeredAt { return "Answered in \(duration(answeredAt.timeIntervalSince(sent)))" }
        // Nothing can reply when no vault has been given to Claude: say so plainly.
        if !connected { return "No reply yet, connect an agent" }
        return "Sent at \(clock(sent, timeZone: timeZone)), not yet read"
    }

    /// "09:41": a fixed time, in the given time zone, so the card does not tick.
    static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// "12s", "4m 12s", "3h 5m", "1 day", "11 days".
    static func duration(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        if s < 86_400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        let days = s / 86_400
        return days == 1 ? "1 day" : "\(days) days"
    }

    /// When the agents vault was last read, in words: "Checked just now", "Checked 3 minutes ago"
    /// (it said "checked 160s ago", the design review of 9 December 2026).
    static func checked(at: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(at)))
        if s < 60 { return "Checked just now" }
        if s < 3600 { let m = s / 60; return "Checked \(m) minute\(m == 1 ? "" : "s") ago" }
        if s < 86_400 { let h = s / 3600; return "Checked \(h) hour\(h == 1 ? "" : "s") ago" }
        let d = s / 86_400
        return "Checked \(d) day\(d == 1 ? "" : "s") ago"
    }
}
