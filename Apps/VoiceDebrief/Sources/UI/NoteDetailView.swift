import SwiftUI
import Translation

/// One note. It opens the moment a recording stops and fills in as the transcript and the debrief
/// arrive; later it is how a note in the library is read.
struct NoteDetailView: View {
    let noteId: String
    let session: DebriefSession
    let book: VaultBook
    /// The sample launch's invented translation; nil in the app.
    var sample: SampleReading? = nil
    /// The sample launch's stand-in for what the device can do, and the question it opens with.
    var sampleReach: DebriefReach? = nil
    var sampleAsk: SampleAsk? = nil
    /// Opened from an answer in Notes: where in the recording the words found are.
    var startAtMs: Int? = nil
    /// The words were shown once; coming back to the page does not move it again.
    @State private var placed = false
    @AppStorage("vd.localeId") private var localeId = ""
    @State private var confirmingDelete = false
    @State private var confirmingRerun = false
    @State private var savingToVault = false
    @State private var confirmingBuiltIn = false
    @State private var explainingSave = false
    @State private var sendingAgain: Recipient?
    @State private var player = NotePlayer()
    @State private var fixingLine: String?
    @State private var askingOnline = false
    @State private var editingTitle = false
    @State private var emailing = false
    @State private var sharingIn: ShareIn?
    @State private var reader = Translator(asksOnce: true)
    @State private var listening: ListenRequest?
    @State private var showingOriginal = false
    @AppStorage(ReadLanguage.key) private var readSetting = ""
    @State private var titleDraft = ""
    @AppStorage(OnlineDebriefConsent.enabledKey) private var onlineOn = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var onlineVersion = 0
    @Environment(\.features) private var features
    @AppStorage("vd.textStyle") private var styleRaw = TextStyle.work.rawValue
    @State var translation: TranslationState = .idle
    @State var translationTarget: TranslationTarget?
    @State var translationConfig: TranslationSession.Configuration?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let note = session.store.note(noteId) {
            attending(note, sheets(note, dialogs(note, reading(note, atWords(note, page(note))))))
        } else {
            ContentUnavailableView("This note is no longer on this device", systemImage: "tray")
        }
    }

    /// Scrolls to the paragraph asked for, where there is one.
    private func atWords(_ note: Note, _ content: some View) -> some View {
        ScrollViewReader { proxy in
            content.task {
                guard !placed, let anchor = anchor(in: note) else { return }
                placed = true
                // Once the list has laid itself out.
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation { proxy.scrollTo(anchor, anchor: .center) }
            }
        }
    }

    private func anchor(in note: Note) -> TranscriptAnchor? {
        guard let startAtMs, let transcript = note.run.transcript else { return nil }
        return TranscriptAnchor.holding(startAtMs, in: transcript.lines)
    }

    /// The page in reading order: what the note is, its debrief (or the way to one), the recording, the words.
    private func page(_ note: Note) -> some View {
        // A debrief being written from the words leaves the rest of the page as it is.
        let making = session.workingText(for: noteId) != nil && !session.isWritingOnlyTheDebrief(noteId)
        let audio = session.store.audioURL(for: noteId)
        // The words as they are shown, with the person's own put in (`ShownWords`).
        let words = ShownWordsCache.of(note)
        return List {
            headerSection(note, making: making)
                .listSectionSpacing(.compact)
            debriefSections(note, making: making)
            // Under the debrief, which is what the person came for. Who it is from is also said at the top.
            if note.cameFromShare { ReceivedSection(noteId: noteId, session: session) }
            if !making { InfographicSection(noteId: noteId, session: session, player: player, audio: audio) }

            if let url = audio, !making, !isRecording(noteId) {
                PlayerSection(url: url, player: player, compact: true)
            }

            // Asked for from the menu at the top, so it is shown above the words, not under them.
            TranslationSection(state: translation, source: LocaleNames.language(note.run.localeId)) {
                translation = .idle
                translationConfig = nil
            }

            if let transcript = note.run.transcript, !transcript.isEmpty {
                TranscriptSection(transcript: transcript, shown: words.shown,
                                  onPhrase: audio == nil ? nil : { player.play(fromMs: $0) },
                                  onFix: note.processing ? nil : { fixingLine = $0 },
                                  found: anchor(in: note))
                if !note.processing {
                    NoteWordsSection(noteId: noteId, store: session.store, shown: words.shown, suggestions: words.suggestions)
                }
            }

            // Shown before the send button: it goes with the note when the note is sent.
            NoteAttachmentSection(noteId: noteId, store: session.store)

            // Only once there is a clean text (or one is being written); the button to write it is in the ⋯ menu.
            if note.clean != nil || Cleaner.shared.isWorking(on: noteId), !making {
                CleanTextSection(note: note, store: session.store)
            }

            sendSection(note)

            RunDetailsSection(run: note.run, saves: note.saves ?? [])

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
            let lines = words.shown.lines.map(\.text)
            await runTranslation(translator, lines: lines, target: target)
        }
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        .helpButton(.note, shown: session.recordingNote == nil)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { shareMenu(note) }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { moreMenu(note) }
        }
    }

    /// Nil when there is no debrief to read, or one is being written from the start.
    private func listenAction(_ note: Note, making: Bool) -> (() -> Void)? {
        guard note.run.debrief != nil, !making else { return nil }
        return { listen(note) }
    }

    /// The translation when that is what is on screen, the original otherwise.
    private func listen(_ note: Note) {
        guard let debrief = note.run.debrief, let target = shownLanguage(note) else {
            listening = ListenRequest.note(note)
            return
        }
        let lines = DebriefTranslation.lines(
            DebriefTranslation.parts(DebriefPrompt.withoutSuggestedReply(debrief), to: target),
            answers: reader.answers, from: TranslationTarget.id(ofLocale: note.run.localeId), to: target,
            names: KnownNames.of(note))
        listening = ListenRequest.note(note, translated: lines,
                                       translatedLocaleId: LanguageList.shared.target(target).localeId)
    }

    /// Translates the debrief when it is read in another language ("Read debriefs in").
    private func reading(_ note: Note, _ content: some View) -> some View {
        content
            .translationTask(reader.configuration) { translator in
                await reader.run(translator)
            }
            .task(id: readingJob(note)) {
                reader.preset = sample?.answers
                await reader.start(readingJob(note))
            }
            .task { await LanguageList.shared.load() }
    }

    /// What this device could do for a debrief now. The stored switches are read so that agreeing redraws.
    private var reach: DebriefReach {
        _ = onlineOn
        _ = onlineVersion
        return sampleReach ?? DebriefReach.current
    }

    @ViewBuilder private func debriefSections(_ note: Note, making: Bool) -> some View {
        let writing = session.isWritingOnlyTheDebrief(noteId) ? session.workingText(for: noteId) : nil
        if let debrief = note.run.debrief {
            let problem = note.earlierDebriefReason ?? (debriefIsOlder(note) ? Note.earlierWordsLine : nil)
            let job = readingJob(note)
            if let job, !showingOriginal, reader.has(job) {
                TranslatedDebriefSection(debrief: debrief, localeId: note.run.localeId, target: job.target,
                                         answers: reader.answers, names: KnownNames.of(note), checklistKey: noteId,
                                         author: DebriefAuthor.line(modelTier: note.run.modelTier, device: deviceWord,
                                                                    shortened: note.run.onlineShortening != nil),
                                         showOriginal: { showingOriginal = true })
                if let problem {
                    Section { Label(problem, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber) }
                }
            } else {
                if let job {
                    Section {
                        if showingOriginal {
                            Button("Show in \(LanguageList.shared.target(job.target).menuName)") { showingOriginal = false }
                        } else {
                            TranslationStatusRows(translator: reader)
                        }
                    }
                }
                DebriefSection(run: note.run, device: deviceWord, checklistKey: noteId,
                               working: writing, problem: problem)
            }
        } else if !making {
            NoDebriefSection(card: DebriefOffer.make(note, reach: reach, consentSince: OnlineDebriefConsent.since(),
                                                     lapsedYes: OnlineDebriefConsent.needsAskingAgain()),
                             device: deviceWord, working: writing, online: reach == .online,
                             write: { session.writeDebrief(noteId) },
                             writeOnline: { askingOnline = true },
                             keepOnly: { session.store.keepTranscriptOnly(noteId, $0) })
        }
    }

    /// The language the debrief is on screen in; nil when the original is.
    private func shownLanguage(_ note: Note) -> String? {
        guard !showingOriginal, let job = readingJob(note), reader.has(job) else { return nil }
        return job.target
    }

    /// Nil when the debrief is read as it was written.
    private func readingJob(_ note: Note) -> TranslationJob? {
        guard let debrief = note.run.debrief, !note.processing, session.workingText(for: noteId) == nil,
              let target = ReadLanguage.target(setting: sample?.languageId ?? readSetting, noteLocaleId: note.run.localeId)
        else { return nil }
        return DebriefReading.job(debrief: debrief, localeId: note.run.localeId, target: target)
    }

    private func debriefIsOlder(_ note: Note) -> Bool {
        let words = ShownWordsCache.of(note)
        return note.debriefIsFromEarlierWords(words.shown, fingerprint: words.fingerprint)
    }

    private func dialogs(_ note: Note, _ content: some View) -> some View {
        content
            .confirmationDialog(rerunTitle(note) + "?", isPresented: $confirmingRerun, titleVisibility: .visible) {
                Button(rerunTitle(note)) { session.reprocess(noteId, localeId: rerunLocale(note)) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(rerunFooter(note))
            }
            .alert("Title", isPresented: $editingTitle) {
                TextField("Title", text: $titleDraft)
                Button("Save") { saveTitle(note) }
                Button("Use the automatic title") { session.store.setTitle(noteId, nil) }
                Button("Cancel", role: .cancel) {}
            }
    }

    private func sheets(_ note: Note, _ content: some View) -> some View {
        content
            .sheet(isPresented: $savingToVault) {
                NavigationStack {
                    List {
                        SaveToVaultSection(note: note, audioURL: session.store.audioURL(for: noteId), store: session.store, book: book)
                    }
                    .navigationTitle("Save to a vault")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { savingToVault = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $emailing) { EmailSheet(noteId: noteId, session: session) }
            .sheet(isPresented: $askingOnline) { onlineQuestion }
            .onAppear { if sampleAsk != nil { askingOnline = true } }
            .sheet(item: $listening) { ListenSheet(request: $0) }
            .sheet(item: $sharingIn) { EmailSheet(noteId: noteId, session: session, shareOnly: true, languageId: $0.languageId) }
            .sheet(item: Binding(get: { fixingLine.map(FixTarget.init) }, set: { fixingLine = $0?.line })) { target in
                FixWordView(line: target.line, fixes: note.fixes ?? [:], rules: GlossaryStore.shared.rules) { heard, right, everyNote in
                    NoteWords.fix(noteId, store: session.store, heard: heard, right: right, everyNote: everyNote)
                } onRemove: { heard in
                    var all = note.fixes ?? [:]
                    all[heard] = nil
                    session.store.setFixes(noteId, all)
                }
            }
    }

    /// A yes here writes this note's summary; no older note goes.
    private var onlineQuestion: some View {
        OnlineAskView(about: .note, detailsOpen: sampleAsk == .details) {
            OnlineDebriefConsent.accept()
            session.writeDebrief(noteId)
            askingOnline = false
        } notNow: {
            OnlineDebriefConsent.decline()
            askingOnline = false
        }
        #if DEBUG
        // The root's marker is hidden from a UI test while a sheet is up.
        .overlay(alignment: .topLeading) { LaunchMarker() }
        #endif
    }

    private func attending(_ note: Note, _ content: some View) -> some View {
        content
            .sendAlerts(noteId: noteId, session: session, confirmingBuiltIn: $confirmingBuiltIn, sendingAgain: $sendingAgain)
            .task(id: noteId) {
                // Opening a finished note to read it is charged, once in a session. A note that opens
                // itself while it is still being made is not.
                if !note.processing, session.workingText(for: noteId) == nil {
                    CreditLedger.shared.chargeOnce(.readNote, noteId: noteId)
                }
            }
            .onDisappear { player.stop() }
            .alert("Saved to \(note.saves?.last?.vaultName ?? "a vault")", isPresented: $explainingSave) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(NoteMark.explanation(withoutRecording: note.saves?.last?.audioLeftOut == true))
            }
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
    }

    /// A title typed as it already reads is not kept as the person's own, so that it can still follow the note.
    private func saveTitle(_ note: Note) {
        var automatic = note
        automatic.customTitle = nil
        session.store.setTitle(noteId, titleDraft == automatic.title(using: GlossaryStore.shared.rules) ? nil : titleDraft)
    }

    /// The title, the date and length, then where the note is kept.
    @ViewBuilder private func headerSection(_ note: Note, making: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(note.title(using: GlossaryStore.shared.rules))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                // Side by side where they fit, one under the other at the largest text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { dateLine(note); editTitleButton(note) }
                    VStack(alignment: .leading, spacing: 6) { dateLine(note); editTitleButton(note) }
                }
                .font(.footnote)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))

            Group {
                if making, let working = session.workingText(for: noteId) {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(WaitText.working(working))
                            if let more = WaitText.workingDetail(working, tier: session.debriefTier(for: noteId)) {
                                Text(more).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if isRecording(noteId) {
                    Label(Note.recordingNow, systemImage: Icon.working)
                        .font(.callout)
                } else if note.processing {
                    Label(session.store.audioURL(for: noteId) != nil
                          ? "This note was interrupted before it finished. The recording is kept."
                          : "This note was interrupted and has no recording.", systemImage: Icon.warning)
                        .foregroundStyle(DS.Palette.amber)
                        .font(.callout)
                    // An interrupted note is put back in line once by itself; after that it is up to the person.
                    transcribeNowButton(note)
                } else {
                    VStack(alignment: .leading, spacing: 8) { whereKept(note) }
                    notTranscribed(note)
                }
                SendStatusView(noteId: noteId, session: session)
                if let problem = session.store.problem {
                    Label(problem, systemImage: Icon.failed).foregroundStyle(DS.Palette.red).font(.callout)
                }
                NoteActionsRow(noteId: noteId, store: session.store, listen: listenAction(note, making: making),
                               listenDisabled: session.recordingNote != nil)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
        }
    }

    private func dateLine(_ note: Note) -> some View {
        Text(dateAndLength(note)).foregroundStyle(.secondary)
    }

    private func editTitleButton(_ note: Note) -> some View {
        Button {
            titleDraft = note.title(using: GlossaryStore.shared.rules)
            editingTitle = true
        } label: {
            Label("Edit title", systemImage: "pencil")
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private func whereKept(_ note: Note) -> some View {
        let sent = note.sends?.last
        if note.isReceived, let name = note.fromName {
            Label("From \(name)", systemImage: "person")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        Label(Self.statusLine(note, deviceWord: deviceWord),
              systemImage: sent == nil ? Icon.onDevice : Icon.sent)
            .font(.footnote)
            .foregroundStyle(sent == nil ? Color.secondary : DS.Palette.green)
            .onTapGesture { if note.saves?.last != nil { explainingSave = true } }
            .accessibilityHint(note.saves?.last == nil ? "" : "Says what saved to a vault means")
        // Not only in Details: the person would otherwise take the transcript for all that was said.
        if let apart = note.run.steps.last(where: { $0.name == DebriefSession.audioStep }), !apart.note.isEmpty {
            Label(apart.note, systemImage: Icon.warning)
                .font(.footnote)
                .foregroundStyle(DS.Palette.amber)
        }
        if let why = note.saveProblem {
            Label("Not saved to a vault: \(why)", systemImage: Icon.failed)
                .font(.footnote)
                .foregroundStyle(DS.Palette.red)
        }
    }

    /// A transcript that failed: why, and the way to try again.
    @ViewBuilder private func notTranscribed(_ note: Note) -> some View {
        if let why = note.transcriptFailure {
            Label("Not transcribed: \(why)", systemImage: Icon.warning)
                .font(.callout)
                .foregroundStyle(DS.Palette.amber)
            transcribeNowButton(note)
        }
    }

    @ViewBuilder private func transcribeNowButton(_ note: Note) -> some View {
        if session.store.audioURL(for: noteId) != nil {
            Button("Transcribe now") {
                session.transcribeNow(noteId, localeId: note.cameFromShare || localeId.isEmpty ? note.run.localeId : localeId)
            }
            .buttonStyle(.bordered)
            Text(note.cameFromShare ? "The recording is kept. It uses this voice note's own language."
                                 : "The recording is kept. It uses the language chosen on Record.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func dateAndLength(_ note: Note) -> String {
        var parts = [note.createdAt.formatted(date: .abbreviated, time: .shortened)]
        if let seconds = note.run.audioSeconds { parts.append(Timecode.length(seconds: seconds)) }
        return parts.joined(separator: " · ")
    }

    /// Where the note is, in one line: kept here, and sent or saved when it was.
    static func statusLine(_ note: Note, deviceWord: String) -> String {
        var parts: [String] = []
        if let sent = note.sends?.last {
            parts.append(String(localized: "Sent to \(sent.to)") + ", " + sent.at.formatted(date: .omitted, time: .shortened))
        }
        parts.append(String(localized: "Kept on this \(deviceWord)"))
        if let last = note.saves?.last { parts.append(last.words) }
        return parts.joined(separator: " · ")
    }

    /// The one green button, at the top.
    private func shareMenu(_ note: Note) -> some View {
        let hasWords = note.run.transcript?.isEmpty == false
        return Menu {
            debriefShare(note)
            if hasWords {
                ShareLink(item: ShownWordsCache.of(note).text(of: note, style: TextStyle(rawValue: styleRaw) ?? .work)) { Label("Share the transcript", systemImage: "text.alignleft") }
            }
            if EmailRules.hasSomething(note) {
                Button { emailing = true } label: { Label("Email", systemImage: "envelope") }
                    .disabled(note.processing || session.workingText(for: noteId) != nil || isRecording(noteId))
                Button { sharingIn = ShareIn(languageId: "") } label: { Label("Share in another language", systemImage: "globe") }
                    .disabled(note.processing || session.workingText(for: noteId) != nil || isRecording(noteId))
            }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(DS.Palette.navy)
        }
        .buttonStyle(.borderedProminent)
        .tint(DS.Palette.green)
        .disabled(!hasWords)
    }

    /// While the debrief is read in another language, sharing it in that language goes through the sheet,
    /// where it is read first; the plain share says it is the original.
    @ViewBuilder private func debriefShare(_ note: Note) -> some View {
        if let debrief = note.run.leaving.debrief, !debrief.isEmpty {
            if let shown = shownLanguage(note) {
                Button { sharingIn = ShareIn(languageId: shown) } label: {
                    Label("Share in \(LanguageList.shared.target(shown).menuName)", systemImage: "globe")
                }
                DebriefShareButton(debrief: debrief, title: String(localized: "Share the original debrief as a card"))
            } else {
                DebriefShareButton(debrief: debrief)
            }
        }
    }

    private func moreMenu(_ note: Note) -> some View {
        let hasWords = note.run.transcript?.isEmpty == false
        return Menu {
            Button(rerunTitle(note)) { confirmingRerun = true }
                .disabled(session.isBusy || localeId.isEmpty || note.processing)
            if note.run.debrief != nil, note.hasEnoughWordsForDebrief, reach.canDebrief, !(reach == .online && note.isForAPerson) {
                Button(reach == .online ? "Write the debrief again online" : "Write the debrief again") { session.writeDebrief(noteId) }
                    .disabled(note.processing || session.workingText(for: noteId) != nil)
            }
            Menu {
                ForEach(LanguageList.shared.targets) { target in
                    Button(target.menuName) {
                        Task { await startTranslation(target, note: note) }
                    }
                    .disabled(target.isSameLanguage(asNoteLocale: note.run.localeId))
                }
            } label: {
                Label("Translate", systemImage: "globe")
            }
            .disabled(!hasWords || note.processing)
            Button { savingToVault = true } label: {
                Label("Save to vault", systemImage: "lock.doc")
            }
            .disabled(!hasWords || note.processing)
            if hasWords { textItems(note) }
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
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More actions for this note")
        .accessibilityHint("Transcribe again, translate, save to a vault, clean text, export, send, delete")
    }

    @ViewBuilder private func textItems(_ note: Note) -> some View {
        Button(note.clean == nil ? "Write a clean text" : "Write the clean text again") {
            let terms = GlossaryStore.shared.terms
            Task { await Cleaner.shared.run(noteId: noteId, store: session.store, glossary: terms) }
        }
        .disabled(Cleaner.shared.workingNoteId != nil || !OnDeviceModel.status.isAvailable)
        ShareLink(item: note.run.markdown) {
            Label("Export a copy (leaves the app unencrypted)", systemImage: "square.and.arrow.up")
        }
    }

    /// Under the words: "Send to someone" when there is somebody, else "Email this" (`UnderNote`). With
    /// people added, Email stays in the Share menu only, so that this place asks one thing.
    @ViewBuilder private func sendSection(_ note: Note) -> some View {
        let anyone = !RecipientStore.shared.added.isEmpty || (features.shows(.claude) && RecipientStore.shared.builtIn != nil)
        let beingMade = session.workingText(for: noteId) != nil || isRecording(noteId)
        switch UnderNote.of(note, offersSend: offersSend(note), anyone: anyone, beingMade: beingMade) {
        case .send: sendToSomeone(note)
        case .email: emailThis
        case .nothing: EmptyView()
        }
    }

    private func sendToSomeone(_ note: Note) -> some View {
        Section {
            Menu {
                SendMenuItems(noteId: noteId, session: session, confirmingBuiltIn: $confirmingBuiltIn, sendingAgain: $sendingAgain)
            } label: {
                Label("Send to someone", systemImage: "paperplane").frame(maxWidth: .infinity)
            }
        } footer: {
            if saysAsWritten(note) { Text("A note sent in the app goes as written, not translated.") }
        }
    }

    /// Opens the same Email sheet as Share, then Email.
    private var emailThis: some View {
        Section {
            Button { emailing = true } label: {
                Label("Email this", systemImage: "envelope")
                    .font(.headline)
                    .foregroundStyle(DS.Palette.navy)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(DS.Palette.green)
            .controlSize(.large)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    /// Said where somebody might think a send in the app is translated.
    private func saysAsWritten(_ note: Note) -> Bool {
        readingJob(note) != nil || RecipientStore.shared.added.contains { LanguageBook.shared.language(for: $0.link) != nil }
    }

    private func isRecording(_ id: String) -> Bool { session.isRecordingNote(id) }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    /// A voice note from another app keeps its own language; any other takes Record's.
    private func rerunLocale(_ note: Note) -> String { note.cameFromShare ? note.run.localeId : localeId }

    /// What running it does: it replaces only what the note already has (issue 036: no "replaces this
    /// note's transcript" on a note that has none).
    private func rerunFooter(_ note: Note) -> String {
        var text = note.cameFromShare
            ? String(localized: "Uses this voice note's language (\(LocaleNames.name(note.run.localeId)))")
            : String(localized: "Uses the language chosen now (\(localeId.isEmpty ? String(localized: "none") : LocaleNames.name(localeId)))")
        if note.run.transcript?.isEmpty == false {
            text += note.run.debrief != nil
                ? String(localized: " and replaces this note's transcript. The debrief is replaced only if a new one can be written.")
                : String(localized: " and replaces this note's transcript.")
        } else {
            text += "."
        }
        // Said before it happens, whenever the online debrief is what would write it.
        if DebriefReach.current == .online, !note.isForAPerson, note.transcriptOnly != true {
            text += String(localized: " The transcript text is sent online to write the debrief.")
        }
        return text
    }

    /// Says what running the note again does here: no "debrief" where none can be written, and no
    /// "again" for a note that has no words yet (issue 036).
    private func rerunTitle(_ note: Note) -> String {
        let hasWords = note.run.transcript?.isEmpty == false
        let now = DebriefReach.current
        let keptOffline = note.keepsReceivedWordsOnly || now == .online && (note.isForAPerson || note.transcriptOnly == true)
        if now.canDebrief && !keptOffline {
            return hasWords ? String(localized: "Transcribe and debrief again") : String(localized: "Transcribe and debrief")
        }
        return hasWords ? String(localized: "Transcribe again") : String(localized: "Transcribe")
    }

    /// The send bar is for a note being made (sent the moment it is ready) or a finished one with
    /// words in it; not for one that was interrupted or has no transcript (review round 1, issue 031).
    private func offersSend(_ note: Note) -> Bool {
        if session.workingText(for: noteId) != nil { return true }
        return !note.processing && note.run.transcript?.isEmpty == false
    }
}


/// "Share in another language", with the language to start from.
private struct ShareIn: Identifiable {
    let languageId: String
    var id: String { languageId }
}

/// The question about the online summary as a sample launch opens it, for its picture.
enum SampleAsk: Sendable { case short, details }

/// The invented language and translation a sample launch reads a note in.
struct SampleReading {
    var languageId: String
    var answers: [String: String]
}

/// A line of transcript being fixed, as an item a sheet can be shown for.
private struct FixTarget: Identifiable {
    let line: String
    var id: String { line }
}
