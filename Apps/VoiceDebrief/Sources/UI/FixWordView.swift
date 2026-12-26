import SwiftUI

/// Tap a word in one line of the transcript that was heard wrongly and type the right one. The fix belongs
/// to this note, or, if the person says so, goes into Your words and is made in every note. The stored
/// transcript is kept, and nothing changes until "Fix it" is pressed.
struct FixWordView: View {
    let line: String
    let fixes: [String: String]
    /// What Your words change in every note, to show how a word reads now.
    var rules = WordRules()
    let onFix: (_ heard: String, _ right: String, _ everyNote: Bool) -> Void
    let onRemove: (_ heard: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: String?
    @State private var right = ""
    @State private var everyNote = false
    @State private var askingOrdinary = false

    private var typed: String { right.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Corrections.words(in: line), id: \.self) { word in
                        let now = rules.forNote(fixes: fixes).apply(word).text
                        Button {
                            picked = word
                            right = now
                        } label: {
                            HStack {
                                Text(word).foregroundStyle(.primary)
                                if now != word { Text("shown as \(now)").font(.footnote).foregroundStyle(.secondary) }
                                Spacer()
                                if picked == word { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            }
                        }
                    }
                } header: {
                    Text("Tap the word that is wrong, as heard")
                } footer: {
                    Text(line)
                }
                if let picked {
                    Section("What it should be") {
                        TextField("The right word", text: $right)
                            .autocorrectionDisabled()
                            .voiceInput($right)
                        Toggle("Remember this for every note", isOn: $everyNote)
                        Button("Fix it") {
                            if everyNote, OrdinaryWord.matches(picked) { askingOrdinary = true }
                            else { fix(picked, everyNote: everyNote) }
                        }
                        .disabled(typed.isEmpty || right == picked)
                        .confirmationDialog(OrdinaryWord.question(picked, typed), isPresented: $askingOrdinary,
                                            titleVisibility: .visible) {
                            Button("Change it in every note") { fix(picked, everyNote: true) }
                            Button("Only this note") { fix(picked, everyNote: false) }
                            Button("Cancel", role: .cancel) {}
                        }
                    }
                }
                if !fixes.isEmpty {
                    Section("Fixed in this note") {
                        ForEach(fixes.sorted(by: { $0.key < $1.key }), id: \.key) { heard, fixed in
                            Text("\(heard) → \(fixed)")
                        }
                        .onDelete { offsets in
                            let keys = fixes.sorted(by: { $0.key < $1.key }).map(\.key)
                            for index in offsets { onRemove(keys[index]) }
                        }
                    }
                }
                Section {} footer: {
                    Text("Without Remember, only this note changes. With it, the word and how it was heard go into Your words, and it is changed wherever it is heard that way. The original transcript is kept. Apple's speech model gives no other choices to pick from.")
                }
            }
            .navigationTitle("Fix a word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func fix(_ heard: String, everyNote: Bool) {
        onFix(heard, typed, everyNote)
        dismiss()
    }
}
