import Combine
import MessageUI
import SwiftUI
import UIKit

/// Where "Your week" is reached from Notes and from a project's page.
struct WeekRoute: Hashable {
    var projectId: String?
}

/// Your week on one page. What the app has without a model is shown first, with nothing sent; a model is
/// asked only on a press, and online only after the page that says what goes.
struct WeekView: View {
    let session: DebriefSession
    /// The sample launch's fixed day; nil in the app, which uses now.
    private let day: Date?
    /// The sample launch's stand-in for what the device can do.
    private let sampleReach: DebriefReach?
    private let openBefore: Bool
    @State private var choice: WeekChoice
    @State private var projectId: String?
    @State private var others = false
    @State private var page: WeekPage?
    /// The page as a shared or emailed copy has it, and how many notes on screen it leaves out.
    @State private var copy: WeekPage?
    @State private var heldBack = 0
    /// A model's page is kept for this week, and whether the one without it is being looked at instead.
    @State private var hasMade = false
    @State private var plain = false
    @State private var recordings: Set<String> = []
    /// Whether this week has voice notes from others, so that the switch for them is worth showing.
    @State private var hasOthers = false
    @State private var player = NotePlayer()
    @State private var listening: ListenRequest?
    @State private var playing: String?
    @State private var before: WeekBefore?
    @State private var asking = false
    /// Changes when the day does, so that a page left open is made again.
    @State private var today = Date()
    @State private var mail: SystemRequest?
    @State private var problem: String?
    @Environment(\.horizontalSizeClass) private var width
    // Read so that agreeing to the online debrief redraws.
    @AppStorage(OnlineDebriefConsent.enabledKey) private var onlineOn = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var onlineVersion = 0

    init(session: DebriefSession, projectId: String? = nil, day: Date? = nil, choice: WeekChoice = .this,
         sampleReach: DebriefReach? = nil, openBefore: Bool = false) {
        self.session = session
        self.day = day
        self.sampleReach = sampleReach
        self.openBefore = openBefore
        _projectId = State(initialValue: projectId)
        _choice = State(initialValue: choice)
    }

    private var maker: WeekMaker { .shared }
    private var now: Date { day ?? Date() }
    private var scope: WeekScope { WeekScope(projectId: projectId, includeOthers: others) }
    private var span: WeekSpan { WeekRules.span(choice, now: now, calendar: .current) }
    private var key: String { WeekRules.key(span: span, scope: scope, calendar: .current) }

    /// Everything the page is made from: it is made again when one of these changes, not on each redraw.
    private struct Inputs: Equatable {
        let notes: [Note]
        let choice: WeekChoice
        let scope: WeekScope
        let words: [GlossaryTerm]
        let contacts: [String]
        let made: MadeWeek?
        let plain: Bool
        let span: WeekSpan
        let today: Date
        let projects: [String]
    }

    private var inputs: Inputs {
        Inputs(notes: session.store.notes, choice: choice, scope: scope, words: GlossaryStore.shared.terms,
               contacts: RecipientStore.shared.added.map(\.name), made: WeekStore.shared.made(key), plain: plain,
               span: span, today: Calendar.current.startOfDay(for: day ?? today), projects: ProjectStore.shared.all.map(\.id))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                choices
                roundUpButton
                if hasMade { madeOrNot }
                if let page { content(page) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Your week")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: inputs) { rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Date()
        }
        .onAppear {
            // Ticks may have changed on a note's own page.
            rebuild()
            if openBefore { ask() }
        }
        .onDisappear { player.stop() }
        .sheet(isPresented: $asking) { beforeSheet }
        .sheet(item: $listening) { ListenSheet(request: $0) }
    }

    @ViewBuilder private var roundUpButton: some View {
        if let label = ListenRequest.roundUpLabel(session.store.notes, now: now, projectId: projectId) {
            ListenButton(title: label, disabled: session.recordingNote != nil) { listenToDay() }
                .buttonStyle(.bordered)
        }
    }

    private func listenToDay() {
        listening = ListenRequest.roundUp({ session.store.notes }, now: now, projectId: projectId, includeOthers: others)
    }

    // MARK: Making the page

    private var weekNotes: [Note] { WeekRules.notes(session.store.notes, span: span, scope: scope) }

    private func rebuild() {
        // A removed project has no week of its own any more.
        if let id = projectId, ProjectStore.shared.project(id) == nil { projectId = nil }
        let notes = weekNotes
        let rules = GlossaryStore.shared.rules
        let stored = WeekStore.shared.made(key)
        let made = plain ? nil : stored
        let contacts = RecipientStore.shared.added.map(\.name)
        var items: [String: [WeekItem]] = [:]
        func build(_ notes: [Note]) -> WeekPage {
            WeekBuilder.page(
                notes, span: span, made: made, contacts: contacts,
                ticked: { Set(UserDefaults.standard.stringArray(forKey: TaskTicks.key($0)) ?? []) },
                lines: { ShownWordsCache.of($0).shown.lines },
                title: { $0.title(using: rules) },
                fingerprint: { WeekMaterial.words(of: $0, lines: ShownWordsCache.of($0).shown.lines)?.fingerprint },
                calendar: .current,
                itemsOf: { note, lines in
                    if let held = items[note.id] { return held }
                    let found = WeekBuilder.items(of: note, lines: lines)
                    items[note.id] = found
                    return found
                })
        }
        let built = build(notes)
        let shareable = WeekRules.shareable(notes)
        let shared = shareable.count == notes.count ? built : build(shareable)
        if built != page { page = built }
        if shared != copy { copy = shared }
        // An online page never had them.
        heldBack = built.made == .online ? 0 : notes.count - shareable.count
        hasMade = stored != nil
        recordings = Set(notes.map(\.id).filter { session.store.audioURL(for: $0) != nil })
        hasOthers = WeekRules.notes(session.store.notes, span: span, scope: WeekScope(projectId: projectId, includeOthers: true))
            .contains(where: \.isReceived)
    }

    // MARK: The choices

    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("Week", selection: $choice) {
                    ForEach(WeekChoice.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                notesMenu
            }
            if others || hasOthers {
                Toggle("Include voice notes from others", isOn: $others).font(.subheadline)
            }
        }
    }

    private var notesMenu: some View {
        Menu {
            Picker("Notes", selection: $projectId) {
                Text("All notes").tag(String?.none)
                ForEach(ProjectStore.shared.all) { Text($0.name).tag(String?.some($0.id)) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(projectId.flatMap { ProjectStore.shared.project($0)?.name } ?? "All notes").lineLimit(1)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    /// One tap between the page a model added to and the one without it. Both are kept; nothing is sent.
    private var madeOrNot: some View {
        Picker("Page", selection: $plain) {
            Text("With the model").tag(false)
            Text("Without a model").tag(true)
        }
        .pickerStyle(.segmented)
    }

    // MARK: The page

    @ViewBuilder private func content(_ page: WeekPage) -> some View {
        if page.noteCount == 0, page.forAPerson + page.transcriptOnly == 0 {
            ContentUnavailableView(choice == .this ? "No notes this week" : "No notes last week", systemImage: "calendar",
                                   description: Text("Week of \(page.range). Notes you record in it are put on this page."))
        } else {
            poster(page)
            if page.older {
                Label("A note has changed, gone or been added since the model read this week. Make it again to use them as they are now.",
                      systemImage: Icon.warning)
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.amber)
            }
            sharing(page)
            making(page)
            Text(page.fineLine(device: device))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func poster(_ page: WeekPage) -> some View {
        WeekPosterView(page: page, wide: width == .regular, fewTasks: UIDevice.current.userInterfaceIdiom == .phone,
                       now: now, playing: player.isPlaying ? playing : nil, recordings: recordings,
                       playOff: session.recordingNote != nil,
                       play: { hear($0, $1) }, tick: { tick($0) })
            // A different week starts with its lists short again.
            .id(key)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.hero))
    }

    private func hear(_ noteId: String, _ atMs: Int) {
        let moment = WeekPosterView.moment(noteId, atMs)
        if player.isPlaying, playing == moment {
            player.toggle()
        } else if let url = session.store.audioURL(for: noteId) {
            playing = moment
            player.load(url)
            player.play(fromMs: atMs)
        }
    }

    /// The same ticks a note's own page keeps.
    private func tick(_ task: WeekTask) {
        for one in task.ticks {
            let key = TaskTicks.key(one.noteId)
            var ticked = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            if task.done { ticked.remove(one.raw) } else { ticked.insert(one.raw) }
            UserDefaults.standard.set(Array(ticked), forKey: key)
        }
        rebuild()
    }

    // MARK: Sharing

    @ViewBuilder private func sharing(_ page: WeekPage) -> some View {
        if heldBack > 0 {
            small(copy?.noteCount == 0
                  ? "Everything here is from notes meant for a person or kept as transcript only, so there is nothing to share or email."
                  : WeekRules.heldBackLine(heldBack))
        }
        if let copy, copy.noteCount > 0 {
            HStack(spacing: 10) {
                // Drawn when pressed, not on each change.
                Menu {
                    Button("Share as a picture") { share(copy, picture: true) }
                    Button("Share as a PDF") { share(copy, picture: false) }
                } label: {
                    Label("Share", systemImage: Icon.share).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                Button { email(page) } label: {
                    Label("Email", systemImage: "envelope").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
                .background(SystemSheet(request: mail))
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(DS.Palette.amber) }
        }
    }

    private func share(_ copy: WeekPage, picture: Bool) {
        problem = nil
        guard let data = picture ? WeekExport.png(copy, now: now) : WeekExport.pdf(copy, now: now) else {
            problem = picture ? "The picture could not be made. Try the PDF." : "The PDF could not be made, so nothing was opened."
            return
        }
        open(data, name: picture ? "Your week.png" : "Your week.pdf", text: "My week, \(copy.range)")
    }

    private func open(_ data: Data, name: String, text: String) {
        do {
            let folder = try ShareFolder.make()
            let url = folder.appending(path: name)
            try data.write(to: url)
            mail = SystemRequest(.share(ShareDraft(text: text, files: [url], folder: folder)))
        } catch {
            problem = "The file could not be prepared, so nothing was opened."
        }
    }

    /// Apple's Mail draft with the page as a PDF and nobody in To; without a Mail account, the share sheet.
    private func email(_ page: WeekPage) {
        problem = nil
        guard let copy, let data = WeekExport.pdf(copy, now: now) else {
            problem = "The PDF could not be made, so nothing was opened."
            return
        }
        let subject = "My week, \(page.range)"
        if MFMailComposeViewController.canSendMail() {
            let file = MailDraft.File(data: data, type: "application/pdf", name: "Your week.pdf")
            mail = SystemRequest(.mail(MailDraft(to: "", subject: subject, html: "<p>\(subject).</p>", files: [file])))
            return
        }
        open(data, name: "Your week.pdf", text: subject)
    }

    // MARK: Asking a model

    private var reach: DebriefReach {
        _ = onlineOn
        _ = onlineVersion
        return sampleReach ?? DebriefReach.current
    }

    private var device: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    @ViewBuilder private func making(_ page: WeekPage) -> some View {
        let label = hasMade ? "Make it again" : "Add the main points with a model"
        if maker.working.contains(key) {
            HStack(spacing: 12) {
                ProgressView()
                Text("Reading your week")
            }
        } else {
            switch reach {
            case .ready:
                makeButton(label) { make(allowOnline: false) }
                small("Apple's model on this \(device) reads the week's debriefs, or where a note has none, its infographic or transcript. Nothing is sent.")
            case .online, .notOnThisDevice, .localModel:
                makeButton(label) { ask() }
                small("Online only on this \(device). You see what would be sent first; nothing goes until you press there.")
            case .switchedOff:
                small("A model could add the main points here, but Apple Intelligence is switched off in Settings.")
            case .downloading:
                small("A model can add the main points here when Apple's model has finished downloading.")
            case .unavailable:
                small("Apple's model is not available right now.")
            }
        }
        if let why = maker.problems[key] {
            Label(why, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
        }
    }

    private func makeButton(_ label: String, _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Text(label).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ask() {
        let rules = GlossaryStore.shared.rules
        before = WeekBefore.make(weekNotes, key: key, range: WeekDates.range(span, calendar: .current),
                                 lines: { ShownWordsCache.of($0).shown.lines },
                                 title: { $0.title(using: rules) }, calendar: .current)
        asking = true
    }

    private func make(allowOnline: Bool) {
        // Online, only the notes the page before listed.
        let ids = allowOnline ? (before?.read.map(\.id) ?? []) : weekNotes.map(\.id)
        // Online, the week and scope are those of the page before, as the notes are.
        let key = allowOnline ? (before?.key ?? key) : key
        // The page about to be made is the one to show.
        plain = false
        Task { await maker.make(key: key, ids: ids, session: session, store: .shared, allowOnline: allowOnline) }
    }

    @ViewBuilder private var beforeSheet: some View {
        if let before {
            WeekBeforeView(before: before, device: device) {
                make(allowOnline: true)
            }
            #if DEBUG
            // The root's marker is hidden from a UI test while a sheet is up.
            .overlay(alignment: .topLeading) { LaunchMarker() }
            #endif
        }
    }
}
