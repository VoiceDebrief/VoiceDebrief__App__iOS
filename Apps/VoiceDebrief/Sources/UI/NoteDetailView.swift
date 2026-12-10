import SwiftUI

/// One note. It opens the moment a recording stops and fills in as the transcript and the debrief
/// arrive; later it is how a note in the library is read.
struct NoteDetailView: View {
    let noteId: String
    let session: DebriefSession
    let book: VaultBook
    @AppStorage("vd.localeId") private var localeId = ""
    @State private var confirmingDelete = false
    @State private var player = NotePlayer()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let note = session.store.note(noteId) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        // The gist first: the debrief's one sentence is the heading, the date beneath it.
                        if let gist = oneSentence(note) {
                            Text(gist)
                                .font(DS.TypeScale.title)
                                .textSelection(.enabled)
                            Text(note.createdAt.formatted(date: .abbreviated, time: .shortened) + " · " + meta(note))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.title3.weight(.semibold))
                            Text(meta(note))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let working = session.workingText(for: noteId) {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(working)
                        }
                    } else if note.processing {
                        Label(session.store.audioURL(for: noteId) != nil
                              ? "This note was interrupted before it finished. The recording is kept."
                              : "This note was interrupted and has no recording.", systemImage: Icon.warning)
                            .foregroundStyle(DS.Palette.amber)
                            .font(.callout)
                    } else {
                        Label("Kept on this device", systemImage: Icon.onDevice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let last = note.saves?.last {
                            Label("Saved to the vault \(last.vaultName), \(last.at.formatted(date: .omitted, time: .shortened))", systemImage: Icon.inVault)
                                .font(.footnote)
                                .foregroundStyle(DS.Palette.indigo)
                        }
                        ForEach(Array((note.sends ?? []).enumerated()), id: \.offset) { _, sent in
                            Label("Sent to \(sent.to), \(sent.at.formatted(date: .omitted, time: .shortened))", systemImage: Icon.sent)
                                .font(.footnote)
                                .foregroundStyle(DS.Palette.green)
                        }
                        if let why = note.saveProblem {
                            Label("Not saved to a vault: \(why)", systemImage: Icon.failed)
                                .font(.footnote)
                                .foregroundStyle(DS.Palette.red)
                        }
                    }
                    if let problem = session.store.problem {
                        Label(problem, systemImage: Icon.failed).foregroundStyle(DS.Palette.red).font(.callout)
                    }
                }

                if let url = session.store.audioURL(for: noteId), session.workingText(for: noteId) == nil, !isRecording(noteId) {
                    PlayerSection(url: url, player: player)
                }

                if let why = noDebriefReason(note) {
                    Section("Debrief") {
                        Label(why, systemImage: "text.bubble")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                RunSections(run: note.run, oneSentenceShown: oneSentence(note) != nil,
                            onLine: session.store.audioURL(for: noteId) == nil ? nil : { player.play(fromMs: $0) })

                if let transcript = note.run.transcript, !transcript.isEmpty, session.workingText(for: noteId) == nil {
                    CleanTextSection(note: note, store: session.store)
                }

                if note.run.transcript != nil, !note.processing || session.workingText(for: noteId) == nil {
                    SaveToVaultSection(note: note, audioURL: session.store.audioURL(for: noteId), book: book)
                }

                Section {
                    Button(rerunTitle(note)) {
                        session.reprocess(noteId, localeId: localeId)
                    }
                    .disabled(session.isBusy || localeId.isEmpty)
                    Button("Delete from this device", role: .destructive) {
                        confirmingDelete = true
                    }
                    .disabled(!session.canDelete(noteId))
                } footer: {
                    Text(rerunFooter(note))
                }
            }
            .readableWidth()
            .safeAreaInset(edge: .bottom) {
                if offersSend(note) { SendBar(noteId: noteId, session: session) }
            }
            .navigationTitle("Note")
            .toolbar {
                // One way to send (the bar below). A copy that leaves the app is out of the way, and says so.
                if let transcript = note.run.transcript, !transcript.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if let debrief = note.run.debrief, !debrief.isEmpty {
                                DebriefShareButton(debrief: debrief)
                            }
                            ShareLink(item: note.run.markdown) {
                                Label("Export a copy (leaves the app unencrypted)", systemImage: "square.and.arrow.up")
                            }
                        } label: {
                            Label("More actions for this note", systemImage: "ellipsis.circle")
                        }
                        .accessibilityHint("Exporting a copy leaves VoiceDebrief unencrypted")
                    }
                }
            }
            .task(id: noteId) {
                // Opening a finished note to read it is charged, once in a session. A note that opens
                // itself while it is still being made is not.
                if !note.processing, session.workingText(for: noteId) == nil {
                    CreditLedger.shared.chargeOnce(.readNote, noteId: noteId)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear { player.stop() }
            .alert("Delete this note from this device?", isPresented: $confirmingDelete) {
                Button("Delete the note and its recording", role: .destructive) {
                    session.store.delete(noteId)
                    CreditLedger.shared.charge(.deleteNote, noteId: noteId)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("A copy saved to a vault stays in the vault.")
            }
        } else {
            ContentUnavailableView("This note is no longer on this device", systemImage: "tray")
        }
    }

    private func isRecording(_ id: String) -> Bool { session.recordingNote == id }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    /// For a finished note with a transcript and no debrief because Apple's model could not run:
    /// why, and whether running it again would help now (issue 036).
    private func noDebriefReason(_ note: Note) -> String? {
        guard note.run.debrief == nil, !note.processing, session.workingText(for: noteId) == nil,
              note.run.transcript?.isEmpty == false,
              let step = note.run.steps.last(where: { $0.name == "Debrief" }),
              let recorded = DebriefReach.recorded(step.note) else { return nil }
        let now = DebriefReach.current
        return (now.canDebrief ? now : recorded).noteMessage(device: deviceWord)
    }

    /// What running it does: it replaces only what the note already has (issue 036: no "replaces this
    /// note's transcript" on a note that has none).
    private func rerunFooter(_ note: Note) -> String {
        let language = "Uses the language chosen now (\(localeId.isEmpty ? "none" : LocaleNames.name(localeId)))"
        let hasWords = note.run.transcript?.isEmpty == false
        guard hasWords else { return language + "." }
        return language + (note.run.debrief != nil ? " and replaces this note's transcript and debrief." : " and replaces this note's transcript.")
    }

    /// Says what running the note again does here: no "debrief" where none can be written, and no
    /// "again" for a note that has no words yet (issue 036).
    private func rerunTitle(_ note: Note) -> String {
        let hasWords = note.run.transcript?.isEmpty == false
        if DebriefReach.current.canDebrief {
            return hasWords ? "Transcribe and debrief again" : "Transcribe and debrief"
        }
        return hasWords ? "Transcribe again" : "Transcribe"
    }

    private func oneSentence(_ note: Note) -> String? {
        note.run.debrief.flatMap { Note.oneSentence(in: $0) }
    }

    /// The send bar is for a note being made (sent the moment it is ready) or a finished one with
    /// words in it; not for one that was interrupted or has no transcript (review round 1, issue 031).
    private func offersSend(_ note: Note) -> Bool {
        if session.workingText(for: noteId) != nil { return true }
        return !note.processing && note.run.transcript?.isEmpty == false
    }

    private func meta(_ note: Note) -> String {
        var parts: [String] = []
        if let seconds = note.run.audioSeconds { parts.append(Timecode.length(seconds: seconds)) }
        parts.append(LocaleNames.name(note.run.localeId))
        parts.append(note.run.source)
        return parts.joined(separator: " · ")
    }
}
