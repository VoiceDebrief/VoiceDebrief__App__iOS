import SwiftUI

/// Every note kept on this device, newest first, by day.
struct LibraryView: View {
    let session: DebriefSession
    let book: VaultBook
    /// Opens another tab: the empty Library's button opens Record.
    var go: (RootTab) -> Void = { _ in }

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
                            for index in offsets where session.canDelete(group.notes[index].id) {
                                session.store.delete(group.notes[index].id)
                                CreditLedger.shared.charge(.deleteNote, noteId: group.notes[index].id)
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
                                        ? "Record one on the Record tab: it is kept here the moment you stop, then transcribed and debriefed on this device."
                                        : "Record one on the Record tab: it is kept here the moment you stop, then transcribed on this device.")
                        Button {
                            go(.record)
                        } label: {
                            Label("Record a note", systemImage: "mic.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { VersionBadge() }
                ToolbarItem(placement: .topBarTrailing) { CreditCounter() }
            }
            .navigationDestination(for: String.self) { id in
                NoteDetailView(noteId: id, session: session, book: book)
            }
        }
    }
}
