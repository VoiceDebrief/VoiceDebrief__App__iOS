import Foundation

/// Search in Notes: every word asked for must be somewhere in the note (its title, the line added to it, its
/// debrief, clean text, transcript or who it was sent to), ignoring case and accents. It runs on the device;
/// the words asked for are never written down.
enum NoteSearch {
    enum Place: Equatable, Sendable { case title, line, from, debrief, clean, transcript, heard, sentTo, project }

    /// One part of a note: as shown (on one line), and folded for comparing.
    struct Field: Sendable {
        let place: Place
        let text: String
        let folded: String

        init?(_ place: Place, _ raw: String) {
            let flat = NoteSearch.flat(raw)
            guard !flat.isEmpty else { return nil }
            self.place = place
            self.text = flat
            self.folded = NoteSearch.fold(flat)
        }
    }

    struct Match: Equatable, Sendable {
        /// The words around the first one that is not in the title; nil when the title says it all.
        var snippet: String?
    }

    /// "No notes match" is said only of the words that were searched, never of the ones being typed.
    static func saysNoMatch(words: [String], searched: [String]?, found: Int) -> Bool {
        !words.isEmpty && words == searched && found == 0
    }

    private static var comparing: String.CompareOptions { [.caseInsensitive, .diacriticInsensitive, .widthInsensitive] }

    static func fold(_ text: String) -> String {
        text.folding(options: comparing, locale: nil)
    }

    /// One line, single spaces, and one kind of apostrophe, so that what is typed meets what was written.
    static func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// The words asked for, folded, each once, without the punctuation around them.
    static func words(in query: String) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for piece in fold(flat(query)).split(separator: " ") {
            let trimmed = String(piece).trimmingCharacters(in: .punctuationCharacters)
            let word = trimmed.isEmpty ? String(piece) : trimmed
            if seen.insert(word).inserted { out.append(word) }
        }
        return out
    }

    /// The parts of a note, in the order a matching line is taken from them. The added line is not part of the
    /// note's own record, so the caller gives it. The debrief's headings are left out: every debrief has them.
    static func fields(of note: Note, line: String?, rules: WordRules = .none) -> [Field] {
        let title = note.title(using: rules)
        var out: [Field?] = [Field(.title, title)]
        if title != note.title { out.append(Field(.title, note.title)) }
        if let line { out.append(Field(.line, line)) }
        if let name = note.fromName { out.append(Field(.from, name)) }
        if let debrief = note.run.debrief {
            let body = DebriefMarkdown.blocks(debrief).compactMap { block -> String? in
                switch block {
                case .heading: return nil
                case .bullet(let text), .paragraph(let text): return text
                }
            }
            out.append(Field(.debrief, body.joined(separator: " ")))
        }
        if let clean = note.clean { out.append(Field(.clean, clean.text)) }
        if let lines = note.run.transcript?.lines {
            let shown = note.shownWords(rules)
            out.append(Field(.transcript, shown.text))
            // Found by the word as heard too, where it is shown another way.
            if !shown.changes.isEmpty {
                out.append(Field(.heard, lines.map { Note.withoutHesitations($0.text) }.joined(separator: " ")))
            }
        }
        var names: Set<String> = []
        for send in note.sends ?? [] where names.insert(send.to).inserted {
            out.append(Field(.sentTo, send.to))
        }
        return out.compactMap { $0 }
    }

    /// Nil unless every word is in one of the fields. `words` come from `words(in:)`.
    static func match(_ fields: [Field], words: [String]) -> Match? {
        var snippet: String?
        for word in words {
            guard let found = fields.first(where: { $0.folded.range(of: word, options: .literal) != nil }) else { return nil }
            if snippet == nil, found.place != .title { snippet = line(from: found, word: word) }
        }
        return Match(snippet: snippet)
    }

    private static func line(from field: Field, word: String) -> String {
        if field.place == .sentTo { return "Sent to \(field.text)" }
        if field.place == .from { return "From \(field.text)" }
        if field.place == .project { return "Project: \(field.text)" }
        let range = field.text.range(of: word, options: comparing)
            ?? field.text.startIndex..<field.text.startIndex
        let found = snippet(of: field.text, around: range)
        return field.place == .heard ? "Heard: " + found : found
    }

    /// The words either side of what was found, cut between words, with a mark where text is left out.
    static func snippet(of text: String, around range: Range<String.Index>, before: Int = 30, after: Int = 60) -> String {
        var start = text.index(range.lowerBound, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
        var end = text.index(range.upperBound, offsetBy: after, limitedBy: text.endIndex) ?? text.endIndex
        if start > text.startIndex, let space = text[start..<range.lowerBound].firstIndex(of: " ") {
            start = text.index(after: space)
        }
        if end < text.endIndex, let space = text[range.upperBound..<end].lastIndex(of: " ") {
            end = space
        }
        var out = String(text[start..<end])
        if start > text.startIndex { out = "…" + out }
        if end < text.endIndex { out += "…" }
        return out
    }
}

/// Searches away from the main thread, so that typing is never held up, and keeps each note's folded text
/// until the note changes.
actor NoteSearcher {
    private var cache: [String: (note: Note, fields: [NoteSearch.Field])] = [:]
    /// The rules the held text was made with.
    private var rules = WordRules()

    /// The notes whose text is held.
    var cachedIds: Set<String> { Set(cache.keys) }

    /// The notes that match, by id. Nil if a newer search cancelled this one. `root` is the library's folder:
    /// the added line is read from the note's own folder each time, because it can be removed. `projects` gives
    /// the names of the projects a note is in; they are added each time, because they can be renamed.
    func search(_ words: [String], in notes: [Note], root: URL, rules: WordRules = .none,
                projects: [Project] = []) -> [String: NoteSearch.Match]? {
        if rules != self.rules {
            self.rules = rules
            cache = [:]
        }
        // A deleted note's text is not kept.
        let present = Set(notes.map(\.id))
        cache = cache.filter { present.contains($0.key) }
        var out: [String: NoteSearch.Match] = [:]
        for note in notes {
            if Task.isCancelled { return nil }
            var fields: [NoteSearch.Field]
            if let kept = cache[note.id], kept.note == note {
                fields = kept.fields
            } else {
                fields = NoteSearch.fields(of: note, line: nil, rules: rules)
                cache[note.id] = (note, fields)
            }
            let file = root.appending(path: note.id, directoryHint: .isDirectory).appending(path: "line.txt")
            if let data = try? Data(contentsOf: file),
               let line = NoteSearch.Field(.line, String(decoding: data, as: UTF8.self)) {
                fields.insert(line, at: min(1, fields.count))
            }
            fields += ProjectRules.projects(of: note, in: projects).compactMap { NoteSearch.Field(.project, $0.name) }
            if let match = NoteSearch.match(fields, words: words) { out[note.id] = match }
        }
        return out
    }
}
