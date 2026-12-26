import Foundation

/// The plain matcher: words shared between a question and an answer's question and extra words. Accents and
/// endings are ignored, and a small misspelling of one of the app's own terms is read as that term. Nothing is
/// learned and nothing is sent.
extension HelpBook {
    /// The answers that fit a question, best first, at most `limit`. Empty when nothing shares a word.
    static func best(for question: String, in book: [HelpAnswer] = all, limit: Int = 3,
                     language: HelpLanguage = .en) -> [HelpAnswer] {
        let known = vocabulary(of: book, language: language)
        let terms = language.terms.map(fold)
        let asked = Set(words(question, language: language).map { word in
            let token = stem(word, language: language)
            if known.contains(token) { return token }
            guard let term = nearest(word, in: terms) else { return token }
            return stem(term, language: language)
        })
        guard !asked.isEmpty else { return [] }
        // Nearly every answer is about a note, so that word alone says nothing.
        let mere = stem(language == .pt ? "nota" : "note", language: language)
        let scored: [(HelpAnswer, Int, Int)] = book.enumerated().compactMap { index, item in
            let inQuestion = Set(tokens(item.question, language: language)).intersection(asked)
            let inWords = Set(tokens(item.words.joined(separator: " "), language: language)).intersection(asked)
            let score = inQuestion.union(inWords) == [mere] ? 0 : inQuestion.count * 3 + inWords.count * 2
            return score > 0 ? (item, score, index) : nil
        }
        return scored
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .prefix(limit)
            .map(\.0)
    }

    /// As `best`, in the language shown; where that finds nothing, the question is tried as each other
    /// language, and the answers come back in the one shown.
    static func find(_ question: String, language: HelpLanguage, limit: Int = 3) -> [HelpAnswer] {
        let shown = answers(language)
        let here = best(for: question, in: shown, limit: limit, language: language)
        if !here.isEmpty { return here }
        for other in HelpLanguage.allCases where other != language {
            let ids = best(for: question, in: answers(other), limit: limit, language: other).map(\.id)
            if !ids.isEmpty { return ids.compactMap { id in shown.first { $0.id == id } } }
        }
        return []
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Folded words, the ones that carry no meaning removed.
    static func words(_ text: String, language: HelpLanguage) -> [String] {
        let stop = language.stopWords
        return fold(text)
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty && !stop.contains($0) }
    }

    /// Words with their endings removed, so "Recording" and "records" meet.
    static func tokens(_ text: String, language: HelpLanguage = .en) -> [String] {
        words(text, language: language).map { stem($0, language: language) }
    }

    static func stem(_ word: String, language: HelpLanguage = .en) -> String {
        switch language {
        case .en: return englishStem(word)
        case .pt: return portugueseStem(word)
        }
    }

    private static func englishStem(_ word: String) -> String {
        var w = word
        for ending in ["ing", "ed", "es", "s"] where w.hasSuffix(ending) && w.count - ending.count >= 4 {
            w.removeLast(ending.count)
            break
        }
        // "pause" and "pausing" meet at "paus".
        if w.hasSuffix("e") && w.count > 4 { w.removeLast() }
        return w
    }

    /// Plurals first ("gravacoes" to "gravacao"), then the common verb endings.
    private static func portugueseStem(_ word: String) -> String {
        var w = word
        let plurals: [(String, String)] = [("coes", "cao"), ("oes", "ao"), ("aes", "ao"), ("ais", "al"), ("ns", "m"), ("res", "r"), ("s", "")]
        for (ending, singular) in plurals where w.hasSuffix(ending) && w.count - ending.count >= 3 {
            w.removeLast(ending.count)
            w += singular
            break
        }
        for ending in ["ando", "endo", "indo", "ado", "ido", "ar", "er", "ir"] where w.hasSuffix(ending) && w.count - ending.count >= 4 {
            w.removeLast(ending.count)
            return w
        }
        if w.count > 4, let last = w.last, "aeo".contains(last) { w.removeLast() }
        return w
    }

    /// Every word the book uses, so that a word it knows is never "corrected".
    private static func vocabulary(of book: [HelpAnswer], language: HelpLanguage) -> Set<String> {
        var known: Set<String> = []
        for item in book {
            known.formUnion(tokens(item.question, language: language))
            known.formUnion(tokens(item.answer, language: language))
            known.formUnion(tokens(item.words.joined(separator: " "), language: language))
        }
        return known
    }

    /// The app's term a word is a small misspelling of: one slip in five letters or more, two in eight or more.
    static func nearest(_ word: String, in terms: [String]) -> String? {
        guard word.count >= 5 else { return nil }
        let allowed = word.count >= 8 ? 2 : 1
        var found: (term: String, distance: Int)?
        for term in terms where abs(term.count - word.count) <= allowed {
            let distance = slips(word, term)
            if distance <= allowed, distance < (found?.distance ?? Int.max) { found = (term, distance) }
        }
        return found?.term
    }

    /// Letters added, dropped, changed or swapped with the next one.
    static func slips(_ one: String, _ other: String) -> Int {
        let a = Array(one), b = Array(other)
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var table: [[Int]] = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { table[i][0] = i }
        for j in 0...b.count { table[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let changed = a[i - 1] == b[j - 1] ? 0 : 1
                var best = min(table[i - 1][j] + 1, table[i][j - 1] + 1)
                best = min(best, table[i - 1][j - 1] + changed)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    best = min(best, table[i - 2][j - 2] + 1)
                }
                table[i][j] = best
            }
        }
        return table[a.count][b.count]
    }
}
