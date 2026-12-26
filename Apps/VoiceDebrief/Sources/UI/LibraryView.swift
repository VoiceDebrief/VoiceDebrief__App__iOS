import SwiftUI

/// Notes: every note kept on this device, newest first, by day.
struct LibraryView: View {
    let session: DebriefSession
    @Environment(\.features) private var features
    let book: VaultBook
    /// Opens another part: the empty list's button opens Record.
    var go: (RootTab) -> Void = { _ in }
    /// The note a swipe asked to delete, waiting for the answer: a swipe asks first, as the note page does,
    /// because the recording goes with it.
    @State private var deleting: String?
    @State private var query = ""
    @State private var path = NavigationPath()
    /// Only the voice notes from other apps. A screenshots launch may open with it on.
    @State private var receivedOnly = LaunchOptions.screen() == .libraryReceived
    @State private var searcher = NoteSearcher()
    /// The last search's words and result; nil when nothing is being searched for.
    @State private var searched: Searched?

    private struct Searched {
        let words: [String]
        let matches: [String: NoteSearch.Match]
    }

    /// A search is made again when the words change, or a note does.
    private struct Asked: Equatable {
        let words: [String]
        let notes: [Note]
        let rules: WordRules
    }

    private var words: [String] { NoteSearch.words(in: query) }

    private var hasReceived: Bool { session.store.notes.contains(where: \.isReceived) }

    /// All the notes, or those the search found; only received ones with that filter on.
    private var shown: [Note] {
        let notes = receivedOnly && hasReceived ? session.store.notes.filter(\.isReceived) : session.store.notes
        guard !words.isEmpty, let searched else { return notes }
        return notes.filter { searched.matches[$0.id] != nil }
    }

    private func search() async {
        let words = self.words
        guard !words.isEmpty else {
            searched = nil
            // Nothing is being searched for: let go of the notes' text.
            searcher = NoteSearcher()
            return
        }
        // Wait for a pause in the typing; the next letter cancels this.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let found = await searcher.search(words, in: session.store.notes, root: session.store.root,
                                          rules: GlossaryStore.shared.rules)
        guard !Task.isCancelled, let found else { return }
        searched = Searched(words: words, matches: found)
    }

    /// Over an empty list: what to do first, or that the search found nothing.
    @ViewBuilder private var emptyState: some View {
        if session.store.notes.isEmpty {
            // What this place is for, then the one thing to do (issue 046).
            VStack(spacing: DS.Space.s) {
                ContentUnavailableView("No notes yet", systemImage: "waveform",
                                       description: Text("Record one on Record. " + WorkPlaceText.afterStop(DebriefReach.current)))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    go(.record)
                } label: {
                    Label("Record a note", systemImage: "mic.fill")
                        .foregroundStyle(DS.Palette.navy)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
            }
        } else if NoteSearch.saysNoMatch(words: words, searched: searched?.words, found: shown.count) {
            ContentUnavailableView("No notes match", systemImage: "magnifyingglass",
                                   description: Text("Search looks in titles, transcripts, debriefs, clean text, added lines, who a note is from and who it was sent to. Try fewer words."))
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if hasReceived {
                    Picker("Show", selection: $receivedOnly) {
                        Text("All").tag(false)
                        Text("Received").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                ForEach(NoteGrouping.byDay(shown), id: \.label) { group in
                    Section(group.label) {
                        ForEach(group.notes) { note in
                            NavigationLink(value: note.id) {
                                NoteRow(note: note, working: session.workingText(for: note.id),
                                        recording: session.isRecordingNote(note.id),
                                        match: words.isEmpty ? nil : searched?.matches[note.id]?.snippet)
                            }
                            // Not while it is being recorded, written up or compressed (audit M1).
                            .deleteDisabled(!session.canDelete(note.id))
                        }
                        .onDelete { offsets in
                            if let index = offsets.first, session.canDelete(group.notes[index].id) {
                                deleting = group.notes[index].id
                            }
                        }
                    }
                }
            }
            // An empty list has a plain white ground of its own, a band down the middle of an iPad.
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .readableWidth()
            .overlay { emptyState }
            .alert("Delete this note from this device?", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                Button("Delete the note and its recording", role: .destructive) {
                    if let id = deleting, session.canDelete(id) {
                        session.store.delete(id)
                        CreditLedger.shared.charge(.deleteNote, noteId: id)
                    }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("A copy saved to a vault stays in the vault.")
            }
            .navigationTitle("Notes")
            .onChange(of: NoteOpener.shared.noteId, initial: true) { _, id in
                guard let id else { return }
                var opened = NavigationPath()
                opened.append(id)
                path = opened
                // Cleared after this update, so that the tab switch in `RootView` has seen it.
                Task { @MainActor in NoteOpener.shared.noteId = nil }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your notes")
            .task(id: Asked(words: words, notes: session.store.notes, rules: GlossaryStore.shared.rules)) { await search() }
            // A count of searches, never the words.
            .onChange(of: words.isEmpty) { _, empty in
                if !empty { UsageLog.shared.action("notes.search") }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { VersionBadge() }
                if features.shows(.credit) {
                    ToolbarItem(placement: .topBarTrailing) { CreditCounter() }
                }
            }
            .navigationDestination(for: String.self) { id in
                NoteDetailView(noteId: id, session: session, book: book)
                    // A view of its own for each note: what is on screen for one does not carry to the next.
                    .id(id)
            }
        }
    }
}
