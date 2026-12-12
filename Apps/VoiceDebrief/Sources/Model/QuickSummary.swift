import Foundation
import NaturalLanguage

/// A free quick summary for a device that cannot write a debrief: the sentences that carry most of the
/// note's own words, and the names, numbers and dates it mentions. Plain rules and Apple's built-in
/// language tools, on the device, no model. It is shown beside the transcript and never replaces it, and
/// it is not written when a debrief can be (see `DebriefReach.canDebrief`).
struct QuickSummary: Equatable, Sendable {
    var sentences: [String]
    var names: [String]
    var numbers: [String]
    var dates: [String]

    var isEmpty: Bool { sentences.isEmpty && names.isEmpty && numbers.isEmpty && dates.isEmpty }

    /// Notes shorter than this have nothing to pick from: the transcript is the summary.
    static let minimumWords = 25
    /// Only this much text is read, so a long note cannot hold the screen up.
    static let maximumCharacters = 20_000
    private static let longestSentence = 240

    /// The summary of `text` (the transcript's lines joined), or nil when the note is too short or yields nothing.
    /// `localeId` is the note's speech locale, such as "en-GB" or "pt-PT"; only its language is used.
    static func make(from text: String, localeId: String) -> QuickSummary? {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard flat.split(separator: " ").count >= minimumWords else { return nil }
        let body = String(flat.prefix(maximumCharacters))
        let language = Locale(identifier: localeId).language.languageCode?.identifier ?? "en"

        let found = datesAndNumbers(in: body)
        let result = QuickSummary(sentences: keySentences(in: body, language: language),
                                  names: names(in: body, language: language),
                                  numbers: found.numbers, dates: found.dates)
        return result.isEmpty ? nil : result
    }

    // MARK: Key sentences

    /// Up to three sentences (one for a short note), in the order they were said.
    static func keySentences(in text: String, language: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.setLanguage(NLLanguage(rawValue: language))
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.count >= 3 { sentences.append(sentence) }
            return true
        }
        guard !sentences.isEmpty else { return [] }

        let stop = stopWords(for: language)
        func contentWords(_ sentence: String) -> [String] {
            words(in: sentence).filter { $0.count > 2 && !stop.contains($0) }
        }
        var frequency: [String: Int] = [:]
        for sentence in sentences { for word in contentWords(sentence) { frequency[word, default: 0] += 1 } }

        var scored: [(index: Int, score: Double)] = []
        for (index, sentence) in sentences.enumerated() {
            let content = contentWords(sentence)
            guard content.count >= 3, sentence.count <= longestSentence else { continue }
            var score = Double(content.reduce(0) { $0 + frequency[$1, default: 0] }) / Double(content.count).squareRoot()
            if sentence.rangeOfCharacter(from: .decimalDigits) != nil { score *= 1.3 }
            if index == 0 { score *= 1.2 }
            if sentence.hasSuffix("?") { score *= 0.8 }
            scored.append((index, score))
        }
        guard !scored.isEmpty else { return [] }

        let wanted = sentences.count <= 4 ? 1 : 3
        let top = scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }.prefix(wanted)
        return top.map(\.index).sorted().map { sentences[$0] }
    }

    private static func words(in sentence: String) -> [String] {
        sentence.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
    }

    // MARK: Names

    /// People, places and organisations that Apple's tagger finds, each once, in order of appearance.
    static func names(in text: String, language: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setLanguage(NLLanguage(rawValue: language), range: text.startIndex..<text.endIndex)
        let wanted: Set<NLTag> = [.personalName, .placeName, .organizationName]
        var seen = Set<String>()
        var found: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if let tag, wanted.contains(tag) {
                let name = String(text[range])
                if seen.insert(name.lowercased()).inserted { found.append(name) }
            }
            return found.count < 8
        }
        return found
    }

    // MARK: Dates and numbers

    private static let weekdays = "(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|segunda(?:-feira)?|terça(?:-feira)?|quarta(?:-feira)?|quinta(?:-feira)?|sexta(?:-feira)?|sábado|domingo)"
    private static let months = "(?:january|february|march|april|may|june|july|august|september|october|november|december|janeiro|fevereiro|março|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembro)"
    private static let relativeDays = "(?:today|tomorrow|tonight|hoje|amanhã|depois de amanhã)"

    /// Dates (a weekday, a month with its day, 12/03, tomorrow) and the other numbers (3.5 hours, 20%, 4,000 euros, 15:30).
    static func datesAndNumbers(in text: String) -> (dates: [String], numbers: [String]) {
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)

        let datePatterns = [
            "\\b\\d{1,2}[/-]\\d{1,2}(?:[/-]\\d{2,4})?\\b",
            "\\b\\d{1,2}\\.\\d{1,2}\\.\\d{2,4}\\b",
            "\\b\\d{1,2}(?:st|nd|rd|th)?\\s+(?:of\\s+|de\\s+)?" + months + "\\b(?:\\s+(?:de\\s+)?\\d{4})?",
            "\\b" + months + "\\s+\\d{1,2}(?:st|nd|rd|th)?\\b",
            "\\b" + weekdays + "\\b",
            "\\b" + relativeDays + "\\b",
        ]
        var dateRanges: [NSRange] = []
        var dates: [String] = []
        for pattern in datePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: text, range: whole) {
                if dateRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
                dateRanges.append(match.range)
                dates.append(ns.substring(with: match.range))
            }
        }

        let numberPattern = "(?:[€£$]\\s?)?\\d+(?:[.,:]\\d+)*(?:\\s?(?:[%€£$]|(?:euros?|pounds?|dollars?|hours?|minutes?|horas?|minutos?|km|kg|k)\\b))?"
        var numbers: [String] = []
        if let regex = try? NSRegularExpression(pattern: numberPattern, options: [.caseInsensitive]) {
            for match in regex.matches(in: text, range: whole) {
                if dateRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
                numbers.append(ns.substring(with: match.range).trimmingCharacters(in: .whitespaces))
            }
        }
        return (unique(dates, limit: 8), unique(numbers, limit: 8))
    }

    private static func unique(_ items: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in items where seen.insert(item.lowercased()).inserted {
            out.append(item)
            if out.count == limit { break }
        }
        return out
    }

    // MARK: Words that carry no content

    private static func stopWords(for language: String) -> Set<String> {
        language == "pt" ? portuguese : english
    }

    private static let english: Set<String> = Set([
        "the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her", "was", "one", "our", "out", "has",
        "have", "him", "his", "how", "its", "may", "new", "now", "old", "see", "two", "who", "did", "get", "let", "put", "say",
        "she", "too", "use", "that", "with", "this", "from", "they", "will", "would", "there", "their", "what", "about", "which",
        "when", "make", "like", "time", "just", "know", "take", "into", "year", "your", "some", "could", "them", "than", "then",
        "also", "back", "after", "only", "come", "over", "think", "because", "going", "really", "actually", "yeah", "okay",
        "well", "thing", "things", "very", "been", "were", "should", "need", "want", "much", "more", "here", "where", "while",
        "still", "even", "does", "doing", "got", "i'm", "it's", "don't", "that's",
    ])

    private static let portuguese: Set<String> = Set([
        "que", "não", "uma", "com", "para", "por", "mais", "como", "mas", "foi", "ele", "das", "tem", "seu", "sua", "ou", "ser",
        "quando", "muito", "nos", "está", "estão", "também", "pelo", "pela", "até", "isso", "ela", "entre", "era", "depois",
        "sem", "mesmo", "aos", "ter", "seus", "quem", "nas", "esse", "eles", "essa", "num", "nem", "suas", "meu", "minha",
        "numa", "pelos", "elas", "havia", "seja", "qual", "será", "nós", "tenho", "lhe", "deles", "essas", "esses", "pelas",
        "este", "dele", "tu", "te", "vocês", "vos", "lhes", "meus", "minhas", "teu", "tua", "teus", "tuas", "nosso", "nossa",
        "então", "assim", "agora", "aqui", "ali", "isto", "aquilo", "ainda", "são", "tudo", "pois", "vai", "vou", "fazer",
        "tipo", "coisa", "coisas", "ontem", "acho", "quer", "onde", "porque", "dos", "uns", "umas", "ao", "da", "do", "de", "em",
    ])
}
