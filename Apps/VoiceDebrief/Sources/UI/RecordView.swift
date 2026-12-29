import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Record: one large control to record, the words as they are spoken, and the most recent notes.
/// Stopping saves the note and opens it at once; the transcript and debrief fill in there.
struct RecordView: View {
    let session: DebriefSession
    let book: VaultBook
    /// Opens another part of the app: all the notes.
    var go: (RootTab) -> Void = { _ in }
    /// Shows the list of all notes.
    var showNotes: () -> Void = {}
    /// Voice notes just shared into the app, waiting to be shown (`SharedArrival`).
    @Binding var arrived: SharedIn
    @AppStorage("vd.localeId") private var localeId = ""
    @State private var importing = false
    @State private var addingPerson = false
    @State private var showingMessages = false
    @State private var tuning = false
    // The record screen's look, tuned by the owner on the screen itself (15 November 2026: "a settings button
    // on this page: the sensitivity of the bars, the colour of the green button, the height of the wave").
    @AppStorage("vd.tune.sensitivity") private var sensitivity = 0.7
    @AppStorage("vd.tune.barHeight") private var barHeight = 32.0
    @AppStorage("vd.tune.buttonColour") private var buttonColour = "green"
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.features) private var features
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The big button's colour, as tuned.
    private var tunedColour: Color {
        switch buttonColour {
        case "blue": .blue
        case "orange": .orange
        case "purple": .purple
        case "teal": .teal
        default: DS.Palette.green
        }
    }

    /// What is written on the tuned colour: navy on the house green, white on the colours tried in Tune.
    private var onTunedColour: Color {
        ["blue", "orange", "purple", "teal"].contains(buttonColour) ? .white : DS.Palette.navy
    }

    /// The tune panel: changes apply as you move them, also while recording.
    private var tunePanel: some View {
        NavigationStack {
            Form {
                Section("Level bars") {
                    LabeledContent("Sensitivity") { Slider(value: $sensitivity, in: 0.3...1.5) }
                    LabeledContent("Height") { Slider(value: $barHeight, in: 16...80) }
                    LevelBars(levels: (0..<DebriefSession.levelCount).map { i in pow(0.5 + 0.5 * sin(Double(i) / 3), 1 / max(sensitivity, 0.2)) },
                              height: barHeight, barWidth: 4)
                }
                Section("The record button") {
                    Picker("Colour", selection: $buttonColour) {
                        ForEach(["green", "blue", "teal", "orange", "purple"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Button("Back to how it was") { sensitivity = 0.7; barHeight = 32; buttonColour = "green" }
                }
            }
            .navigationTitle("Tune this screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { tuning = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    /// iPad and Mac at full width: one readable column, with larger figures.
    private var wide: Bool { sizeClass == .regular }
    /// The attached picture shown full size (the owner: "click on the little screenshot and see a preview").
    @State private var previewingPicture = false
    @State private var clipboardHasPicture = false
    @State private var path: [String] = []
    /// Nothing is pushed over Record's own page, which `path` alone does not say (What's new is not in it).
    @State private var pageInFront = false
    @State private var showingHowTo = false

    /// Only with the agents part in use, on a wide screen, with Record itself in front and the app active.
    private var watchesAgents: Bool {
        features.shows(.agents) && wide && onScreen && path.isEmpty && scenePhase == .active
    }

    private var isRecording: Bool {
        if case .recording = session.phase { return true }
        return false
    }

    private static let wordsId = "record-words"
    private static let attachId = "record-attach"
    /// True while the line for the note is being typed: the keyboard then takes half the screen.
    @FocusState private var typingLine: Bool
    /// The height of the page between the bars and above any keyboard. Measured outside the pinned parts, so
    /// that what is pinned cannot change it.
    @State private var pageHeight: CGFloat = 0
    /// Off once the person scrolls by hand while recording.
    @State private var follow = LiveFollow()
    @State private var confirmingDiscard = false
    /// The recipient the last note was finished and sent to with one press, to say so on this screen.
    @State private var queuedFor: String?
    /// Who the next recording is for: a recipient's link, or empty for "just me" (the owner's
    /// contact-driven flow, 14 November 2026). For one recording: it goes back to "Just me" when a recording
    /// ends and at each launch (`RootView`, audit L8).
    @AppStorage(AddresseeChoice.key) private var addressee = ""
    /// True while the Talk to Claude button owns the recording, so this screen leaves it alone.
    @AppStorage("vd.talking") private var talking = false

    private var addresseeRecipient: Recipient? {
        guard !addressee.isEmpty else { return nil }
        // Hidden means not chosen for the next recording; one already running keeps what it was started with.
        let choices = isRecording ? RecipientStore.shared.all : RecipientStore.shared.offered(features)
        return choices.first { $0.link == addressee }
    }
    @State private var queuedNoteId: String?
    /// Haptics play only while the microphone is closed: one just before it opens, one after it closes
    /// (Apple: vibrations must not disrupt the microphone). Nothing plays while it records.
    @State private var startTick = 0
    @State private var stopTick = 0
    /// True between the tap and the microphone opening, so a second tap does not start twice.
    @State private var starting = false
    /// The record button grows with the text size, up to a limit.
    @ScaledMetric(relativeTo: .largeTitle) private var micSize: CGFloat = 132
    /// True while this screen is showing: it then finishes a Talk to Claude recording too.
    @State private var onScreen = false
    /// What is new since the app was last opened, worked out once when the screen first appears (issue 025).
    @State private var briefing: Briefing?
    @AppStorage("vd.lastOpened") private var lastOpened: Double = 0
    @AppStorage("vd.lastVersion") private var lastVersion = ""

    var body: some View {
        NavigationStack(path: $path) {
            frontPage
            .navigationTitle("Record")
            .navigationBarTitleDisplayMode(isRecording ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { WorkStatusIcons(session: session, book: book) }
                // While recording nothing else sits at the top; Discard is a button beside Pause once paused.
                if !isRecording {
                    if features.shows(.agents) {
                        ToolbarItem(placement: .topBarLeading) {
                            // Claude's replies to what you sent (the owner: "see what was acted on").
                            Button { showingMessages = true } label: {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .overlay(alignment: .topTrailing) {
                                        if !(AgentsDesk.shared.report?.messages ?? []).filter({ $0.from != "you" }).isEmpty {
                                            Circle().fill(Color.accentColor).frame(width: 8, height: 8).offset(x: 3, y: -3)
                                        }
                                    }
                            }
                            .accessibilityLabel("Messages to and from Claude")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        // An audio file, a screenshot or a picture: one menu, so the microphone stands alone.
                        ImportMenu(recipient: addresseeRecipient, canImportAudio: !localeId.isEmpty) { importing = true }
                    }
                }
            }
            .helpButton(.record, shown: !isRecording)
            // The shared vault's report says whether a newer build is waiting, and carries Claude's replies.
            .task { await AgentsDesk.shared.refresh(book: book) }
            .task(id: watchesAgents) {
                // The iPad and Mac look at the agents vault every ten seconds while Record is in front, so
                // that replies and the decisions badge arrive without a visit to Settings.
                while watchesAgents, !Task.isCancelled {
                    if !AgentsDesk.shared.vaultId.isEmpty { await AgentsDesk.shared.refresh(book: book) }
                    try? await Task.sleep(for: .seconds(10))
                }
            }
            .sheet(isPresented: $tuning) { tunePanel }
            .sheet(isPresented: $showingMessages) {
                NavigationStack { MessagesToClaudeView(session: session, book: book) }
                    .presentationSizing(.page)
            }
            .navigationDestination(for: String.self) { id in
                NoteDetailView(noteId: id, session: session, book: book)
                    // A view of its own for each note: what is on screen for one does not carry to the next.
                    .id(id)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: AudioIntake.importableTypes, allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let chosen = localeId
                    Task { @MainActor in
                        if let id = session.importFile(url, localeId: chosen) { path.append(id) }
                    }
                }
            }
            .onChange(of: session.recordingNote) { _, _ in follow = LiveFollow() }
            .onChange(of: isRecording) { _, recording in
                // Keep the screen awake while recording: the recording stops if the app leaves the front.
                Task { @MainActor in ScreenAwake.set("recording", recording) }
            }
            .sensoryFeedback(.start, trigger: startTick)
            .sensoryFeedback(.stop, trigger: stopTick)
            .onChange(of: session.finishRequests) { _, _ in
                // A spoken "send this now", or a headphone or car button, finishes like the tick.
                // A Talk recording on this tab finishes here too: the floating button is not shown here (audit M2).
                // Asked again inside the task: windows share one session, and another may have finished it
                // already, when `toggle` would start a new recording.
                if isRecording, !talking || onScreen { Task { if isRecording { await toggle() } } }
            }
            .task {
                // Once per launch: what changed since the last time, then remember this time.
                guard briefing == nil else { return }
                let version = AppInfo.shortVersion()
                briefing = Briefing.make(notes: session.store.notes,
                                         since: lastOpened > 0 ? Date(timeIntervalSince1970: lastOpened) : nil,
                                         lastVersion: lastVersion.isEmpty ? nil : lastVersion,
                                         version: version,
                                         underWay: Set(session.store.notes.map(\.id).filter { session.isUnderWay($0) }))
                lastOpened = Date().timeIntervalSince1970
                lastVersion = version
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        // On the stack, so that it is heard under a pushed note too: that arrival is then dropped, not kept.
        .onChange(of: arrived) { _, shared in show(arrived: shared) }
    }

    // MARK: The page

    /// Record's own page: the how-to opens over it, and it says whether it is in front. Kept apart
    /// from `body`, which is long enough for the compiler already.
    private var frontPage: some View {
        scroller
            .onAppear { pageInFront = true }
            .onDisappear { pageInFront = false }
            .whatsAppHowTo(isPresented: $showingHowTo)
    }

    /// The page itself: what scrolls, and while recording what stays put above and below it.
    private var scroller: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    if isRecording {
                        recordingContent
                    } else {
                        controls
                        content
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: session.liveSettled.count + session.liveVolatile.count) { _, _ in
                guard isRecording else { return }
                // The newest words stay in view; while a line is typed, the field does.
                guard typingLine || follow.following else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(typingLine ? Self.attachId : Self.wordsId, anchor: .bottom)
                }
            }
            .onScrollPhaseChange { _, phase, context in
                // Only a finger makes `.interacting`: our own scrolling is `.animating`. The height rules out
                // the sideways row of "Finish and send" buttons, which is inside this page when room is short.
                if phase == .interacting, context.geometry.contentSize.height > 150 { follow.dragged() }
                if phase == .idle { follow.settled() }
            }
            .onChange(of: typingLine) { _, typing in
                guard typing else { return }
                // Once the keyboard is up and the header has moved into the page.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    if typingLine { proxy.scrollTo(Self.attachId, anchor: .bottom) }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isRecording { recordingTop }
        }
        // Pause and Stop stay where a thumb reaches, whatever the words above them do.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isRecording { recordingBar }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        .onChange(of: session.microphoneSilent) { _, silent in
            if silent, isRecording {
                AccessibilityNotification.Announcement(String(localized: "No sound is reaching the microphone")).post()
            }
        }
    }

    // MARK: While recording

    /// With little room (a short phone, a phone on its side, large text, the keyboard up) only the buttons and
    /// the silent-microphone bar stay pinned: the rest scrolls.
    private var cramped: Bool {
        RecordingLayout.cramped(pageHeight: pageHeight, typing: typingLine,
                                accessibilitySize: typeSize.isAccessibilitySize, compactHeight: heightClass == .compact,
                                largeText: typeSize >= .xxLarge, silent: session.microphoneSilent, paused: session.paused)
    }

    private var recordingHeader: some View {
        RecordingHeader(session: session, language: LocaleNames.name(localeId), device: deviceWord,
                        sendsTranscript: reach == .online, wide: wide, compactHeight: heightClass == .compact,
                        barHeight: barHeight, sensitivity: sensitivity,
                        tune: features.shows(.tools) ? { tuning = true } : nil)
    }

    /// Pinned at the top: a silent microphone always, and the whole header where there is room for it, else one
    /// line of it (not while typing, when the keyboard needs the space).
    private var recordingTop: some View {
        VStack(spacing: 0) {
            if session.microphoneSilent { SilentMicrophoneBanner(showsReason: !cramped) }
            if !cramped {
                recordingHeader.padding(.vertical, 8)
                Divider().frame(maxWidth: 620).padding(.horizontal, 20)
            } else if !typingLine {
                RecordingLine(session: session)
            }
            // Pinned: the page follows the words, so a warning inside it would scroll out of sight.
            if let notice = session.notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .lineLimit(typingLine ? 2 : 4)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    /// The page under the header. The card for a picture or a line keeps its own place in this list whatever
    /// `cramped` says, so that it is not rebuilt (which would drop the keyboard and close a preview): the words
    /// go above it when there is room, and below it when there is not.
    @ViewBuilder private var recordingContent: some View {
        if cramped {
            recordingHeader
            if session.microphoneSilent {
                Text(SilentMicrophoneBanner.reason).font(.callout).foregroundStyle(.red)
            }
            finishAndSend
            spokenHint
        }
        if !cramped { liveWords.id(Self.wordsId) }
        RecordingProjectLine(noteId: session.recordingNote, store: session.store)
        attachCard.id(Self.attachId)
        if cramped { liveWords.id(Self.wordsId) }
    }

    /// Pause and Stop (and Discard once paused), with the words that finish and the other ways to finish.
    private var recordingBar: some View {
        VStack(spacing: 10) {
            clipboardOffer
            if !cramped {
                finishAndSend
                spokenHint
            }
            // Words on every button (the design: every user stumbled on an unlabelled icon). Side by side
            // when they fit, stacked at the larger text sizes.
            ViewThatFits(in: .horizontal) {
                // Pause and Discard keep the width of their words, and Stop takes what is left: with a layout
                // priority on Stop they were squeezed to bare icons (seen on an iPad, 24 December 2026).
                HStack(spacing: 12) {
                    pauseButton.fixedSize(horizontal: true, vertical: false)
                    if session.paused { discardButton.fixedSize(horizontal: true, vertical: false) }
                    stopButton
                }
                // Paused on a phone: Stop on its own row and the other two under it, not three rows.
                VStack(spacing: 10) { stopButton; HStack(spacing: 12) { pauseButton; if session.paused { discardButton } } }
                VStack(spacing: 10) { stopButton; pauseButton; if session.paused { discardButton } }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .alert("Discard this recording?", isPresented: $confirmingDiscard) {
            Button("Discard", role: .destructive) {
                Task { await session.discardRecording() }
            }
            Button("Keep recording", role: .cancel) {}
        } message: {
            Text(session.attachment.isEmpty
                 ? "The \(Self.spoken(session.recordedSeconds)) you have recorded will be deleted from this \(deviceWord). It cannot be brought back."
                 : "The \(Self.spoken(session.recordedSeconds)) you have recorded, and the picture or line added to it, will be deleted from this \(deviceWord). It cannot be brought back.")
        }
    }

    /// A picture on the clipboard is offered beside the buttons, where it is seen wherever the page is scrolled.
    /// The clipboard is not read until the tap; the card below shows the picture once added.
    @ViewBuilder private var clipboardOffer: some View {
        if typingLine {
            // The keyboard needs the room; "Paste picture" is in the card being typed in.
            EmptyView()
        } else if session.attachment.picture != nil {
            Label("A picture is added to this note", systemImage: "photo")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if clipboardHasPicture {
            Button {
                if let image = UIPasteboard.general.image { session.attach(picture: image) }
                clipboardHasPicture = false
            } label: {
                Label("A picture is on the clipboard: add it", systemImage: "doc.on.clipboard.fill")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 16)
        }
    }

    /// The words that act, in plain sight (the owner: "if I had a list of the keywords").
    private var spokenHint: some View {
        Text("Say \"send this now\" or \"stop recording\" at the end, then pause. Headphone play/pause also finishes.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
    }

    /// Finish and send in one press, then stay here to record the next (issue 026). Only the person's own
    /// recipients: the developer of the test build always asks first.
    @ViewBuilder private var finishAndSend: some View {
        if !RecipientStore.shared.added.filter({ $0.link != addressee }).isEmpty {
            // Centred when it fits (iPad landscape), scrolling when it does not (issue 043, item 6).
            ViewThatFits(in: .horizontal) {
                finishAndSendButtons.frame(maxWidth: .infinity)
                ScrollView(.horizontal, showsIndicators: false) { finishAndSendButtons }
                    .contentMargins(.bottom, 0, for: .scrollContent)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !isRecording {
            if session.store.notes.isEmpty {
                // The first visit: below the control, what happens, in one line.
                Text(WorkPlaceText.afterStop(reach))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                WhatsAppLine(asked: $showingHowTo)
            }

            if case .failed(let why) = session.phase {
                card {
                    Label(why, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                    Button("Dismiss") { session.clearFailure() }
                }
            }
            if banner == .update, let latest = newerBuild {
                card {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("v\(latest) is in TestFlight").font(.headline)
                            Text("You have v\(AppInfo.version()). Open TestFlight to update.").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Link(destination: AppInfo.testFlight) { Text("Open").foregroundStyle(DS.Palette.navy) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            if banner == .briefing, let briefing {
                card {
                    if let version = briefing.upgradedTo {
                        if let history = VersionHistory.bundled() {
                            NavigationLink {
                                WhatsNewView(history: history)
                            } label: {
                                Label("Updated to \(version): see what is new", systemImage: "sparkles")
                                    .font(.callout.weight(.semibold))
                            }
                        } else {
                            Link(destination: AppInfo.notes(for: version)) {
                                Label("Updated to \(version): see what is new", systemImage: "sparkles")
                                    .font(.callout.weight(.semibold))
                            }
                        }
                    }
                    ForEach(Array(briefing.lines.prefix(3)), id: \.self) { line in
                        Text(line).font(.callout)
                    }
                    Button("Dismiss") { self.briefing = nil }
                }
            }
            if let name = queuedFor, let id = queuedNoteId {
                SendProgressCard(noteId: id, to: name, session: session) {
                    withAnimation { queuedFor = nil; queuedNoteId = nil }
                }
            }
            if let notice = session.notice {
                card {
                    Label(notice, systemImage: "info.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                    Button("Dismiss") { session.clearNotice() }
                }
            }
            if localeId.isEmpty {
                card {
                    Label("Apple's speech model reports no language on this device, so there is nothing to transcribe with.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            }
            if banner == .reach { reachCard }
            reachWatch
            // Record, then the latest notes under it.
            recent
        }
    }

    // MARK: One banner at a time

    /// The news cards that can wait: at most one shows, and none while a card needs the person (a failure, a
    /// send on its way, a recording that was cut short, no language). The design review, 9 December 2026:
    /// the microphone is what most people came for.
    private enum Banner { case reach, briefing, update }

    private var newerBuild: String? {
        guard let latest = AgentsDesk.shared.report?.latestBuild, AppInfo.isNewer(latest, than: AppInfo.version()) else { return nil }
        return latest
    }

    private var banner: Banner? {
        if case .failed = session.phase { return nil }
        if queuedFor != nil || session.notice != nil || localeId.isEmpty { return nil }
        if reach.saidOnRecord, reachSeen != "\(reach)" { return .reach }
        if let briefing, !briefing.isEmpty { return .briefing }
        if newerBuild != nil { return .update }
        return nil
    }

    // MARK: When Apple Intelligence is not writing debriefs

    /// Whether this device can write a debrief now. Not observable, so it is read again when the app
    /// comes back to the front, when this screen appears, when the local model is downloaded or deleted, and
    /// every 30 seconds while Apple's model is downloading.
    @State private var reach = DebriefReach.current
    @Environment(\.scenePhase) private var scenePhase
    /// The reach last dismissed with "Got it", so the card comes back if the reason changes.
    @AppStorage("vd.reachSeen") private var reachSeen = ""
    @AppStorage(OnlineDebriefConsent.versionKey) private var onlineConsent = 0

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    /// Apple Intelligence switched off, still downloading or unavailable: what still works and what to do.
    @ViewBuilder private var reachCard: some View {
        let reach = self.reach
        if reach.saidOnRecord, reachSeen != "\(reach)" {
            card {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reach.headline(device: deviceWord)).font(.callout.weight(.semibold))
                        Text(reach.message(device: deviceWord)).font(.callout).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "text.bubble").foregroundStyle(DS.Palette.amber)
                }
                Button("Got it") { reachSeen = "\(reach)" }
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .accessibilityElement(children: .contain)
        }
    }

    /// Keeps `reach` current, whether or not its card is the one showing.
    private var reachWatch: some View {
        Color.clear.frame(height: 0)
            // The online debrief agreed to on a note, in Settings or on the page that asks again.
            .onChange(of: onlineConsent) { _, _ in self.reach = DebriefReach.current }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { self.reach = DebriefReach.current }
            }
            // Back from Settings, Diagnostics after downloading (or deleting) the local model.
            .onAppear { self.reach = DebriefReach.current }
            .onChange(of: LocalModelHub.shared.isDownloaded) { _, _ in self.reach = DebriefReach.current }
            .task(id: reach) {
                while self.reach == .downloading, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    self.reach = DebriefReach.current
                }
            }
    }

    /// While recording: add a picture and a line that go with the note (the owner: "I just took a screenshot
    /// of this; where do I put it? Detect copy and paste here"). A picture on the clipboard is offered at
    /// once, without reading it until you tap.
    private var attachCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                if let attached = session.attachment.picture {
                    HStack(spacing: 10) {
                        Button { previewingPicture = true } label: {
                            Image(uiImage: attached).resizable().scaledToFill()
                                .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show the picture full size")
                        .fullScreenCover(isPresented: $previewingPicture) { PicturePreview(image: attached) }
                        Text(session.recordingRecipient.map { String(localized: "Goes with the note to \($0.name)") }
                             ?? String(localized: "Kept with this note. Not sent unless you send the note."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove", role: .destructive) { session.attach(picture: nil) }.font(.footnote)
                    }
                }
                TextField("Add a line (optional)", text: Binding(get: { session.attachment.line }, set: { session.attach(line: $0) }), axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .focused($typingLine)
                HStack(spacing: 10) {
                    Button {
                        if let image = UIPasteboard.general.image { session.attach(picture: image) }
                    } label: { Label("Paste picture", systemImage: "doc.on.clipboard") }
                    // The closure holds the recording it was drawn for: a slow photo cannot go to another.
                    PhotoChooser { [id = session.recordingNote] in session.attach(picked: $0, to: id) }
                }
                .buttonStyle(.bordered)
                .font(.footnote)
            }
        }
        .onAppear { clipboardHasPicture = UIPasteboard.general.hasImages }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            clipboardHasPicture = UIPasteboard.general.hasImages
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            clipboardHasPicture = UIPasteboard.general.hasImages
        }
    }

    /// The words as they are heard: a preview, large enough to follow from where the device lies.
    private var liveWords: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Also while words still arrive: it says when the recording is being kept from the live audio.
            if !session.liveNote.isEmpty {
                Label(session.liveNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if !session.liveSettled.isEmpty || !session.liveVolatile.isEmpty {
                (Text(session.liveSettled) + Text(session.liveVolatile).foregroundStyle(.secondary))
                    .font(wide ? .title2 : .title3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if session.liveNote.isEmpty {
                Text(session.paused ? String(localized: "Paused: not listening")
                     : String(localized: "record.listening", defaultValue: "Listening"))
                    .font(wide ? .title2 : .title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The end of the words: seeing it again after scrolling away takes up following.
        .overlay(alignment: .bottom) {
            Color.clear.frame(height: 1)
                .onScrollVisibilityChange(threshold: 0.5) { follow.endOfWords(inView: $0) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live transcript")
    }

    @ViewBuilder
    private var recent: some View {
        // A finished recording with no words in it (silence, a tap by mistake) stays in the library, with its
        // audio, but does not crowd Recent. Anything still being made, anything with words, and anything whose
        // transcript failed, shows.
        let notes = Array(session.store.notes.filter { !Self.isEmptyRecording($0, session: session) }.prefix(5))
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent")
                    .font(.title3.weight(.bold))
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(notes) { note in
                        NavigationLink(value: note.id) {
                            NoteRow(note: note, working: session.workingText(for: note.id),
                                    recording: session.isRecordingNote(note.id), showsDay: true)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if note.id != notes.last?.id {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .dsSurface()
                Button {
                    UsageLog.shared.action("home.recent.all")
                    go(.library)
                } label: {
                    Label("All notes", systemImage: "list.bullet")
                        .font(.callout)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func isEmptyRecording(_ note: Note, session: DebriefSession) -> Bool {
        !note.processing
            && note.run.transcript?.isEmpty != false
            && note.transcriptFailure == nil
            && session.workingText(for: note.id) == nil
            && session.canDelete(note.id)
            && session.store.pictureURL(for: note.id) == nil && session.store.line(for: note.id) == nil
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 0, alignment: .leading)
        .dsSurface()
    }

    // MARK: The control, pinned where a thumb reaches

    /// Who the next recording is for, as one pill with a menu. "Just me" unless a person is chosen.
    private var recipientPill: some View {
        Menu {
            Picker("Who it is for", selection: $addressee) {
                Text("Just me").tag("")
                ForEach(RecipientStore.shared.offered(features)) { recipient in
                    Text(recipient.name).tag(recipient.link)
                }
            }
            Button("Add a person", systemImage: "plus") { addingPerson = true }
        } label: {
            RecordPill(title: String(localized: "For: \(addresseeRecipient?.name ?? String(localized: "Just me"))"), systemImage: "person")
        }
        .tint(.primary)
        .accessibilityLabel("Who it is for: \(addresseeRecipient?.name ?? String(localized: "Just me"))")
    }

    /// Who and which language, side by side when they fit, one above the other at the larger text sizes.
    private var pills: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { recipientPill; LanguageMenu(pill: true).disabled(session.isBusy) }
            VStack(spacing: 8) { recipientPill; LanguageMenu(pill: true).disabled(session.isBusy) }
        }
    }

    /// Where the note goes: one line that follows the choice.
    private var addresseeCaption: String {
        guard let recipient = addresseeRecipient else { return OnlineDebriefConsent.sentLine(device: deviceWord, sendsTranscript: reach == .online) }
        return String(localized: "Sent to \(recipient.name) when you stop. A copy stays on this \(deviceWord).")
    }

    /// Before recording: the button, who it is for, and where it goes.
    private var controls: some View {
        VStack(spacing: 10) {
            VoiceMark()
            startButton
            pills
            RecordProjectChoice()
            // Where the note goes, by the button.
            Text(addresseeCaption)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if session.isProcessing {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $addingPerson) { AddPersonSheet() }
    }

    /// Before recording: the round button, with what it does written beneath it.
    private var startButton: some View {
        let size = wide ? min(micSize * 1.4, 220) : min(micSize, 180)
        return Button {
            Task { await toggle() }
        } label: {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(localeId.isEmpty ? Color.gray : tunedColour)
                        .frame(width: size, height: size)
                    Circle()
                        .strokeBorder(tunedColour.opacity(0.18), lineWidth: 8)
                        .frame(width: size + 20, height: size + 20)
                    Image(systemName: "mic.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(onTunedColour)
                }
                Text(addresseeRecipient.map { String(localized: "Start recording for \($0.name)") } ?? String(localized: "Start recording"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Live whatever the pipeline is doing: a thought that arrives while the last note is being
        // written up is recorded, and waits its turn (issue 030).
        .disabled(localeId.isEmpty || starting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(addresseeRecipient.map { String(localized: "Start recording for \($0.name)") } ?? String(localized: "Start recording"))
        .accessibilityHint(addresseeRecipient.map { String(localized: "Kept on this \(deviceWord) and sent to \($0.name) when you stop") }
                           ?? String(localized: "Kept on this \(deviceWord) and not sent to a person"))
        .accessibilityAddTraits(.isButton)
    }

    /// Pause and carry on, in the same note (the owner: "a pause button and the finish button").
    private var pauseButton: some View {
        Button {
            Task { if session.paused { await session.resumeRecording() } else { await session.pauseRecording() } }
        } label: {
            Label(session.paused ? "Carry on" : "Pause", systemImage: session.paused ? "play.fill" : "pause.fill")
                .font(.headline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 22)
                .frame(minHeight: 56)
                .frame(maxWidth: .infinity)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(session.paused ? "Carry on recording" : "Pause recording")
    }

    /// Shown once paused: throws the recording away after one question.
    private var discardButton: some View {
        Button { confirmingDiscard = true } label: {
            Label("Discard", systemImage: "trash")
                .font(.headline)
                .foregroundStyle(.red)
                .padding(.horizontal, 22)
                .frame(minHeight: 56)
                .frame(maxWidth: .infinity)
                .overlay(Capsule().strokeBorder(Color.red, lineWidth: 2))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Discard this recording")
    }

    /// What finishing does, said on the button: kept, then written up, and sent if a person was chosen.
    private var stopTitle: String {
        if let to = session.recordingRecipient { return String(localized: "Stop and send to \(to.name)") }
        return reach.canDebrief ? String(localized: "Stop and debrief") : String(localized: "Stop and transcribe")
    }

    private var stopButton: some View {
        Button {
            Task { await toggle() }
        } label: {
            Label(stopTitle, systemImage: "checkmark")
                .font(.headline)
                .foregroundStyle(onTunedColour)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 22)
                .frame(minHeight: 56)
                .frame(maxWidth: .infinity)
                .background(tunedColour.gradient, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stopTitle)
        .accessibilityHint("The recording is kept either way")
    }

    /// "2 minutes, 14 seconds", for VoiceOver.
    static func spoken(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        return formatter.string(from: seconds.rounded(.down)) ?? Timecode.duration(seconds: seconds)
    }

    /// After the microphone has closed: the stop haptic, then (only now) a VoiceOver announcement.
    /// Said only when a note was kept: a recording that came to nothing is not announced as saved.
    private func recordingEnded(after seconds: TimeInterval, saved: Bool) {
        stopTick += 1
        if saved {
            AccessibilityNotification.Announcement(String(localized: "Recording stopped, \(Self.spoken(seconds)), saved")).post()
        }
    }

    private var finishAndSendButtons: some View {
        HStack(spacing: 8) {
            ForEach(RecipientStore.shared.added.filter { $0.link != addressee }) { recipient in
                Button {
                    Task {
                        // The session sends it (audit M3); it goes to this one instead of the chosen contact.
                        session.redirectRecording(to: recipient)
                        let seconds = session.recordedSeconds
                        let id = await session.stopRecording()
                        recordingEnded(after: seconds, saved: id != nil)
                        if let id {
                            queuedFor = recipient.name
                            queuedNoteId = id
                        }
                    }
                } label: {
                    Label("Finish and send to \(recipient.name)", systemImage: "paperplane.fill")
                        .frame(minHeight: 32)
                }
                // Not the next step: that is Stop, in green.
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.horizontal, 16)
    }

    private var caption: String {
        if session.isProcessing {
            return session.waiting.isEmpty
                ? String(localized: "You can record now. The last note is being written up.")
                : String(localized: "You can record now. The last note is being written up, \(session.waiting.count) more waiting.")
        }
        if let to = addresseeRecipient { return String(localized: "Saved on this \(deviceWord) as you speak, and sent to \(to.name) when you stop.") }
        return reach == .online
            ? String(localized: "Saved on this \(deviceWord) as you speak. To write the debrief online, the transcript text, not the recording, is sent.")
            : String(localized: "Saved on this \(deviceWord) as you speak. Not sent to a person unless you choose one.")
    }

    /// Opens on what was just shared in, or stays. Either way it is not asked again.
    private func show(arrived shared: SharedIn) {
        guard !shared.ids.isEmpty else { return }
        arrived = SharedIn()
        switch SharedArrival.opens(shared, recording: session.microphoneInUse || starting,
                                   pageOpen: !path.isEmpty || !pageInFront, covered: Presented.anything) {
        case .note(let id): path.append(id)
        case .notes: showNotes()
        case .stay: break
        }
    }

    private func toggle() async {
        if isRecording {
            UsageLog.shared.action("record.finish")
            // Who it goes to was fixed when it started (a contact here, or Claude from the Talk button), and
            // the session sends it however the recording ends (audit M3).
            let recipient = session.recordingRecipient
            let seconds = session.recordedSeconds
            let stopped = await session.stopRecording()
            // The microphone is closed by now.
            recordingEnded(after: seconds, saved: stopped != nil)
            if let id = stopped {
                if let to = recipient {
                    // Chosen before recording, so finishing is the send: no second question.
                    queuedFor = to.name
                    queuedNoteId = id
                } else {
                    path.append(id)
                }
            }
        } else {
            guard !starting else { return }
            starting = true
            defer { starting = false }
            UsageLog.shared.action(addresseeRecipient == nil ? "record.start" : "record.start.for-contact")
            // The haptic first, then the microphone about a tenth of a second later, so the buzz is not recorded.
            startTick += 1
            try? await Task.sleep(for: .milliseconds(120))
            guard !isRecording else {
                UsageLog.shared.action("record.start.skipped-already-recording")
                return
            }
            await session.startRecording(localeId: localeId, for: addresseeRecipient)
        }
    }
}

/// The language Apple's speech model is told to listen for. It has to be chosen before recording.
struct LanguageMenu: View {
    @AppStorage("vd.localeId") private var localeId = ""
    /// Set once the one-time move away from a region-picked locale has been made.
    @AppStorage("vd.localeFollowsPreferred") private var localeFixed = false
    @State private var locales: [String] = []
    /// As the capsule under the record button, with the language in full.
    var pill = false

    var body: some View {
        Menu {
            Picker("Language spoken", selection: $localeId) {
                ForEach(locales, id: \.self) { id in
                    Text(LocaleNames.name(id)).tag(id)
                }
            }
        } label: {
            if pill {
                RecordPill(title: localeId.isEmpty ? String(localized: "Language") : LocaleNames.name(localeId), systemImage: "globe")
            } else {
                Label(localeId.isEmpty ? String(localized: "Language") : LocaleNames.language(localeId), systemImage: "globe")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.medium))
            }
        }
        .tint(pill ? Color.primary : Color.accentColor)
        .accessibilityLabel("Language spoken: \(localeId.isEmpty ? String(localized: "none") : LocaleNames.name(localeId))")
        .task {
            let supported = await SpeechFileTranscriber.supportedLocaleIds()
            locales = supported
            if localeId.isEmpty || !supported.contains(localeId) {
                localeId = await SpeechFileTranscriber.defaultLocaleId() ?? supported.first ?? ""
            } else if !localeFixed {
                // Once: a locale the old rule picked from the region (such as en-ZA on an en-GB
                // device) moves to the preferred language's own. One that the old rule would not have
                // picked was chosen by hand, and stays.
                let old = await SpeechFileTranscriber.regionLocaleId()
                if let better = LocalePick.replacement(for: localeId, oldPick: old, preferred: Locale.preferredLanguages, supported: supported) {
                    localeId = better
                }
            }
            localeFixed = true
        }
    }
}

/// A capsule with a menu behind it, under the record button: who it is for, and the language.
struct RecordPill: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title).multilineTextAlignment(.center)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .font(.body.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .contentShape(Capsule())
    }
}

/// The app's sound bars becoming lines of text, above the record button. Decoration only.
struct VoiceMark: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private static let bars: [CGFloat] = [14, 28, 40, 30, 20]
    private static let lines: [(width: CGFloat, strength: Double)] = [(66, 1), (72, 0.65), (42, 0.35)]

    var body: some View {
        // The largest text sizes need the room for words.
        if !typeSize.isAccessibilitySize {
            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    ForEach(Array(Self.bars.enumerated()), id: \.offset) { _, height in
                        Capsule().frame(width: 5, height: height)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.lines.enumerated()), id: \.offset) { _, line in
                        Capsule().frame(width: line.width, height: 6).opacity(line.strength)
                    }
                }
            }
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }
}

/// A note in a list: what it says, when, how long, and its state in words.
struct NoteRow: View {
    let note: Note
    var working: String?
    /// True for the note whose recording is being made now.
    var recording = false
    /// True where notes from different days sit together (Recent), so the day is said.
    var showsDay = false
    /// In a search, the words around what matched, when that is not in the title.
    var match: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "waveform")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title(using: GlossaryStore.shared.rules))
                    .font(.body)
                    .lineLimit(2)
                if let match {
                    Text(match)
                        .font(.footnote)
                        .lineLimit(2)
                }
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                // At most one mark, in words and its colour (the design; Model/NoteMark.swift).
                NoteMarkPill(mark: NoteMark.of(note, working: working, recording: recording))
            }
            Spacer(minLength: 8)
            if working != nil {
                ProgressView()
            }
        }
    }

    private var subtitle: String {
        let time = note.createdAt.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
        var day = ""
        if showsDay, !Calendar.current.isDateInToday(note.createdAt) {
            day = Calendar.current.isDateInYesterday(note.createdAt)
                ? String(localized: "Yesterday") + " "
                : note.createdAt.formatted(.dateTime.day().month(.abbreviated)) + " "
        }
        var parts = [day + time]
        if let from = note.fromName { parts.insert(String(localized: "From \(from)"), at: 0) }
        if let seconds = note.run.audioSeconds { parts.append(Timecode.length(seconds: seconds)) }
        // What is working, and a failed send, are said by the mark below; the rest is said here.
        if working == nil, !recording, note.stateLine != Note.onThisDevice { parts.append(note.stateLine) }
        if working == nil, note.sendProblem == nil {
            if let to = note.pendingSend?.name { parts.append(String(localized: "Waiting to send to \(to)")) }
            else if let sent = note.sends?.last { parts.append(String(localized: "Sent to \(sent.to)") + " " + sent.at.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))) }
        }
        return parts.joined(separator: " · ")
    }
}


/// Chips laid out left to right, wrapping onto a new line when the row is full. Each line is centred, or
/// starts at the leading edge. A chip wider than the row is given the row's width, so that its words wrap.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8
    var centred = true

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX + (centred ? (bounds.width - row.width) / 2 : 0)
            for index in row.items {
                let size = fitted(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func fitted(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let own = subview.sizeThatFits(.unspecified)
        return own.width > width ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) : own
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = fitted(subviews[index], width: width)
            let extra = rows[rows.count - 1].items.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            let gap: CGFloat = rows[rows.count - 1].items.isEmpty ? 0 : spacing
            rows[rows.count - 1].items.append(index)
            rows[rows.count - 1].width += gap + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
