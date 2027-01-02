#if DEBUG
import Foundation
import SGitVault
import SwiftUI
import UIKit

/// Everything the app is given instead of the real library and Keychain when it is launched with
/// `-VDSampleData` (issue 016): a `NoteStore` in a temporary folder holding invented notes, a
/// `VaultBook` over a `MemoryStore` whose vaults live in the same temporary folder, and, in the full
/// set, one invented vault and one invented server. The vault is made by the book itself, as the
/// app makes one: on this device, with no network. The network is switched off for the whole
/// launch (`SampleNetwork`): every request fails as if the device were offline.
/// The recipients, the glossary and the credit ledger are stores of their own; in a sample launch
/// each keeps its file in the same temporary folder (`LaunchOptions.sampleFile`). Not replaced:
/// the settings in UserDefaults (the language, the vault chosen for saving).
/// A new launch starts again from nothing. Not compiled into a release build.
@MainActor
final class SampleWorld {
    /// The world this launch asked for, or nil for a normal launch. Made once.
    static let launched: SampleWorld? = {
        guard let set = LaunchOptions.sampleSet() else { return nil }
        let world = SampleWorld(set: set, screen: LaunchOptions.screen() ?? .record, root: LaunchOptions.sampleRoot)
        SampleNetwork.start()
        world.addSampleRecipient()
        world.addSampleSenders()
        world.addSampleProjects()
        world.addSampleWeek()
        world.prepareGame()
        world.preparing = Task { await world.prepareVault() }
        return world
    }()

    let set: SampleSet
    let screen: LaunchScreen
    let root: URL
    let store: NoteStore
    let session: DebriefSession
    let book: VaultBook
    /// The id each invented note was given in the store.
    let noteIds: [SampleData.Kind: String]
    /// The invented vault, once `prepareVault` has made it (full set only).
    var vault: SavedVault? { book.vaults.first }
    private(set) var vaultProblem: String?
    private var preparing: Task<Void, Never>?

    init(set: SampleSet, screen: LaunchScreen, now: Date = Date(),
         root: URL = FileManager.default.temporaryDirectory
            .appending(path: "vd-sample-\(UUID().uuidString)", directoryHint: .isDirectory)) {
        let store = NoteStore(root: root.appending(path: "notes", directoryHint: .isDirectory))
        let session = DebriefSession(store: store)

        // Oldest first: the store puts each new note at the top, as it does for a real recording.
        var ids: [SampleData.Kind: String] = [:]
        for sample in SampleData.notes(for: screen, set: set) {
            guard let made = store.begin(source: sample.run.source, localeId: sample.run.localeId,
                                         now: now.addingTimeInterval(-sample.secondsAgo)) else { continue }
            try? SampleData.silence(seconds: sample.recordedSeconds).write(to: made.audio)
            store.update(made.note.id, run: sample.run, processing: sample.processing)
            store.setInfographic(made.note.id, sample.infographic)
            if screen == .noteEmailWritten, let email = sample.email,
               let ask = EmailAskFinder.find(sample.run.transcript?.lines ?? []).first {
                store.setEmailCard(made.note.id, ask.id) { card in
                    card.subject = email.subject
                    card.body = email.body
                }
            }
            if let received = sample.received { store.setReceived(made.note.id, received) }
            ids[sample.kind] = made.note.id
        }
        // The finished note was sent to somebody twenty minutes ago, so a note can show where it went.
        // Its debrief is taken off, as a device that cannot write one has it.
        if let finished = ids[.finished], screen.isWithoutSummary, var run = store.note(finished)?.run {
            run.debrief = nil
            run.debriefHasAllSections = false
            run.steps.removeAll { $0.name == "Debrief" }
            store.update(finished, run: run, processing: false)
        }
        if let finished = ids[.finished], screen != .noteAlone, !screen.isWithoutSummary {
            store.recordSend(finished, to: SampleData.recipientName, at: now.addingTimeInterval(-20 * 60))
        }

        if set == .full {
            switch screen {
            case .recordRecording, .libraryTalking:
                session.showSample(phase: .recording(since: now.addingTimeInterval(-SampleData.recordingSeconds)),
                                   recordingNote: ids[.recording],
                                   liveSettled: SampleData.liveSettled, liveVolatile: SampleData.liveVolatile,
                                   levels: SampleData.levels)
            case .library, .recordWorking, .noteWorking, .noteQueued:
                session.showSample(phase: .working("Writing the debrief"), noteId: ids[.working],
                                   waiting: ids[.waiting].map { [$0] } ?? [])
                // Send pressed before the note is finished: it waits. Nothing is sent, now or later.
                if screen == .noteQueued, let id = ids[.working], let recipient = RecipientStore.shared.builtIn {
                    session.send(noteId: id, to: recipient)
                }
            case .recordSending:
                // A note on its way to somebody, part 2 of 5. Nothing is sent: the network is off.
                session.showSample(phase: .idle, sendingTo: SampleData.recipientName)
            default:
                break
            }
        }

        // Vaults live in the temporary folder, their keys in memory. The server is invented and
        // never reached; its token is not a token, it only makes the screens show one is held.
        let book = VaultBook(store: MemoryStore(), localRoot: root.appending(path: "vaults", directoryHint: .isDirectory),
                             cacheRoot: root.appending(path: "vault-cache", directoryHint: .isDirectory))
        if set == .full {
            book.addRemote(name: SampleData.serverName, address: SampleData.serverAddress, token: "invented-sample-token")
        }

        self.set = set
        self.screen = screen
        self.root = root
        self.store = store
        self.session = session
        self.book = book
        self.noteIds = ids
    }

    /// One invented recipient, kept in the sample's own recipients file. Her lane has an invented
    /// vault and token and borrows the public key built into the test build, so the link is well
    /// formed; no key is written here, and with the network off nothing can reach it.
    func addSampleRecipient() {
        guard set == .full, screen != .noteAlone, let key = DeveloperLane.builtInLink.split(separator: ".").last else { return }
        let link = "sgi1.mariainvented." + String(repeating: "0", count: 16) + "." + key
        RecipientStore.shared.add(name: SampleData.recipientName, text: link)
        // The card shows who the recording is for: the invented recipient.
        if screen == .libraryTalking {
            session.showSample(receiver: RecipientStore.shared.added.first { $0.name == SampleData.recipientName })
        }
    }

    /// Invented names and languages in the sample's own share record, never the real App Group.
    func addSampleSenders() {
        guard set == .full else { return }
        ShareRecordKeeper.shelf?.change {
            $0.remember(sender: "João (invented)", localeId: "pt-PT")
            $0.remember(sender: SampleData.recipientName, localeId: SampleData.localeId)
            $0.remember(language: SampleData.localeId)
        }
    }

    /// Two invented projects with notes in them, only for the screens that picture projects.
    func addSampleProjects() {
        guard set == .full, screen == .libraryProjects || screen == .projectPage else { return }
        let projects = ProjectStore.shared
        if let allotment = projects.add(name: "Allotment (invented)", colour: .green, symbol: .leaf) {
            store.addToProject([noteIds[.finished], noteIds[.received], noteIds[.transcriptOnly]].compactMap { $0 }, allotment.id)
        }
        projects.add(name: "Friends (invented)", colour: .orange, symbol: .people)
    }

    /// The share sheet as it shows two files where debriefs are written online. Nothing was shared.
    static var sampleShare: ShareForm {
        let form = ShareForm()
        var record = ShareAppRecord(debriefs: .online, receivers: ShareRecordKeeper.receivers,
                                    languages: ["en-GB", "pt-PT"],
                                    senders: [ShareSender(name: SampleData.recipientName, localeId: "en-GB"),
                                              ShareSender(name: "João (invented)", localeId: "pt-PT")])
        record.agreed = ShareAppRecord.onlineWords
        form.apply(record)
        form.items = [ShareForm.Item(id: 0, name: "PTT-20261117-WA0003.opus", seconds: 42, bytes: 38_000),
                      ShareForm.Item(id: 1, name: "PTT-20261117-WA0004.opus", seconds: 17, bytes: 16_000)]
        form.from = SampleData.recipientName
        form.nameChanged()
        form.state = .ready
        return form
    }

    /// A drawn picture, so that no real screenshot is needed.
    static var samplePicture: UIImage {
        let size = CGSize(width: 600, height: 360)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ("Van hire, Friday\n(invented picture)" as NSString).draw(
                in: CGRect(x: 40, y: 120, width: 520, height: 200),
                withAttributes: [.font: UIFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: UIColor.white])
        }
    }

    func noteId(for screen: LaunchScreen) -> String? {
        SampleData.kind(for: screen).flatMap { noteIds[$0] }
    }

    /// Returns once the invented vault is written (at once in the empty set).
    func prepared() async {
        await preparing?.value
    }

    /// Makes the invented vault through the book, as the Vaults screen does: created on this device,
    /// then the finished sample note saved into it as one signed commit. No request is made.
    func prepareVault() async {
        guard set == .full, book.vaults.isEmpty else { return }
        await book.create(name: SampleData.vaultName)
        guard let made = book.vaults.first else {
            vaultProblem = book.problem ?? "The sample vault was not created."
            return
        }
        do {
            let audio = noteIds[.finished].flatMap { store.audioURL(for: $0) }
            _ = try await book.save(run: SampleData.finished.run, audioURL: audio, to: made)
        } catch {
            vaultProblem = VaultBook.describe(error)
        }
    }
}

/// No network in a sample launch: every http and https request the app makes fails here as if
/// the device were offline. The sample vault is on this device and needs none.
final class SampleNetwork: URLProtocol {
    static func start() {
        URLProtocol.registerClass(SampleNetwork.self)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        let scheme = request.url?.scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

extension SampleWorld {
    /// What the Guide opens on: one feature guide (the first in the bundle), or the latest release
    /// card. Nil for the Guide's own first screen, which on a wide screen shows the card beside the list.
    var guideOpening: GuideItem? {
        switch screen {
        case .guideFeature: return GuideBook.bundled()?.guides.first.map { .guide($0.id) }
        case .guideCard: return .latestCard
        default: return nil
        }
    }

    /// A game some way in, for `play.game`: the other game, with two commands given as taps, so the
    /// board, the score and the timing card have something to show. `play` is the game as it opens.
    func prepareGame() {
        guard screen == .playGame else { return }
        let game = GameController.shared
        game.choose(.lantern)
        game.tap(.move(.right, 2))
        game.tap(.jump(.right))
    }
}

/// A screen that is reached by a tap, shown pushed on a stand-in for its tab's first screen, so
/// the picture has the real tab bar, title and back button around the real view.
struct LaunchedScreen: View {
    let sample: SampleWorld
    @State private var path: [String]

    init(sample: SampleWorld) {
        self.sample = sample
        _path = State(initialValue: LaunchedScreen.needsVault(sample.screen) ? [] : [sample.screen.rawValue])
    }

    static func needsVault(_ screen: LaunchScreen) -> Bool {
        screen == .vaultDetail || screen == .traffic
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {}
                .navigationTitle(sample.screen.tab.title)
                .navigationDestination(for: String.self) { _ in destination }
        }
        .task {
            guard path.isEmpty else { return }
            await sample.prepared()
            // "Every step" is shown after the vault was opened once, so it lists what opening one takes.
            if sample.screen == .traffic, let vault = sample.vault {
                _ = try? await sample.book.contents(of: vault)
            }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { path = [sample.screen.rawValue] }
        }
    }

    @ViewBuilder
    private var destination: some View {
        switch sample.screen {
        case .noteFinished, .noteAlone, .noteTranscript, .noteInterrupted, .noteWorking, .noteQueued, .noteReceived:
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book)
        case .noteNoSummary, .noteOnlineDetails:
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book,
                           sampleReach: .notOnThisDevice,
                           sampleDetails: sample.screen == .noteOnlineDetails)
        case .week, .weekBefore, .weekQuiet:
            WeekView(session: sample.session, day: SampleWeek.day, choice: sample.screen == .weekQuiet ? .last : .this,
                     sampleReach: .online, openBefore: sample.screen == .weekBefore)
        case .projectPage:
            ProjectPageView(projectId: ProjectStore.shared.all.first?.id ?? "", session: sample.session) {}
        case .shareSheet:
            // The extension's own view, over the app, with invented files. It does nothing here.
            Color.clear
                .sheet(isPresented: .constant(true)) {
                    ShareSheetView(form: SampleWorld.sampleShare)
                        .overlay(alignment: .topLeading) { LaunchMarker() }
                }
        case .pictureSend:
            // Nobody was chosen on Record, with the advanced features on. The network is off: nothing can be sent.
            Color.clear
                .sheet(isPresented: .constant(true)) {
                    PictureSheet(image: SampleWorld.samplePicture,
                                 recipient: RecipientStore.shared.pictureRecipient(chosen: nil, Features(advanced: true)))
                        .overlay(alignment: .topLeading) { LaunchMarker() }
                }
        case .noteTranslated:
            // Somebody's voice note read in Portuguese. The translation is typed by hand, not a device's.
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book,
                           sample: SampleReading(languageId: "pt", answers: SampleData.portuguese))
        case .noteSendIn:
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book)
                .sheet(isPresented: .constant(true)) {
                    EmailSheet(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session,
                               person: EmailPerson(name: SampleData.recipientName, address: "maria@example.com"),
                               mailReady: true, languageId: "pt", sampleAnswers: SampleData.portuguese)
                        .overlay(alignment: .topLeading) { LaunchMarker() }
                }
        case .noteListen:
            // The note with its Listen sheet open, at the first item. Nothing is said.
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book)
                .sheet(isPresented: .constant(true)) {
                    if let note = sample.store.note(sample.noteId(for: sample.screen) ?? ""),
                       let request = ListenRequest.note(note, playsAtOnce: false) {
                        ListenSheet(request: request)
                            .overlay(alignment: .topLeading) { LaunchMarker() }
                    }
                }
        case .settingsOnline:
            // Settings' part about online debriefs on its own, as a device without Apple Intelligence has it.
            List { OnlineDebriefSection() }
                .readableWidth()
                .navigationTitle("Settings")
        case .noteInfographicOnline:
            List {
                InfographicSection(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session,
                                   player: NotePlayer(), audio: nil, sampleReach: .notOnThisDevice)
            }
            .readableWidth()
            .navigationTitle("Note")
        case .settingsVoice:
            ListenVoicesView(store: sample.store)
        case .noteEmailCard:
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book,
                           sampleReach: .ready)
        case .noteEmailWritten:
            // The email open over its note, for an invented person. Nothing is opened or sent from it.
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book,
                           sampleReach: .ready)
                .sheet(isPresented: .constant(true)) {
                    if let ask = EmailAskFinder.find(SampleData.emailAsk.run.transcript?.lines ?? []).first {
                        EmailDraftSheet(noteId: sample.noteId(for: sample.screen) ?? "", ask: ask, session: sample.session,
                                        sampleReach: .ready, person: EmailPerson(name: "Ana (invented)", address: "ana@example.com"),
                                        mailReady: true)
                            .overlay(alignment: .topLeading) { LaunchMarker() }
                    }
                }
        case .noteEmail:
            // The note with its Email sheet open, for an invented person. Nothing is opened or sent from it.
            NoteDetailView(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session, book: sample.book)
                .sheet(isPresented: .constant(true)) {
                    EmailSheet(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session,
                               person: EmailPerson(name: SampleData.recipientName, address: "maria@example.com"),
                               mailReady: true)
                        // The root's marker is hidden from a UI test while a sheet is up.
                        .overlay(alignment: .topLeading) { LaunchMarker() }
                }
        case .noteInfographicNumbers, .noteInfographicPlan, .noteInfographicMeeting, .noteInfographicIdeas:
            // The infographic's part of the note page on its own, so that the picture shows all of it.
            List {
                InfographicSection(noteId: sample.noteId(for: sample.screen) ?? "", session: sample.session,
                                   player: NotePlayer(), audio: sample.noteId(for: sample.screen).flatMap { sample.store.audioURL(for: $0) })
            }
            .readableWidth()
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
        case .vaultDetail:
            if let vault = sample.vault {
                VaultDetailView(book: sample.book, vault: vault)
            } else {
                ContentUnavailableView("The empty sample set has no vault", systemImage: "lock.shield")
            }
        case .recipients:
            RecipientsView()
        case .words:
            GlossaryView()
        case .credit:
            CreditView()
        case .identity:
            IdentityView(vaults: sample.book)
        case .lab:
            LabView(store: sample.store)
        case .labPrompt:
            LabOnePromptView(store: sample.store)
        case .diagnostics:
            DiagnosticsView(session: sample.session)
        case .traffic:
            TrafficView(log: sample.book.log)
        case .about:
            StatusView()
        case .help:
            HelpView()
        case .helpHowTo:
            HelpHowToView(id: HelpHowTo.record.id, go: { _ in })
        case .helpReport:
            HelpReportView(words: "Invented: the debrief did not appear after I recorded a short note.", addFacts: true)
        default:
            EmptyView()
        }
    }
}

/// An element with no size that names the launched screen, for the UI tests.
struct LaunchMarker: View {
    var body: some View {
        if let sample = SampleWorld.launched {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel("Sample data")
                .accessibilityIdentifier(sample.screen.marker)
                .allowsHitTesting(false)
        }
    }
}
#endif
