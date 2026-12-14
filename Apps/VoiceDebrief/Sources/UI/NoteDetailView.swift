import SwiftUI
import Translation

/// One note. It opens the moment a recording stops and fills in as the transcript and the debrief
/// arrive; later it is how a note in the library is read.
struct NoteDetailView: View {
    let noteId: String
    let session: DebriefSession
    let book: VaultBook
    @AppStorage("vd.localeId") private var localeId = ""
    @State private var confirmingDelete = false
    @State private var confirmingRerun = false
    @State private var savingToVault = false
    @State private var confirmingBuiltIn = false
    @State private var sendingAgain: Recipient?
    @State private var player = NotePlayer()
    @State private var fixingLine: String?
    @AppStorage("vd.textStyle") private var styleRaw = TextStyle.work.rawValue
    /// The quick summary, worked out once when the note's words change, not on every redraw.
    @State private var quick: QuickSummary?
    @State var translation: TranslationState = .idle
    @State var translationTarget: TranslationTarget?
    @State var translationConfig: TranslationSession.Configuration?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let note = session.store.note(noteId) {
            List {
                headerSection(note)

                if let url = session.store.audioURL(for: noteId), session.workingText(for: noteId) == nil, !isRecording(noteId) {
                    PlayerSection(url: url, player: player, compact: true)
                }

                if let why = noDebriefReason(note) {
                    Section(DebriefReach.current == .notOnThisDevice ? "Debrief needs Apple Intelligence" : "Debrief") {
                        Label(why, systemImage: "text.bubble")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                if let summary = quick, quickSummaryApplies(note) {
                    QuickSummarySection(summary: summary, style: TextStyle(rawValue: styleRaw) ?? .work)
                }

                RunSections(run: note.run, oneSentenceShown: oneSentence(note) != nil,
                            onLine: session.store.audioURL(for: noteId) == nil ? nil : { player.play(fromMs: $0) },
                            showsDetails: false,
                            fixes: note.fixes ?? [:],
                            onFix: note.processing ? nil : { fixingLine = $0 },
                            checklistKey: noteId)

                if session.workingText(for: noteId) == nil { actionRow(note) }

                TranslationSection(state: translation) {
                    translation = .idle
                    translationConfig = nil
                }

                // Only once there is a clean text (or one is being written); the button to write it is in the ⋯ menu.
                if note.clean != nil || Cleaner.shared.isWorking(on: noteId), session.workingText(for: noteId) == nil {
                    CleanTextSection(note: note, store: session.store)
                }

                RunDetailsSection(run: note.run)

                Section {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label("Delete note", systemImage: "trash").frame(maxWidth: .infinity)
                    }
                    .disabled(!session.canDelete(noteId))
                } footer: {
                    if !session.canDelete(noteId) { Text("This note is still being recorded or written up. It can be deleted when that is done.") }
                }
            }
            .readableWidth()
            .translationTask(translationConfig) { translator in
                guard let target = translationTarget else { return }
                let fixes = note.fixes ?? [:]
                let lines = (note.run.transcript?.lines ?? []).map { Corrections.apply(Note.withoutHesitations($0.text), fixes: fixes) }
                await runTranslation(translator, lines: lines, target: target)
            }
            .navigationTitle("Note")
            .confirmationDialog(rerunTitle(note) + "?", isPresented: $confirmingRerun, titleVisibility: .visible) {
                Button(rerunTitle(note)) { session.reprocess(noteId, localeId: localeId) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(rerunFooter(note))
            }
            .sheet(isPresented: $savingToVault) {
                NavigationStack {
                    List {
                        SaveToVaultSection(note: note, audioURL: session.store.audioURL(for: noteId), book: book)
                    }
                    .navigationTitle("Save to a vault")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { savingToVault = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: Binding(get: { fixingLine.map(FixTarget.init) }, set: { fixingLine = $0?.line })) { target in
                FixWordView(line: target.line, fixes: note.fixes ?? [:]) { heard, right in
                    var all = note.fixes ?? [:]
                    all[heard.lowercased()] = right
                    session.store.setFixes(noteId, all)
                    GlossaryStore.shared.add(right, heardAs: [heard])
                } onRemove: { heard in
                    var all = note.fixes ?? [:]
                    all[heard] = nil
                    session.store.setFixes(noteId, all)
                }
            }
            .sendAlerts(noteId: noteId, session: session, confirmingBuiltIn: $confirmingBuiltIn, sendingAgain: $sendingAgain)
            .task(id: noteId) {
                // Opening a finished note to read it is charged, once in a session. A note that opens
                // itself while it is still being made is not.
                if !note.processing, session.workingText(for: noteId) == nil {
                    CreditLedger.shared.chargeOnce(.readNote, noteId: noteId)
                }
            }
            .task(id: "\(noteId)-\(note.run.transcript?.characterCount ?? 0)-\(note.fixes?.count ?? 0)-\(note.run.debrief == nil)-\(note.processing)-\(DebriefReach.current.canDebrief)") {
                quick = computeQuickSummary(note)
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

    /// The title, then one status line: where the note is, said once.
    @ViewBuilder private func headerSection(_ note: Note) -> some View {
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(WaitText.working(working))
                        if let more = WaitText.workingDetail(working) {
                            Text(more).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if note.processing {
                Label(session.store.audioURL(for: noteId) != nil
                      ? "This note was interrupted before it finished. The recording is kept."
                      : "This note was interrupted and has no recording.", systemImage: Icon.warning)
                    .foregroundStyle(DS.Palette.amber)
                    .font(.callout)
            } else {
                let sent = note.sends?.last
                Label(Self.statusLine(note, deviceWord: deviceWord),
                      systemImage: sent == nil ? Icon.onDevice : Icon.sent)
                    .font(.footnote)
                    .foregroundStyle(sent == nil ? Color.secondary : DS.Palette.green)
                if let why = note.saveProblem {
                    Label("Not saved to a vault: \(why)", systemImage: Icon.failed)
                        .font(.footnote)
                        .foregroundStyle(DS.Palette.red)
                }
            }
            SendStatusView(noteId: noteId, session: session)
            if let problem = session.store.problem {
                Label(problem, systemImage: Icon.failed).foregroundStyle(DS.Palette.red).font(.callout)
            }
        }
    }

    /// Where the note is, in one line: kept here, and sent or saved when it was.
    static func statusLine(_ note: Note, deviceWord: String) -> String {
        var parts: [String] = []
        if let sent = note.sends?.last {
            parts.append("Sent to \(sent.to), \(sent.at.formatted(date: .omitted, time: .shortened))")
        }
        parts.append("Kept on this \(deviceWord)")
        if let last = note.saves?.last { parts.append("Saved to \(last.vaultName)") }
        return parts.joined(separator: " · ")
    }

    /// Share, Translate, Save to a vault, and the ⋯ menu with the rarer actions.
    private func actionRow(_ note: Note) -> some View {
        let hasWords = note.run.transcript?.isEmpty == false
        return HStack(spacing: 8) {
            Menu {
                if let debrief = note.run.debrief, !debrief.isEmpty { DebriefShareButton(debrief: debrief) }
                if note.run.transcript?.isEmpty == false {
                    ShareLink(item: note.transcriptText(style: TextStyle(rawValue: styleRaw) ?? .work)) { Label("Share the transcript", systemImage: "text.alignleft") }
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasWords)
            Menu {
                ForEach(TranslationTarget.allCases) { target in
                    Button(target.menuName) {
                        Task { await startTranslation(target, note: note) }
                    }
                    .disabled(target.isSameLanguage(asNoteLocale: note.run.localeId))
                }
            } label: {
                Label("Translate", systemImage: "globe").frame(maxWidth: .infinity)
            }
            .disabled(!hasWords || note.processing)
            .accessibilityHint("Translate the transcript on this device. The original is not changed")
            Button { savingToVault = true } label: {
                Label("Save to vault", systemImage: "lock.doc").frame(maxWidth: .infinity)
            }
            .disabled(!hasWords || note.processing)
            moreMenu(note)
        }
        .buttonStyle(.bordered)
        .labelStyle(.titleAndIcon)
        .font(.footnote)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    private func moreMenu(_ note: Note) -> some View {
        Menu {
            Button(rerunTitle(note)) { confirmingRerun = true }
                .disabled(session.isBusy || localeId.isEmpty || note.processing)
            if note.run.transcript?.isEmpty == false {
                Button(note.clean == nil ? "Write a clean text" : "Write the clean text again") {
                    let terms = GlossaryStore.shared.terms
                    Task { await Cleaner.shared.run(noteId: noteId, store: session.store, glossary: terms) }
                }
                .disabled(Cleaner.shared.workingNoteId != nil || !OnDeviceModel.status.isAvailable)
                ShareLink(item: note.run.markdown) {
                    Label("Export a copy (leaves the app unencrypted)", systemImage: "square.and.arrow.up")
                }
            }
            if let url = session.store.audioURL(for: noteId) {
                ShareLink(item: url, preview: SharePreview("Voice note recording")) {
                    Label("Share the recording (unencrypted)", systemImage: "waveform")
                }
            }
            if offersSend(note) {
                SendMenuItems(noteId: noteId, session: session, confirmingBuiltIn: $confirmingBuiltIn, sendingAgain: $sendingAgain)
            }
            Divider()
            Button("Delete from this \(deviceWord)", role: .destructive) { confirmingDelete = true }
                .disabled(!session.canDelete(noteId))
        } label: {
            Image(systemName: "ellipsis").frame(width: 28)
        }
        .accessibilityLabel("More actions for this note")
        .accessibilityHint("Transcribe again, clean text, export, send, delete")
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

    /// Whether a finished note with words and no debrief is on a device that cannot write one now (Apple
    /// Intelligence off or missing, and no local model). Never where a debrief can be written.
    private func quickSummaryApplies(_ note: Note) -> Bool {
        note.run.debrief == nil && !note.processing && session.workingText(for: noteId) == nil
            && note.run.transcript?.isEmpty == false && !DebriefReach.current.canDebrief
    }

    private func computeQuickSummary(_ note: Note) -> QuickSummary? {
        guard quickSummaryApplies(note), let transcript = note.run.transcript else { return nil }
        let fixes = note.fixes ?? [:]
        let text = transcript.lines.map { Corrections.apply(Note.withoutHesitations($0.text), fixes: fixes) }.joined(separator: " ")
        return QuickSummary.make(from: text, localeId: note.run.localeId)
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


/// A line of transcript being fixed, as an item a sheet can be shown for.
private struct FixTarget: Identifiable {
    let line: String
    var id: String { line }
}
