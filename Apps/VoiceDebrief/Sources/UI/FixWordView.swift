import SwiftUI

/// Tap a word in one line of the transcript that was heard wrongly and type the right one. The fix
/// belongs to this note only, the original transcript is kept, and the right word is added to
/// Your words so it is not forgotten. Nothing changes until "Fix it" is pressed.
struct FixWordView: View {
    let line: String
    let fixes: [String: String]
    let onFix: (_ heard: String, _ right: String) -> Void
    let onRemove: (_ heard: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: String?
    @State private var right = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Corrections.words(in: line), id: \.self) { word in
                        Button {
                            picked = word
                            right = fixes[word.lowercased()] ?? word
                        } label: {
                            HStack {
                                Text(word).foregroundStyle(.primary)
                                Spacer()
                                if picked == word { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            }
                        }
                    }
                } header: {
                    Text("Tap the word that is wrong")
                } footer: {
                    Text(line)
                }
                if let picked {
                    Section("What it should be") {
                        TextField("The right word", text: $right)
                            .autocorrectionDisabled()
                            .voiceInput($right)
                        Button("Fix it") {
                            onFix(picked, right.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                        .disabled(right.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || right == picked)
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
                    Text("Only this note changes, and the original transcript is kept. The right word is also added to Your words. Apple's speech model gives no other choices to pick from.")
                }
            }
            .navigationTitle("Fix a word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
