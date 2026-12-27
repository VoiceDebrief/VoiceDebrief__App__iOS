import SwiftUI

/// The speaker's own words: names and terms, spelled right, and how each tends to be heard.
struct GlossaryView: View {
    private let glossary = GlossaryStore.shared
    private let recipients = RecipientStore.shared
    @State private var word = ""
    @State private var heardAs = ""
    @State private var search = ""
    @State private var editing: GlossaryTerm?
    @State private var askingFor: String?

    /// The list is searched once it is longer than this.
    static let searchFrom = 8

    private var shown: [GlossaryTerm] {
        let wanted = WordRules.key(search)
        guard !wanted.isEmpty, glossary.terms.count > Self.searchFrom else { return glossary.terms }
        return glossary.terms.filter { term in
            ([term.word] + term.heardForms).contains { WordRules.key($0).contains(wanted) }
        }
    }

    /// Contacts of this app whose name is not yet one of the words.
    private var contactNames: [String] {
        var seen = Set(glossary.terms.map { WordRules.key($0.word) })
        return recipients.added.map(\.name).filter { seen.insert(WordRules.key($0)).inserted }
    }

    var body: some View {
        Form {
            addSection
            listSection
            if !contactNames.isEmpty {
                Section {
                    ForEach(contactNames, id: \.self) { name in
                        Button { glossary.add(name, heardAs: []) } label: { Label("Add \(name)", systemImage: "plus.circle") }
                    }
                } header: {
                    Text("From your contacts in this app")
                }
            }
        }
        .readableWidth()
        .navigationTitle("Your words")
        .sheet(item: $editing) { WordEditView(term: $0) }
    }

    private var forms: [String] { Glossary.variants(from: heardAs).filter { $0 != word.trimmingCharacters(in: .whitespaces) } }

    private var addSection: some View {
        Section {
            TextField("A word or name you use", text: $word)
                .voiceInput($word)
                .autocorrectionDisabled()
            TextField("Heard as (optional, separated by commas)", text: $heardAs)
                .voiceInput($heardAs)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Add") {
                if let ordinary = forms.first(where: { OrdinaryWord.matches($0) }) { askingFor = ordinary }
                else { add(ordinaryToo: true) }
            }
            .disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
            .confirmationDialog(OrdinaryWord.question(askingFor ?? "", word),
                                isPresented: Binding(get: { askingFor != nil }, set: { if !$0 { askingFor = nil } }),
                                titleVisibility: .visible) {
                Button("Change it in every note") { add(ordinaryToo: true) }
                Button("Add, but do not change ordinary words") { add(ordinaryToo: false) }
                Button("Cancel", role: .cancel) {}
            }
        } footer: {
            Text("A way it is heard that you give here is changed to your word in transcripts shown, searched, shared and emailed on this device, old notes too, in the text a new debrief or infographic is written from, and in a note you send in the app. The transcript as heard is kept: saving to a vault and Export a copy use it. This does not change what the speech model hears.")
        }
    }

    private func add(ordinaryToo: Bool) {
        let all = forms
        let change = all.filter { ordinaryToo || !OrdinaryWord.matches($0) }
        if change.isEmpty {
            glossary.add(word, heardAs: all)
        } else {
            glossary.remember(word, heard: change)
            let hints = all.filter { !change.contains($0) }
            if !hints.isEmpty { glossary.add(word, heardAs: hints) }
        }
        word = ""
        heardAs = ""
    }

    private var listSection: some View {
        Section("Your words") {
            if glossary.terms.isEmpty {
                Text("None yet. Add the names and terms you say that get written down wrongly, such as a person or a company. Say how one is heard and it is put right in your notes.")
                    .foregroundStyle(.secondary)
            }
            if glossary.terms.count > Self.searchFrom {
                TextField("Search your words", text: $search)
                    .autocorrectionDisabled()
            }
            ForEach(shown) { term in
                Button { editing = term } label: { row(term) }
            }
            .onDelete { offsets in
                let list = shown
                for term in offsets.map({ list[$0] }) {
                    glossary.remove(term)
                    CreditLedger.shared.charge(.removeWord)
                }
            }
        }
    }

    private func row(_ term: GlossaryTerm) -> some View {
        let changed = term.heardForms.filter { term.changesEverywhere($0) }
        let hints = term.heardForms.filter { !term.changesEverywhere($0) }
        return VStack(alignment: .leading, spacing: 2) {
            Text(term.word).foregroundStyle(Color.primary)
            if !changed.isEmpty {
                Text("Heard as: \(changed.joined(separator: ", "))")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            if !hints.isEmpty {
                Text("Hint only, not changed: \(hints.joined(separator: ", "))")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
    }
}

/// One word: its spelling, and which of the ways it is heard are changed in every note.
private struct WordEditView: View {
    let term: GlossaryTerm
    @Environment(\.dismiss) private var dismiss
    @State private var word: String
    @State private var forms: [HeardForm]
    @State private var more = ""
    @State private var asking: HeardForm?

    struct HeardForm: Identifiable, Equatable {
        let text: String
        var change: Bool
        var id: String { text }
    }

    init(term: GlossaryTerm) {
        self.term = term
        _word = State(initialValue: term.word)
        _forms = State(initialValue: term.heardForms.map { HeardForm(text: $0, change: term.changesEverywhere($0)) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("The word") {
                    TextField("The word", text: $word)
                        .autocorrectionDisabled()
                }
                Section {
                    ForEach(forms) { form in
                        Toggle(form.text, isOn: binding(form))
                    }
                    .onDelete { forms.remove(atOffsets: $0) }
                    TextField("Another way it is heard", text: $more)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Add it") { addMore() }
                        .disabled(more.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Heard as")
                } footer: {
                    Text("Switched on: changed to this word in every note. Off: only a hint for the clean text. Swipe one to remove it.")
                }
                Section {
                    Button("Remove this word", role: .destructive) {
                        GlossaryStore.shared.remove(term)
                        CreditLedger.shared.charge(.removeWord)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog(OrdinaryWord.question(asking?.text ?? "", word),
                                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { form in
                Button("Change it in every note") { set(form, true) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func binding(_ form: HeardForm) -> Binding<Bool> {
        Binding(get: { forms.first { $0.id == form.id }?.change ?? false },
                set: { on in
                    if on, OrdinaryWord.matches(form.text) { asking = form }
                    else { set(form, on) }
                })
    }

    private func set(_ form: HeardForm, _ on: Bool) {
        guard let index = forms.firstIndex(where: { $0.id == form.id }) else { return }
        forms[index].change = on
    }

    /// A form typed is changed in every note, after the question where it is an ordinary word.
    private func addMore() {
        let text = more.trimmingCharacters(in: .whitespaces)
        more = ""
        guard !text.isEmpty, !forms.contains(where: { $0.text == text }) else { return }
        let form = HeardForm(text: text, change: false)
        forms.append(form)
        if OrdinaryWord.matches(text) { asking = form } else { set(form, true) }
    }

    private func save() {
        let name = word.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = forms
        // Typed and not yet added: kept, and changed only where no question would be needed.
        let typed = more.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty, !all.contains(where: { $0.text == typed }) {
            all.append(HeardForm(text: typed, change: !OrdinaryWord.matches(typed)))
        }
        all.removeAll { $0.text == name }
        let changes = all.filter(\.change).map(\.text)
        GlossaryStore.shared.replace(term, with: GlossaryTerm(word: name, heardAs: all.map(\.text),
                                                              changes: changes.isEmpty ? nil : changes, chosen: true))
        dismiss()
    }
}
