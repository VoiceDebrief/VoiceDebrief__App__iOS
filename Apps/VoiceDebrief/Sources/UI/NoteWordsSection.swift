import SwiftUI
import UIKit

/// A note's words as shown, made once for what it was made from and not again on each redraw.
@MainActor
enum ShownWordsCache {
    /// Made again when the transcript, the note's fixes or kept words, the rules or Your words change.
    final class Entry {
        fileprivate let raw: [TranscriptLine]
        fileprivate let fixes: [String: String]
        fileprivate let kept: [String]
        fileprivate let rules: WordRules
        fileprivate let terms: [GlossaryTerm]
        let shown: ShownWords
        private(set) lazy var suggestions = WordSuggestion.find(in: shown.lines, terms: terms, keptKeys: kept)
        private(set) lazy var fingerprint = InfographicWords.fingerprint(shown.lines)
        private var texts: [TextStyle: String] = [:]

        fileprivate init(note: Note, rules: WordRules, terms: [GlossaryTerm]) {
            raw = note.run.transcript?.lines ?? []
            fixes = note.fixes ?? [:]
            kept = note.keptAsHeard ?? []
            self.rules = rules
            self.terms = terms
            shown = note.shownWords(rules)
        }

        /// The transcript as copied or shared.
        func text(of note: Note, style: TextStyle) -> String {
            if let made = texts[style] { return made }
            let made = note.transcriptText(style: style, shown: shown.lines)
            texts[style] = made
            return made
        }
    }

    private static var held: [String: Entry] = [:]

    static func of(_ note: Note, from glossary: GlossaryStore? = nil) -> Entry {
        let store = glossary ?? GlossaryStore.shared
        if let entry = held[note.id], entry.rules == store.rules, entry.terms == store.terms,
           entry.fixes == note.fixes ?? [:], entry.kept == note.keptAsHeard ?? [],
           entry.raw == note.run.transcript?.lines ?? [] {
            return entry
        }
        let entry = Entry(note: note, rules: store.rules, terms: store.terms)
        if held.count >= 4 { held = [:] }
        held[note.id] = entry
        return entry
    }
}

/// Whether a form is an ordinary word, by the app's short list and the device's dictionaries.
@MainActor
enum OrdinaryWord {
    static func matches(_ heard: String) -> Bool {
        CommonWords.isOrdinary(heard) { inADictionary($0) }
    }

    private static func inADictionary(_ word: String) -> Bool {
        let checker = UITextChecker()
        func known(_ text: String, _ language: String) -> Bool {
            checker.rangeOfMisspelledWord(in: text, range: NSRange(location: 0, length: text.utf16.count),
                                          startingAt: 0, wrap: false, language: language).location == NSNotFound
        }
        // A dictionary that passes nonsense is not on this device, and says nothing.
        return ["en_GB", "pt_PT", "pt_BR", "es_ES"].contains { !known("qzxvkj", $0) && known(word, $0) }
    }

    static func question(_ heard: String, _ right: String) -> String {
        "\u{201C}\(heard)\u{201D} is an ordinary word. Change it to \u{201C}\(right)\u{201D} in every note, wherever it is said?"
    }
}

/// What a person does with one word of one note.
@MainActor
enum NoteWords {
    /// Fixes a word. `everyNote` puts it in Your words instead, to be changed in every note.
    static func fix(_ noteId: String, store: NoteStore, heard: String, right: String, everyNote: Bool,
                    glossary: GlossaryStore? = nil) {
        guard let note = store.note(noteId) else { return }
        let key = WordRules.key(heard)
        var fixes = (note.fixes ?? [:]).filter { WordRules.key($0.key) != key }
        if everyNote {
            (glossary ?? GlossaryStore.shared).remember(right, heard: [heard])
        } else {
            fixes[heard.lowercased()] = right
        }
        store.setFixes(noteId, fixes)
        store.setKeptAsHeard(noteId, note.keptAsHeard?.filter { WordRules.key($0) != key })
    }

    static func removeFix(_ noteId: String, store: NoteStore, key: String) {
        guard let note = store.note(noteId) else { return }
        store.setFixes(noteId, (note.fixes ?? [:]).filter { WordRules.key($0.key) != key })
    }

    static func keepAsHeard(_ noteId: String, store: NoteStore, key: String) {
        guard let note = store.note(noteId), note.keptAsHeard?.contains(key) != true else { return }
        store.setKeptAsHeard(noteId, (note.keptAsHeard ?? []) + [key])
    }

    static func changeAgain(_ noteId: String, store: NoteStore, key: String) {
        guard let note = store.note(noteId) else { return }
        store.setKeptAsHeard(noteId, note.keptAsHeard?.filter { $0 != key })
    }
}

/// Under a note's transcript: what was changed in it and by what, with a way back, and words that only
/// sound like one of Your words, offered and never changed by themselves.
struct NoteWordsSection: View {
    let noteId: String
    let store: NoteStore
    let shown: ShownWords
    let suggestions: [WordSuggestion]
    @State private var asking: WordSuggestion?

    var body: some View {
        if !shown.changes.isEmpty || !shown.kept.isEmpty || !suggestions.isEmpty {
            Section {
                ForEach(shown.changes) { change in
                    row("\(change.now), heard as \(change.heard)",
                        detail: change.byHand ? "Fixed on this note" : "From Your words") {
                        if change.byHand {
                            Button("Undo this fix") { NoteWords.removeFix(noteId, store: store, key: change.key) }
                        } else {
                            Button("Keep as heard on this note") { NoteWords.keepAsHeard(noteId, store: store, key: change.key) }
                        }
                    }
                }
                ForEach(shown.kept) { change in
                    row("\(change.heard), kept as heard", detail: "Only on this note") {
                        Button("Change to \(change.now) again") { NoteWords.changeAgain(noteId, store: store, key: change.key) }
                    }
                }
                ForEach(suggestions) { suggestion in
                    row("\(suggestion.heard): did you say \(suggestion.word)?", detail: "It only sounds like one of your words") {
                        Button("Change here") { change(suggestion, everyNote: false) }
                        Button("In every note") {
                            if OrdinaryWord.matches(suggestion.heard) { asking = suggestion }
                            else { change(suggestion, everyNote: true) }
                        }
                        Button("No") { NoteWords.keepAsHeard(noteId, store: store, key: suggestion.id) }
                    }
                }
            } header: {
                Text("Words in this note")
            } footer: {
                // The question hangs on one view: on the section it would hang on every row.
                Text("The transcript as heard is kept. Sending this note in the app sends the words as shown here. Saving it to a vault and Export a copy use them as heard.")
                    .confirmationDialog(asking.map { OrdinaryWord.question($0.heard, $0.word) } ?? "",
                                        isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                        titleVisibility: .visible, presenting: asking) { suggestion in
                        Button("Change it in every note") { change(suggestion, everyNote: true) }
                        Button("Only this note") { change(suggestion, everyNote: false) }
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }
    }

    private func change(_ suggestion: WordSuggestion, everyNote: Bool) {
        NoteWords.fix(noteId, store: store, heard: suggestion.heard, right: suggestion.word, everyNote: everyNote)
    }

    private func row<Buttons: View>(_ title: String, detail: String,
                                    @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 16) { buttons() }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderless)
        }
    }
}
