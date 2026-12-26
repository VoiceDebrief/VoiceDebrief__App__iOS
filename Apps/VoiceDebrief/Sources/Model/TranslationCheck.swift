import Foundation

/// Whether a translated line can be trusted to hold the same figures and names as its original. It looks at
/// numbers, money, percentages, months, weekdays and the names the app knows. It does not look at the meaning:
/// a lost "not" passes. When it cannot be sure the answer is no, and the line is marked, never changed.
enum TranslationCheck {
    static func isSure(_ original: String, _ translated: String, from source: String, to target: String, names: [String]) -> Bool {
        if translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        let first = base(source), second = base(target)
        let written = figures(original, first), read = figures(translated, second)
        let mine = paired(written, with: read), theirs = paired(read, with: written)
        let before = mine.map(\.key).sorted(), after = theirs.map(\.key).sorted()
        if before != after { return false }
        if money(original, first) != money(translated, second) { return false }
        if percentages(original) != percentages(translated) { return false }
        if !sameDates(original, translated, first, second) { return false }
        // Times are compared above, however they are written, so they are not read again as two numbers.
        let digitRuns = (before.filter { !isTime($0) }.count, after.filter { !isTime($0) }.count)
        if !sameNumberWords(withoutTimes(original, mine), withoutTimes(translated, theirs), first, second,
                            digitRuns: digitRuns) { return false }
        return sameNames(original, translated, names)
    }

    /// True when numbers written as words can be read in both languages.
    static func readsNumberWords(_ source: String, _ target: String) -> Bool {
        readable.contains(base(source)) && readable.contains(base(target))
    }

    private static let readable: Set<String> = ["en", "pt", "es"]
    static let commaDecimal: Set<String> = ["pt", "es", "fr", "de", "it", "nl", "da", "nb", "sv", "fi", "pl", "ru", "uk", "tr", "id", "vi", "cs", "el", "ro"]
    static let pointDecimal: Set<String> = ["en", "zh", "ja", "ko", "th", "hi", "he"]

    static func base(_ id: String) -> String {
        String(id.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { found in Range(found.range, in: text).map { String(text[$0]) } }
    }

    private static func whole(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }

    /// A number or a time written in digits.
    private struct Figure {
        /// What it is compared as: a number by its language's habit, a time as "t9:30".
        var key: String
        /// The time it is read as where the other side writes one: "9.30" and "9h" can be a time or not.
        var asTime: String? = nil
        var range: Range<String.Index>
    }

    /// A time with its minutes ("9:30", "9h30"), an hour with "h" ("9h"), or any other run of digits.
    private static let figurePattern = #"(?<![0-9.,:/])(?:[01]?[0-9]|2[0-3])(?::|[ \x{00A0}\x{202F}]?[hH][ \x{00A0}\x{202F}]?)[0-5][0-9](?![0-9]|[.,:][0-9])"#
        + #"|(?<![0-9.,:/])(?:[01]?[0-9]|2[0-3])h(?![\p{L}0-9])"#
        + #"|[0-9]+(?:[.,:/\x{00A0}\x{202F}][0-9]+)*"#

    /// Every figure in the text. A decimal or thousands mark is read by the language's own habit ("1,000"
    /// in English and "1.000" in Portuguese are the same); any other writing stays as it is, so that it
    /// matches only itself.
    private static func figures(_ text: String, _ language: String) -> [Figure] {
        guard let expression = try? NSRegularExpression(pattern: figurePattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { found in
            guard let range = Range(found.range, in: text) else { return nil }
            let raw = String(text[range])
            let parts = raw.split { !$0.isNumber }.compactMap { Int($0) }
            if parts.count == 2, parts[0] < 24, parts[1] < 60, raw.contains(where: { ":hH".contains($0) }) {
                return Figure(key: time(parts[0], parts[1]), range: range)
            }
            if raw.hasSuffix("h") {
                let hour = String(raw.dropLast())
                return Figure(key: hour, asTime: time(Int(hour) ?? 0, 0), range: range)
            }
            var figure = Figure(key: canonical(raw, language), range: range)
            if whole(raw, #"(?:[01]?[0-9]|2[0-3])\.[0-5][0-9]"#), !isAmount(range, in: text) {
                figure.asTime = time(parts[0], parts[1])
            }
            return figure
        }
    }

    private static func time(_ hour: Int, _ minutes: Int) -> String {
        "t\(hour):\(minutes < 10 ? "0" : "")\(minutes)"
    }

    private static func isTime(_ key: String) -> Bool { key.hasPrefix("t") }

    /// True when a money or percent sign stands beside the figure.
    static func isAmount(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = text[..<range.lowerBound].last { !$0.isWhitespace }
        let after = text[range.upperBound...].first { !$0.isWhitespace }
        return before.map { "£€$¥".contains($0) } == true || after.map { "£€$¥%".contains($0) } == true
    }

    /// Reads as a time each figure that can be one and has that time written on the other side.
    private static func paired(_ mine: [Figure], with other: [Figure]) -> [Figure] {
        var spare: [String: Int] = [:]
        for figure in other where isTime(figure.key) { spare[figure.key, default: 0] += 1 }
        for figure in mine where isTime(figure.key) { spare[figure.key, default: 0] -= 1 }
        return mine.map { figure in
            guard let time = figure.asTime, spare[time, default: 0] > 0 else { return figure }
            spare[time, default: 0] -= 1
            var out = figure
            out.key = time
            return out
        }
    }

    private static func withoutTimes(_ text: String, _ figures: [Figure]) -> String {
        blanked(text, figures.filter { isTime($0.key) }.map(\.range))
    }

    /// The text with each range, in order, turned to a space.
    private static func blanked(_ text: String, _ ranges: [Range<String.Index>]) -> String {
        var out = ""
        var from = text.startIndex
        for range in ranges {
            out += text[from..<range.lowerBound]
            out += " "
            from = range.upperBound
        }
        out += text[from...]
        return out
    }

    private static func canonical(_ raw: String, _ language: String) -> String {
        let comma = commaDecimal.contains(language)
        guard comma || pointDecimal.contains(language) else { return raw }
        let mark = comma ? "," : "."
        let thousands = comma ? #"[.\x{00A0}\x{202F}]"# : ","
        let escaped = comma ? "," : #"\."#
        if whole(raw, "[0-9]{1,3}(?:\(thousands)[0-9]{3})+(?:\(escaped)[0-9]+)?") {
            return raw.replacingOccurrences(of: thousands, with: "", options: .regularExpression)
                .replacingOccurrences(of: mark, with: "~")
        }
        if whole(raw, "[0-9]+\(escaped)[0-9]+") { return raw.replacingOccurrences(of: mark, with: "~") }
        return raw
    }

    private static func words(_ text: String) -> [String] {
        matches(#"[\p{L}]+(?:-[\p{L}]+)*"#, in: text).map { $0.lowercased() }
    }

    private static func money(_ text: String, _ language: String) -> [String] {
        var codes = ["pound": "£", "pounds": "£", "quid": "£", "libra": "£", "libras": "£", "pfund": "£",
                     "sterline": "£", "euro": "€", "euros": "€", "dollar": "$", "dollars": "$",
                     "dólar": "$", "dólares": "$", "dollari": "$", "dollaro": "$", "reais": "R$"]
        // Elsewhere these are other words: "livres" is "free" in Portuguese, and a pond is water.
        if language == "fr" { codes["livres"] = "£" }
        if language == "nl" { codes["pond"] = "£" }
        var out: [String] = text.filter { "£€$¥".contains($0) }.map { String($0) }
        out += words(text).compactMap { codes[$0] }
        return out.sorted()
    }

    private static func percentages(_ text: String) -> Int {
        matches(#"(?i)%|per ?cent\b|por cento|por ciento|pour ?cent|prozent|per cento|procent"#, in: text).count
    }

    private static let months: [String: [String]] = [
        "en": ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"],
        "pt": ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"],
        "es": ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"],
        "fr": ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"],
        "de": ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"],
        "it": ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"],
        "nl": ["januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september", "oktober", "november", "december"],
    ]

    /// Monday first.
    private static let days: [String: [String]] = [
        "en": ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"],
        "pt": ["segunda-feira", "terça-feira", "quarta-feira", "quinta-feira", "sexta-feira", "sábado", "domingo"],
        "es": ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"],
        "fr": ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"],
        "de": ["montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag"],
        "it": ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"],
        "nl": ["maandag", "dinsdag", "woensdag", "donderdag", "vrijdag", "zaterdag", "zondag"],
    ]

    private static func dates(_ text: String, _ language: String) -> [String] {
        let list = words(text)
        var out: [String] = []
        for (index, word) in list.enumerated() {
            if let month = months[language]?.firstIndex(of: word) {
                // "may" and "march" are also verbs: counted only beside a number or "in".
                if language == "en", word == "may" || word == "march", !besideNumber(word, in: text) { continue }
                out.append("m\(month)")
            }
            if let day = days[language]?.firstIndex(of: list[index]) { out.append("d\(day)") }
            if language == "pt", let day = shortDay(list, at: index) { out.append("d\(day)") }
        }
        return out.sorted()
    }

    /// "até sexta", "na quinta", "de segunda a sexta": a Portuguese weekday without "-feira". "na segunda
    /// parte" is not one.
    private static func shortDay(_ list: [String], at index: Int) -> Int? {
        let short = ["segunda", "terça", "quarta", "quinta", "sexta"]
        guard let day = short.firstIndex(of: list[index]), index > 0 else { return nil }
        let notDays = ["parte", "vez", "fase", "mão", "metade", "linha", "geração", "classe", "edição", "semana", "temporada"]
        if index + 1 < list.count, notDays.contains(list[index + 1]) { return nil }
        let before = list[index - 1]
        let range = before == "a" && index > 1 && (short.contains(list[index - 2]) || list[index - 2].hasSuffix("-feira"))
        return range || ["até", "na", "à", "de", "para"].contains(before) ? day : nil
    }

    private static func besideNumber(_ month: String, in text: String) -> Bool {
        !matches("(?i)(?:[0-9](?:st|nd|rd|th)?(?: of)? \(month)\\b|\\b\(month) [0-9]|\\bin \(month)\\b)", in: text).isEmpty
    }

    private static func sameDates(_ original: String, _ translated: String, _ source: String, _ target: String) -> Bool {
        guard months[source] != nil else { return true }
        let before = dates(original, source)
        guard months[target] != nil else { return before.isEmpty }
        return before == dates(translated, target)
    }

    private static let spelled: [String: Set<String>] = [
        "en": ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "twenty", "thirty", "forty", "fifty", "hundred", "thousand", "million", "half", "dozen"],
        "pt": ["dois", "duas", "três", "quatro", "cinco", "seis", "sete", "oito", "nove", "dez", "onze", "doze", "vinte", "trinta", "quarenta", "cinquenta", "cem", "mil", "milhão", "meia", "metade"],
        "es": ["dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce", "veinte", "treinta", "cuarenta", "cincuenta", "cien", "mil", "millón", "media", "mitad"],
    ]

    private static func numbers(_ text: String, _ language: String) -> [String] {
        // "segunda-feira" is Monday, not a second anything.
        let cleared = language == "pt"
            ? text.replacingOccurrences(of: #"(?i)(segunda|terça|quarta|quinta|sexta)-feira"#, with: " ", options: .regularExpression)
            : text
        return SpokenNumbers.mentions(in: cleared, language: language)
            .map { ($0.value.map { "\($0)" } ?? $0.literal) + ($0.percent ? "%" : "") }
            .sorted()
    }

    /// The ordinals `SpokenNumbers` reads as numbers.
    private static let ordinals: [String: String] = [
        "en": "first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth|thirtieth",
        "pt": "primeiro", "es": "primero",
    ]

    /// Takes out the ordinals that are plainly not part of a date ("before the first frost"): one followed
    /// by an ordinary word, with no month, weekday or "on the" beside it. Any other stays and is compared.
    private static func withoutLooseOrdinals(_ text: String, _ language: String) -> String {
        guard let list = ordinals[language],
              let expression = try? NSRegularExpression(pattern: "(?i)\\b(?:\(list))\\b") else { return text }
        let calendar = (months[language] ?? []) + (days[language] ?? [])
        let joining = ["of", "and", "or", "at", "to", "in", "we", "i", "you", "they", "he", "she", "it", "is", "are",
                       "was", "will", "then", "so", "but", "if", "for", "with", "please", "next", "this", "that",
                       "before", "after", "de", "e", "ou", "y", "o", "a", "às", "à"]
        let dating = ["on", "by", "until", "till", "from", "since", "dia", "día", "twenty", "thirty"]
        var loose: [Range<String.Index>] = []
        for found in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(found.range, in: text) else { continue }
            let rest = text[range.upperBound...].drop { $0 == " " }
            let next = String(rest.prefix { $0.isLetter }).lowercased()
            if next.isEmpty || joining.contains(next) || calendar.contains(next) { continue }
            var earlier = words(String(text[..<range.lowerBound])).flatMap { $0.split(separator: "-").map(String.init) }
            if earlier.last == "the" { earlier.removeLast() }
            if let last = earlier.last, dating.contains(last) || calendar.contains(last) { continue }
            loose.append(range)
        }
        return blanked(text, loose)
    }

    /// True when every number in `some` is also in `all`, as often.
    private static func holds(_ all: [String], _ some: [String]) -> Bool {
        var left = all
        for number in some {
            guard let index = left.firstIndex(of: number) else { return false }
            left.remove(at: index)
        }
        return true
    }

    private static func sameNumberWords(_ original: String, _ translated: String, _ source: String, _ target: String,
                                        digitRuns: (Int, Int)) -> Bool {
        let before = readable.contains(source) ? numbers(original, source) : nil
        let after = readable.contains(target) ? numbers(translated, target) : nil
        // The numbers that must be found on the other side: all but the ordinals that are no date.
        let firmBefore = before.map { _ in numbers(withoutLooseOrdinals(original, source), source) }
        let firmAfter = after.map { _ in numbers(withoutLooseOrdinals(translated, target), target) }
        // A number said in words that could not be read: nothing to compare it with.
        if let before, before.isEmpty, let set = spelled[source], words(original).contains(where: set.contains) { return false }
        if let before, let after, let firmBefore, let firmAfter { return holds(after, firmBefore) && holds(before, firmAfter) }
        // Only one side can be read: any number there that is not in digits cannot be compared.
        if let firmBefore { return firmBefore.count <= digitRuns.0 }
        if let firmAfter { return firmAfter.count <= digitRuns.1 }
        return true
    }

    /// Each known name stands in the translation written just as it is in the original, as often.
    private static func sameNames(_ original: String, _ translated: String, _ names: [String]) -> Bool {
        for name in Set(names) where name.count > 1 {
            let found = WordRules.ranges(of: name, in: original).map { String(original[$0]) }
            if found.isEmpty { continue }
            let kept = WordRules.ranges(of: name, in: translated).map { String(translated[$0]) }
            for written in Set(found) where kept.filter({ $0 == written }).count < found.filter({ $0 == written }).count {
                return false
            }
        }
        return true
    }
}
