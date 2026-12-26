import Foundation
import NaturalLanguage

/// The check between the model and the drawing. A number is kept only if the transcript holds it, or the
/// app works it out from two that it does; a name only if the transcript holds it; a time only if the line
/// named exists. It cannot tell whether something said is used rightly: see the note on the card.
struct InfographicCheck {
    private let lines: [TranscriptLine]
    private let language: String
    private let said: [SpokenNumbers.Mention]
    private let saidByLine: [[SpokenNumbers.Mention]]
    private let words: [String]
    private let vocabulary: Set<String>

    static let headlineLimit = 100
    static let textLimit = 80

    init(lines: [TranscriptLine], localeId: String) {
        let language = SpokenNumbers.language(of: localeId)
        let whole = lines.map(\.text).joined(separator: " ")
        self.lines = lines
        self.language = language
        said = SpokenNumbers.mentions(in: whole, language: language)
        saidByLine = lines.map { SpokenNumbers.mentions(in: $0.text, language: language) }
        words = Self.words(whole)
        vocabulary = Set(words)
    }

    /// The infographic a draft allows; nil when there is not enough left for any layout.
    func make(_ draft: InfoDraft, title: String) -> Infographic? {
        var out = Infographic()
        out.kind = InfoKind(rawValue: draft.kind.lowercased()) ?? .meeting
        out.words = InfographicWords.fingerprint(lines)

        var seen = Set<String>()
        for item in draft.numbers ?? [] {
            guard let mention = amount(item.value), let label = text(item.label), seen.insert("n \(label.lowercased()) \(mention.value ?? 0)").inserted
            else { continue }
            out.numbers.append(InfoNumber(value: Self.format(mention, language: language), label: label,
                                          atMs: time(item.line, holding: mention)))
        }
        var computed: [SpokenNumbers.Mention] = []
        if let ring = draft.ring, let part = amount(ring.part), let whole = amount(ring.whole),
           let a = part.value, let b = whole.value, b > 0, a >= 0, a <= b,
           part.currency == whole.currency, !part.percent, !whole.percent {
            let percent = Int((NSDecimalNumber(decimal: a).doubleValue / NSDecimalNumber(decimal: b).doubleValue * 100).rounded())
            out.ring = InfoRing(percent: percent, part: Self.format(part, language: language),
                                whole: Self.format(whole, language: language), label: text(ring.label ?? "") ?? "")
            // Worked out here, so a headline may say them.
            computed = [SpokenNumbers.Mention(value: b - a, currency: whole.currency),
                        SpokenNumbers.Mention(value: Decimal(percent), percent: true)]
        }
        out.facts = points(draft.facts, &seen)
        out.decisions = points(draft.decisions, &seen)
        out.questions = points(draft.questions, &seen)
        for item in draft.steps ?? [] {
            guard let what = text(item.what), seen.insert("s " + what.lowercased()).inserted else { continue }
            out.steps.append(InfoStep(when: text(item.when ?? "") ?? "", what: what, who: name(item.who), atMs: time(item.line)))
        }
        for item in draft.tasks ?? [] {
            guard let what = text(item.what), seen.insert("t " + what.lowercased()).inserted else { continue }
            out.tasks.append(InfoTask(what: what, who: name(item.who), atMs: time(item.line)))
        }
        for item in draft.ideas ?? [] {
            guard let idea = text(item.text), seen.insert("i " + idea.lowercased()).inserted else { continue }
            out.ideas.append(InfoIdea(text: idea, times: count(idea), atMs: time(item.line)))
        }
        out.numbers = Array(out.numbers.prefix(Infographic.most))
        out.facts = Array(out.facts.prefix(Infographic.most))
        out.steps = Array(out.steps.prefix(Infographic.most))
        out.decisions = Array(out.decisions.prefix(Infographic.most))
        out.questions = Array(out.questions.prefix(Infographic.most))
        out.tasks = Array(out.tasks.prefix(Infographic.most))
        out.ideas = Array(out.ideas.prefix(Infographic.most))
        out.centre = text(draft.centre ?? "") ?? ""
        out.headline = text(draft.headline, limit: Self.headlineLimit, also: computed) ?? title
        return out.layout == nil ? nil : out
    }

    private func points(_ items: [InfoDraft.Point]?, _ seen: inout Set<String>) -> [InfoPoint] {
        var out: [InfoPoint] = []
        for item in items ?? [] {
            guard let words = text(item.text), seen.insert("p " + words.lowercased()).inserted else { continue }
            out.append(InfoPoint(text: words, atMs: time(item.line)))
        }
        return out
    }

    // MARK: Numbers

    /// The one amount a value field holds, if the transcript holds it too.
    private func amount(_ value: String) -> SpokenNumbers.Mention? {
        let found = SpokenNumbers.mentions(in: value, language: language)
        guard found.count == 1, let mention = found.first, mention.value != nil, !mention.ordinal,
              matches(mention, in: said, day: false) else { return nil }
        // Every other word in the field obeys the text rule too.
        return namesOK(value) ? mention : nil
    }

    private func matches(_ claim: SpokenNumbers.Mention, in heard: [SpokenNumbers.Mention], day: Bool) -> Bool {
        let currencies = Set(said.compactMap(\.currency))
        return heard.contains { other in
            guard other.value == claim.value, other.literal == claim.literal, other.percent == claim.percent,
                  !other.ordinal || day || claim.ordinal else { return false }
            guard let currency = claim.currency else { return true }
            return other.currency == currency || (other.currency == nil && currencies == [currency])
        }
    }

    static func format(_ mention: SpokenNumbers.Mention, language: String) -> String {
        guard let value = mention.value else { return mention.literal }
        let comma = ["pt", "es", "fr"].contains(language)
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        formatter.groupingSeparator = comma ? "." : ","
        formatter.decimalSeparator = comma ? "," : "."
        formatter.groupingSize = 3
        // A year or a house number is not grouped.
        formatter.usesGroupingSeparator = mention.currency != nil || mention.grouped || value >= 10_000
        var text = formatter.string(from: NSDecimalNumber(decimal: value)) ?? "\(value)"
        if mention.percent { text += "%" }
        if let currency = mention.currency { text = comma ? text + " " + currency : currency + text }
        return text
    }

    // MARK: Words

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "'s\\b", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Days and months, so that one written without a capital is checked too.
    private static let calendar: Set<String> = Set(InfographicCheck.words("""
        monday tuesday wednesday thursday friday saturday sunday january february april june july august september october november december
        segunda terça quarta quinta sexta sábado domingo janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro
        lunes martes miércoles jueves viernes enero febrero marzo mayo junio julio septiembre octubre noviembre diciembre
        """))
    private static let months: Set<String> = Set(InfographicCheck.words("""
        january february march april may june july august september october november december
        janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro
        enero febrero marzo mayo junio julio septiembre octubre noviembre diciembre
        """))

    /// A label, a headline or any other words from the model: nil when they hold a number or a name the note does not.
    private func text(_ raw: String, limit: Int = InfographicCheck.textLimit, also computed: [SpokenNumbers.Mention] = []) -> String? {
        let tidy = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !tidy.isEmpty, tidy.count <= limit * 2 else { return nil }
        let day = Self.words(tidy).contains { Self.months.contains($0) }
        for mention in SpokenNumbers.mentions(in: tidy, language: language) {
            guard matches(mention, in: said, day: day) || matches(mention, in: computed, day: false) else { return nil }
        }
        guard namesOK(tidy) else { return nil }
        return Note.cutAtWord(tidy, limit: limit)
    }

    /// Every capitalised word inside a sentence, every day and month, and every name the system finds, is in the note.
    private func namesOK(_ text: String) -> Bool {
        var opening = true
        for token in text.split(separator: " ") {
            let bare = token.drop { !$0.isLetter && !$0.isNumber }
            if let first = bare.first {
                for word in Self.words(String(bare)) where Self.calendar.contains(word) {
                    guard vocabulary.contains(word) else { return false }
                }
                if !opening, first.isUppercase, !["I", "I'm", "I'll", "I've", "I’m", "I’ll", "I’ve"].contains(String(bare)) {
                    // A number word ("Four") is judged as a number above.
                    let parts = Self.words(String(bare)).filter { $0.contains(where: \.isLetter) }
                    guard parts.allSatisfy({ vocabulary.contains($0) }) else { return false }
                }
                opening = false
            }
            if let last = token.last, ".?!:".contains(last) { opening = true }
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var known = true
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName, !Self.words(String(text[range])).allSatisfy({ vocabulary.contains($0) }) {
                known = false
            }
            return known
        }
        return known
    }

    /// A person for a step or a task: their words, together, as the note has them. Empty when not.
    private func name(_ raw: String?) -> String {
        let tidy = (raw ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return count(tidy) > 0 && tidy.count <= 40 ? tidy : ""
    }

    /// How many times these words are said, one after the other.
    private func count(_ phrase: String) -> Int {
        let wanted = Self.words(phrase)
        guard !wanted.isEmpty, wanted.count <= words.count else { return 0 }
        var found = 0
        var index = 0
        while index <= words.count - wanted.count {
            if Array(words[index..<(index + wanted.count)]) == wanted {
                found += 1
                index += wanted.count
            } else {
                index += 1
            }
        }
        return found
    }

    // MARK: Times

    /// Lines are numbered from 1. A line that does not exist gives no time.
    private func time(_ line: Int?) -> Int? {
        guard let line, line >= 1, line <= lines.count else { return nil }
        return lines[line - 1].startMs
    }

    /// For a number: the line named if it holds the number, else the first line that does.
    private func time(_ line: Int?, holding mention: SpokenNumbers.Mention) -> Int? {
        guard let line, line >= 1, line <= lines.count else { return nil }
        if matches(mention, in: saidByLine[line - 1], day: false) { return lines[line - 1].startMs }
        let found = saidByLine.firstIndex { matches(mention, in: $0, day: false) }
        return found.map { lines[$0].startMs }
    }
}
