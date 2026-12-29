import Foundation

/// Somebody a note is from, was sent to, or gives a task to.
struct NotePerson: Identifiable, Hashable, Sendable {
    /// The name as it is compared (`ProjectRules.key`).
    let id: String
    let name: String
}

/// Who is on which note, made once when the notes change.
struct NoteIndex: Equatable, Sendable {
    /// Those on at least one note, by name.
    var people: [NotePerson] = []
    var byNote: [String: Set<String>] = [:]

    /// The names a note is certain about: who it is from, and who it was sent to.
    static func certain(_ note: Note) -> [String] {
        (note.fromName.map { [$0] } ?? []) + (note.sends ?? []).map(\.to)
    }

    /// A name in an infographic (a task's owner, who does a step) counts only when it is exactly a name already
    /// known from a note or a contact. Anything else ("I", "the team", a name the model guessed) is left out.
    static func make(_ notes: [Note], contacts: [String]) -> NoteIndex {
        var names: [String: String] = [:]
        // Newest first, so that the latest spelling is the one shown.
        for note in notes.sorted(by: { $0.createdAt > $1.createdAt }) {
            for name in certain(note) {
                let key = ProjectRules.key(name)
                if !key.isEmpty, names[key] == nil { names[key] = name }
            }
        }
        for name in contacts {
            let key = ProjectRules.key(name)
            if !key.isEmpty, names[key] == nil { names[key] = name }
        }
        var byNote: [String: Set<String>] = [:]
        var used: Set<String> = []
        for note in notes {
            var on = Set(certain(note).map { ProjectRules.key($0) })
            if let graphic = note.infographic {
                for who in graphic.tasks.map(\.who) + graphic.steps.map(\.who) {
                    let key = ProjectRules.key(who)
                    if names[key] != nil { on.insert(key) }
                }
            }
            on.remove("")
            if !on.isEmpty {
                byNote[note.id] = on
                used.formUnion(on)
            }
        }
        let people = used.compactMap { key in names[key].map { NotePerson(id: key, name: $0) } }
            .sorted { $0.id < $1.id }
        return NoteIndex(people: people, byNote: byNote)
    }

    func name(_ key: String) -> String { people.first { $0.id == key }?.name ?? key }
}

enum DateFilter: Equatable, Sendable {
    case today, week, month
    /// Two days, both included, in either order.
    case range(Date, Date)

    /// From the start of the first day to the start of the day after the last.
    func interval(now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        func days(_ from: Date, _ to: Date) -> (start: Date, end: Date) {
            let start = calendar.startOfDay(for: from)
            let last = calendar.startOfDay(for: to)
            return (start, calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400))
        }
        switch self {
        case .today:
            return days(now, now)
        case .week, .month:
            let unit: Calendar.Component = self == .week ? .weekOfYear : .month
            guard let whole = calendar.dateInterval(of: unit, for: now) else { return days(now, now) }
            return (whole.start, whole.end)
        case .range(let one, let other):
            return days(min(one, other), max(one, other))
        }
    }

    var label: String {
        switch self {
        case .today: return String(localized: "Today")
        case .week: return String(localized: "This week")
        case .month: return String(localized: "This month")
        case .range(let one, let other):
            let style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
            return String(localized: "dates.range", defaultValue: "\(min(one, other).formatted(style)) to \(max(one, other).formatted(style))")
        }
    }
}

/// What narrows Notes, besides the typed words.
struct NoteFilter: Equatable, Sendable {
    var project: String?
    /// A `NotePerson`'s id.
    var person: String?
    var date: DateFilter?
    var received = false
    /// Just these notes: those a question's list was cut from.
    var only: Set<String>? = nil

    var isNarrowing: Bool { project != nil || person != nil || date != nil || received || only != nil }

    func apply(_ notes: [Note], index: NoteIndex, now: Date = Date(), calendar: Calendar = .current) -> [Note] {
        guard isNarrowing else { return notes }
        let span = date?.interval(now: now, calendar: calendar)
        return notes.filter { note in
            if received, !note.isReceived { return false }
            if let only, !only.contains(note.id) { return false }
            if let project, note.projectIds?.contains(project) != true { return false }
            if let person, index.byNote[note.id]?.contains(person) != true { return false }
            if let span, note.createdAt < span.start || note.createdAt >= span.end { return false }
            return true
        }
    }

    /// Said when nothing matches: everything that is narrowing the list.
    func narrowedBy(projectName: String?, personName: String?, words: [String]) -> String {
        var parts: [String] = []
        if only != nil { parts.append(String(localized: "the notes from your question")) }
        if received { parts.append(String(localized: "received notes only")) }
        if let projectName { parts.append(String(localized: "the project \(projectName)")) }
        if let personName { parts.append(String(localized: "the person \(personName)")) }
        if let date { parts.append(String(localized: "the date (\(date.label))")) }
        if !words.isEmpty { parts.append(String(localized: "the words \"\(words.joined(separator: " "))\"")) }
        return String(localized: "Narrowed by \(parts.joined(separator: ", ")).")
    }
}
