import Foundation

/// A debrief made fit for the ear. Plain code with no sound in it: what is said, in what order and in which
/// language. No model reads or rewrites anything, and numbers, money, times and dates are left as written
/// for the voice to say in its own language.

/// One thing said in one go: what Back and On move by, and what the screen marks.
struct ListenItem: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case heading, line, task, reply, notice }
    var kind: Kind
    var text: String
    /// The locale the voice is asked for, such as "pt-PT".
    var language: String
}

/// What one listening is made from.
struct ListenContent: Equatable, Sendable {
    var heading: String
    /// All that may go on the lock screen: never the debrief. A note's title may be taken from its words, so it goes there only when the person allows it.
    var lockTitle: String
    var items: [ListenItem]
    /// The suggested reply, read only when it is asked for.
    var reply: [ListenItem] = []
    /// Said on the screen, not aloud.
    var footnotes: [String] = []
}

/// The words said around a note's own, by language. A language not listed has its tasks read as they are,
/// and the ones ticked off are left out, since there is no word of ours to say they are done.
struct ListenWords: Equatable, Sendable {
    var toDo: String
    var done: String
    /// "for you", for a task of the person's own.
    var mine: String
    var suggested: String
    var yesterday: String
    var oneNote: String
    /// "%d" is a number.
    var notes: String
    var oneLeftOut: String
    var leftOut: String
    var sample: String

    static func of(_ localeId: String) -> ListenWords? {
        switch TranslationTarget.id(ofLocale: localeId) {
        case "en": return english
        case "pt":
            return ListenWords(toDo: "Por fazer", done: "Feito", mine: "para si", suggested: "Uma sugestão de resposta.",
                               yesterday: "Ontem", oneNote: "1 nota.", notes: "%d notas.",
                               oneLeftOut: "1 nota não é lida.", leftOut: "%d notas não são lidas.",
                               sample: "É assim que soa um debrief.")
        case "es":
            return ListenWords(toDo: "Pendiente", done: "Hecho", mine: "para ti", suggested: "Una respuesta sugerida.",
                               yesterday: "Ayer", oneNote: "1 nota.", notes: "%d notas.",
                               oneLeftOut: "1 nota no se lee.", leftOut: "%d notas no se leen.",
                               sample: "Así suena un debrief.")
        case "fr":
            return ListenWords(toDo: "À faire", done: "Fait", mine: "pour vous", suggested: "Une réponse proposée.",
                               yesterday: "Hier", oneNote: "1 note.", notes: "%d notes.",
                               oneLeftOut: "1 note n’est pas lue.", leftOut: "%d notes ne sont pas lues.",
                               sample: "Voici comment sonne un debrief.")
        case "de":
            return ListenWords(toDo: "Noch zu tun", done: "Erledigt", mine: "für dich", suggested: "Ein Antwortvorschlag.",
                               yesterday: "Gestern", oneNote: "1 Notiz.", notes: "%d Notizen.",
                               oneLeftOut: "1 Notiz wird nicht vorgelesen.", leftOut: "%d Notizen werden nicht vorgelesen.",
                               sample: "So klingt ein Debrief.")
        case "it":
            return ListenWords(toDo: "Da fare", done: "Fatto", mine: "per te", suggested: "Una risposta suggerita.",
                               yesterday: "Ieri", oneNote: "1 nota.", notes: "%d note.",
                               oneLeftOut: "1 nota non viene letta.", leftOut: "%d note non vengono lette.",
                               sample: "Ecco come suona un debrief.")
        case "nl":
            return ListenWords(toDo: "Nog te doen", done: "Gedaan", mine: "voor jou", suggested: "Een voorgesteld antwoord.",
                               yesterday: "Gisteren", oneNote: "1 notitie.", notes: "%d notities.",
                               oneLeftOut: "1 notitie wordt niet voorgelezen.", leftOut: "%d notities worden niet voorgelezen.",
                               sample: "Zo klinkt een debrief.")
        default: return nil
        }
    }

    static let english = ListenWords(toDo: "Still to do", done: "Done", mine: "for you", suggested: "A suggested reply.",
                                     yesterday: "Yesterday", oneNote: "1 note.", notes: "%d notes.",
                                     oneLeftOut: "1 note is not read out.", leftOut: "%d notes are not read out.",
                                     sample: "This is how a debrief sounds.")

    func count(_ number: Int) -> String {
        number == 1 ? oneNote : notes.replacingOccurrences(of: "%d", with: String(number))
    }

    func left(_ number: Int) -> String {
        number == 1 ? oneLeftOut : leftOut.replacingOccurrences(of: "%d", with: String(number))
    }
}

enum ListenText {
    /// Markdown's marks taken out, so that no voice says "asterisk". The words and figures are not touched.
    static func clean(_ text: String) -> String {
        var out = text
        for (pattern, template) in [(#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),
                                    (#"^\s*(?:#{1,6}\s+|>\s*|[-+•*]\s+)"#, ""),
                                    (#"\*+|`+|~~|__"#, ""),
                                    (#"(?<![\p{L}\p{N}])_|_(?![\p{L}\p{N}])"#, "")] {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Ending in a stop, so that the voice ends it as a sentence.
    static func sentence(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".?!…:。？！".contains(last) ? text : text + "."
    }

    /// A task or a line with its "[x]" box and "[Maria]" owner read off it.
    static func parts(_ text: String) -> (ticked: Bool, owner: String?, rest: String) {
        var rest = text
        var ticked = false
        if let box = rest.range(of: #"^\[[ xX]?\]\s*"#, options: .regularExpression) {
            ticked = rest[box].lowercased().contains("x")
            rest = String(rest[box.upperBound...])
        }
        var owner: String?
        if let found = rest.range(of: #"^\[[^\]]*\](?!\()\s*"#, options: .regularExpression) {
            let name = rest[found].trimmingCharacters(in: .whitespaces).dropFirst().dropLast()
                .trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { owner = name }
            rest = String(rest[found.upperBound...])
        }
        return (ticked, owner, clean(rest))
    }

    private static let mine: Set<String> = ["me", "i", "eu", "yo", "moi", "ich", "io", "ik"]

    /// A line that is not a task: its owner said first.
    static func line(_ text: String, words: ListenWords?) -> String {
        let (_, owner, rest) = parts(text)
        guard !rest.isEmpty else { return "" }
        guard let owner else { return sentence(rest) }
        var name = clean(owner)
        if mine.contains(name.lowercased()) {
            guard let words else { return sentence(rest) }
            name = words.mine.prefix(1).uppercased() + String(words.mine.dropFirst())
        }
        return sentence("\(name): \(rest)")
    }

    /// A task with whether it is done. Nil when it is done and there is no word to say so.
    static func task(_ text: String, ticked: Bool, words: ListenWords?) -> String? {
        let (boxed, owner, rest) = parts(text)
        guard !rest.isEmpty else { return nil }
        let done = ticked || boxed
        guard let words else { return done ? nil : line(text, words: nil) }
        var lead = done ? words.done : words.toDo
        if let owner {
            let name = clean(owner)
            lead += ", " + (mine.contains(name.lowercased()) ? words.mine : name)
        }
        return sentence("\(lead): \(rest)")
    }
}

enum ListenScript {
    private struct Entry {
        var text: String
        var isHeading: Bool
        var isTask: Bool
        var original: String
        var check: Bool
    }

    private struct Part {
        var heading: Entry?
        /// The debrief's own heading, in lower case.
        var section: String
        var entries: [Entry] = []
    }

    /// The debrief as written, in the note's language. The suggested reply is not in it (`reply`).
    static func debrief(_ markdown: String, localeId: String, ticked: Set<String> = []) -> [ListenItem] {
        let table = TranslationWords.of(TranslationTarget.id(ofLocale: localeId))
        var parts: [Part] = []
        var section = ""
        for block in DebriefMarkdown.blocks(DebriefPrompt.withoutSuggestedReply(markdown)) {
            switch block {
            case .heading(let raw):
                let name = ListenText.clean(raw)
                section = name.lowercased()
                // The model writes its headings in English whatever the note's language.
                let said = table?.headings[section] ?? name
                parts.append(Part(heading: Entry(text: said, isHeading: true, isTask: false, original: name, check: false),
                                  section: section))
            case .bullet(let text), .paragraph(let text):
                if parts.isEmpty { parts.append(Part(section: "")) }
                var isBullet = false
                if case .bullet = block { isBullet = true }
                let isTask = isBullet && DebriefMarkdown.isActionsHeading(section) && !DebriefMarkdown.isNoActions(text)
                parts[parts.count - 1].entries.append(Entry(text: text, isHeading: false, isTask: isTask,
                                                            original: text, check: false))
            }
        }
        return items(parts, localeId: localeId, ticked: ticked)
    }

    /// The translation as shown, in its language. Ticks are kept under the original's words.
    static func translated(_ lines: [TranslatedLine], localeId: String, ticked: Set<String> = []) -> [ListenItem] {
        var parts: [Part] = []
        for line in lines {
            if line.kind == .heading {
                parts.append(Part(heading: Entry(text: line.text, isHeading: true, isTask: false,
                                                 original: line.original, check: false), section: line.section))
                continue
            }
            if parts.isEmpty { parts.append(Part(section: "")) }
            let isTask = line.kind == .bullet && DebriefMarkdown.isActionsHeading(line.section)
                && !DebriefMarkdown.isNoActions(line.original)
            parts[parts.count - 1].entries.append(Entry(text: line.text, isHeading: false, isTask: isTask,
                                                        original: line.original, check: line.check))
        }
        return items(parts, localeId: localeId, ticked: ticked)
    }

    private static func items(_ parts: [Part], localeId: String, ticked: Set<String>) -> [ListenItem] {
        let words = ListenWords.of(localeId)
        let table = TranslationWords.of(TranslationTarget.id(ofLocale: localeId))
        // As on the note's page, the one sentence comes first.
        let first = parts.filter { $0.section.hasSuffix("in one sentence") }
        let ordered = first + parts.filter { !$0.section.hasSuffix("in one sentence") }
        var out: [ListenItem] = []
        var headings: Set<String> = []
        for part in ordered {
            var said: [ListenItem] = []
            for entry in part.entries {
                var text: String?
                if entry.isTask {
                    let original = ListenText.parts(entry.original)
                    let done = ticked.contains(entry.original) || original.ticked
                    text = ListenText.task(entry.text, ticked: done, words: words)
                } else {
                    text = ListenText.line(entry.text, words: words)
                }
                guard var spoken = text, !spoken.isEmpty else { continue }
                if entry.check, let table { spoken += " " + ListenText.sentence(table.check) }
                said.append(ListenItem(kind: entry.isTask ? .task : .line, text: spoken, language: localeId))
            }
            guard !said.isEmpty else { continue }
            if let heading = part.heading {
                let name = ListenText.clean(heading.text)
                if !name.isEmpty, headings.insert(name.lowercased()).inserted {
                    out.append(ListenItem(kind: .heading, text: ListenText.sentence(name), language: localeId))
                }
            }
            out += said
        }
        return out
    }

    /// The suggested reply, announced as a suggestion. It is in the note's language; the announcement is in
    /// the language on screen. Empty when the debrief has none.
    static func reply(_ debrief: String, noteLocaleId: String, shownLocaleId: String) -> [ListenItem] {
        guard let reply = DebriefPrompt.suggestedReply(in: debrief) else { return [] }
        let text = reply.components(separatedBy: .newlines).map(ListenText.clean).filter { !$0.isEmpty }
            .map(ListenText.sentence).joined(separator: " ")
        guard !text.isEmpty else { return [] }
        let words = ListenWords.of(shownLocaleId)
        return [ListenItem(kind: .notice, text: (words ?? .english).suggested, language: words == nil ? "en-GB" : shownLocaleId),
                ListenItem(kind: .reply, text: text, language: noteLocaleId)]
    }
}

/// The round-up of one day's notes, from what the app already has: no model, and nothing sent.
struct ListenRoundUp: Equatable, Sendable {
    var day: Date
    var items: [ListenItem]
    var read: Int
    var leftOut: Int

    /// About three minutes at the usual speed.
    static let budget = 450

    /// The last day before today that has a finished note: yesterday, when there are notes from it.
    static func day(_ notes: [Note], now: Date, calendar: Calendar, projectId: String? = nil) -> Date? {
        let today = calendar.startOfDay(for: now)
        return notes.filter { !$0.processing && $0.createdAt < today
            && (projectId == nil || $0.projectIds?.contains(projectId ?? "") == true) }
            .map(\.createdAt).max()
            .map { calendar.startOfDay(for: $0) }
    }

    static func isYesterday(_ day: Date, now: Date, calendar: Calendar) -> Bool {
        calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day == 1
    }

    /// "Yesterday", or the day's name and date, in the language given.
    static func dayName(_ day: Date, now: Date, calendar: Calendar, localeId: String) -> String {
        let words = ListenWords.of(localeId)
        if isYesterday(day, now: now, calendar: calendar) { return (words ?? .english).yesterday }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: words == nil ? "en_GB" : localeId)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter.string(from: day)
    }

    /// Roughly how long a text takes: its words, or for a script without spaces a share of its letters.
    static func cost(_ text: String) -> Int {
        max(text.split(whereSeparator: { $0.isWhitespace }).count, text.count / 8)
    }

    /// Notes meant for a person, held for one or kept as transcript only are never in it: it may be heard by
    /// others. Voice notes from others are in it only when asked for, as on Your week.
    static func make(_ notes: [Note], now: Date, calendar: Calendar, includeOthers: Bool, projectId: String? = nil,
                     title: (Note) -> String, ticked: (String) -> Set<String>,
                     budget: Int = ListenRoundUp.budget) -> ListenRoundUp? {
        guard let day = Self.day(notes, now: now, calendar: calendar, projectId: projectId) else { return nil }
        let ofDay = notes.filter { note in
            !note.processing && calendar.startOfDay(for: note.createdAt) == day
                && (projectId == nil || note.projectIds?.contains(projectId ?? "") == true)
        }
        .sorted { $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt }

        var body: [ListenItem] = []
        var tasks: [ListenItem] = []
        var read: [Note] = []
        var spent = 0
        var full = false
        for note in ofDay {
            guard !full, WeekRules.leftOut(note) == nil, includeOthers || !note.isReceived,
                  note.run.transcript?.isEmpty == false || note.run.debrief != nil else { continue }
            let language = note.run.localeId
            var said: [String] = []
            let name = ListenText.clean(title(note))
            if let sentence = note.run.debrief.flatMap({ Note.oneSentence(in: $0) }) {
                // A title made from the sentence would say it twice.
                if NoteTitle.tidied(note.customTitle) != nil || name != ListenText.clean(NoteTitle.fromSentence(sentence)) {
                    said.append(ListenText.sentence(name))
                }
                said.append(ListenText.sentence(ListenText.clean(sentence)))
            } else {
                said.append(ListenText.sentence(name))
            }
            let words = ListenWords.of(language)
            let open = OpenTask.of([note], ticked: ticked).compactMap { task in
                ListenText.task(task.text, ticked: false, words: words)
            }
            let size = (said + open).reduce(0) { $0 + cost($1) }
            // The first is read however long it is.
            if !read.isEmpty, spent + size > budget {
                full = true
                continue
            }
            spent += size
            read.append(note)
            body += said.map { ListenItem(kind: .line, text: $0, language: language) }
            tasks += open.map { ListenItem(kind: .task, text: $0, language: language) }
        }

        // What is said around the notes is in the language most of them are in.
        let counted = Dictionary(grouping: read, by: { $0.run.localeId })
        let most = counted.keys.sorted().max { (counted[$0]?.count ?? 0) < (counted[$1]?.count ?? 0) } ?? "en-GB"
        let language = ListenWords.of(most) == nil ? "en-GB" : most
        let words = ListenWords.of(language) ?? .english
        let name = dayName(day, now: now, calendar: calendar, localeId: language)
        var opening = ListenText.sentence(name)
        if !read.isEmpty { opening += " " + words.count(read.count) }
        var items = [ListenItem(kind: .heading, text: opening, language: language)] + body
        if !tasks.isEmpty {
            items.append(ListenItem(kind: .heading, text: ListenText.sentence(words.toDo), language: language))
            items += tasks
        }
        let leftOut = ofDay.count - read.count
        if leftOut > 0 { items.append(ListenItem(kind: .notice, text: words.left(leftOut), language: language)) }
        return ListenRoundUp(day: day, items: items, read: read.count, leftOut: leftOut)
    }
}

/// How fast it is read, in a few steps.
enum ListenSpeed: String, CaseIterable, Sendable {
    case slow, normal, quick, quicker

    static let key = "vd.listen.speed"

    var name: String {
        switch self {
        case .slow: return "Slow"
        case .normal: return "Normal"
        case .quick: return "Quick"
        case .quicker: return "Quicker"
        }
    }

    /// The system's rate, from 0 to 1; 0.5 is its usual one.
    var rate: Float {
        switch self {
        case .slow: return 0.42
        case .normal: return 0.5
        case .quick: return 0.55
        case .quicker: return 0.6
        }
    }
}

/// A voice on this device, as much of it as the choice needs.
struct ListenVoiceInfo: Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let language: String
    /// Apple's quality: 1 default, 2 enhanced, 3 premium.
    let quality: Int
    var novelty = false
    var personal = false

    /// Apple's own names.
    var qualityName: String {
        switch quality {
        case 3: return "Premium"
        case 2: return "Enhanced"
        default: return "Default"
        }
    }
}

enum ListenVoices {
    static let titleKey = "vd.listen.titleOnLockScreen"

    /// The choice is kept for a language, not for a country.
    static func key(_ localeId: String) -> String { "vd.listen.voice." + TranslationTarget.id(ofLocale: localeId) }

    /// The voices for a language, best first, novelty voices last. Personal Voice is never used.
    static func offered(_ all: [ListenVoiceInfo], for localeId: String) -> [ListenVoiceInfo] {
        let language = TranslationTarget.id(ofLocale: localeId)
        return all.filter { !$0.personal && TranslationTarget.id(ofLocale: $0.language) == language }
            .sorted { a, b in
                if a.novelty != b.novelty { return !a.novelty }
                if a.quality != b.quality { return a.quality > b.quality }
                if a.name != b.name { return a.name < b.name }
                return a.id < b.id
            }
    }

    /// The voice to ask for; nil is the system's own for the language. `gone` when the chosen one is not
    /// on this device any more.
    static func choose(_ chosen: String?, for localeId: String, from all: [ListenVoiceInfo]) -> (id: String?, gone: Bool) {
        guard let chosen, !chosen.isEmpty else { return (nil, false) }
        if offered(all, for: localeId).contains(where: { $0.id == chosen }) { return (chosen, false) }
        return (nil, true)
    }

    /// The languages the app has debriefs in, one locale for each; with none yet, the language spoken.
    static func languages(_ notes: [Note], readIn: String, spoken: String) -> [String] {
        var found: [String: String] = [:]
        for note in notes.sorted(by: { $0.createdAt > $1.createdAt }) where note.run.debrief != nil {
            let id = TranslationTarget.id(ofLocale: note.run.localeId)
            if found[id] == nil { found[id] = note.run.localeId }
        }
        if !readIn.isEmpty, found[readIn] == nil {
            found[readIn] = TranslationTarget.base.first { $0.id == readIn }?.localeId ?? readIn
        }
        if found.isEmpty {
            let id = spoken.isEmpty ? "en-GB" : spoken
            found[TranslationTarget.id(ofLocale: id)] = id
        }
        return found.keys.sorted().compactMap { found[$0] }
    }
}
