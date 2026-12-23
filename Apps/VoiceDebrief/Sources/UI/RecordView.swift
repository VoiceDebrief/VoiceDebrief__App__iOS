import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Home: one large control to record, the words as they are spoken, and the most recent notes.
/// Stopping saves the note and opens it at once; the transcript and debrief fill in there.
struct RecordView: View {
    let session: DebriefSession
    let book: VaultBook
    /// Opens another part of the app, for the tiles below the recording.
    var go: (RootTab) -> Void = { _ in }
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

    /// iPad and Mac at full width: the two-column record screen.
    private var wide: Bool { sizeClass == .regular }
    /// A picture added while recording (pasted or chosen) and a line, sent with the note when it goes.
    @State private var attached: UIImage?
    /// The attached picture shown full size (the owner: "click on the little screenshot and see a preview").
    @State private var previewingPicture = false
    @State private var attachedLine = ""
    @State private var attachSender = PictureSender()
    @State private var clipboardHasPicture = false
    @State private var path: [String] = []

    private var isRecording: Bool {
        if case .recording = session.phase { return true }
        return false
    }

    private static let bottomId = "record-bottom"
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
    @ScaledMetric(relativeTo: .largeTitle) private var micSize: CGFloat = 120
    /// True while this screen is showing: it then finishes a Talk to Claude recording too.
    @State private var onScreen = false
    /// What is new since the app was last opened, worked out once when the screen first appears (issue 025).
    @State private var briefing: Briefing?
    @AppStorage("vd.lastOpened") private var lastOpened: Double = 0
    @AppStorage("vd.lastVersion") private var lastVersion = ""

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                Group {
                    if wide {
                        // iPad and Mac: what you do on the left, what came back on the right (the owner:
                        // "on the iPad or laptop we can do better"). The control stays in the left column.
                        RecordWideLayout {
                            // While recording, the time first and then the control ("Recording 1:30" sat
                            // below the Finish button, seen in the screens session's pictures). Pinned, so
                            // the growing words scroll under them and the button never leaves the screen.
                            recordingHeader
                            controls
                        } left: {
                            content
                            Color.clear.frame(height: 1).id(Self.bottomId)
                        } right: {
                            // Tabs: the live conversation, Claude's updates, the agents, and your notes.
                            RecordSidePane(session: session, book: book) {
                                explore
                            }
                            // While recording the column steps back so the words are what the eye finds.
                            .opacity(isRecording ? 0.3 : 1)
                            .allowsHitTesting(!isRecording)
                            .animation(.easeOut(duration: 0.2), value: isRecording)
                        }
                    } else {
                        ScrollView {
                            VStack(spacing: 24) {
                                // At the top when idle; while recording it is pinned above the growing words.
                                if !isRecording { controls }
                                content
                                // The live words grow downwards: this is what the screen follows while recording.
                                Color.clear.frame(height: 1).id(Self.bottomId)
                            }
                            .frame(maxWidth: 560)
                            .padding(.horizontal, 20)
                            .padding(.top, 24)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .onChange(of: session.liveSettled.count + session.liveVolatile.count) { _, _ in
                    guard isRecording else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
                }
            }
            .safeAreaInset(edge: .top) {
                if isRecording && !wide { controls.background(.bar) }
            }
            .navigationTitle("VoiceDebrief")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // While recording nothing sits at the top; Discard is a button beside Pause once paused.
                if !isRecording {
                    if features.shows(.credit) {
                        ToolbarItem(placement: .topBarLeading) { CreditCounter() }
                    }
                    ToolbarItem(placement: .topBarLeading) { VersionBadge() }
                }
                ToolbarItem(placement: .topBarTrailing) { WorkStatusIcons(session: session) }
                if !isRecording {
                    if features.shows(.agents) {
                        ToolbarItem(placement: .topBarTrailing) {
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
                        LanguageMenu()
                            .disabled(session.isBusy)
                    }
                }
            }
            // The shared vault's report says whether a newer build is waiting, and carries Claude's replies.
            .task { await AgentsDesk.shared.refresh(book: book) }
            .sheet(isPresented: $tuning) { tunePanel }
            .sheet(isPresented: $showingMessages) {
                NavigationStack { MessagesToClaudeView(session: session, book: book) }
                    .presentationSizing(.page)
            }
            .navigationDestination(for: String.self) { id in
                NoteDetailView(noteId: id, session: session, book: book)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: AudioIntake.importableTypes, allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let chosen = localeId
                    Task { @MainActor in
                        if let id = session.importFile(url, localeId: chosen) { path.append(id) }
                    }
                }
            }
            .onChange(of: isRecording) { _, recording in
                // Keep the screen awake while recording: the recording stops if the app leaves the front.
                Task { @MainActor in UIApplication.shared.isIdleTimerDisabled = recording }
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
                                         version: version)
                lastOpened = Date().timeIntervalSince1970
                lastVersion = version
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: The middle of the screen

    /// "Recording" or "Paused", the time recorded, and one line saying who the note is for (the owner,
    /// 9 December 2026: the clock kept running while paused, and "saved to this device" next to "for Claude
    /// (developer)" left it unclear whether the note was for himself or for the developer).
    @ViewBuilder private var recordingHeader: some View {
        if case .recording(let since) = session.phase {
            VStack(spacing: 6) {
                if session.paused {
                    Label("Paused", systemImage: "pause.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    // Frozen at the time recorded: a timer view keeps counting from `since`, pause or not.
                    Text(Self.clock(session.recordedSeconds))
                        .font(.system(.largeTitle, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                } else {
                    Label("Recording", systemImage: "circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                    Text(since, style: .timer)
                        .font(.system(.largeTitle, design: .rounded).monospacedDigit())
                        // The counter by the buttons says the time to VoiceOver, without the pauses.
                        .accessibilityHidden(true)
                }
                destinationLine
            }
        }
    }

    /// Who this recording is for, said once: just me, or a recipient (with the copy kept here).
    @ViewBuilder private var destinationLine: some View {
        if let to = addresseeRecipient {
            VStack(spacing: 2) {
                Label("For \(to.name)", systemImage: "paperplane.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Sent to \(to.name) when you finish. A copy stays on this \(deviceWord).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        } else {
            VStack(spacing: 2) {
                Label("Just me", systemImage: "person.fill")
                    .font(.footnote.weight(.semibold))
                Text(reach == .online ? OnlineDebriefConsent.sentLine(device: deviceWord, sendsTranscript: true) : "Kept on this \(deviceWord) only. Nothing is sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
    }

    /// m:ss, or h:mm:ss past the hour, like the running timer.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    @ViewBuilder
    private var content: some View {
        if case .recording = session.phase {
            // On iPad and Mac the header sits above the control instead (see the wide layout).
            if !wide { recordingHeader }
            liveCard
            attachCard
        } else {
            if session.store.notes.isEmpty {
                // The first visit: below the control, what happens, in a picture and one line.
                SectionHero(tab: .record, title: "Your first voice note",
                            line: reach.canDebrief
                                ? "Saved as you speak, then transcribed and debriefed on this device."
                                : "Saved as you speak, then transcribed on this device.",
                            height: 210, image: "VDArt-hero")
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
                        Link("Open", destination: AppInfo.testFlight).buttonStyle(.borderedProminent)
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
            // Record, then the latest notes under it; the Explore tiles follow on a phone and sit in the
            // right column on an iPad or Mac.
            if !isRecording { recent }
            if !wide { explore }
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
        if !reach.canDebrief, reachSeen != "\(reach)" { return .reach }
        if let briefing, !briefing.isEmpty { return .briefing }
        if newerBuild != nil { return .update }
        return nil
    }

    // MARK: Devices without Apple Intelligence

    /// Whether this device can write a debrief now. Not observable, so it is read again when the app
    /// comes back to the front, when this screen appears, when the local model is downloaded or deleted, and
    /// every 30 seconds while Apple's model is downloading.
    @State private var reach = DebriefReach.current
    @Environment(\.scenePhase) private var scenePhase
    /// The reach last dismissed with "Got it", so the card comes back if the reason changes.
    @AppStorage("vd.reachSeen") private var reachSeen = ""

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    /// Before the first recording on a device without Apple Intelligence (Joey's A16 iPad): what
    /// still works and what does not, so a note without a debrief is expected rather than a fault.
    @ViewBuilder private var reachCard: some View {
        let reach = self.reach
        if !reach.canDebrief, reachSeen != "\(reach)" {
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

    /// Every other part of the app, one illustrated tile each, so that a person can find and try it.
    /// Titles, symbols, colours and pictures come from `RootTab` (Sources/UI/Design/Sections.swift).
    private var explore: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            DSSectionHeader(title: "Explore", symbol: "square.grid.2x2.fill",
                            subtitle: wide ? nil : exploreLine)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 130 : 150), spacing: DS.Space.s)], spacing: DS.Space.s) {
                ForEach(RootTab.allCases.filter { $0 != .record && features.showsTab($0) }) { tab in
                    Button {
                        UsageLog.shared.action("home.tile.\(tab.rawValue)")
                        go(tab)
                    } label: {
                        SectionTile(tab: tab, compact: wide)
                    }
                    .buttonStyle(.plain)
                }
            }
            Link(destination: AppInfo.notes()) {
                Label("What is new in \(AppInfo.shortVersion())", systemImage: Icon.whatsNew)
                    .font(.callout)
            }
        }
        .padding(.top, DS.Space.xs)
    }

    private var exploreLine: String {
        features.advanced ? "Everything else the app can do. Each tile opens it." : "The rest of the app. Each tile opens it."
    }

    /// While recording: add a picture and a line that go with the note (the owner: "I just took a screenshot
    /// of this; where do I put it? Detect copy and paste here"). A picture on the clipboard is offered at
    /// once, without reading it until you tap.
    private var attachCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                if let attached {
                    HStack(spacing: 10) {
                        Button { previewingPicture = true } label: {
                            Image(uiImage: attached).resizable().scaledToFill()
                                .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show the picture full size")
                        .fullScreenCover(isPresented: $previewingPicture) { PicturePreview(image: attached) }
                        Text(addresseeRecipient.map { "Goes with the note to \($0.name)" } ?? "Kept with nothing: choose who the note is for to send it")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove", role: .destructive) { self.attached = nil }.font(.footnote)
                    }
                } else if clipboardHasPicture {
                    Button {
                        if let image = UIPasteboard.general.image { attached = image }
                        clipboardHasPicture = false
                    } label: {
                        Label("A picture is on the clipboard: add it to this note", systemImage: "doc.on.clipboard.fill")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderedProminent)
                }
                TextField("Add a line (optional)", text: $attachedLine, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 10) {
                    Button {
                        if let image = UIPasteboard.general.image { attached = image }
                    } label: { Label("Paste picture", systemImage: "doc.on.clipboard") }
                    PhotoChooser { attached = $0 }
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

    private var liveCard: some View {
        card {
            if session.microphoneSilent {
                Label("No sound is reaching the microphone. Another app (a call, FaceTime, Siri, the car) may be using it, or the microphone is covered.",
                      systemImage: "mic.slash.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !session.liveSettled.isEmpty || !session.liveVolatile.isEmpty {
                (Text(session.liveSettled) + Text(session.liveVolatile).foregroundStyle(.secondary))
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !session.liveNote.isEmpty {
                Text(session.liveNote).font(.footnote).foregroundStyle(.orange)
            } else {
                Text(session.paused ? "Paused: not listening" : "Listening").font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live transcript")
    }

    @ViewBuilder
    private var recent: some View {
        // A finished recording with no words in it (silence, a tap by mistake) stays in the library, with its
        // audio, but does not crowd Recent. Anything still being made, and anything with words, shows.
        let notes = Array(session.store.notes.filter { !Self.isEmptyRecording($0, session: session) }.prefix(5))
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent")
                    .font(.headline)
                    .padding(.leading, 4)
                VStack(spacing: 0) {
                    ForEach(notes) { note in
                        NavigationLink(value: note.id) {
                            NoteRow(note: note, working: session.workingText(for: note.id), showsDay: true)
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
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func isEmptyRecording(_ note: Note, session: DebriefSession) -> Bool {
        !note.processing
            && note.run.transcript?.isEmpty != false
            && session.workingText(for: note.id) == nil
            && session.canDelete(note.id)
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

    private var addresseeChips: some View {
        Group {
            if wide {
                // In the iPad and Mac column the chips wrap onto more lines rather than run off the edge
                // ("Maria (in" was cut, seen in the screens session's pictures).
                ChipFlow(spacing: 8) { chipItems }
            } else {
                ViewThatFits(in: .horizontal) {
                    chipRow
                    ScrollView(.horizontal, showsIndicators: false) { chipRow.padding(.horizontal, 16) }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $addingPerson) { AddPersonSheet() }
    }

    /// One line under the chips that follows the choice.
    private var addresseeCaption: String {
        guard let recipient = addresseeRecipient else { return OnlineDebriefConsent.sentLine(device: deviceWord, sendsTranscript: reach == .online) }
        return recipient.name == RecipientStore.builtInName
            ? "Sent to Claude (developer) when you stop. A copy stays on this \(deviceWord)."
            : "Sent to \(recipient.name) when you stop. A copy stays on this \(deviceWord)."
    }

    private var chipRow: some View {
        HStack(spacing: 8) { chipItems }
    }

    @ViewBuilder private var chipItems: some View {
                chip("Just me", systemImage: "person", selected: addresseeRecipient == nil) { addressee = "" }
                ForEach(RecipientStore.shared.offered(features)) { recipient in
                    // Tap again to clear: nothing chosen is Just me.
                    chip(recipient.name, systemImage: "paperplane", selected: addressee == recipient.link) {
                        addressee = addressee == recipient.link ? "" : recipient.link
                    }
                }
                Button {
                    addingPerson = true
                } label: {
                    Label("Add", systemImage: "plus")
                        .accessibilityLabel("Add another person to send to")
                        .font(.body)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
    }

    private func chip(_ title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: selected ? "checkmark" : systemImage)
                .font(.body.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if !isRecording {
                Text("Record a voice note")
                    .font(.title2.weight(.semibold))
                // One "Send to" row, tap to choose or to clear, and one line under it that follows the choice.
                Text("Send to")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                addresseeChips
                Text(addresseeCaption)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                // Who it is for is said once, in the header above (not here as well).
                LevelBars(levels: session.levels.map { pow($0, 1 / max(sensitivity, 0.2)) }, height: barHeight, barWidth: 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Microphone level")
                // A small counter: that it is still recording and still hearing words (the owner).
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    HStack(spacing: 10) {
                        if session.paused { Label("Paused", systemImage: "pause.fill").foregroundStyle(.orange) }
                        Group {
                            Text(Timecode.duration(seconds: session.recordedSeconds)).monospacedDigit()
                            Text("·")
                            Text("\(session.wordsHeard) words").monospacedDigit()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(Self.spoken(session.recordedSeconds)) recorded, \(session.wordsHeard) words")
                        .accessibilityAddTraits(.updatesFrequently)
                        if features.shows(.tools) {
                            Button { tuning = true } label: { Image(systemName: "slider.horizontal.3") }
                                .accessibilityLabel("Tune this screen")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            if isRecording {
                // Words on both buttons (the design: every user stumbled on an unlabelled icon). Side by
                // side when they fit, stacked at the larger text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { pauseButton; if session.paused { discardButton }; stopButton }
                    VStack(spacing: 10) { stopButton; pauseButton; if session.paused { discardButton } }
                }
                .padding(.horizontal, 16)
            } else {
                startButton
            }

            if !isRecording, session.isProcessing {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if isRecording {
                // The words that act, in plain sight (the owner: "if I had a list of the keywords").
                Text("Say \"send this now\" or \"stop recording\" at the end, then pause. Headphone play/pause also finishes.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // Finish and send in one press, then stay here to record the next (issue 026). Only the
            // person's own recipients: the developer of the test build always asks first.
            if isRecording, !RecipientStore.shared.added.filter({ $0.link != addressee }).isEmpty {
                // Centred when it fits (iPad landscape), scrolling when it does not (issue 043, item 6).
                ViewThatFits(in: .horizontal) {
                    finishAndSendButtons.frame(maxWidth: .infinity)
                    ScrollView(.horizontal, showsIndicators: false) { finishAndSendButtons }
                }
            }

            if !isRecording {
                // An audio file, a screenshot or a picture: one menu, so the microphone stands alone.
                ImportMenu(recipient: addresseeRecipient, canImportAudio: !localeId.isEmpty) { importing = true }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .alert("Discard this recording?", isPresented: $confirmingDiscard) {
            Button("Discard", role: .destructive) {
                Task { await session.discardRecording() }
            }
            Button("Keep recording", role: .cancel) {}
        } message: {
            Text("The \(Self.spoken(session.recordedSeconds)) you have recorded will be deleted from this \(deviceWord). It cannot be brought back.")
        }
    }

    /// Before recording: the round button, with what it does written beneath it.
    private var startButton: some View {
        let size = min(micSize, 180)
        return Button {
            Task { await toggle() }
        } label: {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(localeId.isEmpty ? AnyShapeStyle(Color.gray) : AnyShapeStyle(tunedColour.gradient))
                        .frame(width: size, height: size)
                    Circle()
                        .strokeBorder(.white.opacity(0.35), lineWidth: 2)
                        .frame(width: size, height: size)
                    Circle()
                        .strokeBorder(tunedColour.opacity(0.18), lineWidth: 8)
                        .frame(width: size + 20, height: size + 20)
                    Image(systemName: "mic.fill")
                        .font(.system(size: size * 0.38, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(addresseeRecipient.map { "Start recording for \($0.name)" } ?? "Start recording")
                    .font(.headline)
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
        .accessibilityLabel(addresseeRecipient.map { "Start recording for \($0.name)" } ?? "Start recording")
        .accessibilityHint(addresseeRecipient.map { "Kept on this \(deviceWord) and sent to \($0.name) when you stop" }
                           ?? "Recordings stay on this \(deviceWord)")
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
        if let to = session.recordingRecipient ?? addresseeRecipient { return "Stop and send to \(to.name)" }
        return reach.canDebrief ? "Stop and debrief" : "Stop and transcribe"
    }

    private var stopButton: some View {
        Button {
            Task { await toggle() }
        } label: {
            Label(stopTitle, systemImage: "checkmark")
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 22)
                .frame(minHeight: 56)
                .frame(maxWidth: .infinity)
                .background(tunedColour.gradient, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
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
            AccessibilityNotification.Announcement("Recording stopped, \(Self.spoken(seconds)), saved").post()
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
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.horizontal, 16)
    }

    private var caption: String {
        if session.isProcessing {
            let more = session.waiting.isEmpty ? "" : ", \(session.waiting.count) more waiting"
            return "You can record now. The last note is being written up\(more)."
        }
        if let to = addresseeRecipient { return "Saved on this \(deviceWord) as you speak, and sent to \(to.name) when you stop." }
        return reach == .online ? "Saved on this \(deviceWord) as you speak. Only the transcript text is sent, to write the debrief online." : "Saved on this \(deviceWord) as you speak. Nothing is sent unless you choose a person."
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
                    let image = attached, line = attachedLine
                    if image != nil || !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if let image, let jpeg = PictureSender.jpeg(image) { session.store.keepPicture(jpeg, for: id) }
                        Task { await attachSender.send(image: image, caption: line, to: to, about: id) }
                    }
                    attached = nil; attachedLine = ""
                    queuedFor = to.name
                    queuedNoteId = id
                } else {
                    attached = nil; attachedLine = ""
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

    var body: some View {
        Menu {
            Picker("Language spoken", selection: $localeId) {
                ForEach(locales, id: \.self) { id in
                    Text(LocaleNames.name(id)).tag(id)
                }
            }
        } label: {
            Label(localeId.isEmpty ? "Language" : LocaleNames.language(localeId), systemImage: "globe")
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.medium))
        }
        .accessibilityLabel("Language spoken: \(localeId.isEmpty ? "none" : LocaleNames.name(localeId))")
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

/// A note in a list: what it says, when, how long, and its state in words.
struct NoteRow: View {
    let note: Note
    var working: String?
    /// True where notes from different days sit together (Recent), so the day is said.
    var showsDay = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "waveform")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.body)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                // At most one mark, in words and its colour (the design; Model/NoteMark.swift).
                NoteMarkPill(mark: NoteMark.of(note, working: working))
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
                ? "Yesterday "
                : note.createdAt.formatted(.dateTime.day().month(.abbreviated)) + " "
        }
        var parts = [day + time]
        if let seconds = note.run.audioSeconds { parts.append(Timecode.length(seconds: seconds)) }
        // What is working, and a failed send, are said by the mark below; the rest is said here.
        if working == nil, note.stateLine != "On this device" { parts.append(note.stateLine) }
        if working == nil, note.sendProblem == nil {
            if let to = note.pendingSend?.name { parts.append("Waiting to send to \(to)") }
            else if let sent = note.sends?.last { parts.append("Sent to \(sent.to) \(sent.at.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits)))") }
        }
        return parts.joined(separator: " · ")
    }
}


/// Chips laid out left to right, wrapping onto a new line when the row is full, each line centred.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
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
