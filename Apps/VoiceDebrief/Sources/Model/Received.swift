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
    var isReceived: Bool { received != nil || run.source.hasPrefix(Received.sourcePrefix) }
    /// "Transcript only" was chosen for this voice note from another app.
    var keepsReceivedWordsOnly: Bool { received != nil && transcriptOnly == true }
    var fromName: String? { ShareAppRecord.tidy(received?.from) }
}
