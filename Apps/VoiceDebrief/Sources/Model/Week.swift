import Foundation

/// "Your week": one page from the person's notes of one week. Everything here is worked out on the device
/// with no model; what a model may add is in `WeekDraft.swift` and kept as a `MadeWeek`.

enum WeekChoice: String, CaseIterable, Sendable {
    case this, last

    var name: String { self == .this ? "This week" : "Last week" }
}

struct WeekSpan: Equatable, Sendable {
    /// The start of the first day, and the start of the day after the last.
    let start: Date
    let end: Date
}

struct WeekScope: Equatable, Sendable {
    var projectId: String? = nil
    /// Somebody else's voice notes, shared into the app. Off at first.
    var includeOthers = false
}

/// Why a note is not read for a page made online.
enum WeekLeftOut: Equatable, Sendable {
    case person(String)
    case transcriptOnly
}

enum WeekRules {
    /// The week by the person's own calendar, which says which day it starts on.
    static func span(_ choice: WeekChoice, now: Date, calendar: Calendar) -> WeekSpan {
        let day = choice == .this ? now : (calendar.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86_400))
        if let week = calendar.dateInterval(of: .weekOfYear, for: day) { return WeekSpan(start: week.start, end: week.end) }
        let start = calendar.startOfDay(for: day)
        return WeekSpan(start: start, end: calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400))
    }

    /// The week's notes, oldest first. One still being recorded or written up is not in it yet.
    static func notes(_ all: [Note], span: WeekSpan, scope: WeekScope) -> [Note] {
        all.filter { note in
            guard !note.processing, note.createdAt >= span.start, note.createdAt < span.end else { return false }
            if let project = scope.projectId, note.projectIds?.contains(project) != true { return false }
            return scope.includeOthers || !note.isReceived
        }
        .sorted { $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt }
    }

    /// A note meant for a person, held for one, or kept as transcript only is never sent for the week.
    static func leftOut(_ note: Note) -> WeekLeftOut? {
        if note.isForAPerson { return .person(note.personName ?? "somebody") }
        if note.transcriptOnly == true { return .transcriptOnly }
        return nil
    }

    /// The notes a shared or emailed copy is made from: none meant for a person, held or transcript only.
    static func shareable(_ notes: [Note]) -> [Note] { notes.filter { leftOut($0) == nil } }

    /// Said before a copy goes, when the screen shows notes the copy will not have. Never in the copy.
    /// Only a recording made in the app has a day that is known to be the day it was said.
    static func recordingDayKnown(_ note: Note) -> Bool {
        var here = note.run.source == "Recorded here"
        #if DEBUG
        // The invented sample notes' dates are the ones they were written for.
        here = here || note.run.source == SampleData.source
        #endif
        return here && !note.cameFromShare
    }

    static func heldBackLine(_ count: Int) -> String {
        "A shared or emailed copy leaves out \(count == 1 ? "1 note" : "\(count) notes") on this screen: notes meant for a person or kept as transcript only, and anything a model wrote from them."
    }

    static func key(span: WeekSpan, scope: WeekScope, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: span.start)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)|\(scope.projectId ?? "all")|\(scope.includeOthers ? "others" : "own")"
    }
}

/// The page's dates, in the app's English.
enum WeekDates {
    static func text(_ date: Date, _ format: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// "9 to 15 March", "30 March to 5 April", "28 December 2026 to 3 January 2027".
    static func range(_ span: WeekSpan, calendar: Calendar) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: span.end) ?? span.end.addingTimeInterval(-86_400)
        if text(span.start, "yyyy", calendar: calendar) != text(last, "yyyy", calendar: calendar) {
            return "\(text(span.start, "d MMMM yyyy", calendar: calendar)) to \(text(last, "d MMMM yyyy", calendar: calendar))"
        }
        let same = text(span.start, "MMMM", calendar: calendar) == text(last, "MMMM", calendar: calendar)
        return "\(text(span.start, same ? "d" : "d MMMM", calendar: calendar)) to \(text(last, "d MMMM", calendar: calendar))"
    }

    /// "today", "was due Thursday", "by Monday 16", "by 27 March".
    static func due(_ date: Date, now: Date, calendar: Calendar) -> (words: String, urgent: Bool) {
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
        let otherYear = text(date, "yyyy", calendar: calendar) != text(today, "yyyy", calendar: calendar)
        let long = text(date, otherYear ? "d MMMM yyyy" : "d MMMM", calendar: calendar)
        switch days {
        case ..<(-6): return ("was due \(long)", true)
        case ..<(-1): return ("was due \(text(date, "EEEE", calendar: calendar))", true)
        case -1: return ("was due yesterday", true)
        case 0: return ("today", true)
        case 1: return ("tomorrow", false)
        case 2...7: return ("by \(text(date, "EEEE d", calendar: calendar))", false)
        default: return ("by \(long)", false)
        }
    }
}

/// Where an item's moment is, only when one line of the note plainly holds its words.
enum WeekWords {
    static func content(_ text: String) -> Set<String> {
        Set(InfographicCheck.words(text).filter { $0.count >= 4 || $0.contains(where: \.isNumber) })
    }

    /// The same thing said twice: nearly all the words shared, and the same numbers.
    static func same(_ a: String, _ b: String, atLeast share: Double = 0.75) -> Bool {
        let x = content(a), y = content(b)
        if InfographicCheck.words(a) == InfographicCheck.words(b) { return true }
        guard !x.isEmpty, !y.isEmpty else { return false }
        func numbers(_ set: Set<String>) -> Set<String> { set.filter { $0.contains(where: \.isNumber) } }
        guard numbers(x) == numbers(y) else { return false }
        return Double(x.intersection(y).count) / Double(x.union(y).count) >= share
    }

    private static let articles: Set<String> = ["a", "an", "the", "o", "os", "as", "um", "uma"]

    /// What two items must share to be one without anybody judging: every word, short ones too, in the same
    /// order. Capitals, accents, punctuation, "'s" and articles (not a last word, as in "room A") do not count.
    static func exact(_ text: String) -> String {
        let words = InfographicCheck.words(text)
        return words.enumerated()
            .filter { $0.offset == words.count - 1 || !articles.contains($0.element) }
            .map(\.element).joined(separator: " ")
    }

    static func moment(of claim: String, in lines: [TranscriptLine]) -> Int? {
        let wanted = content(claim)
        guard wanted.count >= 2 else { return nil }
        var best: (hits: Int, at: Int)?
        for line in lines {
            let there = InfographicCheck.words(line.text)
            let hits = wanted.filter { word in there.contains { InfographicCheck.alike(word, $0) } }.count
            if hits >= 2, hits * 5 >= wanted.count * 3, hits > (best?.hits ?? 0) { best = (hits, line.startMs) }
        }
        return best?.at
    }
}

// MARK: The page

struct WeekPoint: Codable, Equatable, Sendable, Identifiable {
    var text: String
    var noteId: String
    var atMs: Int? = nil

    var id: String { noteId + "\n" + text }
}

struct WeekFigure: Codable, Equatable, Sendable, Identifiable {
    var value: String
    var label: String
    var noteId: String
    var atMs: Int? = nil

    var id: String { noteId + "\n" + value + "\n" + label }
}

/// A tick kept by a note's own page: the note, and the task's words as that page has them.
struct WeekTick: Codable, Equatable, Hashable, Sendable {
    var noteId: String
    var raw: String
}

struct WeekTask: Equatable, Sendable, Identifiable {
    var text: String
    var owner: String
    var noteId: String
    var due: Date? = nil
    var atMs: Int? = nil
    var done = false
    /// Every note's tick this one line stands for.
    var ticks: [WeekTick]

    var id: String { noteId + "\n" + (ticks.first?.raw ?? text) }
}

struct WeekSource: Equatable, Sendable {
    var noteId: String
    var day: String
    var title: String
}

struct WeekDay: Equatable, Sendable, Identifiable {
    var name: String
    var seconds: Double
    var count: Int

    var id: String { name }
    var minutes: Int { seconds > 0 ? max(1, Int((seconds / 60).rounded())) : 0 }
}

struct WeekPerson: Equatable, Sendable, Identifiable {
    var name: String
    var noteIds: [String]

    var id: String { name }
}

/// How the page's model parts were made, if any.
enum WeekMade: Equatable, Sendable {
    case byHand, apple, online
}

/// What a model added to a week's page, after the check. Kept apart from the notes, on this device only,
/// with what it was made from.
struct MadeWeek: Codable, Equatable, Sendable {
    var key: String
    var at: Date
    var online: Bool
    var headline = ""
    var figures: [WeekFigure] = []
    var open: [WeekPoint] = []
    /// Tasks or decisions the model says are one, as `WeekItem` ids.
    var joins: [[String]] = []
    /// Each note read, with a fingerprint of the words that were read.
    var sources: [String: String] = [:]
    var partial = false
    /// The notes a part-read week did not get to.
    var unread: [String]? = nil
    /// Invented, for the screenshots.
    var sample = false

    /// The words of a deleted note leave: its items go, and so does the line at the top, which was written
    /// from every note. False when the note was not part of it.
    mutating func forget(_ noteId: String) -> Bool {
        guard sources[noteId] != nil, sources[noteId] != "" else { return false }
        headline = ""
        figures.removeAll { $0.noteId == noteId }
        open.removeAll { $0.noteId == noteId }
        joins.removeAll { group in group.contains { $0.hasPrefix(noteId + "\n") } }
        sources[noteId] = ""
        return true
    }
}

struct WeekPage: Equatable, Sendable {
    var span: WeekSpan
    var range: String
    var noteCount = 0
    var seconds: Double = 0
    var sources: [String: WeekSource] = [:]
    var headline = ""
    var decisions: [WeekPoint] = []
    var tasks: [WeekTask] = []
    var days: [WeekDay] = []
    var figures: [WeekFigure] = []
    var people: [WeekPerson] = []
    var open: [WeekPoint] = []
    var made = WeekMade.byHand
    /// Notes not in an online page.
    var forAPerson = 0
    var transcriptOnly = 0
    /// A note has changed, gone or been added since the model read them.
    var older = false
    var partial = false
    var sample = false

    var minutes: Int { seconds > 0 ? max(1, Int((seconds / 60).rounded())) : 0 }

    var counts: String {
        "\(noteCount) \(noteCount == 1 ? "note" : "notes") · \(minutes) min"
    }

    /// The line under the page. A shared copy does not say how many notes were meant for somebody.
    func madeLine(shared: Bool) -> String {
        var text = "Made with VoiceDebrief from \(noteCount) \(noteCount == 1 ? "note" : "notes"), \(minutes) \(minutes == 1 ? "minute" : "minutes")."
        if !shared, forAPerson > 0 {
            text += forAPerson == 1 ? " 1 note meant for a person is not in it." : " \(forAPerson) notes meant for a person are not in it."
        }
        if !shared, transcriptOnly > 0 {
            text += transcriptOnly == 1 ? " 1 note kept as transcript only is not in it." : " \(transcriptOnly) notes kept as transcript only are not in it."
        }
        if partial { text += " The model read only part of the week." }
        if sample { text += " Invented sample." }
        return text
    }

    /// What is honest to say under the buttons, for the way this page was made.
    func fineLine(device: String) -> String {
        if sample { return "An invented sample, typed by hand. No model was asked and nothing was sent." }
        switch made {
        case .byHand:
            return "The app put this together on this \(device) from your notes, their debriefs and infographics. No model was asked for this page and nothing was sent to make it. Models wrote the debriefs: check what matters against the audio."
        case .apple, .online:
            let who = made == .apple ? "Apple's model on this \(device)" : "A model online"
            return "\(who) picked the line at the top, the figures and what is still open, where there are any. The app checked their numbers against the transcripts, and names where it can tell them. The decisions and tasks are as your debriefs and infographics have them. It cannot check that anything is used rightly, or that nothing was turned round: check what matters against the audio."
        }
    }
}

/// An item of a note that a model may be asked to join with another.
struct WeekItem: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case decision, task }

    var kind: Kind
    var text: String
    var owner: String
    var noteId: String
    var atMs: Int?
    /// The task's words as the note's page has them; the decision's own words.
    var raw: String

    var id: String { noteId + "\n" + (kind == .task ? "t" : "d") + "\n" + raw }
}

enum WeekBuilder {
    /// The decisions and tasks of one note, as its debrief and infographic have them.
    static func items(of note: Note, lines: [TranscriptLine]) -> [WeekItem] {
        var decisions: [WeekItem] = []
        var tasks: [WeekItem] = []
        let graphic = note.infographic
        var spare = graphic?.decisions ?? []
        let debrief = note.run.debrief.map { DebriefPrompt.withoutSuggestedReply($0) }
        if let debrief {
            for block in DebriefMarkdown.blocks(debrief) {
                guard case .bullet(let text) = block, let decision = DebriefMarkdown.splitDecision(text), !decision.rest.isEmpty
                else { continue }
                var atMs: Int?
                if let index = spare.firstIndex(where: { WeekWords.exact($0.text) == WeekWords.exact(decision.rest) }) {
                    atMs = spare.remove(at: index).atMs
                }
                decisions.append(WeekItem(kind: .decision, text: decision.rest, owner: "", noteId: note.id,
                                          atMs: atMs ?? WeekWords.moment(of: decision.rest, in: lines), raw: decision.rest))
            }
            var seen = Set<String>()
            for raw in DebriefMarkdown.tasks(in: debrief) where seen.insert(raw).inserted {
                let (owner, what) = owned(raw, received: note.isReceived)
                let timed = graphic?.tasks.first { WeekWords.same($0.what, what, atLeast: 0.5) }?.atMs
                tasks.append(WeekItem(kind: .task, text: what, owner: owner, noteId: note.id,
                                      atMs: timed ?? WeekWords.moment(of: what, in: lines), raw: raw))
            }
        } else {
            var seen = Set<String>()
            for task in graphic?.tasks ?? [] where seen.insert(task.what).inserted {
                tasks.append(WeekItem(kind: .task, text: task.what, owner: task.who, noteId: note.id, atMs: task.atMs, raw: task.what))
            }
        }
        decisions += spare.map {
            WeekItem(kind: .decision, text: $0.text, owner: "", noteId: note.id, atMs: $0.atMs, raw: $0.text)
        }
        return decisions + tasks
    }

    /// "[me] Call the plumber" as who and what. In somebody else's note, what is asked is asked of the person.
    static func owned(_ raw: String, received: Bool) -> (owner: String, what: String) {
        guard raw.hasPrefix("["), let close = raw.firstIndex(of: "]") else { return (received ? "You" : "", raw) }
        var owner = String(raw[raw.index(after: raw.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
        var what = String(raw[raw.index(after: close)...]).trimmingCharacters(in: CharacterSet(charactersIn: " :-"))
        if ["me", "eu", "i"].contains(owner.lowercased()) { owner = "You" }
        if what.isEmpty { what = raw }
        return (owner, what)
    }

    /// The page. `notes` is `WeekRules.notes`; `made` is what a model added for this week, if anything.
    static func page(_ notes: [Note], span: WeekSpan, made: MadeWeek?, contacts: [String], ticked: @escaping (String) -> Set<String>,
                     lines: (Note) -> [TranscriptLine], title: (Note) -> String,
                     fingerprint: (Note) -> String?, calendar: Calendar,
                     itemsOf: ((Note, [TranscriptLine]) -> [WeekItem])? = nil) -> WeekPage {
        var page = WeekPage(span: span, range: WeekDates.range(span, calendar: calendar))
        var shown = notes
        if let made {
            page.made = made.online ? .online : .apple
            page.partial = made.partial
            page.sample = made.sample
            if made.online {
                shown = []
                for note in notes {
                    switch WeekRules.leftOut(note) {
                    case .person: page.forAPerson += 1
                    case .transcriptOnly: page.transcriptOnly += 1
                    case nil: shown.append(note)
                    }
                }
            }
        }
        page.noteCount = shown.count
        page.seconds = shown.reduce(0) { $0 + ($1.run.audioSeconds ?? 0) }
        let ids = Set(shown.map(\.id))

        var said: [String: [TranscriptLine]] = [:]
        var items: [WeekItem] = []
        for note in shown {
            let words = lines(note)
            said[note.id] = words
            page.sources[note.id] = WeekSource(noteId: note.id, day: WeekDates.text(note.createdAt, "EEE", calendar: calendar),
                                               title: title(note))
            items += itemsOf?(note, words) ?? self.items(of: note, lines: words)
        }

        // What the model said is the same: the later one stands for both.
        var into: [String: String] = [:]
        let known = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for group in made?.joins ?? [] {
            let present = group.filter { known[$0] != nil }
            guard present.count > 1, let keep = present.last else { continue }
            for other in present.dropLast() { into[other] = keep }
        }

        // Said twice in the same words by the same owner: the later one stands, with both ticks.
        var decisions: [WeekPoint?] = []
        var tasks: [WeekTask?] = []
        var decisionAt: [String: Int] = [:]
        var taskAt: [String: Int] = [:]
        var ticks: [String: Set<String>] = [:]
        func isTicked(_ tick: WeekTick) -> Bool {
            if let held = ticks[tick.noteId] { return held.contains(tick.raw) }
            let held = ticked(tick.noteId)
            ticks[tick.noteId] = held
            return held.contains(tick.raw)
        }
        var extra: [String: [WeekTick]] = [:]
        for item in items where item.kind == .task {
            if let keep = into[item.id] { extra[keep, default: []].append(WeekTick(noteId: item.noteId, raw: item.raw)) }
        }
        for note in shown {
            for item in items where item.noteId == note.id && into[item.id] == nil {
                if item.kind == .decision {
                    let said = WeekWords.exact(item.text)
                    if let index = decisionAt[said] { decisions[index] = nil }
                    decisionAt[said] = decisions.count
                    decisions.append(WeekPoint(text: item.text, noteId: item.noteId, atMs: item.atMs))
                } else {
                    var all = [WeekTick(noteId: item.noteId, raw: item.raw)] + (extra[item.id] ?? [])
                    let said = item.owner + "\n" + WeekWords.exact(item.text)
                    if let index = taskAt[said], let earlier = tasks[index] {
                        all += earlier.ticks
                        tasks[index] = nil
                    }
                    taskAt[said] = tasks.count
                    var task = WeekTask(text: item.text, owner: item.owner, noteId: item.noteId,
                                        // What was shared in or imported is dated when it arrived, not
                                        // when it was said: no day is worked out from it.
                                        due: !WeekRules.recordingDayKnown(note) ? nil : WeekDue.date(in: item.text, said: note.createdAt, calendar: calendar),
                                        atMs: item.atMs, ticks: all)
                    task.done = all.contains(where: isTicked)
                    tasks.append(task)
                }
            }
        }
        page.decisions = decisions.compactMap { $0 }
        page.tasks = urgentFirst(tasks.compactMap { $0 })

        page.days = (0..<7).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: span.start) ?? span.start.addingTimeInterval(Double(offset) * 86_400)
            let there = shown.filter { calendar.isDate($0.createdAt, inSameDayAs: day) }
            return WeekDay(name: WeekDates.text(day, "EEE", calendar: calendar),
                           seconds: there.reduce(0) { $0 + ($1.run.audioSeconds ?? 0) }, count: there.count)
        }

        if let made {
            // Every note it read has to be here still, for its line at the top to be shown.
            let allHere = made.sources.keys.allSatisfy { ids.contains($0) && made.sources[$0] != "" }
            page.headline = allHere ? made.headline : ""
            page.figures = made.figures.filter { ids.contains($0.noteId) }
            page.open = made.open.filter { ids.contains($0.noteId) }
            var now: [String: String] = [:]
            for note in shown { now[note.id] = fingerprint(note) }
            // What a model did not get to is not a change.
            for id in made.unread ?? [] { now[id] = nil }
            page.older = now != made.sources
        }
        if page.figures.isEmpty { page.figures = figures(of: shown) }
        for note in shown {
            for question in note.infographic?.questions ?? []
            where !page.open.contains(where: { WeekWords.same($0.text, question.text, atLeast: 0.5) }) {
                page.open.append(WeekPoint(text: question.text, noteId: note.id, atMs: question.atMs))
            }
        }
        page.figures = Array(page.figures.prefix(3))
        page.open = Array(page.open.prefix(5))
        page.people = people(in: shown, contacts: contacts, lines: said)
        return page
    }

    /// Open before done; the dated ones by their day, earliest first; the rest as they were said.
    static func urgentFirst(_ tasks: [WeekTask]) -> [WeekTask] {
        tasks.enumerated().sorted { a, b in
            if a.element.done != b.element.done { return !a.element.done }
            switch (a.element.due, b.element.due) {
            case (let x?, let y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
    }

    /// Without a model: the numbers the notes' infographics have, one from each note in turn.
    private static func figures(of notes: [Note]) -> [WeekFigure] {
        let lists = notes.map { note in
            (note.infographic?.numbers ?? []).map { WeekFigure(value: $0.value, label: $0.label, noteId: note.id, atMs: $0.atMs) }
        }
        var out: [WeekFigure] = []
        for index in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count && out.count < 3 {
                if !out.contains(where: { $0.value == list[index].value && $0.label == list[index].label }) { out.append(list[index]) }
            }
        }
        return out
    }

    /// People the app already knows (who a note is from or was sent to, contacts, a task's owner) who are
    /// named in the week's notes.
    static func people(in notes: [Note], contacts: [String], lines: [String: [TranscriptLine]]) -> [WeekPerson] {
        var names: [String: String] = [:]
        var owned: [String: Set<String>] = [:]
        func add(_ name: String) -> String {
            let key = ProjectRules.key(name)
            if !key.isEmpty, names[key] == nil { names[key] = name }
            return key
        }
        for note in notes {
            var on = NoteIndex.certain(note)
            if let graphic = note.infographic { on += graphic.tasks.map(\.who) + graphic.steps.map(\.who) }
            if let debrief = note.run.debrief {
                on += DebriefMarkdown.tasks(in: DebriefPrompt.withoutSuggestedReply(debrief))
                    .map { self.owned($0, received: false).owner }
            }
            for name in on {
                let key = add(name)
                if !key.isEmpty { owned[note.id, default: []].insert(key) }
            }
        }
        for name in contacts { _ = add(name) }
        for skip in ["you", "me", "i", "eu", "speaker"] { names[skip] = nil }

        var found: [String: [String]] = [:]
        var spoken: Set<String> = []
        let wanted = names.mapValues { WordRules.tokens($0).map(\.key) }
        let texts = notes.map { (lines[$0.id] ?? []).map(\.text).joined(separator: " ") }
        // "Will" or "Mark" opening a sentence may be the word: such a name counts only where the week also
        // has it with a capital inside a sentence.
        var inside: Set<String> = []
        for text in texts {
            for token in WordRules.tokens(text) where CommonWords.listed.contains(token.key) && text[token.range].first?.isUppercase == true {
                let before = text[..<token.range.lowerBound].last { !$0.isWhitespace && !"\"'“‘(".contains($0) }
                if let before, !".!?…".contains(before) { inside.insert(token.key) }
            }
        }
        for (note, text) in zip(notes, texts) {
            let tokens = WordRules.tokens(text)
            let certain = Set(NoteIndex.certain(note).map { ProjectRules.key($0) })
            for (key, parts) in wanted {
                var said = false
                let unsure = parts.count == 1 && CommonWords.listed.contains(parts[0]) && !inside.contains(parts[0])
                if !unsure, let first = parts.first, tokens.count >= parts.count {
                    for start in 0...(tokens.count - parts.count) where tokens[start].key == first {
                        // A name is written with a capital: "will" and "mark" are words.
                        if tokens[start..<(start + parts.count)].map(\.key) == parts, text[tokens[start].range].first?.isUppercase == true {
                            said = true
                            break
                        }
                    }
                }
                if said { spoken.insert(key) }
                if said || certain.contains(key) || owned[note.id]?.contains(key) == true { found[key, default: []].append(note.id) }
            }
        }
        // An owner nobody said, on a note nobody sent, is a model's guess: not listed.
        let sure = Set(notes.flatMap { NoteIndex.certain($0).map { ProjectRules.key($0) } })
        var out: [WeekPerson] = []
        for (key, ids) in found where spoken.contains(key) || sure.contains(key) {
            if let name = names[key] { out.append(WeekPerson(name: name, noteIds: ids)) }
        }
        out.sort { $0.noteIds.count == $1.noteIds.count ? $0.name < $1.name : $0.noteIds.count > $1.noteIds.count }
        return Array(out.prefix(8))
    }
}
