import Foundation

/// The day a task is due, only where the words are certain, counted from the day of the note: "by Thursday",
/// "until 2 April", "tomorrow", "até sexta-feira". Anything that could mean two days gives nothing, and the
/// words are then shown as they were said.
enum WeekDue {
    private enum Kind: Equatable {
        case after(Int)
        /// As `Calendar` counts: 1 is Sunday.
        case weekday(Int)
        case day(day: Int, month: Int, year: Int?, weekday: Int?)
    }

    private struct Found {
        var from: Int
        var to: Int
        var kind: Kind
    }

    private static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "domingo": 1, "segunda": 2, "terca": 3, "quarta": 4, "quinta": 5, "sexta": 6, "sabado": 7,
    ]
    /// Also ordinary words ("second", "fifth", a farm): a day only with "-feira" or after a word that says so.
    private static let ordinals: Set<String> = ["segunda", "terca", "quarta", "quinta", "sexta"]
    private static let beforeOrdinal: Set<String> = ["ate", "na", "nesta", "esta", "de"]
    private static let months: [String: Int] = [
        "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7, "august": 8,
        "september": 9, "october": 10, "november": 11, "december": 12,
        "janeiro": 1, "fevereiro": 2, "marco": 3, "abril": 4, "maio": 5, "junho": 6, "julho": 7, "agosto": 8,
        "setembro": 9, "outubro": 10, "novembro": 11, "dezembro": 12,
    ]
    /// Words about what already happened: a day named in such a sentence is not a day to do it by.
    private static let past: Set<String> = [
        "was", "were", "said", "did", "ago", "yesterday", "since", "had", "met", "spoke", "talked", "discussed",
        "ontem", "disse", "disseram", "dissemos", "foi", "foram", "fomos", "fui", "desde", "tive", "teve", "tivemos",
        "tiveram", "tinha", "tinhamos", "estive", "esteve", "estivemos", "falei", "falou", "falamos", "falaram",
        "conversei", "conversou", "conversamos", "discuti", "discutiu", "discutimos", "discutiram", "reuni",
        "reuniu", "reunimos", "encontrei", "encontrou", "encontramos", "vi", "vimos",
    ]
    /// Anywhere before a weekday, these mean it may not be the nearest one.
    private static let anotherWeek: Set<String> = [
        "next", "following", "week", "weeks", "fortnight", "month", "semana", "semanas", "quinzena", "mes",
        "proxima", "proximo", "seguinte",
    ]
    /// And after it, these too.
    private static let anotherWeekAfter: Set<String> = anotherWeek.union(["after", "depois", "vem"])
    private static let ordinalWords: Set<String> = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh",
        "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth",
        "twentieth", "thirtieth",
    ]
    private static let blockingBefore: Set<String> = [
        "next", "last", "every", "each", "following", "previous", "not", "or", "after", "from",
        "proxima", "proximo", "passada", "passado", "ultima", "ultimo", "cada", "toda", "todo", "todas", "todos",
        "nao", "ou", "depois",
    ]
    private static let blockingAfter: Set<String> = ["week", "que", "passada", "passado", "seguinte", "or", "ou"]
    private static let strong: Set<String> = ["by", "before", "due", "until", "til", "till", "ate", "antes"]
    private static let weak: Set<String> = ["on", "this", "na", "no", "nesta", "neste", "esta", "este", "em"]
    /// Words before a day that make it something other than a day to do it by ("the meeting about Friday").
    private static let aboutIt: Set<String> = ["about", "of", "to", "for", "with", "than", "in", "at", "de", "da", "do",
                                                "sobre", "para", "com", "and", "e", "is"]
    private static let skipped: Set<String> = ["the", "o", "a", "ao", "os", "as", "dia"]
    private static let tail: Set<String> = ["morning", "afternoon", "evening", "night", "noon", "midday", "lunchtime",
                                             "first", "thing", "at", "as", "de", "da", "a", "ao", "pela", "manha",
                                             "tarde", "noite", "fim", "dia", "am", "pm", "h"]

    static func tokens(_ text: String) -> [String] {
        text.replacingOccurrences(of: "º", with: "").replacingOccurrences(of: "ª", with: "")
            .replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
    }

    /// The start of the day the words name, or nil when they do not say one for certain.
    static func date(in text: String, said: Date, calendar: Calendar) -> Date? {
        let words = tokens(text)
        guard !words.contains(where: past.contains) else { return nil }
        let found = merged(expressions(words), words: words)
        guard found.count == 1, let one = found.first, accepted(one, words: words) else { return nil }
        if case .weekday = one.kind, mayBeAnotherDay(one, words: words) { return nil }
        return resolve(one.kind, said: calendar.startOfDay(for: said), calendar: calendar)
    }

    /// "Friday next week", "Friday the 20th", "sexta, dia 20": a weekday that is perhaps not the nearest.
    private static func mayBeAnotherDay(_ found: Found, words: [String]) -> Bool {
        if words[..<found.from].contains(where: anotherWeek.contains) { return true }
        for index in found.to..<words.count {
            let word = words[index]
            if anotherWeekAfter.contains(word) { return true }
            if ordinalWords.contains(word), !(word == "first" && index + 1 < words.count && words[index + 1] == "thing") { return true }
            if dayNumber(word) != nil, !isClock(index, words) { return true }
        }
        return false
    }

    /// "at 5", "5 pm", "17 h", and the minutes of "10:15".
    private static func isClock(_ index: Int, _ words: [String]) -> Bool {
        guard words[index].allSatisfy(\.isNumber) else { return false }
        let before = index > 0 ? words[index - 1] : ""
        let after = index + 1 < words.count ? words[index + 1] : ""
        if before == "at" || before == "as" || ["am", "pm", "h", "horas"].contains(after) { return true }
        return !before.isEmpty && before.allSatisfy(\.isNumber)
    }

    private static func dayNumber(_ word: String) -> Int? {
        var digits = Substring(word)
        for ending in ["st", "nd", "rd", "th"] where digits.hasSuffix(ending) { digits = digits.dropLast(2) }
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy(\.isNumber), let n = Int(digits), (1...31).contains(n)
        else { return nil }
        return n
    }

    private static func year(_ word: String) -> Int? {
        guard word.count == 4, word.hasPrefix("20") else { return nil }
        return Int(word)
    }

    private static func cue(before index: Int, in words: [String]) -> Int? {
        var at = index - 1
        while at >= 0, skipped.contains(words[at]) { at -= 1 }
        return at >= 0 ? at : nil
    }

    private static func expressions(_ words: [String]) -> [Found] {
        var out: [Found] = []
        var index = 0
        func word(_ i: Int) -> String { words.indices.contains(i) ? words[i] : "" }
        while index < words.count {
            let here = words[index]
            if here == "day" && word(index + 1) == "after" && word(index + 2) == "tomorrow"
                || here == "depois" && word(index + 1) == "de" && word(index + 2) == "amanha" {
                out.append(Found(from: index, to: index + 3, kind: .after(2)))
                index += 3
                continue
            }
            if here == "today" || here == "tonight" || here == "hoje" {
                out.append(Found(from: index, to: index + 1, kind: .after(0)))
            } else if here == "tomorrow" || here == "amanha" {
                out.append(Found(from: index, to: index + 1, kind: .after(1)))
            } else if let weekday = weekdays[here] {
                let feira = word(index + 1) == "feira"
                if feira || !ordinals.contains(here) || cue(before: index, in: words).map({ beforeOrdinal.contains(words[$0]) }) == true {
                    out.append(Found(from: index, to: index + (feira ? 2 : 1), kind: .weekday(weekday)))
                    index += feira ? 2 : 1
                    continue
                }
            } else if let month = months[here] {
                var from = index
                var to = index + 1
                var day: Int?
                var before = index - 1
                if word(before) == "of" || word(before) == "de" { before -= 1 }
                if let n = dayNumber(word(before)) {
                    day = n
                    from = before
                } else {
                    var after = index + 1
                    if word(after) == "the" { after += 1 }
                    if let n = dayNumber(word(after)) {
                        day = n
                        to = after + 1
                    }
                }
                if let day {
                    var named: Int?
                    let next = word(to) == "de" ? to + 1 : to
                    if let y = year(word(next)) {
                        named = y
                        to = next + 1
                    }
                    out.append(Found(from: from, to: to, kind: .day(day: day, month: month, year: named, weekday: nil)))
                    index = to
                    continue
                }
            }
            index += 1
        }
        return out
    }

    /// "Thursday 2 April" is one day, not two.
    private static func merged(_ found: [Found], words: [String]) -> [Found] {
        var out: [Found] = []
        for item in found {
            if let last = out.last, case .weekday(let weekday) = last.kind,
               case .day(let day, let month, let year, _) = item.kind,
               item.from == last.to || (item.from == last.to + 1 && words[last.to] == "the") {
                out[out.count - 1] = Found(from: last.from, to: item.to,
                                           kind: .day(day: day, month: month, year: year, weekday: weekday))
            } else {
                out.append(item)
            }
        }
        return out
    }

    private static func accepted(_ found: Found, words: [String]) -> Bool {
        if words.indices.contains(found.to), blockingAfter.contains(words[found.to]) { return false }
        var said: String?
        if let at = cue(before: found.from, in: words) {
            let word = words[at]
            let earlier = at > 0 ? words[at - 1] : ""
            if (word == "de" || word == "do" || word == "da") && earlier == "antes" { return true }
            if word == "than" && earlier == "later" { return true }
            if blockingBefore.contains(word) { return false }
            said = word
        }
        if let said, strong.contains(said) {
            guard let at = cue(before: found.from, in: words), at > 0 else { return true }
            return words[at - 1] != "not" && words[at - 1] != "nao"
        }
        // Without a word that says "by", the day has to end the sentence.
        let rest = words[found.to...]
        guard rest.allSatisfy({ tail.contains($0) || $0.first?.isNumber == true }) else { return false }
        guard let said else { return found.from == 0 }
        return weak.contains(said) || !aboutIt.contains(said)
    }

    private static func resolve(_ kind: Kind, said: Date, calendar: Calendar) -> Date? {
        switch kind {
        case .after(let days):
            return calendar.date(byAdding: .day, value: days, to: said)
        case .weekday(let weekday):
            let ahead = (weekday - calendar.component(.weekday, from: said) + 7) % 7
            // "By Thursday", said on a Thursday, is today or next week: not certain.
            return ahead == 0 ? nil : calendar.date(byAdding: .day, value: ahead, to: said)
        case .day(let day, let month, let year, let weekday):
            // The month and day are the Gregorian ones, whatever calendar the person counts by.
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = calendar.timeZone
            func make(_ y: Int) -> Date? {
                let parts = DateComponents(calendar: gregorian, timeZone: gregorian.timeZone, year: y, month: month, day: day, hour: 12)
                guard parts.isValidDate(in: gregorian), let noon = gregorian.date(from: parts) else { return nil }
                return gregorian.startOfDay(for: noon)
            }
            var date: Date?
            if let year {
                date = make(year)
            } else {
                let now = gregorian.component(.year, from: said)
                if let this = make(now), this >= said {
                    // Eleven or twelve months ahead is more likely last week.
                    date = this.timeIntervalSince(said) > 305 * 86_400 ? nil : this
                } else {
                    // Just gone is either late or next year: not certain.
                    if let this = make(now), said.timeIntervalSince(this) <= 60 * 86_400 { return nil }
                    date = make(now + 1)
                }
            }
            if let date, let weekday, gregorian.component(.weekday, from: date) != weekday { return nil }
            return date
        }
    }
}
