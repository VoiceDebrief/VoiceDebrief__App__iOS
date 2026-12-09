import Foundation

/// The clock on an agent card (Record screen, Live panel): how long a note sent to Claude has waited,
/// or how long the answer took. A live count in seconds only while that means something: a note that
/// has waited over an hour says when it was sent instead of ticking on for days ("Waiting 16772m 16s").
enum WaitText {
    /// After this long without an answer the card stops counting and says when the note went.
    static let liveLimit: TimeInterval = 60 * 60

    static func line(sent: Date, answeredAt: Date?, now: Date) -> String {
        if let answeredAt { return "Answered in \(duration(answeredAt.timeIntervalSince(sent)))" }
        let waited = now.timeIntervalSince(sent)
        if waited < liveLimit { return "Waiting \(duration(waited))" }
        return "Sent \(duration(waited)) ago, no answer yet"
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
