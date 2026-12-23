import SwiftUI

/// Every note kept on this device, newest first, by day.
struct LibraryView: View {
    let session: DebriefSession
    @Environment(\.features) private var features
    let book: VaultBook
    /// Opens another tab: the empty Library's button opens Record.
    var go: (RootTab) -> Void = { _ in }
    /// The note a swipe asked to delete, waiting for the answer: a swipe asks first, as the note page does,
    /// because the recording goes with it.
    @State private var deleting: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(NoteGrouping.byDay(session.store.notes), id: \.label) { group in
                    Section(group.label) {
                        ForEach(group.notes) { note in
                            NavigationLink(value: note.id) {
                                NoteRow(note: note, working: session.workingText(for: note.id))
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
            .readableWidth()
            .overlay {
                if session.store.notes.isEmpty {
                    // What this place is for, then the one thing to do (issue 046).
                    VStack(spacing: DS.Space.s) {
                        DSEmptyState(tab: .library, title: "No notes yet",
                                     message: DebriefReach.current.canDebrief
                                        ? "Record one on the Home tab: it is kept here the moment you stop, then transcribed and debriefed on this device."
                                        : "Record one on the Home tab: it is kept here the moment you stop, then transcribed on this device.")
                        Button {
                            go(.record)
                        } label: {
                            Label("Record a note", systemImage: "mic.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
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
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { VersionBadge() }
                if features.shows(.credit) {
                    ToolbarItem(placement: .topBarTrailing) { CreditCounter() }
                }
            }
            .navigationDestination(for: String.self) { id in
                NoteDetailView(noteId: id, session: session, book: book)
            }
        }
    }
}
