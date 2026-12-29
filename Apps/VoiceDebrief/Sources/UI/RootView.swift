import SwiftUI

/// A part open on top of Settings, and how deep in the path it is.
private struct OpenPage {
    let part: RootTab
    let depth: Int
}

struct RootView: View {
    /// Made by the app, once, and shared by every window: see `CoreObjects`.
    let core: CoreObjects
    private var store: NoteStore { core.store }
    private var session: DebriefSession { core.session }
    private var book: VaultBook { core.book }
    /// The main place shown: Record, Notes or Settings.
    @State private var place: RootTab
    /// What is open on top of Settings, and which of those pages are parts, each with its depth in the path
    /// (a part may have pages of its own between it and the next).
    @State private var settingsPath: NavigationPath
    @State private var openPages: [OpenPage]
    /// Counts Help's "Open Notes": Notes then shows its list, not the note page it was left on.
    @State private var notesListAsked = 0
    /// Voice notes just shared in, handed to Record while it is the place shown.
    @State private var arrived = SharedIn()
    /// The recording under way and the link of the contact it is for, to know whether the choice on Record was
    /// for it and whether it was kept (audit L8).
    @State private var recordingFor: (noteId: String, link: String?)?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Features.key) private var advanced = false
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    /// The floating button's height with its padding, to leave that room at the end of each page.
    @State private var talkHeight: CGFloat = 0
    /// Notes shows its list or an answer, where the idle talk button is not shown.
    @State private var notesQuiet = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    /// What is shown now (issue 061).
    private var features: Features { Features.current(advanced: advanced, store: session.store) }

    init(core: CoreObjects) {
        self.core = core
        let first = core.firstTab
        var path = NavigationPath()
        // A screen reached by a tap, in a sample launch, is pushed by `LaunchedScreen` instead.
        var pages: [OpenPage] = []
        if let page = first.settingsPage, !Self.opensPushedScreen(in: first.place) {
            path.append(page)
            pages.append(OpenPage(part: page, depth: 1))
        }
        _place = State(initialValue: first.place)
        _settingsPath = State(initialValue: path)
        _openPages = State(initialValue: pages)
    }

    /// What is on screen now: a main place, or a part opened from Settings.
    private var current: RootTab {
        guard place == .settings else { return place }
        return openPages.last?.part ?? .settings
    }

    /// Not where the screen has its own microphone button (Record, Play, the Lab) that the floating button
    /// would cover. It is there with the advanced features off too: it can send to a contact or keep a note.
    private var showsTalkButton: Bool { current.allowsTalkButton }

    /// The idle button is left off; a recording under way still has it.
    private var talkIdleHidden: Bool { current == .library && notesQuiet }

    /// Room at the end of every scrolling page, so that nothing stays under the floating button.
    private var talkRoom: CGFloat? {
        guard showsTalkButton, !(talkIdleHidden && session.recordingNote == nil) else { return nil }
        return TalkButtonPlace.room(height: talkHeight, raised: !(widthClass == .regular && heightClass == .regular),
                                    shortBar: heightClass == .compact)
    }

    /// `go`, from Help and for several shared notes: asking for Notes means its list.
    private func openFromHelp(_ tab: RootTab) {
        if tab == .library { notesListAsked += 1 }
        go(tab)
    }

    /// Opens any part of the app. A part that is not a main place opens on top of Settings.
    private func go(_ tab: RootTab) {
        let fromSettings = place == .settings
        place = tab.place
        guard tab.place == .settings else { return }
        switch SettingsMove.to(tab.settingsPage, open: openPages.map(\.part), fromSettings: fromSettings) {
        case .replace(let part):
            var path = NavigationPath()
            if let part { path.append(part) }
            openPages = part.map { [OpenPage(part: $0, depth: 1)] } ?? []
            settingsPath = path
        case .append(let part):
            openPages.append(OpenPage(part: part, depth: settingsPath.count + 1))
            settingsPath.append(part)
        case .popTo(let part):
            guard let index = openPages.firstIndex(where: { $0.part == part }) else { return }
            let extra = settingsPath.count - openPages[index].depth
            openPages.removeSubrange((index + 1)...)
            if extra > 0 { settingsPath.removeLast(extra) }
        }
    }

    private func handToRecord() {
        if let shared = NoteOpener.shared.handOver(onRecord: place == .record) { arrived = shared }
    }

    var body: some View {
        let features = self.features
        // Three main places, in the system's own tab bar (iPhone) and sidebar (iPad and Mac). Every other
        // part is a row in Settings; the developer-facing ones are hidden with "Show advanced features" off,
        // never deleted (issue 061).
        TabView(selection: $place) {
            Tab(RootTab.record.shownTitle, systemImage: RootTab.record.symbol, value: RootTab.record) {
                launched(.record) {
                    RecordView(session: session, book: book, go: { go($0) },
                               showNotes: { openFromHelp(.library) }, arrived: $arrived)
                }.tracked("record")
            }
            Tab(RootTab.library.shownTitle, systemImage: RootTab.library.symbol, value: RootTab.library) {
                launched(.library) {
                    LibraryView(session: session, book: book, go: { go($0) }, listAsked: notesListAsked,
                                quietTalk: { notesQuiet = $0 })
                }.tracked("library")
            }
            Tab(RootTab.settings.shownTitle, systemImage: RootTab.settings.symbol, value: RootTab.settings) {
                launched(.settings) { settings }
            }
            // Decisions waiting for you, while the agents part is in use.
            .badge(features.shows(.agents) ? AgentsDesk.shared.report?.decisions?.count ?? 0 : 0)
        }
        .tabViewStyle(.sidebarAdaptable)
        .defaultAdaptableTabBarPlacement(.sidebar)
        .tabViewSidebarHeader {
            Text("VoiceDebrief")
                .font(.title2.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Sideways scrollers set this back to nothing (`contentMargins(.bottom, 0, ...)`).
        .contentMargins(.bottom, talkRoom, for: .scrollContent)
        .background(AppearanceSetter(appearance: appearance))
        .welcomeOnFirstLaunch()
        // Talk, from every screen but Record, which has its own control.
        .overlay(alignment: .bottomTrailing) {
            if showsTalkButton {
                TalkButton(session: session, book: book, idleHidden: talkIdleHidden)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { talkHeight = $0 }
            }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) { LaunchMarker() }
        #endif
        .environment(\.features, features)
        // For the question mark's sheet.
        .helpDoors(store: core.store, open: openFromHelp)
        // A tap on "Your debrief is ready": Notes opens it.
        .onChange(of: NoteOpener.shared.noteId, initial: true) { _, id in
            if id != nil { place = .library }
        }
        // Voice notes shared in as the app opened or came to the front: Record shows them, if it is in front.
        .onChange(of: NoteOpener.shared.arrived) { _, _ in handToRecord() }
        // What was shared before the welcome was closed is shown once it is.
        .onChange(of: NoteOpener.shared.welcomeUp) { _, _ in handToRecord() }
        .onChange(of: advanced) { _, on in
            // Switched off, perhaps from another window, while a part it hides is on screen.
            // Also a page left open in Settings while Record or Notes is shown; the place does not change.
            let now = Features.current(advanced: on, store: session.store)
            if openPages.contains(where: { !now.showsTab($0.part) }) {
                openPages = []
                settingsPath = NavigationPath()
            }
            clearHiddenAddressee()
        }
        // Every way a recording ends (the tick on Record, a call, Discard) clears the Talk flag (audit M2).
        // A kept recording made for the contact chosen on Record (or by the Lab) puts the choice back to "Just me",
        // so the next private note does not go to that contact (audit L8). A Talk recording for Claude leaves a
        // contact chosen on Record alone.
        .onChange(of: session.recordingNote) { _, id in
            // The project chosen on Record goes on the note as it starts, and back to none once it is kept.
            // Not on one made with the talk button, whose card does not show the choice.
            NextProject.shared.recordingChanged(id, talking: UserDefaults.standard.bool(forKey: "vd.talking"),
                                                store: store, projects: ProjectStore.shared)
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
                // Switched off while recording: a choice of Claude goes now that the recording has ended.
                clearHiddenAddressee()
            }
        }
        // A contact removed while a recording is for them: it is for nobody, never for someone else.
        .onChange(of: RecipientStore.shared.added) { _, _ in session.dropRecipient(unlessIn: RecipientStore.shared.all) }
        // A save that failed is tried again when its vault can be written: the network is back, or a vault or
        // a server's token has arrived.
        .onChange(of: NetworkWatch.shared.backOnlineAt) { _, _ in retrySaves() }
        .onChange(of: writableVaults) { _, _ in retrySaves() }
        .onChange(of: scenePhase) { _, phase in
            // Voice notes shared from another app (WhatsApp) while VoiceDebrief was in the background.
            if phase == .active, !isSampleLaunch { ShareIntake.shared.takeWaiting(comingToFront: true) }
            // What the share sheet says about debriefs follows the settings as they are on leaving.
            if !isSampleLaunch { ShareRecordKeeper.refresh() }
        }
        .task {
            // Voice notes left in the share inbox by the share extension become notes (never in a sample launch).
            if !isSampleLaunch {
                ShareRecordKeeper.refresh()
                ShareIntake.shared.start(session: session)
            }
            // Not when a second iPad window opens during a recording: the choice belongs to that recording.
            if session.recordingNote == nil {
                // A Talk to Claude recording cannot survive a relaunch; do not let its flag outlive it.
                UserDefaults.standard.set(false, forKey: "vd.talking")
                // Each launch starts with "Just me" (audit L8).
                UserDefaults.standard.set("", forKey: AddresseeChoice.key)
            }
            // Finishing a note saves it to the chosen vault, unless that is switched off (issue 022).
            session.onNoteReady = { [weak session, store, book] id in
                // The save has the same time asked of iOS as the writing up.
                let done = session?.keepGoing()
                Task {
                    await AutoSave.run(noteId: id, store: store, book: book)
                    done?()
                }
            }
            // Notes cut off by the app closing while they were written up are tried again, once (audit M4).
            // Never in a sample launch: invented notes are not processed.
            if !isSampleLaunch { session.resumeInterrupted() }
            // Saves to a vault that did not succeed last time.
            retrySaves()
            // Lab L02 may open a section by voice (issue 047): the names are the tabs' own.
            LabActionHost.shared.sectionNames = RootTab.allCases.map(\.rawValue)
            LabActionHost.shared.openSection = { name in
                guard let found = RootTab(rawValue: name),
                      Features.current(advanced: UserDefaults.standard.bool(forKey: Features.key), store: session.store).showsTab(found)
                else { return false }
                go(found)
                return true
            }
            // Lab L02 may start a recording for a named contact, only after Do it (issue 047). The match
            // is exact, ignoring case, with "claude" for Claude (developer); anything else is refused.
            // The Lab will not listen while a voice note records (it would leave the note silent).
            LabActionHost.shared.isRecording = { [session] in session.recordingNote != nil }
            LabActionHost.shared.startRecording = { [session] spoken in
                let wanted = spoken.trimmingCharacters(in: .whitespaces).lowercased()
                let claudeShown = Features(advanced: UserDefaults.standard.bool(forKey: Features.key)).shows(.claude)
                let all = RecipientStore.shared.all
                let found = all.first { $0.name.lowercased() == wanted }
                    ?? (wanted == "claude" ? RecipientStore.shared.builtIn : nil)
                guard let recipient = found else {
                    let names = all.filter { claudeShown || !RecipientStore.shared.isBuiltIn($0) }.map(\.name).joined(separator: ", ")
                    return (false, "Not started: there is no contact called \(spoken)." + (names.isEmpty ? "" : " Contacts: \(names)."))
                }
                if !claudeShown, RecipientStore.shared.isBuiltIn(recipient) {
                    return (false, "Not started: \(Features.turnOn(to: "record for Claude (developer)"))")
                }
                if session.recordingNote != nil { return (false, "Not started: a recording is already running.") }
                let localeId = UserDefaults.standard.string(forKey: "vd.localeId") ?? ""
                if localeId.isEmpty { return (false, "Not started: choose a language on Record first.") }
                UserDefaults.standard.set(recipient.link, forKey: AddresseeChoice.key)
                go(.record)
                await session.startRecording(localeId: localeId, for: recipient)
                guard session.recordingNote != nil else {
                    if case .failed(let why) = session.phase { return (false, "Not started: \(why)") }
                    return (false, "Not started: the recording could not begin.")
                }
                return (true, "Recording, for \(recipient.name) (sent when you finish).")
            }
        }
    }

    /// The vaults that could be written to now, and whether each server's token is here.
    private var writableVaults: [String] {
        book.vaults.filter(\.canWrite).map { vault in
            vault.id + (book.remote(vault.remoteId).map { book.hasToken($0) ? "+" : "-" } ?? "")
        }
    }

    private func retrySaves() {
        // Never in a sample launch, and no time is asked of iOS when there is nothing to try.
        guard !isSampleLaunch, store.notes.contains(where: { $0.saveAttempt != nil }) else { return }
        let done = session.keepGoing()
        Task {
            await AutoSave.retry(store: store, book: book, online: NetworkWatch.shared.online)
            done()
        }
    }

    /// Settings, and the parts opened from it, in one navigation stack: one bar and one back button.
    private var settings: some View {
        NavigationStack(path: $settingsPath) {
            SettingsView(session: session, book: book)
                .tracked("settings")
                .navigationDestination(for: RootTab.self) { part in
                    page(part)
                        .tracked(part.rawValue)
                        .onAppear {
                            // A row tapped in Settings, which does not come through `go`.
                            if !openPages.contains(where: { $0.part == part }) {
                                openPages.append(OpenPage(part: part, depth: settingsPath.count))
                            }
                        }
                }
        }
        // Back, or a swipe back, takes pages off.
        .onChange(of: settingsPath.count) { _, count in openPages.removeAll { $0.depth > count } }
    }

    @ViewBuilder
    private func page(_ part: RootTab) -> some View {
        switch part {
        case .contacts: RecipientsView()
        case .vaults: VaultsView(book: book)
        case .identity: IdentityView(vaults: book)
        case .words: GlossaryView()
        case .guide:
            GuideView(go: { go($0) }, push: { settingsPath.append($0) }, opening: guideOpening)
        case .inbox: InboxView(session: session, book: book, go: { go($0) })
        case .agents: AgentsView(book: book)
        case .play: GamePlayView()
        case .credit: CreditView()
        case .activity: ActivityView()
        case .lab: LabView(store: session.store)
        case .about: StatusView()
        case .help: HelpView(go: { openFromHelp($0) })
        case .record, .library, .settings: EmptyView()
        }
    }

    private static func opensPushedScreen(in place: RootTab) -> Bool {
        #if DEBUG
        guard let sample = SampleWorld.launched else { return false }
        return sample.screen.isPushed && sample.screen.tab.place == place
        #else
        return false
        #endif
    }

    /// A chosen contact that is now hidden goes back to "Just me", never during a recording.
    private func clearHiddenAddressee() {
        let claudeShown = Features(advanced: UserDefaults.standard.bool(forKey: Features.key)).shows(.claude)
        if AddresseeChoice.clearsWhenHidden(chosen: UserDefaults.standard.string(forKey: AddresseeChoice.key) ?? "",
                                            claudeShown: claudeShown, recording: session.recordingNote != nil) {
            UserDefaults.standard.set("", forKey: AddresseeChoice.key)
        }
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

    /// A main place's own first screen, or, in a sample launch that names a screen reached by a tap from
    /// it, that screen (see `LaunchedScreen`).
    @ViewBuilder
    private func launched<Real: View>(_ tab: RootTab, @ViewBuilder real: () -> Real) -> some View {
        #if DEBUG
        if let sample = SampleWorld.launched, sample.screen.tab.place == tab, sample.screen.isPushed {
            LaunchedScreen(sample: sample)
        } else {
            real()
        }
        #else
        real()
        #endif
    }
}
