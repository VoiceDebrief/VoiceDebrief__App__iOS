import Foundation

/// "Ask your notes": a question, typed or said, answered by code from the notes kept on this device. No
/// model writes anything and nothing is sent. What is shown is the person's own words, or the tasks of the
/// debriefs, and the question is held in memory only.

/// The days a question is about.
enum AskPeriod: Equatable, Sendable {
    case daysAgo(Int)
    case thisWeek, lastWeek, thisMonth, lastMonth
    /// Sunday is 1. `strict` is "last Monday" (before today); without it today counts.
    case weekday(Int, strict: Bool)

    func span(now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let today = calendar.startOfDay(for: now)
        func add(_ unit: Calendar.Component, _ value: Int, to date: Date) -> Date {
            calendar.date(byAdding: unit, value: value, to: date) ?? date
        }
        func day(_ back: Int) -> (start: Date, end: Date) {
            let start = add(.day, -back, to: today)
            return (start, add(.day, 1, to: start))
        }
        func month(_ date: Date) -> (start: Date, end: Date) {
            guard let whole = calendar.dateInterval(of: .month, for: date) else { return day(0) }
            return (whole.start, whole.end)
        }
        switch self {
        case .daysAgo(let back):
            return day(back)
        case .thisWeek, .lastWeek:
            let week = WeekRules.span(self == .thisWeek ? .this : .last, now: now, calendar: calendar)
            return (week.start, week.end)
        case .thisMonth:
            return month(today)
        case .lastMonth:
            return month(add(.month, -1, to: today))
        case .weekday(let wanted, let strict):
            var back = (calendar.component(.weekday, from: today) - wanted + 7) % 7
            if strict && back == 0 { back = 7 }
            return day(back)
        }
    }

    /// As the page says it.
    func label(now: Date, calendar: Calendar) -> String {
        switch self {
        case .daysAgo(0): return "today"
        case .daysAgo(1): return "yesterday"
        case .daysAgo(let back): return "\(back) days ago"
        case .thisWeek: return "this week"
        case .lastWeek: return "last week"
        case .thisMonth: return "this month"
        case .lastMonth: return "last month"
        case .weekday:
            return WeekDates.text(span(now: now, calendar: calendar).start, "EEEE d MMMM", calendar: calendar)
        }
    }
}

/// One word looked for: as typed (lowercased), folded, and with its ending off in each language.
struct AskWord: Equatable, Sendable {
    let shown: String
    let folded: String
    let en: String
    let pt: String

    init(_ typed: String) {
        shown = typed.lowercased()
        folded = NoteSearch.fold(typed)
        en = HelpBook.stem(folded, language: .en)
        pt = HelpBook.stem(folded, language: .pt)
    }
}

/// What the app understood a question to be. Worked out from the words alone.
struct AskQuestion: Equatable, Sendable {
    enum Intent: Equatable, Sendable {
        case todo
        /// The notes of some days.
        case day
        /// What somebody said. `keys` are the folded names looked for among who notes are from.
        case person(name: String, keys: [String])
        /// What the person said themselves.
        case own
        case words
    }

    var intent: Intent = .words
    var period: AskPeriod? = nil
    var words: [AskWord] = []
}

enum AskParser {
    private struct Piece {
        let typed: String
        let folded: String
    }

    private static func set(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    /// Words that say nothing about what is looked for, on top of Help's own lists.
    static let dropped: Set<String> = HelpLanguage.en.stopWords.union(HelpLanguage.pt.stopWords).union(set("""
        say says said tell tells told about anything something note notes was were has have had he she they them \
        his her him their our us not no any from mention mentioned much many where show find s t d m re ll ve \
        anyone someone anybody somebody everyone all message messages recording recordings recorded record list \
        made voice audio disse dizer diz disseram falou falaram falei dito sobre alguma algum alguem coisa nota \
        notas onde quem quanto quantos nao ele ela eles elas lhe mostra mostrar mostre ha mensagem mensagens \
        gravacao gravacoes gravei happened happen aconteceu fiz did done
        """))

    private static let todoFiller: Set<String> = set("""
        still left to do need tasks task todo open promise promised owe outstanding undone say would falta faltam \
        fazer tenho tarefas tarefa prometi ainda pendente por que
        """)

    private static let enCues = set("say says said tell told want wants ask asks asked send sent promise promised mention mentioned think need needs")
    private static let ownCues = set("say said mention mentioned think")
    private static let ptCues = set("disse diz falou contou pediu quer queria mandou enviou mencionou disseram prometeu")
    private static let notNames: Set<String> = set("he she they we you it this that anyone someone anybody somebody everyone nobody ele ela eles elas nos alguem ninguem voce isto isso")

    private static func pieces(_ question: String) -> [Piece] {
        question.split { !($0.isLetter || $0.isNumber) }.map { part in
            let typed = String(part)
            return Piece(typed: typed, folded: NoteSearch.fold(typed))
        }
    }

    private static func find(_ phrase: String, in words: [String]) -> Range<Int>? {
        let wanted = phrase.split(separator: " ").map(String.init)
        guard !wanted.isEmpty, words.count >= wanted.count else { return nil }
        for start in 0...(words.count - wanted.count) where Array(words[start..<(start + wanted.count)]) == wanted {
            return start..<(start + wanted.count)
        }
        return nil
    }

    private static let periods: [(String, AskPeriod)] = [
        ("day before yesterday", .daysAgo(2)), ("anteontem", .daysAgo(2)),
        ("yesterday", .daysAgo(1)), ("ontem", .daysAgo(1)),
        ("today", .daysAgo(0)), ("hoje", .daysAgo(0)),
        ("last week", .lastWeek), ("semana passada", .lastWeek), ("ultima semana", .lastWeek),
        ("this week", .thisWeek), ("esta semana", .thisWeek), ("nesta semana", .thisWeek),
        ("desta semana", .thisWeek), ("essa semana", .thisWeek), ("dessa semana", .thisWeek),
        ("last month", .lastMonth), ("mes passado", .lastMonth),
        ("this month", .thisMonth), ("este mes", .thisMonth), ("neste mes", .thisMonth), ("deste mes", .thisMonth),
    ]

    private static let weekdays: [(String, Int)] = [
        ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4), ("thursday", 5), ("friday", 6), ("saturday", 7),
        ("domingo", 1), ("segunda", 2), ("terca", 3), ("quarta", 4), ("quinta", 5), ("sexta", 6), ("sabado", 7),
    ]

    /// The days named, the words that named them, and whether they count only when nothing else is asked
    /// (a bare "on Monday" may be what the question is about).
    private static func period(in words: [String]) -> (period: AskPeriod, used: Set<Int>, loose: Bool)? {
        var found: (period: AskPeriod, range: Range<Int>, loose: Bool)?
        for (phrase, value) in periods {
            if let range = find(phrase, in: words) {
                found = (value, range, false)
                break
            }
        }
        if found == nil {
            for (index, word) in words.enumerated() {
                guard let day = weekdays.first(where: { $0.0 == word })?.1 else { continue }
                var lower = index
                var upper = index + 1
                if upper < words.count, words[upper] == "feira" { upper += 1 }
                let before = lower > 0 ? words[lower - 1] : ""
                let after = upper < words.count ? words[upper] : ""
                var strict = false
                if ["last", "ultima", "ultimo"].contains(before) {
                    strict = true
                    lower -= 1
                } else if ["passada", "passado"].contains(after) {
                    strict = true
                    upper += 1
                }
                // "Segunda" and "quarta" also mean second and fourth.
                let ordinal = ["segunda", "terca", "quarta", "quinta", "sexta"].contains(word)
                if ordinal, !strict, upper == index + 1, !["na", "de", "da"].contains(before) { continue }
                found = (.weekday(day, strict: strict), lower..<upper, !strict)
                break
            }
        }
        guard let found else { return nil }
        var used = Set(found.range)
        var before = found.range.lowerBound - 1
        while before >= 0, ["from", "on", "of", "de", "da", "do", "na", "no", "desde"].contains(words[before]) {
            used.insert(before)
            before -= 1
        }
        return (found.period, used, found.loose)
    }

    private struct Names {
        /// Each name with its folded words.
        let all: [(name: String, words: [String])]

        /// The names that start at `start`, and how many words they take. A full name before a first name.
        func at(_ start: Int, in words: [String]) -> (names: [String], length: Int)? {
            guard start >= 0, start < words.count else { return nil }
            let full = all.filter { entry in
                start + entry.words.count <= words.count && Array(words[start..<(start + entry.words.count)]) == entry.words
            }
            if let longest = full.map(\.words.count).max() {
                return (full.filter { $0.words.count == longest }.map(\.name), longest)
            }
            let first = all.filter { $0.words.first == words[start] }
            return first.isEmpty ? nil : (first.map(\.name), 1)
        }

        func ending(_ end: Int, in words: [String]) -> (names: [String], start: Int)? {
            for start in max(0, end - 4)..<max(0, end) {
                if let hit = at(start, in: words), start + hit.length == end { return (hit.names, start) }
            }
            return nil
        }
    }

    private enum Speaker {
        case somebody(name: String, keys: [String], used: Set<Int>)
        case me(used: Set<Int>)
    }

    private static func known(_ names: [String], used: Set<Int>) -> Speaker {
        .somebody(name: names.joined(separator: " and "), keys: names.map { NoteSearch.fold($0) }, used: used)
    }

    private static func unknown(_ parts: [Piece], used: Set<Int>) -> Speaker {
        let typed = parts.map(\.typed).joined(separator: " ")
        let shown = typed.prefix(1).uppercased() + typed.dropFirst()
        return .somebody(name: shown, keys: [parts.map(\.folded).joined(separator: " ")], used: used)
    }

    private static func isName(_ piece: Piece) -> Bool {
        piece.typed.first?.isUppercase == true && !dropped.contains(piece.folded) && !notNames.contains(piece.folded)
    }

    private static func speaker(_ parts: [Piece], words: [String], names: Names) -> Speaker? {
        english(parts, words: words, names: names) ?? portuguese(parts, words: words, names: names)
    }

    private static func english(_ parts: [Piece], words: [String], names: Names) -> Speaker? {
        let count = words.count
        var me: Speaker?
        // "What did Maria say", "what has João sent".
        for index in words.indices where ["did", "does", "has"].contains(words[index]) {
            let end = min(count, index + 6)
            guard index + 2 < end, let cue = ((index + 2)..<end).first(where: { enCues.contains(words[$0]) }) else { continue }
            var start = index + 1
            while start < cue - 1, ["the", "my", "our"].contains(words[start]) { start += 1 }
            let used = Set(index...cue)
            if cue - start == 1, words[start] == "i" {
                if ownCues.contains(words[cue]) { me = .me(used: used) }
                continue
            }
            if let hit = names.at(start, in: words), start + hit.length == cue { return known(hit.names, used: used) }
            let subject = Array(parts[start..<cue])
            if subject.count <= 2, !subject.contains(where: { notNames.contains($0.folded) || dropped.contains($0.folded) }) {
                return unknown(subject, used: used)
            }
        }
        // "What Maria said about".
        for index in words.indices where index > 0 && ["said", "says", "wants", "asked", "sent"].contains(words[index]) {
            if let hit = names.ending(index, in: words) { return known(hit.names, used: Set(hit.start...index)) }
            if words[index - 1] == "i", words[index] == "said" { me = .me(used: [index - 1, index]) }
        }
        // "Notes from Maria".
        for index in words.indices where words[index] == "from" && index + 1 < count {
            if let hit = names.at(index + 1, in: words) { return known(hit.names, used: Set(index...(index + hit.length))) }
            let before = index > 0 ? words[index - 1] : ""
            if ["note", "notes", "message", "messages", "anything", "voice", "audio"].contains(before), isName(parts[index + 1]) {
                return unknown([parts[index + 1]], used: [index, index + 1])
            }
        }
        return me
    }

    private static func portuguese(_ parts: [Piece], words: [String], names: Names) -> Speaker? {
        let count = words.count
        var me: Speaker?
        for cue in words.indices where ptCues.contains(words[cue]) {
            // "disse a Maria"
            var after = cue + 1
            while after < count, ["me", "nos"].contains(words[after]) { after += 1 }
            let article = after < count && ["a", "o"].contains(words[after])
            if article { after += 1 }
            if let hit = names.at(after, in: words) { return known(hit.names, used: Set(cue..<(after + hit.length))) }
            if article, after < count, isName(parts[after]) { return unknown([parts[after]], used: Set(cue...after)) }
            // "a Maria disse"
            var before = cue - 1
            while before >= 0, ["me", "nos", "que", "e"].contains(words[before]) { before -= 1 }
            guard before >= 0 else { continue }
            if words[before] == "eu" {
                me = .me(used: Set(before...cue))
                continue
            }
            if let hit = names.ending(before + 1, in: words) { return known(hit.names, used: Set(hit.start...cue)) }
            if before > 0, ["a", "o"].contains(words[before - 1]), isName(parts[before]) {
                return unknown([parts[before]], used: Set(before...cue))
            }
        }
        // "notas da Maria"
        for index in words.indices where ["da", "do", "de"].contains(words[index]) && index > 0 && index + 1 < count {
            guard ["nota", "notas", "mensagem", "mensagens", "audio", "audios"].contains(words[index - 1]) else { continue }
            if let hit = names.at(index + 1, in: words) { return known(hit.names, used: Set(index...(index + hit.length))) }
            if isName(parts[index + 1]) { return unknown([parts[index + 1]], used: [index, index + 1]) }
        }
        return me
    }

    private static let todoPhrases = [
        "still to do", "left to do", "need to do", "have to do", "to do list", "todo list", "my todos", "open tasks",
        "my tasks", "did i promise", "have i promised", "i promised", "did i say i would", "do i owe", "still open",
        "falta fazer", "faltam fazer", "por fazer", "tenho de fazer", "tenho que fazer", "o que falta", "prometi",
        "minhas tarefas", "que tarefas",
    ]

    private static func todo(_ words: [String]) -> Set<Int>? {
        for phrase in todoPhrases {
            if let range = find(phrase, in: words) { return Set(range) }
        }
        // "Tasks", or a question that asks about them and nothing else.
        let tasks: Set<String> = ["tasks", "task", "tarefas", "tarefa"]
        if words.contains(where: tasks.contains), words.allSatisfy({ dropped.contains($0) || todoFiller.contains($0) }) {
            return Set(words.indices)
        }
        return nil
    }

    /// `names` are the people the app knows: who notes are from, contacts, and who notes were sent to.
    static func parse(_ question: String, names: [String]) -> AskQuestion {
        var parts = pieces(question)
        var words = parts.map(\.folded)
        var out = AskQuestion()
        if let named = period(in: words) {
            let rest = words.indices.filter { !named.used.contains($0) }
            // A bare weekday counts only when the question asks for nothing but that day's notes or tasks.
            let other = rest.contains { !dropped.contains(words[$0]) && !todoFiller.contains(words[$0]) }
            if !named.loose || !other {
                out.period = named.period
                parts = rest.map { parts[$0] }
                words = parts.map(\.folded)
            }
        }
        let people = Names(all: names.compactMap { name -> (name: String, words: [String])? in
            let split = pieces(name).map(\.folded)
            return split.isEmpty ? nil : (name: name, words: split)
        })
        func content(without used: Set<Int>, also: Set<String> = []) -> [AskWord] {
            var seen: Set<String> = []
            return words.indices.compactMap { index in
                let word = words[index]
                guard !used.contains(index), !dropped.contains(word), !also.contains(word), seen.insert(word).inserted else { return nil }
                return AskWord(parts[index].typed)
            }
        }
        let said = speaker(parts, words: words, names: people)
        if case .somebody(let name, let keys, let used)? = said {
            out.intent = .person(name: name, keys: keys)
            out.words = content(without: used)
        } else if let used = todo(words) {
            out.intent = .todo
            out.words = content(without: used, also: todoFiller)
        } else if case .me(let used)? = said {
            out.intent = .own
            out.words = content(without: used)
        } else {
            out.words = content(without: [])
            if out.words.isEmpty {
                if out.period != nil {
                    out.intent = .day
                } else {
                    // Only small words were typed: look for those rather than for nothing.
                    var seen: Set<String> = []
                    out.words = parts.filter { seen.insert($0.folded).inserted }.map { AskWord($0.typed) }
                }
            }
        }
        return out
    }
}

// MARK: - The answer

/// One thing asked, on value copies. Equal requests give the same answer, so one is not made twice.
struct AskRequest: Equatable, Sendable {
    var question: String
    var notes: [Note]
    var rules = WordRules()
    var projects: [Project] = []
    /// The project chosen in Notes, which limits the asking.
    var project: String? = nil
    var contacts: [String] = []
    /// The start of the day it is asked on.
    var day: Date
    var calendar: Calendar
}

struct AskLine: Equatable, Sendable, Identifiable {
    enum Source: Equatable, Sendable { case spoken, added, summary, title }

    var noteId: String
    var title: String
    var at: Date
    var who: String
    var text: String
    /// Where the words are in the recording; nil when they are not in it.
    var atMs: Int? = nil
    var source = Source.spoken

    var id: String { "\(noteId)\n\(atMs ?? -1)\n\(text)" }
}

struct AskTask: Equatable, Sendable, Identifiable {
    var noteId: String
    var title: String
    var at: Date
    /// The task as the note's page keeps it, which is what a tick is kept under.
    var raw: String
    var who: String
    var what: String

    var id: String { noteId + "\n" + raw }
}

struct AskNote: Equatable, Sendable, Identifiable {
    var noteId: String
    var title: String
    var at: Date
    var who: String

    var id: String { noteId }
}

struct NotesAnswer: Equatable, Sendable {
    var question: String
    /// How the question was read.
    var understood: String
    /// Said plainly before the results: what was not found, not looked at, or limited.
    var remarks: [String] = []
    var lines: [AskLine] = []
    var tasks: [AskTask] = []
    var notes: [AskNote] = []

    static let caution = "These lines have your words in them. They may not answer the question."
    static let noWords = "No note has these words."

    /// The answer as text to copy.
    func text(ticked: [String: Set<String>] = [:], date: (Date) -> String) -> String {
        var out = [question, understood]
        out += remarks
        if !lines.isEmpty {
            out.append(Self.caution)
            out += lines.map { "- \($0.text) (\($0.title), \(date($0.at)), \($0.who))" }
        }
        out += tasks.map { task -> String in
            let done = ticked[task.noteId]?.contains(task.raw) == true
            let who = task.who.isEmpty ? "" : ", \(task.who)"
            return "\(done ? "[done]" : "[ ]") \(task.what)\(who) (\(task.title), \(date(task.at)))"
        }
        out += notes.map { "- \($0.title) (\(date($0.at)), \($0.who))" }
        return out.joined(separator: "\n")
    }
}

/// Answers away from the main thread, keeping each note's words ready until the note changes.
actor NotesAsker {
    /// One sentence of a note, whole, with its words ready for comparing.
    private struct Said: Sendable {
        let text: String
        let atMs: Int?
        let source: AskLine.Source
        /// Folded words as shown, and their stems, in order.
        let words: [String]
        let stems: [String]
        /// Words as heard that are shown another way.
        let heard: Set<String>
    }

    private struct Entry {
        let note: Note
        let portuguese: Bool
        let spoken: [Said]
        let title: String
    }

    static let mostLines = 5
    static let mostFromOneNote = 3
    static let mostNotes = 50

    private var cache: [String: Entry] = [:]
    private var rules = WordRules()
    /// How many times a note's words were made ready: for the tests, to bound the work.
    private(set) var made = 0

    /// Nil if a newer question cancelled this one. `root` is the library's folder, for each note's added
    /// line. `ticked` is read only for the tasks.
    func answer(_ request: AskRequest, root: URL?, ticked: [String: Set<String>] = [:]) -> NotesAnswer? {
        if request.rules != rules {
            rules = request.rules
            cache = [:]
        }
        let present = Set(request.notes.map(\.id))
        cache = cache.filter { present.contains($0.key) }
        if Task.isCancelled { return nil }

        var names = request.notes.compactMap(\.fromName) + request.contacts
        names += request.notes.flatMap { ($0.sends ?? []).map(\.to) }
        var seen: Set<String> = []
        names = names.filter { seen.insert(NoteSearch.fold($0)).inserted }
        let question = AskParser.parse(request.question, names: names)

        var notes = request.notes.sorted { $0.createdAt > $1.createdAt }
        var remarks: [String] = []
        if let id = request.project, let project = request.projects.first(where: { $0.id == id }) {
            notes = notes.filter { $0.projectIds?.contains(id) == true }
            remarks.append("Only notes in the project \(project.name).")
        }
        var dated = notes
        var when: String?
        if let period = question.period {
            let span = period.span(now: request.day, calendar: request.calendar)
            dated = notes.filter { $0.createdAt >= span.start && $0.createdAt < span.end }
            when = period.label(now: request.day, calendar: request.calendar)
        }
        var out = NotesAnswer(question: request.question, understood: Self.understood(question, when: when), remarks: remarks)

        switch question.intent {
        case .todo:
            guard todo(question, notes: dated, ticked: ticked, into: &out) else { return nil }
        case .day:
            out.notes = dated.prefix(Self.mostNotes).map { note($0) }
            if dated.isEmpty { out.remarks.append("No note from \(when ?? "then").") }
            if dated.count > Self.mostNotes { out.remarks.append("The newest \(Self.mostNotes) of \(dated.count) are shown.") }
        case .person(let name, let keys):
            guard person(name, keys: keys, question, notes: dated, root: root, into: &out) else { return nil }
        case .own, .words:
            let own = question.intent == .own
            let pool = own ? dated.filter { !$0.isReceived } : dated
            let all = own ? notes.filter { !$0.isReceived } : notes
            guard search(question.words, in: pool, or: all, when: when, root: root, into: &out) else { return nil }
        }
        return Task.isCancelled ? nil : out
    }

    private static func understood(_ question: AskQuestion, when: String?) -> String {
        let words = question.words.map(\.shown).joined(separator: ", ")
        var out: String
        switch question.intent {
        case .todo: out = words.isEmpty ? "Still to do" : "Still to do, with: \(words)"
        case .day: return "Notes from \(when ?? "then")"
        case .person(let name, _): out = words.isEmpty ? "Notes from \(name)" : "Notes from \(name) about: \(words)"
        case .own: out = words.isEmpty ? "Your own notes" : "Your own notes about: \(words)"
        case .words: out = "Lines with: \(words)"
        }
        if let when { out += ", from \(when)" }
        return out
    }

    private func note(_ note: Note) -> AskNote {
        AskNote(noteId: note.id, title: note.title(using: rules), at: note.createdAt, who: Self.who(note))
    }

    private static func who(_ note: Note) -> String {
        note.isReceived ? note.fromName ?? "Somebody else" : "Your note"
    }

    // MARK: Tasks

    private func todo(_ question: AskQuestion, notes: [Note], ticked: [String: Set<String>], into out: inout NotesAnswer) -> Bool {
        var tasks: [AskTask] = []
        var matching: [AskTask] = []
        for note in notes {
            if Task.isCancelled { return false }
            let open = OpenTask.of([note]) { ticked[$0] ?? [] }
            guard !open.isEmpty else { continue }
            let title = note.title(using: rules)
            let portuguese = note.run.localeId.lowercased().hasPrefix("pt")
            for task in open {
                let shown = TaskWords.shown(task.text, received: note.isReceived)
                let item = AskTask(noteId: note.id, title: title, at: note.createdAt, raw: task.text, who: shown.who, what: shown.what)
                tasks.append(item)
                let unit = Self.unit("\(shown.what) \(shown.who) \(title)", atMs: nil, source: .summary, portuguese: portuguese)
                if !Self.found(question.words, in: unit, portuguese: portuguese).isEmpty { matching.append(item) }
            }
        }
        if !question.words.isEmpty {
            if matching.isEmpty, !tasks.isEmpty {
                out.remarks.append("No open task has these words. All open tasks are shown.")
            } else {
                tasks = matching
            }
        }
        out.tasks = tasks
        if tasks.isEmpty { out.remarks.append("No open task found.") }
        out.remarks.append("Tasks come from debriefs.")
        let writing = notes.filter { $0.processing && $0.run.debrief == nil }.count
        if writing > 0 {
            out.remarks.append(writing == 1 ? "1 note is still being written up and was not looked at."
                               : "\(writing) notes are still being written up and were not looked at.")
        }
        let without = notes.filter { !$0.processing && $0.run.debrief == nil }.count
        if without > 0 {
            out.remarks.append(without == 1 ? "1 note has no debrief, so no tasks from it."
                               : "\(without) notes have no debrief, so no tasks from them.")
        }
        return true
    }

    // MARK: Lines

    private func person(_ name: String, keys: [String], _ question: AskQuestion, notes: [Note], root: URL?,
                        into out: inout NotesAnswer) -> Bool {
        // Never a note sent to them: what is in it was said to them, not by them.
        let others = notes.filter { note in
            !(note.sends ?? []).contains { keys.contains(NoteSearch.fold($0.to)) }
        }
        let theirs = others.filter { note in
            guard note.isReceived, let from = note.fromName else { return false }
            let folded = NoteSearch.fold(from)
            return keys.contains { folded == $0 || (" " + folded + " ").contains(" " + $0 + " ") }
        }
        notLooked(theirs, into: &out)
        if theirs.isEmpty {
            out.remarks.append("No note from \(name) is here.")
            let called = keys.flatMap { key in key.split(separator: " ").prefix(1).map { AskWord(String($0)) } }
            guard let lines = best(called + question.words, needing: called, in: others, root: root) else { return false }
            out.lines = lines
            out.remarks.append(lines.isEmpty ? "No line names \(name)." : "These lines name \(name).")
            return true
        }
        if question.words.isEmpty {
            // Their newest notes, a line from each.
            var lines: [AskLine] = []
            for note in theirs {
                if Task.isCancelled { return false }
                let entry = ready(note)
                guard let unit = entry.spoken.first else { continue }
                lines.append(line(unit, entry))
                if lines.count == Self.mostLines { break }
            }
            out.lines = lines
            if lines.isEmpty { out.notes = theirs.prefix(Self.mostLines).map { note($0) } }
            return true
        }
        guard let lines = best(question.words, in: theirs, root: root) else { return false }
        out.lines = lines
        if lines.isEmpty { out.remarks.append("No note from \(name) has these words.") }
        return true
    }

    /// `all` is the notes of any day, tried when the days asked for hold none of the words.
    private func search(_ words: [AskWord], in notes: [Note], or all: [Note], when: String?, root: URL?,
                        into out: inout NotesAnswer) -> Bool {
        if words.isEmpty {
            out.notes = notes.prefix(Self.mostLines).map { note($0) }
            if notes.isEmpty { out.remarks.append("No note found.") }
            return true
        }
        guard var lines = best(words, in: notes, root: root) else { return false }
        var looked = notes
        if lines.isEmpty, let when, all.count > notes.count {
            guard let other = best(words, in: all, root: root) else { return false }
            if !other.isEmpty {
                lines = other
                looked = all
                out.remarks.append("Nothing from \(when) has these words. These are from other days.")
            }
        }
        notLooked(looked, into: &out)
        out.lines = lines
        if lines.isEmpty { out.remarks.append(NotesAnswer.noWords) }
        return true
    }

    private func notLooked(_ notes: [Note], into out: inout NotesAnswer) {
        let silent = notes.filter { $0.run.transcript?.isEmpty != false }
        let writing = silent.filter(\.processing).count
        let without = silent.count - writing
        if writing > 0 {
            out.remarks.append(writing == 1 ? "1 note is still being written up, so what was said in it was not looked at."
                               : "\(writing) notes are still being written up, so what was said in them was not looked at.")
        }
        if without > 0 {
            out.remarks.append(without == 1 ? "1 note has no transcript, so what was said in it was not looked at."
                               : "\(without) notes have no transcript, so what was said in them was not looked at.")
        }
    }

    private struct Scored {
        let line: AskLine
        let score: Int
    }

    /// The best lines: what was said and the line added to a note; only where those hold nothing, the title,
    /// the debrief and the clean text. With `needing`, a line must have one of those words. Newer notes first
    /// among equals. Nil if cancelled.
    private func best(_ words: [AskWord], needing: [AskWord]? = nil, in notes: [Note], root: URL?) -> [AskLine]? {
        var spoken: [Scored] = []
        for note in notes {
            if Task.isCancelled { return nil }
            let entry = ready(note)
            var units = entry.spoken
            if let added = addedLine(of: note, root: root) {
                units.append(Self.unit(added, atMs: nil, source: .added, portuguese: entry.portuguese))
            }
            spoken += scored(units, entry, words: words, needing: needing)
        }
        if spoken.isEmpty {
            for note in notes {
                if Task.isCancelled { return nil }
                let entry = ready(note)
                spoken += scored(written(entry), entry, words: words, needing: needing)
            }
        }
        // A stable order: by score, then the newer note, then the earlier line.
        spoken.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.line.at != b.line.at { return a.line.at > b.line.at }
            return (a.line.atMs ?? 0) < (b.line.atMs ?? 0)
        }
        var from: [String: Int] = [:]
        var out: [AskLine] = []
        for item in spoken {
            guard from[item.line.noteId, default: 0] < Self.mostFromOneNote else { continue }
            from[item.line.noteId, default: 0] += 1
            out.append(item.line)
            if out.count == Self.mostLines { break }
        }
        return out
    }

    private func scored(_ units: [Said], _ entry: Entry, words: [AskWord], needing: [AskWord]?) -> [Scored] {
        units.compactMap { unit in
            let found = Self.found(words, in: unit, portuguese: entry.portuguese)
            guard !found.isEmpty else { return nil }
            if let needing, Self.found(needing, in: unit, portuguese: entry.portuguese).isEmpty { return nil }
            // More of the words first; then those nearer each other.
            var score = found.count * 1000
            let places = found.values.compactMap(\.first)
            if places.count > 1, let low = places.min(), let high = places.max() { score += max(0, 100 - (high - low)) }
            return Scored(line: line(unit, entry), score: score)
        }
    }

    private func line(_ unit: Said, _ entry: Entry) -> AskLine {
        AskLine(noteId: entry.note.id, title: entry.title, at: entry.note.createdAt, who: Self.who(entry.note),
                text: unit.text, atMs: unit.atMs, source: unit.source)
    }

    /// Which of the words are in the sentence, each with where.
    private static func found(_ words: [AskWord], in unit: Said, portuguese: Bool) -> [String: [Int]] {
        var out: [String: [Int]] = [:]
        for word in words {
            let stem = portuguese ? word.pt : word.en
            var places: [Int] = []
            for index in unit.words.indices {
                let there = unit.words[index]
                let its = unit.stems[index]
                if its == stem || there == word.folded || its == stem + "s" || stem == its + "s"
                    || (stem.count >= 4 && there.hasPrefix(stem)) {
                    places.append(index)
                }
            }
            if !places.isEmpty {
                out[word.folded] = places
            } else if unit.heard.contains(word.folded) {
                out[word.folded] = []
            }
        }
        return out
    }

    private static func split(_ text: String) -> [String] {
        NoteSearch.fold(text).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static func unit(_ text: String, atMs: Int?, source: AskLine.Source, portuguese: Bool,
                             heard: Set<String> = []) -> Said {
        let words = split(text)
        let language: HelpLanguage = portuguese ? .pt : .en
        return Said(text: text, atMs: atMs, source: source, words: words,
                    stems: words.map { HelpBook.stem($0, language: language) }, heard: heard)
    }

    /// The transcript's lines joined into whole sentences, so that a "not" is never cut off from what it
    /// belongs to. With no punctuation, six lines make one.
    static func sentences(_ lines: [TranscriptLine]) -> [(range: Range<Int>, text: String)] {
        var out: [(range: Range<Int>, text: String)] = []
        var start = 0
        for index in lines.indices {
            let ends = lines[index].text.last.map { ".!?…".contains($0) } ?? false
            if ends || index - start >= 5 || index == lines.count - 1 {
                out.append((start..<(index + 1), lines[start...index].map(\.text).joined(separator: " ")))
                start = index + 1
            }
        }
        return out
    }

    private func ready(_ note: Note) -> Entry {
        if let kept = cache[note.id], kept.note == note { return kept }
        made += 1
        let portuguese = note.run.localeId.lowercased().hasPrefix("pt")
        let shown = note.shownWords(rules).lines
        let raw = note.run.transcript?.lines ?? []
        let spoken = Self.sentences(shown).map { sentence -> Said in
            let heard = Set(Self.split(raw[sentence.range].map(\.text).joined(separator: " ")))
            return Self.unit(sentence.text, atMs: shown[sentence.range.lowerBound].startMs, source: .spoken,
                             portuguese: portuguese, heard: heard)
        }
        let entry = Entry(note: note, portuguese: portuguese, spoken: spoken, title: note.title(using: rules))
        cache[note.id] = entry
        return entry
    }

    /// What was written about a note and not said in it: looked at only when nothing said matches.
    private func written(_ entry: Entry) -> [Said] {
        var out: [Said] = []
        let note = entry.note
        if let own = NoteTitle.tidied(note.customTitle) {
            out.append(Self.unit(own, atMs: nil, source: .title, portuguese: entry.portuguese))
        }
        for block in DebriefMarkdown.blocks(note.run.debrief ?? "") {
            switch block {
            case .heading: continue
            case .bullet(let text), .paragraph(let text):
                out.append(Self.unit(text, atMs: nil, source: .summary, portuguese: entry.portuguese))
            }
        }
        if let clean = note.clean {
            out.append(Self.unit(clean.text, atMs: nil, source: .summary, portuguese: entry.portuguese))
        }
        return out
    }

    /// Read each time, from the note's own folder, because it can be removed.
    private func addedLine(of note: Note, root: URL?) -> String? {
        guard let root else { return nil }
        let file = root.appending(path: note.id, directoryHint: .isDirectory).appending(path: "line.txt")
        guard let data = try? Data(contentsOf: file) else { return nil }
        let text = NoteSearch.flat(String(decoding: data, as: UTF8.self))
        return text.isEmpty ? nil : text
    }
}
