import Foundation

/// How a transcript is shown, copied and shared. Rule-based, on the device, free. The stored
/// transcript is never changed: the style only decides what is displayed or handed on.
enum TextStyle: String, CaseIterable, Identifiable, Sendable {
    case work, friends, quick

    var id: String { rawValue }

    var title: String {
        switch self {
        case .work: "Work"
        case .friends: "Friends"
        case .quick: "Quick"
        }
    }

    var blurb: String {
        switch self {
        case .work: "Capitals and full punctuation"
        case .friends: "Capitals, light punctuation"
        case .quick: "No capitals, no punctuation"
        }
    }

    func apply(_ text: String) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !flat.isEmpty else { return flat }
        switch self {
        case .work:
            var out = Self.capitalised(flat)
            if let last = out.last, last.isLetter || last.isNumber || last == "\"" || last == "”" || last == ")" { out += "." }
            return out
        case .friends:
            let light = flat.filter { ![",", ";", ":"].contains($0) }
            var out = Self.capitalised(light)
            while out.last == "." { out.removeLast() }
            return out
        case .quick:
            let chars = Array(flat.lowercased())
            var out = ""
            for (index, c) in chars.enumerated() {
                switch c {
                case ",", ";", ":", "!", "?", "\"", "“", "”", "(", ")", "…", "—", "–": continue
                case ".":
                    // Keep the point in a number such as 3.5.
                    let before = index > 0 ? chars[index - 1] : " "
                    let after = index + 1 < chars.count ? chars[index + 1] : " "
                    if before.isNumber && after.isNumber { out.append(c) }
                default: out.append(c)
                }
            }
            return out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
    }

    /// A capital at the start and after . ! ?, and the word "I" always.
    private static func capitalised(_ text: String) -> String {
        var out = ""
        var capNext = true
        for c in text {
            if capNext, c.isLetter {
                out += c.uppercased()
                capNext = false
            } else {
                if c.isLetter || c.isNumber { capNext = false }
                out.append(c)
            }
            if c == "." || c == "!" || c == "?" { capNext = true }
        }
        let pattern = "(?<![\\p{L}\\p{N}])i(?![\\p{L}\\p{N}])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return out }
        return regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "I")
    }
}

/// Words the person has fixed in one note: what was heard (lowercased) and what it should be.
enum Corrections {
    static func apply(_ text: String, fixes: [String: String]) -> String {
        var out = text
        for (wrong, right) in fixes.sorted(by: { $0.key < $1.key }) {
            let pattern = "(?<![\\p{L}\\p{N}'’])" + NSRegularExpression.escapedPattern(for: wrong) + "(?![\\p{L}\\p{N}'’])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: NSRegularExpression.escapedTemplate(for: right))
        }
        return out
    }

    /// The words of a line the person can tap: no punctuation, no hesitation marks, each once.
    static func words(in line: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for piece in line.split(whereSeparator: { $0.isWhitespace }) where !Note.isHesitationMark(piece) {
            let word = piece.trimmingCharacters(in: .punctuationCharacters)
            if !word.isEmpty, seen.insert(word.lowercased()).inserted { out.append(word) }
        }
        return out
    }
}
