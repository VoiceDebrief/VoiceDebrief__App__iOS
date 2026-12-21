import SwiftUI

struct RootView: View {
    @State private var store: NoteStore
    @State private var session: DebriefSession
    @State private var book: VaultBook
    @State private var tab: RootTab
    /// The recording under way and the link of the contact it is for, to know whether the choice on Record was
    /// for it and whether it was kept (audit L8).
    @State private var recordingFor: (noteId: String, link: String?)?
    @Environment(\.scenePhase) private var scenePhase
    /// "Show advanced parts" (Settings, or the bottom of More). Off hides the parts in `AdvancedMode.hiddenParts`.
    @AppStorage(AdvancedMode.key) private var advanced = true
    /// A hidden part that something asked to open (a tile, a line of the spoken help): offered the switch first.
    @State private var askedFor: RootTab?

    init() {
        #if DEBUG
        // Screenshots only (issue 016): launched with -VDSampleData, the app is given invented notes
        // in a temporary folder and a vault book in memory, never the real library or Keychain.
        if let sample = SampleWorld.launched {
            _store = State(initialValue: sample.store)
            _session = State(initialValue: sample.session)
            _book = State(initialValue: sample.book)
            _tab = State(initialValue: sample.screen.tab)
            UserDefaults.standard.set(true, forKey: AdvancedMode.key)
            return
        }
        #endif
        let store = NoteStore()
        let book = VaultBook()
        // A first launch of this version: anyone who already has something here keeps every part; a fresh
        // install starts with the smaller app.
        let existing = !store.notes.isEmpty || !book.vaults.isEmpty || !RecipientStore.shared.added.isEmpty
            || !(UserDefaults.standard.string(forKey: "vd.localeId") ?? "").isEmpty
        AdvancedMode.seedIfNeeded(existingUser: existing)
        _store = State(initialValue: store)
        _session = State(initialValue: DebriefSession(store: store))
        _book = State(initialValue: book)
        _tab = State(initialValue: .record)
    }

    var body: some View {
        // Every part of the app in plain sight (the owner, 14 November 2026: "every feature should be
        // visible and linked, not hidden away"). A sidebar on iPad and Mac; on iPhone the first four are
        // tabs and the rest are listed by our own More tab (MoreHubView), each keeping its own navigation.
        TabView(selection: $tab) {
            Tab(RootTab.record.title, systemImage: RootTab.record.symbol, value: RootTab.record) {
                launched(.record) { RecordView(session: session, book: book, go: open) }.tracked("record")
            }
            Tab(RootTab.library.title, systemImage: RootTab.library.symbol, value: RootTab.library) {
                launched(.library) { LibraryView(session: session, book: book, go: open) }.homeBack { tab = .record }.tracked("library")
            }
            Tab(RootTab.contacts.title, systemImage: RootTab.contacts.symbol, value: RootTab.contacts) {
                NavigationStack { RecipientsView() }.homeBack { tab = .record }.tracked("contacts")
            }
            Tab(RootTab.vaults.title, systemImage: RootTab.vaults.symbol, value: RootTab.vaults) {
                launched(.vaults) { VaultsView(book: book) }.homeBack { tab = .record }.tracked("vaults")
            }
            .hidden(!advanced)
            Tab(RootTab.agents.title, systemImage: RootTab.agents.symbol, value: RootTab.agents) {
                AgentsView(book: book).homeBack { tab = .record }.tracked("agents")
            }
            .defaultVisibility(.hidden, for: .tabBar)
            .hidden(!advanced)
            // The games, out of the Lab and onto the sidebar (the owner: "brilliant; make them a top-level item").
            Tab(RootTab.play.title, systemImage: RootTab.play.symbol, value: RootTab.play) {
                NavigationStack { GamePlayView() }.homeBack { tab = .record }.tracked("play")
            }
            .defaultVisibility(.hidden, for: .tabBar)
            .hidden(!advanced)
            Tab(RootTab.guide.title, systemImage: RootTab.guide.symbol, value: RootTab.guide) {
                GuideView(go: open, opening: guideOpening)
                    // Room at the bottom so the floating Talk button does not cover the last lines.
                    .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
                    .homeBack { tab = .record }.tracked("guide")
            }
            .defaultVisibility(.hidden, for: .tabBar)
            TabSection("You") {
                // Your memos, Claude's answers, decisions waiting for you (the owner, 15 November 2026:
                // "how do I follow up this memo? I need an inbox workflow").
                Tab(RootTab.inbox.title, systemImage: RootTab.inbox.symbol, value: RootTab.inbox) {
                    NavigationStack { InboxView(session: session, book: book, go: open) }.homeBack { tab = .record }.tracked("inbox")
                }
                .badge(AgentsDesk.shared.report?.decisions?.count ?? 0)
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
                Tab(RootTab.identity.title, systemImage: RootTab.identity.symbol, value: RootTab.identity) {
                    NavigationStack { IdentityView(vaults: book) }.homeBack { tab = .record }.tracked("identity")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
                Tab(RootTab.credit.title, systemImage: RootTab.credit.symbol, value: RootTab.credit) {
                    NavigationStack { CreditView() }.homeBack { tab = .record }.tracked("credit")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
                Tab(RootTab.activity.title, systemImage: RootTab.activity.symbol, value: RootTab.activity) {
                    NavigationStack { ActivityView() }.homeBack { tab = .record }.tracked("activity")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
            }
            TabSection("Experiments") {
                Tab(RootTab.lab.title, systemImage: RootTab.lab.symbol, value: RootTab.lab) {
                    NavigationStack { LabView(store: session.store) }.homeBack { tab = .record }.tracked("lab")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
                Tab(RootTab.words.title, systemImage: RootTab.words.symbol, value: RootTab.words) {
                    NavigationStack { GlossaryView() }.homeBack { tab = .record }.tracked("words")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
            }
            TabSection("More") {
                Tab(RootTab.about.title, systemImage: RootTab.about.symbol, value: RootTab.about) {
                    NavigationStack { StatusView() }.homeBack { tab = .record }.tracked("about")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .hidden(!advanced)
                Tab(RootTab.settings.title, systemImage: RootTab.settings.symbol, value: RootTab.settings) {
                    launched(.settings) { SettingsView(session: session, book: book) }.homeBack { tab = .record }.tracked("settings")
                }
                .defaultVisibility(.hidden, for: .tabBar)
                // On an iPhone the tab bar is Record, Library, Contacts, Vaults and this list of the rest: the
                // system's own More put a second navigation bar above each part's own (two back buttons).
                // Inside this section only because a TabView takes at most ten items; it is hidden from the
                // sidebar, so the section looks as before.
                Tab(RootTab.more.title, systemImage: RootTab.more.symbol, value: RootTab.more) {
                    MoreHubView(go: open).tracked("more")
                }
                .defaultVisibility(.hidden, for: .sidebar)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .welcomeOnFirstLaunch()
        .alert("Advanced part", isPresented: Binding(get: { askedFor != nil }, set: { if !$0 { askedFor = nil } })) {
            Button("Show advanced parts") {
                advanced = true
                if let part = askedFor { tab = part }
                askedFor = nil
            }
            Button("Not now", role: .cancel) { askedFor = nil }
        } message: {
            Text(askedFor.map(AdvancedMode.hiddenMessage(for:)) ?? "")
        }
        // Talk to Claude from every screen but Record, which has its own control.
        .overlay(alignment: .bottomTrailing) {
            // Not where the screen has its own microphone button (Play, the Lab) that the floating button
            // would cover (seen in the screens session's pictures, 14 November 2026).
            if advanced, ![.record, .play, .lab].contains(tab) { TalkButton(session: session, book: book) }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) { LaunchMarker() }
        #endif
        // Every way a recording ends (the tick on Record, a call, Discard) clears the Talk flag (audit M2).
        // A kept recording made for the contact chosen on Record (or by the Lab) puts the choice back to "Just me",
        // so the next private note does not go to that contact (audit L8). A Talk recording for Claude leaves a
        // contact chosen on Record alone.
        .onChange(of: session.recordingNote) { _, id in
            if let id {
                recordingFor = (id, session.recordingRecipient?.link)
            } else {
                UserDefaults.standard.set(false, forKey: "vd.talking")
                // A discarded recording (or one with nothing in it) is deleted: the choice stays for the next try.
                let kept = recordingFor.map { store.note($0.noteId) != nil } ?? false
                if kept, AddresseeChoice.clearsAfterRecording(for: recordingFor?.link,
                                                              chosen: UserDefaults.standard.string(forKey: AddresseeChoice.key) ?? "") {
                    UserDefaults.standard.set("", forKey: AddresseeChoice.key)
                }
                recordingFor = nil
            }
        }
        .onChange(of: tab) { _, _ in
            // A note page hides the Home bar only while it is the page shown. Changing tab always brings the
            // bar back, whatever a page that went away did or did not report.
            HomeBarVisibility.shared.reset()
        }
        .onChange(of: scenePhase) { _, phase in
            // Voice notes shared from another app (WhatsApp) while VoiceDebrief was in the background.
            if phase == .active, !isSampleLaunch { ShareIntake.shared.takeWaiting() }
        }
        .task {
            // Voice notes left in the share inbox by the share extension become notes (never in a sample launch).
            if !isSampleLaunch { ShareIntake.shared.start(session: session) }
            // A Talk to Claude recording cannot survive a relaunch; do not let its flag outlive it.
            UserDefaults.standard.set(false, forKey: "vd.talking")
            // Each launch starts with "Just me" (audit L8).
            UserDefaults.standard.set("", forKey: AddresseeChoice.key)
            // Finishing a note saves it to the chosen vault, unless that is switched off (issue 022).
            session.onNoteReady = { [store, book] id in
                Task { await AutoSave.run(noteId: id, store: store, book: book) }
            }
            // Notes cut off by the app closing while they were written up are tried again, once (audit M4).
            // Never in a sample launch: invented notes are not processed.
            if !isSampleLaunch { session.resumeInterrupted() }
            // Lab L02 may open a section by voice (issue 047): the names are the tabs' own.
            LabActionHost.shared.sectionNames = RootTab.allCases.map(\.rawValue)
            LabActionHost.shared.openSection = { name in
                // Only the parts the Lab is told of: More is the iPhone's list, not a part of its own.
                guard let found = RootTab(rawValue: name), found != .more,
                      !AdvancedMode.hides(found, advanced: AdvancedMode.isOn()) else { return false }
                tab = found
                return true
            }
            // Lab L02 may start a recording for a named contact, only after Do it (issue 047). The match
            // is exact, ignoring case, with "claude" for Claude (developer); anything else is refused.
            // The Lab will not listen while a voice note records (it would leave the note silent).
            LabActionHost.shared.isRecording = { [session] in session.recordingNote != nil }
            LabActionHost.shared.startRecording = { [session] spoken in
                let wanted = spoken.trimmingCharacters(in: .whitespaces).lowercased()
                let all = RecipientStore.shared.all
                let found = all.first { $0.name.lowercased() == wanted }
                    ?? (wanted == "claude" ? RecipientStore.shared.builtIn : nil)
                guard let recipient = found else {
                    let names = all.map(\.name).joined(separator: ", ")
                    return (false, "Not started: there is no contact called \(spoken)." + (names.isEmpty ? "" : " Contacts: \(names)."))
                }
                if session.recordingNote != nil { return (false, "Not started: a recording is already running.") }
                let localeId = UserDefaults.standard.string(forKey: "vd.localeId") ?? ""
                if localeId.isEmpty { return (false, "Not started: choose a language on the Home screen first.") }
                UserDefaults.standard.set(recipient.link, forKey: AddresseeChoice.key)
                tab = .record
                await session.startRecording(localeId: localeId, for: recipient)
                guard session.recordingNote != nil else {
                    if case .failed(let why) = session.phase { return (false, "Not started: \(why)") }
                    return (false, "Not started: the recording could not begin.")
                }
                return (true, "Recording, for \(recipient.name) (sent when you finish).")
            }
        }
    }

    /// Opens a part. A part the switch hides is not opened: the person is asked whether to show the advanced parts.
    private func open(_ part: RootTab) {
        if AdvancedMode.hides(part, advanced: advanced) { askedFor = part } else { tab = part }
    }

    /// Whether this is a screenshots launch with invented notes (issue 016), which must not take real ones in.
    private var isSampleLaunch: Bool {
        #if DEBUG
        return SampleWorld.launched != nil
        #else
        return false
        #endif
    }

    /// Screenshots only (issue 016): the item a sample launch opens the Guide on. Nil otherwise.
    private var guideOpening: GuideItem? {
        #if DEBUG
        return SampleWorld.launched?.guideOpening
        #else
        return nil
        #endif
    }

    /// A tab's own first screen, or, in a sample launch that names a screen reached by a tap from
    /// it, that screen (see `LaunchedScreen`).
    @ViewBuilder
    private func launched<Real: View>(_ tab: RootTab, @ViewBuilder real: () -> Real) -> some View {
        #if DEBUG
        if let sample = SampleWorld.launched, sample.screen.tab == tab, sample.screen.isPushed {
            LaunchedScreen(sample: sample)
        } else {
            real()
        }
        #else
        real()
        #endif
    }
}
