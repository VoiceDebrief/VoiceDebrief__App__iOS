import Foundation

/// The numbers a piece of text holds, written in digits or said in words (English, Portuguese and Spanish).
/// It reads only what it is sure of: anything that could be two things gives nothing.
enum SpokenNumbers {
    struct Mention: Equatable, Sendable {
        /// Nil for something kept only as written: a clock time, a date, or a number that could be read two ways.
        var value: Decimal?
        /// The digits as written, when `value` is nil.
        var literal: String = ""
        /// "£", "€", "$", or a dollar with its letters, as "R$".
        var currency: String? = nil
        var percent = false
        /// "fourth", "12th": good for a date, not for an amount.
        var ordinal = false
        /// Written with a thousands mark or a scale word.
        var grouped = false
    }

    private struct Token {
        var text: String
        var isDigits = false
        /// Nothing, not even a space, between this and the one before.
        var joined = false
        var isBreak = false
    }

    private enum Word {
        case unit(Int), teen(Int), tens(Int), hundred, hundreds(Int), scale(Int)
    }

    private struct Lexicon {
        var words: [String: Word] = [:]
        var ordinals: [String: Int] = [:]
        var connectors: Set<String> = []
        var halves: Set<String> = []
        var articles: Set<String> = []
        /// A scale that means something with no number before it ("mil euros").
        var bareScales: Set<String> = []
        var loneSkipped: Set<String> = []
        var points: Set<String> = []
    }

    static func language(of localeId: String) -> String {
        String(localeId.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }

    static func mentions(in text: String, language: String) -> [Mention] {
        let tokens = split(text)
        let lexicon = vocabulary(of: language)
        var out: [Mention] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token.isDigits {
                index = digits(tokens, at: index, language: language, lexicon: lexicon, into: &out)
            } else if let next = words(tokens, at: index, lexicon: lexicon, into: &out) {
                index = next
            } else {
                index += 1
            }
        }
        return out
    }

    private static func split(_ text: String) -> [Token] {
        var out: [Token] = []
        let characters = Array(text)
        var index = 0
        var spaced = true
        func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        while index < characters.count {
            let c = characters[index]
            if isDigit(c) {
                var run = String(c)
                index += 1
                while index < characters.count {
                    let d = characters[index]
                    if isDigit(d) {
                        run.append(d); index += 1
                    } else if ".,:/\u{00A0}\u{202F}".contains(d), index + 1 < characters.count, isDigit(characters[index + 1]) {
                        run.append(d); index += 1
                    } else {
                        break
                    }
                }
                out.append(Token(text: run, isDigits: true, joined: !spaced))
                spaced = false
            } else if c.isLetter {
                var run = String(c)
                index += 1
                while index < characters.count, characters[index].isLetter { run.append(characters[index]); index += 1 }
                // "R$" and "US$" are not the dollar sign on its own.
                if index < characters.count, characters[index] == "$", ["r", "us", "a", "c", "nz", "hk"].contains(run.lowercased()) {
                    out.append(Token(text: run.uppercased() + "$", joined: !spaced))
                    index += 1
                } else {
                    out.append(Token(text: run.lowercased(), joined: !spaced))
                }
                spaced = false
            } else {
                if "£€$%".contains(c) {
                    out.append(Token(text: String(c), joined: !spaced))
                    spaced = false
                } else if ".,;?!()\"".contains(c) {
                    out.append(Token(text: String(c), joined: !spaced, isBreak: true))
                    spaced = false
                } else {
                    spaced = true
                }
                index += 1
            }
        }
        return out
    }

    // MARK: Digits

    private static func digits(_ tokens: [Token], at start: Int, language: String, lexicon: Lexicon,
                               into out: inout [Mention]) -> Int {
        var raw = tokens[start].text
        var next = start + 1
        let comma = ["pt", "es", "fr"].contains(language)
        // "4 200" is one number where a space marks the thousands.
        if comma, raw.count <= 3, raw.allSatisfy(\.isNumber) {
            while next < tokens.count, tokens[next].isDigits, tokens[next].text.prefix(while: \.isNumber).count == 3 {
                raw += "\u{00A0}" + tokens[next].text
                next += 1
            }
        }
        var mention = parse(raw, commaDecimal: comma)
        if next < tokens.count, tokens[next].joined, !tokens[next].isDigits, !tokens[next].isBreak {
            let suffix = tokens[next].text
            if suffix == "k", let value = mention.value {
                mention.value = value * 1000
                mention.grouped = true
                next += 1
            } else if ["m", "bn", "b"].contains(suffix) {
                // Millions or metres: not known.
                mention = Mention(value: nil, literal: raw + suffix)
                next += 1
            } else if ["st", "nd", "rd", "th", "º", "ª"].contains(suffix) {
                mention.ordinal = true
                next += 1
            }
        }
        var largest = 0
        while next < tokens.count, let value = mention.value, let factor = scale(tokens[next].text, lexicon) {
            mention.value = value * Decimal(factor)
            mention.grouped = true
            largest = max(largest, factor)
            next += 1
        }
        // "4 mil e duzentos" is one number.
        if largest >= 1000, let value = mention.value, let rest = tail(tokens, at: next, below: largest, lexicon: lexicon) {
            if rest.value >= 100 {
                mention.value = value + Decimal(rest.value)
            } else {
                mention = Mention(value: nil, literal: raw + " and more")
            }
            next = rest.end
        }
        if followedByHalf(tokens, at: next, lexicon) { mention = Mention(value: nil, literal: raw + " and a half") }
        next = unit(tokens, from: start, to: next, mention: &mention, lexicon: lexicon)
        out.append(mention)
        return next
    }

    /// The rest of a number after its thousands or millions, with or without "and"; nil when none follows,
    /// or when what follows has a scale as large of its own.
    private static func tail(_ tokens: [Token], at index: Int, below ceiling: Int, lexicon: Lexicon) -> (value: Int, end: Int)? {
        var at = index
        if at < tokens.count, lexicon.connectors.contains(tokens[at].text) { at += 1 }
        guard at < tokens.count else { return nil }
        let value: Int, end: Int
        if tokens[at].isDigits {
            guard tokens[at].text.count <= 3, let digits = Int(tokens[at].text) else { return nil }
            value = digits
            end = at + 1
        } else {
            guard lexicon.words[tokens[at].text] != nil, let found = number(tokens, at: at, lexicon: lexicon) else { return nil }
            value = found.0
            end = found.1
        }
        if end < tokens.count, let factor = scale(tokens[end].text, lexicon), factor >= 1000 { return nil }
        return value < ceiling ? (value, end) : nil
    }

    private static func scale(_ word: String, _ lexicon: Lexicon) -> Int? {
        switch lexicon.words[word] {
        case .scale(let factor): return factor
        case .hundred: return 100
        default: return nil
        }
    }

    private static func parse(_ raw: String, commaDecimal: Bool) -> Mention {
        let unsure = Mention(value: nil, literal: raw)
        if raw.contains(":") || raw.contains("/") { return unsure }
        let decimalMark: Character = commaDecimal ? "," : "."
        let thousands: Set<Character> = commaDecimal ? [".", "\u{00A0}", "\u{202F}"] : [","]
        let parts = raw.split(separator: decimalMark, omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return unsure }
        let groups = parts[0].split(omittingEmptySubsequences: false) { thousands.contains($0) }
        if groups.count > 1 {
            guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return unsure }
        }
        var plain = groups.joined(separator: "")
        if parts.count == 2 {
            // "1.200" in English, "1,200" in Portuguese: twelve hundred or one point two.
            if parts[1].count == 3, groups.count == 1 { return unsure }
            plain += "." + parts[1]
        }
        guard plain.allSatisfy({ $0.isNumber || $0 == "." }), let value = Decimal(string: plain) else { return unsure }
        return Mention(value: value, grouped: groups.count > 1)
    }

    // MARK: Words

    /// Reads a number said in words from `start`; nil when there is none there.
    private static func words(_ tokens: [Token], at start: Int, lexicon: Lexicon, into out: inout [Mention]) -> Int? {
        let first = tokens[start].text
        if let day = lexicon.ordinals[first] {
            var mention = Mention(value: Decimal(day), ordinal: true)
            let next = unit(tokens, from: start, to: start + 1, mention: &mention, lexicon: lexicon)
            out.append(mention)
            return next
        }
        // "twenty first"
        if case .tens(let tens)? = lexicon.words[first], start + 1 < tokens.count,
           let ones = lexicon.ordinals[tokens[start + 1].text], ones < 10 {
            out.append(Mention(value: Decimal(tens + ones), ordinal: true))
            return start + 2
        }
        let startsWithArticle = lexicon.articles.contains(first) && isScale(tokens, start + 1, lexicon)
        guard lexicon.words[first] != nil || startsWithArticle else { return nil }
        guard let found = number(tokens, at: start, lexicon: lexicon) else {
            // A scale with no number ("a few hundred", "the last hundred and twenty"): nothing, and what
            // follows it is part of the same unknown amount.
            var next = start + 1
            if next < tokens.count, lexicon.connectors.contains(tokens[next].text) { next += 1 }
            var end = start + 1
            while next < tokens.count, lexicon.words[tokens[next].text] != nil {
                next += 1
                end = next
            }
            return end
        }
        let value = found.0
        var next = found.1
        var sure = true
        // Another number straight after ("twelve fifty", "twenty twenty six"): it could be read two ways.
        while next < tokens.count, lexicon.words[tokens[next].text] != nil {
            sure = false
            next += 1
        }
        let before = tokens[..<start].suffix(2).map(\.text)
        if before.last.map({ lexicon.halves.contains($0) }) == true
            || (before.count == 2 && lexicon.halves.contains(before[0]) && lexicon.articles.contains(before[1])) { sure = false }
        if followedByHalf(tokens, at: next, lexicon) { sure = false }
        if next < tokens.count, lexicon.points.contains(tokens[next].text), next + 1 < tokens.count,
           lexicon.words[tokens[next + 1].text] != nil {
            sure = false
            next += 2
        }
        if next - start == 1, lexicon.loneSkipped.contains(first) { sure = false }
        guard sure else { return next }
        var mention = Mention(value: Decimal(value), grouped: value >= 1000)
        next = unit(tokens, from: start, to: next, mention: &mention, lexicon: lexicon)
        out.append(mention)
        return next
    }

    private static func isScale(_ tokens: [Token], _ index: Int, _ lexicon: Lexicon) -> Bool {
        guard index < tokens.count else { return false }
        switch lexicon.words[tokens[index].text] {
        case .hundred?, .scale?: return true
        default: return false
        }
    }

    private static func followedByHalf(_ tokens: [Token], at index: Int, _ lexicon: Lexicon) -> Bool {
        guard index < tokens.count, lexicon.connectors.contains(tokens[index].text) else { return false }
        return tokens[(index + 1)...].prefix(2).contains { lexicon.halves.contains($0.text) }
    }

    private static func below100(_ tokens: [Token], _ index: Int, _ lexicon: Lexicon) -> (Int, Int)? {
        guard index < tokens.count else { return nil }
        switch lexicon.words[tokens[index].text] {
        case .unit(let v)?, .teen(let v)?:
            return (v, index + 1)
        case .tens(let v)?:
            var next = index + 1
            // Portuguese and Spanish join with "e" or "y"; English does not.
            if !lexicon.connectors.isEmpty, !lexicon.connectors.contains("and") {
                guard next < tokens.count, lexicon.connectors.contains(tokens[next].text) else { return (v, next) }
                next += 1
            }
            if next < tokens.count, case .unit(let ones)? = lexicon.words[tokens[next].text] { return (v + ones, next + 1) }
            return (v, index + 1)
        default:
            return nil
        }
    }

    private static func below1000(_ tokens: [Token], _ index: Int, _ lexicon: Lexicon) -> (Int, Int)? {
        guard index < tokens.count else { return nil }
        func rest(after next: Int) -> (Int, Int)? {
            if next < tokens.count, lexicon.connectors.contains(tokens[next].text), let found = below100(tokens, next + 1, lexicon) {
                return found
            }
            return below100(tokens, next, lexicon)
        }
        if case .hundreds(let v)? = lexicon.words[tokens[index].text] {
            if let more = rest(after: index + 1) { return (v + more.0, more.1) }
            return (v, index + 1)
        }
        var base = below100(tokens, index, lexicon)
        if base == nil, lexicon.articles.contains(tokens[index].text), isScale(tokens, index + 1, lexicon) { base = (1, index + 1) }
        guard let whole = base else { return nil }
        let count = whole.0, next = whole.1
        guard next < tokens.count, case .hundred? = lexicon.words[tokens[next].text] else { return (count, next) }
        if let more = rest(after: next + 1) { return (count * 100 + more.0, more.1) }
        return (count * 100, next + 1)
    }

    private static func number(_ tokens: [Token], at start: Int, lexicon: Lexicon) -> (Int, Int)? {
        var total = 0
        var index = start
        var found = false
        var ceiling = Int.max
        while true {
            var at = index
            if found, at < tokens.count, lexicon.connectors.contains(tokens[at].text) { at += 1 }
            if at < tokens.count, lexicon.bareScales.contains(tokens[at].text), case .scale(let factor)? = lexicon.words[tokens[at].text],
               factor < ceiling {
                total += factor
                ceiling = factor
                index = at + 1
                found = true
                continue
            }
            guard let read = below1000(tokens, at, lexicon) else { break }
            let group = read.0, end = read.1
            if end < tokens.count, case .scale(let factor)? = lexicon.words[tokens[end].text], factor < ceiling {
                total += group * factor
                ceiling = factor
                index = end + 1
                found = true
                continue
            }
            total += group
            index = end
            found = true
            break
        }
        return found ? (total, index) : nil
    }

    // MARK: What the number is of

    /// Reads a currency or a percent sign beside the number; returns where reading goes on.
    private static func unit(_ tokens: [Token], from start: Int, to end: Int, mention: inout Mention, lexicon: Lexicon) -> Int {
        if start > 0, isSign(tokens[start - 1].text) { mention.currency = tokens[start - 1].text }
        guard end < tokens.count else { return end }
        // A sign before the next number belongs to that one.
        if isSign(tokens[end].text), end + 1 < tokens.count, tokens[end + 1].isDigits { return end }
        let word = tokens[end].text
        let after = end + 1 < tokens.count ? tokens[end + 1].text : ""
        switch word {
        case "%", "percent":
            mention.percent = true
            return end + 1
        case "per" where after == "cent", "por" where after == "cento" || after == "ciento":
            mention.percent = true
            return end + 2
        case "£", "€", "$":
            mention.currency = word
            return end + 1
        case "pound", "pounds", "quid", "libra", "libras":
            mention.currency = "£"
        case "euro", "euros":
            mention.currency = "€"
        case "dollar", "dollars", "dólar", "dólares":
            mention.currency = "$"
        case "reais":
            mention.currency = "R$"
        default:
            guard isSign(word) else { return end }
            mention.currency = word
            return end + 1
        }
        return small(tokens, at: end + 1, mention: &mention, lexicon: lexicon)
    }

    private static func isSign(_ text: String) -> Bool {
        ["£", "€"].contains(text) || text.hasSuffix("$")
    }

    /// The pence or cents said after the unit: "five pounds fifty". Read when it can be nothing else, and
    /// otherwise the whole amount is left unsure.
    private static func small(_ tokens: [Token], at index: Int, mention: inout Mention, lexicon: Lexicon) -> Int {
        guard let value = mention.value, index < tokens.count else { return index }
        var at = index
        let joinedByAnd = lexicon.connectors.contains(tokens[at].text)
        if joinedByAnd { at += 1 }
        guard at < tokens.count else { return index }
        let part: Int, end: Int
        if tokens[at].isDigits {
            guard tokens[at].text.count <= 2, let digits = Int(tokens[at].text) else { return index }
            part = digits
            end = at + 1
        } else {
            guard let found = below100(tokens, at, lexicon) else { return index }
            part = found.0
            end = found.1
        }
        let after = end < tokens.count ? tokens[end].text : ""
        let named = ["pence", "p", "cents", "cent", "cêntimos", "centimos", "céntimos", "centavos"].contains(after)
        let ends = end >= tokens.count || tokens[end].isBreak || ["each", "cada"].contains(after)
        let amount = value + Decimal(part) / 100
        if named {
            mention.value = amount
            return end + 1
        }
        guard part >= 10 else { return index }
        if ends, !joinedByAnd {
            mention.value = amount
            return end
        }
        // "five pounds and twenty chairs" is two numbers; "five pounds and twenty." could be either.
        if joinedByAnd, !ends { return index }
        mention = Mention(value: nil, literal: "\(value) and \(part)")
        return end
    }

    // MARK: The words of each language

    private static func vocabulary(of language: String) -> Lexicon {
        var out = Lexicon()
        func add(_ list: String, _ make: (Int) -> Word, from first: Int, step: Int = 1) {
            for (offset, names) in list.split(separator: " ").enumerated() {
                for name in names.split(separator: "|") { out.words[String(name)] = make(first + offset * step) }
            }
        }
        switch language {
        case "en":
            add("one two three four five six seven eight nine", Word.unit, from: 1)
            add("ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen", Word.teen, from: 10)
            add("twenty thirty forty fifty sixty seventy eighty ninety", Word.tens, from: 20, step: 10)
            out.words["hundred"] = .hundred
            out.words["thousand"] = .scale(1000)
            out.words["grand"] = .scale(1000)
            out.words["million"] = .scale(1_000_000)
            out.words["billion"] = .scale(1_000_000_000)
            let ordinals = "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth twentieth"
            for (offset, name) in ordinals.split(separator: " ").enumerated() { out.ordinals[String(name)] = offset + 1 }
            out.ordinals["thirtieth"] = 30
            out.connectors = ["and"]
            out.halves = ["half", "quarter"]
            out.articles = ["a", "an"]
            out.loneSkipped = ["one", "grand"]
            out.points = ["point"]
        case "pt":
            add("um|uma dois|duas três quatro cinco seis sete oito nove", Word.unit, from: 1)
            add("dez onze doze treze catorze|quatorze quinze dezasseis|dezesseis dezassete|dezessete dezoito dezanove|dezenove", Word.teen, from: 10)
            add("vinte trinta quarenta cinquenta sessenta setenta oitenta noventa", Word.tens, from: 20, step: 10)
            add("cem|cento duzentos|duzentas trezentos|trezentas quatrocentos|quatrocentas quinhentos|quinhentas seiscentos|seiscentas setecentos|setecentas oitocentos|oitocentas novecentos|novecentas", Word.hundreds, from: 100, step: 100)
            out.words["mil"] = .scale(1000)
            out.words["milhão"] = .scale(1_000_000)
            out.words["milhões"] = .scale(1_000_000)
            out.ordinals = ["primeiro": 1]
            out.connectors = ["e"]
            out.halves = ["meio", "meia", "quarto"]
            out.articles = ["um", "uma"]
            out.bareScales = ["mil"]
            out.loneSkipped = ["um", "uma"]
            out.points = ["vírgula", "virgula"]
        case "es":
            add("un|uno|una dos tres cuatro cinco seis siete ocho nueve", Word.unit, from: 1)
            add("diez once doce trece catorce quince dieciséis diecisiete dieciocho diecinueve", Word.teen, from: 10)
            add("veintiuno|veintiún|veintiuna veintidós veintitrés veinticuatro veinticinco veintiséis veintisiete veintiocho veintinueve", Word.teen, from: 21)
            add("veinte treinta cuarenta cincuenta sesenta setenta ochenta noventa", Word.tens, from: 20, step: 10)
            add("cien|ciento doscientos|doscientas trescientos|trescientas cuatrocientos|cuatrocientas quinientos|quinientas seiscientos|seiscientas setecientos|setecientas ochocientos|ochocientas novecientos|novecientas", Word.hundreds, from: 100, step: 100)
            out.words["mil"] = .scale(1000)
            out.words["millón"] = .scale(1_000_000)
            out.words["millones"] = .scale(1_000_000)
            out.ordinals = ["primero": 1]
            out.connectors = ["y"]
            out.halves = ["medio", "media", "cuarto"]
            out.articles = ["un", "una"]
            out.bareScales = ["mil"]
            out.loneSkipped = ["un", "uno", "una"]
            out.points = ["coma"]
        default:
            break
        }
        return out
    }
}
