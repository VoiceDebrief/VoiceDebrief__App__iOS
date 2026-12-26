import Foundation

/// A debrief, transcript and infographic translated part by part, never as one string: what to hand the
/// translator, and what is made from its answers. The answers are kept by the text that was asked, so the
/// same words are translated once. Nothing here changes the note.

/// One line of a translation.
struct TranslatedLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case heading, bullet, paragraph }
    var kind: Kind
    /// The debrief's own heading this line stands under, in lower case; empty before the first.
    var section: String
    var text: String
    /// The line as it was written.
    var original: String
    /// The app could not be sure of its figures or names.
    var check: Bool
}

/// One line of a debrief cut into what is kept and what is translated.
struct DebriefPart: Equatable, Sendable {
    var kind: TranslatedLine.Kind
    var section: String
    var original: String
    /// Put before the translation: the owner of a task, or the decision word.
    var prefix = ""
    /// What the translator is asked; nil when the fixed table gives the whole line.
    var ask: String?
    /// The line from the fixed table.
    var fixed = ""
}

enum DebriefTranslation {
    /// The parts of a debrief for one target language.
    static func parts(_ markdown: String, to target: String) -> [DebriefPart] {
        let table = TranslationWords.of(target)
        var section = ""
        return DebriefMarkdown.blocks(markdown).map { block in
            switch block {
            case .heading(let raw):
                let text = DebriefMarkdown.clean(raw)
                section = text.lowercased()
                var part = DebriefPart(kind: .heading, section: section, original: text, ask: text)
                if let fixed = table?.headings[section] { part.ask = nil; part.fixed = fixed }
                return part
            case .bullet(let text):
                return line(.bullet, text, section: section, table: table)
            case .paragraph(let text):
                return line(.paragraph, text, section: section, table: table)
            }
        }
    }

    private static func line(_ kind: TranslatedLine.Kind, _ text: String, section: String, table: TranslationWords?) -> DebriefPart {
        var part = DebriefPart(kind: kind, section: section, original: text, ask: text)
        if let table, DebriefMarkdown.isNoActions(text) {
            let lower = text.lowercased()
            part.ask = nil
            part.fixed = lower.hasPrefix("nothing") || lower.hasPrefix("nada") ? table.nothingAsked : table.noneMentioned
            return part
        }
        var rest = text
        // "[me]" and "[Maria]": the owner is not translated, so a name cannot change.
        if let found = rest.range(of: #"^\[[^\]]*\]\s*"#, options: .regularExpression) {
            let owner = rest[found].trimmingCharacters(in: .whitespaces).dropFirst().dropLast()
            if let table, ["me", "eu"].contains(owner.lowercased()) {
                part.prefix = "[\(table.me)] "
            } else {
                part.prefix = "[\(owner)] "
            }
            rest = String(rest[found.upperBound...])
        }
        if let table, let decision = DebriefMarkdown.splitDecision(rest) {
            part.prefix += table.decision + " "
            rest = decision.rest
        }
        part.ask = rest.isEmpty ? nil : rest
        return part
    }

    static func lines(_ parts: [DebriefPart], answers: [String: String], from source: String, to target: String,
                      names: [String]) -> [TranslatedLine] {
        parts.map { part in
            var text = part.fixed
            var check = false
            if let ask = part.ask {
                let answer = answers[ask]
                text = answer ?? ask
                check = part.kind != .heading
                    && (answer == nil || !TranslationCheck.isSure(ask, text, from: source, to: target, names: names))
            }
            return TranslatedLine(kind: part.kind, section: part.section, text: part.prefix + text,
                                  original: part.original, check: check)
        }
    }

    /// The lines as the markdown a debrief is shared as, each doubtful one saying so on itself.
    static func markdown(_ lines: [TranslatedLine], to target: String) -> String {
        let check = (TranslationWords.of(target) ?? .english).check
        return lines.map { line in
            let text = line.check ? "\(line.text) (\(check))" : line.text
            switch line.kind {
            case .heading: return "\n## \(text)"
            case .bullet: return "- \(text)"
            case .paragraph: return text
            }
        }.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
}

/// A figure's decimal and thousands marks, written the way the other language writes them. Only the marks
/// change, and only where the figure can be read one way; otherwise it stays as it was and is not sure.
enum FigureMarks {
    /// Languages that write a space, not a point, between thousands.
    private static let spaced: Set<String> = ["fr", "pl", "ru", "uk", "cs", "sv", "nb", "fi"]

    static func written(_ value: String, from source: String, to target: String) -> (text: String, sure: Bool) {
        let first = TranslationCheck.base(source), second = TranslationCheck.base(target)
        let pattern = #"[0-9]+(?:[.,\x{00A0}\x{202F}][0-9]+)*"#
        guard first != second, let expression = try? NSRegularExpression(pattern: pattern) else { return (value, true) }
        var text = ""
        var from = value.startIndex
        var sure = true
        for found in expression.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
            guard let range = Range(found.range, in: value) else { continue }
            let run = String(value[range])
            if run.allSatisfy(\.isNumber) { continue }
            if let turned = turned(run, amount: TranslationCheck.isAmount(range, in: value), from: first, to: second) {
                text += value[from..<range.lowerBound]
                text += turned
                from = range.upperBound
            } else {
                sure = false
            }
        }
        text += value[from...]
        return (text, sure)
    }

    private static func comma(_ language: String) -> Bool? {
        if TranslationCheck.commaDecimal.contains(language) { return true }
        return TranslationCheck.pointDecimal.contains(language) ? false : nil
    }

    /// Nil when the run cannot be surely read as a number.
    private static func turned(_ run: String, amount: Bool, from source: String, to target: String) -> String? {
        guard let comesComma = comma(source), let goesComma = comma(target) else { return nil }
        if comesComma == goesComma { return run }
        let decimal = comesComma ? "," : #"\."#
        let thousands = comesComma ? #"[.\x{00A0}\x{202F}]"# : ","
        let isGrouped = whole(run, "[1-9][0-9]{0,2}(?:\(thousands)[0-9]{3})+(?:\(decimal)[0-9]+)?")
        // "1,200" in Portuguese and "1.200" in English could be either; "9.30" could be a time.
        let isDecimal = whole(run, "[0-9]+\(decimal)[0-9]+") && !whole(run, "[1-9][0-9]{0,2}\(decimal)[0-9]{3}")
            && (amount || comesComma || !whole(run, #"(?:[01]?[0-9]|2[0-3])\.[0-5][0-9]"#))
        guard isGrouped || isDecimal else { return nil }
        let newDecimal = goesComma ? "," : "."
        let newThousands = goesComma ? (spaced.contains(target) ? "\u{202F}" : ".") : ","
        return run.replacingOccurrences(of: thousands, with: "~", options: .regularExpression)
            .replacingOccurrences(of: decimal, with: newDecimal, options: .regularExpression)
            .replacingOccurrences(of: "~", with: newThousands)
    }

    private static func whole(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }
}

/// An infographic's words translated for a picture that leaves. Names, times and figures are the original's
/// (a figure's marks are written the target's way), so it still stands on the original words.
enum InfographicTranslation {
    static func texts(_ info: Infographic) -> [String] {
        var out = [info.headline, info.centre]
        out += info.numbers.map(\.label) + info.facts.map(\.text)
        if let ring = info.ring { out += [ring.label] }
        out += info.steps.flatMap { [$0.when, $0.what] }
        out += info.decisions.map(\.text) + info.questions.map(\.text)
        out += info.tasks.map(\.what) + info.ideas.map(\.text)
        return out.filter { !$0.isEmpty }
    }

    /// The translated infographic, with " *" on each item to check, and how many there are.
    static func made(_ info: Infographic, answers: [String: String], from source: String, to target: String,
                     names: [String]) -> (info: Infographic, checks: Int) {
        var checks = 0
        let table = TranslationWords.of(target)
        func turn(_ text: String) -> String {
            if text.isEmpty { return "" }
            if let answer = answers[text], TranslationCheck.isSure(text, answer, from: source, to: target, names: names) {
                return answer
            }
            checks += 1
            return (answers[text] ?? text) + " *"
        }
        func who(_ text: String) -> String {
            guard let table, ["me", "i", "eu", "yo"].contains(text.lowercased()) else { return text }
            return table.me
        }
        var out = info
        out.headline = turn(info.headline)
        out.centre = turn(info.centre)
        /// A figure with the target's marks; `doubt` is set when it cannot be surely read.
        func figure(_ value: String, _ doubt: inout Bool) -> String {
            let made = FigureMarks.written(value, from: source, to: target)
            if !made.sure { doubt = true }
            return made.text
        }
        /// The star goes on the label, or on the figure where there is no label. One to an item.
        func star(_ label: inout String, or value: inout String) {
            if label.hasSuffix(" *") { return }
            checks += 1
            if label.isEmpty { value += " *" } else { label += " *" }
        }
        for index in out.numbers.indices {
            // A copy, so that its label and its figure can both be changed at once.
            var number = out.numbers[index]
            number.label = turn(number.label)
            var doubt = false
            number.value = figure(number.value, &doubt)
            if doubt { star(&number.label, or: &number.value) }
            out.numbers[index] = number
        }
        if var ring = info.ring {
            ring.label = turn(ring.label)
            var doubt = false
            ring.part = figure(ring.part, &doubt)
            ring.whole = figure(ring.whole, &doubt)
            if doubt { star(&ring.label, or: &ring.whole) }
            out.ring = ring
        }
        for index in out.facts.indices { out.facts[index].text = turn(out.facts[index].text) }
        for index in out.steps.indices {
            out.steps[index].when = turn(out.steps[index].when)
            out.steps[index].what = turn(out.steps[index].what)
            out.steps[index].who = who(out.steps[index].who)
        }
        for index in out.decisions.indices { out.decisions[index].text = turn(out.decisions[index].text) }
        for index in out.questions.indices { out.questions[index].text = turn(out.questions[index].text) }
        for index in out.tasks.indices {
            out.tasks[index].what = turn(out.tasks[index].what)
            out.tasks[index].who = who(out.tasks[index].who)
        }
        for index in out.ideas.indices { out.ideas[index].text = turn(out.ideas[index].text) }
        return (out, checks)
    }

    /// The fixed words of the picture, with the line saying it was translated at its foot.
    static func labels(from source: String, to target: String, checks: Int) -> InfographicLabels {
        let table = TranslationWords.of(target) ?? .english
        var labels = table.labels
        labels.footnote = TranslationWords.attribution(from: source, to: target) + "."
        if checks > 0 { labels.footnote += " * \(table.check)." }
        return labels
    }
}

/// What a translator is asked for.
struct TranslationJob: Equatable, Sendable {
    /// The note's locale.
    var source: String
    /// The id of the language asked for.
    var target: String
    var texts: [String]

    static func unique(_ texts: [String]) -> [String] {
        var seen: Set<String> = []
        return texts.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// What the person switched on for one email or share, to be translated. It is built from what would leave
/// as written (`EmailRules.debrief`, so without the suggested reply), and only from what is switched on.
struct OutgoingPlan: Equatable, Sendable {
    var sourceLocale: String
    var target: String
    /// The original goes too, after the translation.
    var both = false
    var debrief: String? = nil
    var transcript: String? = nil
    var infographic: Infographic? = nil
    var subject: String? = nil
    var names: [String] = []

    private var source: String { TranslationTarget.id(ofLocale: sourceLocale) }

    private var paragraphs: [String] {
        transcript?.components(separatedBy: "\n\n").filter { !$0.isEmpty } ?? []
    }

    var job: TranslationJob {
        var texts = subject.map { [$0] } ?? []
        texts += debrief.map { DebriefTranslation.parts($0, to: target).compactMap(\.ask) } ?? []
        texts += infographic.map(InfographicTranslation.texts) ?? []
        texts += paragraphs
        return TranslationJob(source: sourceLocale, target: target, texts: TranslationJob.unique(texts))
    }

    func made(_ answers: [String: String]) -> Outgoing {
        var out = Outgoing()
        let attribution = TranslationWords.attribution(from: source, to: target)
        let table = TranslationWords.of(target) ?? .english
        let originalHeading = table.original.replacingOccurrences(
            of: "%@", with: TranslationWords.name(of: source, in: TranslationWords.of(target) == nil ? "en" : target))
        out.subject = subject.flatMap { answers[$0] }
        if let subject, let turned = out.subject {
            out.subjectCheck = !TranslationCheck.isSure(subject, turned, from: source, to: target, names: names)
        }
        if let debrief {
            let parts = DebriefTranslation.parts(debrief, to: target)
            out.lines = DebriefTranslation.lines(parts, answers: answers, from: source, to: target, names: names)
            if both {
                out.originalLines = parts.map {
                    TranslatedLine(kind: $0.kind, section: $0.section, text: $0.original, original: $0.original, check: false)
                }
            }
            out.debrief = attribution + "\n\n" + DebriefTranslation.markdown(out.lines, to: target)
            if both { out.debrief? += "\n\n## \(originalHeading)\n\n" + debrief }
        }
        if transcript != nil {
            out.transcriptLines = paragraphs.map { paragraph in
                let answer = answers[paragraph]
                let sure = answer.map { TranslationCheck.isSure(paragraph, $0, from: source, to: target, names: names) } ?? false
                return TranslatedLine(kind: .paragraph, section: "", text: answer ?? paragraph, original: paragraph, check: !sure)
            }
            let marked = out.transcriptLines.map { $0.check ? "\($0.text) (\(table.check))" : $0.text }
            out.transcript = attribution + "\n\n" + marked.joined(separator: "\n\n")
            if both {
                out.transcript? += "\n\n\(originalHeading)\n\n" + (transcript ?? "")
                out.originalLines += paragraphs.map {
                    TranslatedLine(kind: .paragraph, section: "", text: $0, original: $0, check: false)
                }
            }
        }
        if let infographic {
            let turned = InfographicTranslation.made(infographic, answers: answers, from: source, to: target, names: names)
            out.infographic = turned.info
            if both { out.originalInfographic = infographic }
            out.labels = InfographicTranslation.labels(from: source, to: target, checks: turned.checks)
        }
        return out
    }
}

/// The translated form of what goes.
struct Outgoing: Equatable, Sendable {
    var debrief: String? = nil
    var transcript: String? = nil
    var infographic: Infographic? = nil
    var labels = InfographicLabels.english
    var subject: String? = nil
    var subjectCheck = false
    var lines: [TranslatedLine] = []
    var transcriptLines: [TranslatedLine] = []
    /// What goes as written beside the translation, with "Original and translation".
    var originalLines: [TranslatedLine] = []
    var originalInfographic: Infographic? = nil
}
