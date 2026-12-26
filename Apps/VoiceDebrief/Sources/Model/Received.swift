import Foundation

/// A voice note that came from another app through the share sheet. It is kept apart from who a note is sent
/// to: being from somebody does not make a note one for a person.
struct ReceivedNote: Codable, Equatable, Sendable {
    /// When it was shared into VoiceDebrief. A yes to the online debrief given later does not send it by itself.
    var sharedAt: Date
    /// Who the person says it is from.
    var from: String? = nil
    /// The share sheet said its text goes, or could go, online. Without that it is not sent by itself.
    var onlineByItself: Bool
    /// The person's own voice, shared from another app: a note of their own in every way but that.
    var mine: Bool? = nil
}

enum Received {
    /// What a note's source starts with when it came from the share sheet, notes from before this was kept included.
    static let sourcePrefix = "Shared: "

    /// The date in a WhatsApp file name ("PTT-20261117-WA0003.opus", "WhatsApp Audio 2026-11-17 at 14.32.05.opus").
    /// It is shown as the date in the name, not as when it was sent, which the name cannot prove. Nil for any
    /// other name, or a day that does not exist.
    static func dateInFileName(of source: String) -> Date? {
        guard let marker = source.range(of: sourcePrefix, options: .anchored) else { return nil }
        var name = String(source[marker.upperBound...])
        let film = "Video: soundtrack of "
        if name.hasPrefix(film) { name.removeFirst(film.count) }
        let patterns = [#"^(?:PTT|AUD|VID)-(\d{4})(\d{2})(\d{2})-WA\d+"#,
                        #"^WhatsApp (?:Audio|Ptt|Video) (\d{4})-(\d{2})-(\d{2}) at "#]
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern),
                  let match = expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { continue }
            let numbers = (1 ... 3).compactMap { Range(match.range(at: $0), in: name).flatMap { Int(name[$0]) } }
            guard numbers.count == 3 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let parts = DateComponents(calendar: calendar, timeZone: .gmt, year: numbers[0], month: numbers[1], day: numbers[2], hour: 12)
            guard parts.isValidDate(in: calendar) else { return nil }
            return calendar.date(from: parts)
        }
        return nil
    }

    static func dayText(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}

extension Note {
    /// It came through the share sheet, whoever's voice it is.
    var cameFromShare: Bool { received != nil || run.source.hasPrefix(Received.sourcePrefix) }
    /// Somebody else's voice note.
    var isReceived: Bool { cameFromShare && received?.mine != true }
    /// "Transcript only" was chosen for this voice note from another app.
    var keepsReceivedWordsOnly: Bool { received != nil && transcriptOnly == true }
    var fromName: String? { isReceived ? ShareAppRecord.tidy(received?.from) : nil }

    /// The debrief was written the other way from how the note is now marked: as somebody else's on a note
    /// that is the person's own, or the reverse. Read from its headings; nil when it matches or cannot be told.
    var debriefMadeTheOtherWay: String? {
        guard cameFromShare, let debrief = run.debrief else { return nil }
        let headings = Set(DebriefMarkdown.blocks(debrief).compactMap { block -> String? in
            if case .heading(let text) = block { return text.lowercased() }
            return nil
        })
        let asReceived = headings.contains("what they say") || headings.contains(DebriefPrompt.replyHeading.lowercased())
        let asOwn = headings.contains("key points")
        if isReceived { return asOwn && !asReceived ? "The debrief was written as for a voice note of your own." : nil }
        return asReceived ? "The debrief was written as for somebody else's voice note." : nil
    }
}
