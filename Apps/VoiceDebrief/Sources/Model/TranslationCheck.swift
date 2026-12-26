import Foundation

/// Whether a translated line can be trusted to hold the same figures and names as its original. It looks at
/// numbers, money, percentages, months, weekdays and the names the app knows. It does not look at the meaning:
/// a lost "not" passes. When it cannot be sure the answer is no, and the line is marked, never changed.
enum TranslationCheck {
    static func isSure(_ original: String, _ translated: String, from source: String, to target: String, names: [String]) -> Bool {
        if translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        let first = base(source), second = base(target)
        let before = digits(original, first), after = digits(translated, second)
        if before != after { return false }
        if money(original) != money(translated) { return false }
        if percentages(original) != percentages(translated) { return false }
        if !sameDates(original, translated, first, second) { return false }
        if !sameNumberWords(original, translated, first, second, digitRuns: (before.count, after.count)) { return false }
        return sameNames(original, translated, names)
    }

    /// True when numbers written as words can be read in both languages.
    static func readsNumberWords(_ source: String, _ target: String) -> Bool {
        readable.contains(base(source)) && readable.contains(base(target))
    }

    private static let readable: Set<String> = ["en", "pt", "es"]
    private static let commaDecimal: Set<String> = ["pt", "es", "fr", "de", "it", "nl", "da", "nb", "sv", "fi", "pl", "ru", "uk", "tr", "id", "vi", "cs", "el", "ro"]
    private static let pointDecimal: Set<String> = ["en", "zh", "ja", "ko", "th", "hi", "he"]

    private static func base(_ id: String) -> String {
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

    /// Every number written in digits, sorted. A decimal or thousands mark is read by the language's own
    /// habit ("1,000" in English and "1.000" in Portuguese are the same); any other writing stays as it is,
    /// so that it matches only itself.
    static func digits(_ text: String, _ language: String) -> [String] {
        matches(#"[0-9]+(?:[.,:/\x{00A0}\x{202F}][0-9]+)*"#, in: text)
            .map { canonical($0, base(language)) }
            .sorted()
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

    private static func money(_ text: String) -> [String] {
        let codes = ["pound": "£", "pounds": "£", "quid": "£", "libra": "£", "libras": "£", "livres": "£", "pfund": "£",
                     "sterline": "£", "pond": "£", "euro": "€", "euros": "€", "dollar": "$", "dollars": "$",
                     "dólar": "$", "dólares": "$", "dollari": "$", "dollaro": "$", "reais": "R$"]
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
        }
        return out.sorted()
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

    private static func sameNumberWords(_ original: String, _ translated: String, _ source: String, _ target: String,
                                        digitRuns: (Int, Int)) -> Bool {
        let before = readable.contains(source) ? numbers(original, source) : nil
        let after = readable.contains(target) ? numbers(translated, target) : nil
        // A number said in words that could not be read: nothing to compare it with.
        if let before, before.isEmpty, let set = spelled[source], words(original).contains(where: set.contains) { return false }
        if let before, let after { return before == after }
        // Only one side can be read: any number there that is not in digits cannot be compared.
        if let before { return before.count <= digitRuns.0 }
        if let after { return after.count <= digitRuns.1 }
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
