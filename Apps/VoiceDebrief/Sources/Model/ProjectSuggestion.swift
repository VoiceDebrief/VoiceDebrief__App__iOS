import Foundation

/// "Put in Work?", by plain rules on this device: no model, nothing sent, nothing kept but the person's answer.
/// Quiet unless exactly one project fits. It only asks; nothing is put anywhere by it.
enum ProjectSuggestion {
    /// Only a note this new is asked about.
    static let newFor: TimeInterval = 7 * 86_400
    /// A project needs this many earlier notes before anything is said about it.
    static let fewestNotes = 2
    /// This many words the project's notes share, and others do not, make a fit.
    static let fewestWords = 3

    /// Words too common to say anything about a project (folded: no accents).
    private static let common: Set<String> = [
        "about", "after", "again", "also", "because", "been", "before", "being", "call", "cannot", "could", "does",
        "doing", "done", "down", "from", "going", "good", "have", "hello", "here", "into", "just", "know", "like",
        "little", "make", "maybe", "meeting", "more", "much", "need", "needs", "next", "note", "okay", "only",
        "other", "over", "really", "right", "said", "same", "should", "some", "something", "still", "sure", "take",
        "than", "thank", "thanks", "that", "their", "them", "then", "there", "these", "they", "thing", "things",
        "think", "this", "those", "time", "today", "tomorrow", "very", "want", "week", "well", "were", "what",
        "when", "where", "which", "will", "with", "would", "yeah", "yesterday", "your", "monday", "tuesday",
        "wednesday", "thursday", "friday", "saturday", "sunday",
        "agora", "ainda", "amanha", "aqui", "assim", "como", "coisa", "depois", "entao", "essa", "esse", "esta",
        "este", "fazer", "hoje", "isso", "isto", "mais", "mesmo", "muito", "nota", "obrigado", "para", "pela",
        "pelo", "pode", "porque", "quando", "semana", "tambem", "temos", "tudo", "vamos", "voce",
    ]

    /// The note's words, folded, in order.
    static func spoken(_ note: Note) -> [String] {
        let text = (note.run.transcript?.lines ?? []).map { Note.withoutHesitations($0.text) }.joined(separator: " ")
        return NoteSearch.fold(NoteSearch.flat(text))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func telling(_ words: [String]) -> Set<String> {
        Set(words.filter { $0.count >= 4 && !common.contains($0) && $0.contains(where: \.isLetter) })
    }

    /// Whether the note is one to ask about at all.
    static func mayAsk(_ note: Note, projects: [Project], now: Date) -> Bool {
        note.projectAsked != true
            && ProjectRules.projects(of: note, in: projects).isEmpty
            && !note.processing
            && note.run.transcript?.isEmpty == false
            && now.timeIntervalSince(note.createdAt) <= newFor
    }

    static func suggest(for note: Note, among notes: [Note], projects: [Project], contacts: [String],
                        now: Date = Date()) -> Project? {
        guard !projects.isEmpty, mayAsk(note, projects: projects, now: now) else { return nil }
        let earlier = notes.filter { $0.id != note.id && $0.createdAt < note.createdAt }
        let index = NoteIndex.make(earlier + [note], contacts: contacts)
        let words = spoken(note)
        let said = " " + words.joined(separator: " ") + " "
        // Who the new note is from or to, and anyone on an earlier note whose name it says.
        var people = index.byNote[note.id] ?? []
        for person in index.people where person.id.count >= 3 && said.contains(" \(person.id) ") {
            people.insert(person.id)
        }
        let own = telling(words)
        let theirWords = Dictionary(uniqueKeysWithValues: earlier.map { ($0.id, telling(spoken($0))) })
        let fits = projects.filter { project in
            var inside: [Note] = []
            var outside: [Note] = []
            for other in earlier {
                if other.projectIds?.contains(project.id) == true { inside.append(other) } else { outside.append(other) }
            }
            guard inside.count >= fewestNotes else { return false }
            let elsewhere = outside.filter { !ProjectRules.projects(of: $0, in: projects).isEmpty }
            // A person: on two or more of this project's notes, on none of another project's, and more on this
            // project's than on the notes not sorted at all.
            let person = people.contains { key in
                let on = { (other: Note) in index.byNote[other.id]?.contains(key) == true }
                let here = inside.filter(on).count
                return here >= fewestNotes && !elsewhere.contains(where: on) && here > outside.filter(on).count
            }
            if person { return true }
            // Words: each in two or more of this project's notes, in none of another project's, and in no more
            // than one in five of the notes outside this one.
            let shared = own.filter { word in
                let has = { (other: Note) in theirWords[other.id]?.contains(word) == true }
                return inside.filter(has).count >= fewestNotes && !elsewhere.contains(where: has)
                    && outside.filter(has).count * 5 <= outside.count
            }
            return shared.count >= fewestWords
        }
        return fits.count == 1 ? fits[0] : nil
    }
}
