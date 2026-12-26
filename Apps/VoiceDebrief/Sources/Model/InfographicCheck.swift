import Foundation
import NaturalLanguage

/// The check between the model and the drawing. A number is kept only if the transcript holds it, or the
/// app works it out from two that it does; a day of a month only if one line holds the two together; a name,
/// where the app can tell it is one, only if the transcript holds it; an item only if it shares words with the
/// note; a time only if a line supports it. It cannot tell whether something said is used rightly.
struct InfographicCheck {
    private let lines: [TranscriptLine]
    private let language: String
    private let said: [SpokenNumbers.Mention]
    private let saidByLine: [[SpokenNumbers.Mention]]
    private let words: [String]
    private let vocabulary: Set<String>
    private let wordsByLine: [[String]]
    private let saidDates: Set<String>
    /// Said with a capital inside a sentence.
    private let capitalised: Set<String>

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
        wordsByLine = lines.map { Self.words($0.text) }
        // Each line, and each with the next: a date can be split between two ("on the 12th of" / "April").
        var dates = Set<String>()
        for (index, line) in lines.enumerated() {
            dates.formUnion(Self.dates(in: line.text, language: language))
            if index + 1 < lines.count {
                dates.formUnion(Self.dates(in: line.text + " " + lines[index + 1].text, language: language))
            }
        }
        saidDates = dates
        var proper = Set<String>()
        var opening = true
        for token in whole.split(separator: " ") {
            if !opening, token.first(where: { $0.isLetter })?.isUppercase == true { proper.formUnion(Self.words(String(token))) }
            opening = token.last.map { ".?!".contains($0) } ?? false
        }
        capitalised = proper
    }

    /// The infographic a draft allows; nil when there is not enough left for any layout.
    func make(_ draft: InfoDraft, title: String) -> Infographic? {
        var out = Infographic()
        out.kind = InfoKind(rawValue: draft.kind.lowercased()) ?? .meeting
        out.words = InfographicWords.fingerprint(lines)
        out.partial = draft.partial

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
            guard let what = text(item.what), let place = grounded(what, line: item.line),
                  seen.insert("s " + what.lowercased()).inserted else { continue }
            out.steps.append(InfoStep(when: text(item.when ?? "", date: true) ?? "", what: what, who: name(item.who), atMs: place.atMs))
        }
        for item in draft.tasks ?? [] {
            guard let what = text(item.what), let place = grounded(what, line: item.line),
                  seen.insert("t " + what.lowercased()).inserted else { continue }
            out.tasks.append(InfoTask(what: what, who: name(item.who), atMs: place.atMs))
        }
        for item in draft.ideas ?? [] {
            guard let idea = text(item.text), let place = grounded(idea, line: item.line),
                  seen.insert("i " + idea.lowercased()).inserted else { continue }
            out.ideas.append(InfoIdea(text: idea, times: count(idea), atMs: place.atMs))
        }
        out.numbers = Array(out.numbers.prefix(Infographic.most))
        out.facts = Array(out.facts.prefix(Infographic.most))
        out.steps = Array(out.steps.prefix(Infographic.most))
        out.decisions = Array(out.decisions.prefix(Infographic.most))
        out.questions = Array(out.questions.prefix(Infographic.most))
        out.tasks = Array(out.tasks.prefix(Infographic.most))
        out.ideas = Array(out.ideas.prefix(Infographic.most))
        // Items taken from the parts of a long note in turn are put back in the order they were said.
        if draft.pieces > 1 {
            out.numbers = Self.byTime(out.numbers, \.atMs)
            out.facts = Self.byTime(out.facts, \.atMs)
            out.steps = Self.byTime(out.steps, \.atMs)
            out.decisions = Self.byTime(out.decisions, \.atMs)
            out.questions = Self.byTime(out.questions, \.atMs)
            out.tasks = Self.byTime(out.tasks, \.atMs)
        }
        out.centre = text(draft.centre ?? "") ?? ""
        out.headline = text(draft.headline, limit: Self.headlineLimit, also: computed) ?? title
        return out.layout == nil ? nil : out
    }

    private func points(_ items: [InfoDraft.Point]?, _ seen: inout Set<String>) -> [InfoPoint] {
        var out: [InfoPoint] = []
        for item in items ?? [] {
            guard let words = text(item.text), let place = grounded(words, line: item.line),
                  seen.insert("p " + words.lowercased()).inserted else { continue }
            out.append(InfoPoint(text: words, atMs: place.atMs))
        }
        return out
    }

    // MARK: Numbers

    /// The one amount a value field holds, if the transcript holds it too.
    private func amount(_ value: String) -> SpokenNumbers.Mention? {
        var value = value
        // A bare number sent as a number has a full stop for its decimals, whatever the language.
        if ["pt", "es", "fr"].contains(language), value.range(of: "^[0-9]+\\.[0-9]{1,2}$", options: .regularExpression) != nil {
            value = value.replacingOccurrences(of: ".", with: ",")
        }
        let found = SpokenNumbers.mentions(in: value, language: language)
        guard found.count == 1, let mention = found.first, mention.value != nil, !mention.ordinal,
              matches(mention, in: said, day: false) else { return nil }
        // Every other word in the field obeys the text rule too.
        return namesOK(value) && datesOK(value) ? mention : nil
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
        // Money with a part of a unit is written with both places: £12.50.
        var whole = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &whole, 0, .down)
        if mention.currency != nil, rounded != value { formatter.minimumFractionDigits = 2 }
        // A year or a house number is not grouped.
        formatter.usesGroupingSeparator = mention.currency != nil || mention.grouped || value >= 10_000
        var text = formatter.string(from: NSDecimalNumber(decimal: value)) ?? "\(value)"
        if mention.percent { text += "%" }
        if let currency = mention.currency {
            if currency.count > 1 { text = currency + " " + text }
            else { text = comma ? text + " " + currency : currency + text }
        }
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

    // MARK: Dates

    private static let eitherVerbOrMonth: Set<String> = ["march", "may"]
    private static let betweenDayAndMonth: Set<String> = ["of", "the", "de", "do", "del"]

    /// "march 12" for each number standing next to a month, within a clause.
    static func dates(in text: String, language: String) -> Set<String> {
        var out = Set<String>()
        // A full stop or a comma inside a number does not end a clause.
        let clauses = text.replacingOccurrences(of: "[.,;!?](?![0-9])", with: "\n", options: .regularExpression)
        for clause in clauses.split(separator: "\n") {
            // Accents are kept for the number words ("três"), and folded for the month. Money and percent
            // signs are kept, so that an amount is not taken for a day.
            let tokens = clause.lowercased().split { !$0.isLetter && !$0.isNumber && !"£€$%.,:/".contains($0) }.map(String.init)
            for (index, token) in tokens.enumerated() {
                guard let month = InfographicCheck.words(token).first, months.contains(month) else { continue }
                var before = tokens[..<index]
                while let last = before.last, betweenDayAndMonth.contains(last) { before = before.dropLast() }
                var after = tokens[(index + 1)...]
                while let first = after.first, betweenDayAndMonth.contains(first) { after = after.dropFirst() }
                // Three words before two before one: "vinte e cinco" is not "cinco".
                let earlier: [[String]] = [3, 2, 1].map { Array(before.suffix($0)) }
                let later: [[String]] = [3, 2, 1].map { Array(after.prefix($0)) }
                for side in [earlier, later] {
                    for phrase in side {
                        if let number = dayNumber(phrase, language: language) {
                            out.insert("\(month) \(number)")
                            break
                        }
                    }
                }
            }
        }
        return out
    }

    /// The one day these words are: they begin and end with a number.
    private static func dayNumber(_ tokens: [String], language: String) -> Decimal? {
        let ones = ["one", "um", "uno"]
        if tokens.count == 1, ones.contains(tokens[0]) { return 1 }
        func isNumber(_ token: String) -> Bool {
            ones.contains(token) || !SpokenNumbers.mentions(in: token, language: language).isEmpty
        }
        guard let first = tokens.first, let last = tokens.last, isNumber(first), isNumber(last) else { return nil }
        let found = SpokenNumbers.mentions(in: tokens.joined(separator: " "), language: language)
        guard found.count == 1, let value = found.first.flatMap(asDay) else { return nil }
        return value
    }

    /// A day of a month is whole, 1 to 31, and neither money nor a percentage.
    private static func asDay(_ mention: SpokenNumbers.Mention) -> Decimal? {
        guard mention.currency == nil, !mention.percent, let value = mention.value, value >= 1, value <= 31 else { return nil }
        var from = value
        var whole = Decimal()
        NSDecimalRound(&whole, &from, 0, .down)
        return whole == value ? value : nil
    }

    /// Words with a month and a day need the note to hold the two together.
    private func datesOK(_ text: String) -> Bool {
        let claimed = Self.dates(in: text, language: language)
        if !claimed.isEmpty { return claimed.isSubset(of: saidDates) }
        let named = Set(Self.words(text)).intersection(Self.months).subtracting(Self.eitherVerbOrMonth)
        let days = SpokenNumbers.mentions(in: text, language: language).compactMap(Self.asDay)
        // "2 volunteers in June": a number that is not beside its month is no date, so one line holding both will do.
        for month in named {
            for day in days where !saidDates.contains("\(month) \(day)") {
                let together = lines.indices.contains { index in
                    wordsByLine[index].contains(month) && saidByLine[index].contains { Self.asDay($0) == day }
                }
                if !together { return false }
            }
        }
        return true
    }

    // MARK: Words from the note

    private static let stopWords: Set<String> = Set(InfographicCheck.words("""
        the and for with that this these those from are was were will would can could should shall must may might have has had not but
        you your our their they them his her its she him who what when where which how why about into over under out off all any some
        than then there here just also very more most each every been being does did doing done get got let lets per via yet too
        que para com uma por mais como dos das nos nas ele ela eles elas isso isto este esta esse essa está estão são não sim foi ser ter
        tem temos vai vou vamos mas seu sua seus suas sobre até aos pela pelo quando onde quem qual também muito já
        con los las del ellos ellas esto eso esos esas estos estas son fue tiene tenemos hay pero sus sobre hasta cuando donde quien cual
        también muy más una uno
        """))

    private static func content(_ words: [String]) -> [String] {
        words.filter { $0.count >= 3 && $0.allSatisfy(\.isLetter) && !stopWords.contains($0) }
    }

    /// The same word, give or take its ending.
    static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let short = a.count <= b.count ? a : b
        let long = a.count <= b.count ? b : a
        if short.count >= 3, long.hasPrefix(short), short.count >= 4 || long.count - short.count <= 1 { return true }
        return a.commonPrefix(with: b).count >= 5
    }

    private struct Place {
        let atMs: Int?
    }

    /// Whether an item's words are the note's: one shared with the line it names or a neighbour, else two
    /// together on any one line. Nil when not. The time is that of the line that supports it; a line that
    /// does not exist gives none.
    private func grounded(_ claim: String, line: Int?) -> Place? {
        let wanted = Set(Self.content(Self.words(claim)))
        let cited = line.flatMap { $0 >= 1 && $0 <= lines.count ? $0 - 1 : nil }
        // "DJ", "TV", "AI": no word long enough to match by, so every word must have been said.
        if wanted.isEmpty {
            let short = Self.words(claim)
            guard short.contains(where: { !Self.stopWords.contains($0) }), short.allSatisfy({ vocabulary.contains($0) })
            else { return nil }
            func holds(_ index: Int) -> Bool { short.allSatisfy { wordsByLine[index].contains($0) } }
            guard let cited else { return Place(atMs: nil) }
            let found = holds(cited) ? cited : lines.indices.first(where: { holds($0) })
            return Place(atMs: found.map { lines[$0].startMs })
        }
        func shared(_ index: Int) -> Int {
            wanted.filter { word in wordsByLine[index].contains { Self.alike(word, $0) } }.count
        }
        if let cited {
            for index in [cited, cited - 1, cited + 1] where lines.indices.contains(index) && shared(index) > 0 {
                return Place(atMs: lines[index].startMs)
            }
        }
        let need = min(2, wanted.count)
        guard let found = lines.indices.first(where: { shared($0) >= need }) else { return nil }
        return Place(atMs: cited == nil ? nil : lines[found].startMs)
    }

    private static func byTime<Item>(_ items: [Item], _ time: (Item) -> Int?) -> [Item] {
        items.enumerated().sorted {
            let a = time($0.element) ?? Int.max, b = time($1.element) ?? Int.max
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element)
    }

    /// Capitals on the small words too, so a capital says nothing about a name. It takes a small word with a
    /// capital to show it: "Ask Priya Shah" is not one. "Will" is left out, being a name as well.
    private static func isTitleCase(_ text: String) -> Bool {
        let rest = text.split(separator: " ").dropFirst()
        let long = rest.filter { $0.filter(\.isLetter).count >= 3 }
        let small: Set<String> = ["a", "an", "of", "to", "in", "on", "at"]
        func capital(_ word: Substring) -> Bool { word.first { $0.isLetter }?.isUppercase == true }
        return long.count >= 2 && long.allSatisfy(capital) && rest.contains { word in
            capital(word) && Self.words(String(word)).contains { $0 != "will" && (small.contains($0) || stopWords.contains($0)) }
        }
    }

    /// Whether a capitalised word is one the note has: the same, with or without a final "s", or with a verb's ending ("Needed" for "need"). "Will" must
    /// have been said with a capital inside a sentence, or it is only the verb.
    private func isSaid(_ word: String) -> Bool {
        if word == "will" { return capitalised.contains(word) }
        if vocabulary.contains(word) || vocabulary.contains(word + "s") || Self.stopWords.contains(word) { return true }
        return ["s", "d", "ed", "ing"].contains { ending in
            word.hasSuffix(ending) && word.count - ending.count >= 3 && vocabulary.contains(String(word.dropLast(ending.count)))
        }
    }

    /// A label, a headline or any other words from the model: nil when they hold a number or a name the note does not.
    private func text(_ raw: String, limit: Int = InfographicCheck.textLimit, also computed: [SpokenNumbers.Mention] = [],
                      date: Bool = false) -> String? {
        let tidy = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !tidy.isEmpty, tidy.count <= limit * 2 else { return nil }
        let day = !Self.dates(in: tidy, language: language).isEmpty
        // In a field for a date, "March" and "May" are months and nothing else.
        if date, !Set(Self.words(tidy)).intersection(Self.eitherVerbOrMonth).isSubset(of: vocabulary) { return nil }
        for mention in SpokenNumbers.mentions(in: tidy, language: language) {
            guard matches(mention, in: said, day: day) || matches(mention, in: computed, day: false) else { return nil }
        }
        guard datesOK(tidy), namesOK(tidy) else { return nil }
        return Note.cutAtWord(tidy, limit: limit)
    }

    /// Every capitalised word inside a sentence, every day and month, and every name the system finds, is in the note.
    private func namesOK(_ text: String) -> Bool {
        var opening = true
        let titled = Self.isTitleCase(text)
        for token in text.split(separator: " ") {
            let bare = token.drop { !$0.isLetter && !$0.isNumber }
            if let first = bare.first {
                for word in Self.words(String(bare)) where Self.calendar.contains(word) {
                    guard vocabulary.contains(word) else { return false }
                }
                if !opening, !titled, first.isUppercase, !["I", "I'm", "I'll", "I've", "I’m", "I’ll", "I’ve"].contains(String(bare)) {
                    // A number word ("Four") is judged as a number above.
                    let parts = Self.words(String(bare)).filter { $0.contains(where: \.isLetter) }
                    guard parts.allSatisfy({ isSaid($0) }) else { return false }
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
        if Self.words(tidy) == ["will"], !capitalised.contains("will") { return "" }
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

    // MARK: One thing at a time, for the week's page

    /// A figure the note's transcript holds, labelled with words it allows, at the first line that says it.
    func figure(value: String, label: String) -> InfoNumber? {
        guard let mention = amount(value), let words = text(label) else { return nil }
        let at = saidByLine.firstIndex { matches(mention, in: $0, day: false) }
        return InfoNumber(value: Self.format(mention, language: language), label: words, atMs: at.map { lines[$0].startMs })
    }

    /// A statement or question that shares words with the note.
    func point(_ raw: String) -> InfoPoint? {
        guard let words = text(raw), let place = grounded(words, line: nil) else { return nil }
        return InfoPoint(text: words, atMs: place.atMs)
    }

    func headline(_ raw: String) -> String? { text(raw, limit: Self.headlineLimit) }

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
