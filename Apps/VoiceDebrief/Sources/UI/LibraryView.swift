import SwiftUI

/// Notes: every note kept on this device, newest first, by day.
struct LibraryView: View {
    let session: DebriefSession
    @Environment(\.features) private var features
    let book: VaultBook
    /// Opens another part: the empty list's button opens Record.
    var go: (RootTab) -> Void = { _ in }
    /// Goes up each time the list itself is asked for.
    var listAsked = 0
    /// Told when the floating talk button would be in the way: the list with its box, and the answer page.
    var quietTalk: (Bool) -> Void = { _ in }
    /// The question asked and its answer, in memory while the app is open.
    @State private var asking = NotesAskSession()
    /// The first page on the path is the answer.
    @State private var askPushed = false
    /// The note a swipe asked to delete, waiting for the answer: a swipe asks first, as the note page does,
    /// because the recording goes with it.
    @State private var deleting: String?
    /// A screenshots launch may open with words typed.
    @State private var query = LaunchOptions.screen()?.boxText ?? ""
    @State private var path = NavigationPath()
    /// What narrows the list besides the typed words. A screenshots launch may open with "Received" on.
    @State private var filter = NoteFilter(received: LaunchOptions.screen() == .libraryReceived)
    /// Who is on which note, made when the notes change.
    @State private var index = NoteIndex()
    /// The notes chosen with Select; nil when not selecting.
    @State private var selected: Set<String>?
    @State private var editing: ProjectEditing?
    @State private var choosingDates = false
    @State private var showingHowTo = false
    @State private var listening: ListenRequest?
    @State private var searcher = NoteSearcher()
    /// The last search's words and result; nil when nothing is being searched for.
    @State private var searched: Searched?

    private struct Searched {
        let words: [String]
        let matches: [String: NoteSearch.Match]
    }

    /// A search is made again when the words change, or a note does.
    private struct Asked: Equatable {
        let words: [String]
        let notes: [Note]
        let rules: WordRules
        let projects: [Project]
    }

    private struct Indexed: Equatable {
        let notes: [Note]
        let contacts: [String]
    }

    private var projects: [Project] { ProjectStore.shared.all }

    /// The question mark is not there while selecting, nor while recording.
    private var showsHelp: Bool { selected == nil && session.recordingNote == nil }

    /// The filter as it applies now: a removed project, or "Received" with none left, narrows nothing.
    private var narrowing: NoteFilter {
        var now = filter
        if let id = now.project, ProjectStore.shared.project(id) == nil { now.project = nil }
        if !hasReceived { now.received = false }
        return now
    }

    private var words: [String] { NoteSearch.words(in: query) }

    private var hasReceived: Bool { session.store.notes.contains(where: \.isReceived) }

    /// All the notes, or those the search found, narrowed by the filters.
    private var shown: [Note] {
        let notes = narrowing.apply(session.store.notes, index: index)
        guard !words.isEmpty, let searched else { return notes }
        return notes.filter { searched.matches[$0.id] != nil }
    }

    private func search() async {
        let words = self.words
        guard !words.isEmpty else {
            searched = nil
            // Nothing is being searched for: let go of the notes' text.
            searcher = NoteSearcher()
            asking.letGo()
            return
        }
        // Wait for a pause in the typing; the next letter cancels this.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let found = await searcher.search(words, in: session.store.notes, root: session.store.root,
                                          rules: GlossaryStore.shared.rules, projects: projects)
        guard !Task.isCancelled, let found else { return }
        searched = Searched(words: words, matches: found)
    }

    /// What this place is for, then the one thing to do (issue 046), and the way in for a WhatsApp voice note.
    private var firstSteps: some View {
        VStack(spacing: DS.Space.s) {
            ContentUnavailableView("No notes yet", systemImage: "waveform",
                                   description: Text(String(localized: "Record one on Record.") + " " + WorkPlaceText.afterStop(DebriefReach.current)))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                go(.record)
            } label: {
                Label("Record a note", systemImage: "mic.fill")
                    .foregroundStyle(DS.Palette.navy)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            WhatsAppLine(asked: $showingHowTo)
                .padding(.horizontal, DS.Space.m)
        }
    }

    /// Over an empty list: what to do first, or that the search found nothing.
    @ViewBuilder private var emptyState: some View {
        if session.store.notes.isEmpty {
            // Scrolls only where the largest text does not fit.
            ViewThatFits(in: .vertical) {
                firstSteps
                ScrollView { firstSteps }
            }
        }
    }

    /// Said in the list, under the Ask row, which stays in reach.
    @ViewBuilder private var searchedEmpty: some View {
        if !narrowing.isNarrowing, !session.store.notes.isEmpty,
           NoteSearch.saysNoMatch(words: words, searched: searched?.words, found: shown.count) {
            ContentUnavailableView("No notes match", systemImage: "magnifyingglass",
                                   description: Text("Search looks in titles, transcripts, debriefs, clean text, added lines, project names, who a note is from and who it was sent to. Try fewer words."))
                .listRowBackground(Color.clear)
        }
    }

    private var question: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The first row once something is typed. Nothing is asked until it is tapped, or the send key is.
    @ViewBuilder private var askRow: some View {
        if selected == nil, !question.isEmpty, !session.store.notes.isEmpty {
            Button(action: ask) {
                Label("Ask: \(question)", systemImage: "text.magnifyingglass")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func ask() {
        guard selected == nil, !question.isEmpty, !session.store.notes.isEmpty else { return }
        Task { await FieldDictation.shared.stop() }
        let now = narrowing
        asking.ask(question, project: now.project, otherFilters: now.person != nil || now.date != nil || now.received || now.only != nil)
        askPushed = true
        var opened = NavigationPath()
        opened.append(AskRoute())
        path = opened
    }

    /// The notes an answer's list was cut from, in the list.
    private func seeInNotes(_ ids: [String]) {
        query = ""
        // The chosen project stays, unless the answer was made before it was chosen.
        let only = Set(ids)
        let project = filter.project.flatMap { chosen in
            session.store.notes.allSatisfy { !only.contains($0.id) || $0.projectIds?.contains(chosen) == true } ? chosen : nil
        }
        filter = NoteFilter(project: project, only: only)
        askPushed = false
        path = NavigationPath()
    }

    /// Takes off the narrowing to an answer's notes.
    @ViewBuilder private var questionRow: some View {
        if let only = filter.only {
            // Those deleted since are not counted.
            let left = session.store.notes.filter { only.contains($0.id) }.count
            let back = filter.project == nil ? String(localized: "Show all notes") : String(localized: "Show the whole project")
            Button("Notes from your question: \(left). \(back)", systemImage: "xmark.circle.fill") {
                filter.only = nil
            }
        }
    }

    /// The one box, above the tab bar. With no notes there is nothing to search, and the page is as it was.
    private var listWithBox: some View {
        list
            .scrollDismissesKeyboard(.interactively)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !session.store.notes.isEmpty { NotesAskBox(text: $query, ask: { ask() }) }
            }
    }

    /// Whether the floating talk button would be in the way here.
    private var quiet: Bool {
        path.isEmpty ? !session.store.notes.isEmpty : askPushed && path.count == 1
    }

    /// Nothing is left by the filters. Said in the list, not over it, so that the chips stay in reach.
    @ViewBuilder private var filteredEmpty: some View {
        let now = narrowing
        if now.isNarrowing, !session.store.notes.isEmpty, words.isEmpty || words == searched?.words, shown.isEmpty {
            ContentUnavailableView("No notes match", systemImage: "magnifyingglass", description: Text(
                now.narrowedBy(projectName: now.project.flatMap { ProjectStore.shared.project($0)?.name },
                               personName: now.person.map { index.name($0) }, words: words)))
                .listRowBackground(Color.clear)
        }
    }

    /// With no project made and no filter chosen, the list's top is as it always was.
    /// In a section of its own: the row has no ground, so as the first row of a card it took the card's
    /// rounded top away, and the card below looked cut off under it.
    @ViewBuilder private var filterRows: some View {
        if !projects.isEmpty || filter.person != nil || filter.date != nil {
            NotesFilterRow(filter: $filter, people: index.people, hasReceived: hasReceived) { choosingDates = true }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        } else if hasReceived {
            Picker("Show", selection: $filter.received) {
                Text("All").tag(false)
                Text("Received").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    @ViewBuilder private var projectPageRow: some View {
        if let id = narrowing.project, let project = ProjectStore.shared.project(id) {
            NavigationLink(value: ProjectRoute.page(id)) {
                Label("\(project.name): its page", systemImage: project.symbol.image)
            }
        }
    }

    /// The one quiet way to the week's page: not while choosing, searching or narrowing.
    @ViewBuilder private var weekRow: some View {
        if !session.store.notes.isEmpty, selected == nil, words.isEmpty, !narrowing.isNarrowing {
            NavigationLink(value: WeekRoute(projectId: nil)) {
                Label("Your week", systemImage: "calendar")
            }
        }
    }

    /// Yesterday's notes read aloud, or the last day's with any: shown where the week's row is.
    @ViewBuilder private var roundUpRow: some View {
        if selected == nil, words.isEmpty, !narrowing.isNarrowing,
           let label = ListenRequest.roundUpLabel(session.store.notes, now: Date()) {
            ListenButton(title: label, disabled: session.recordingNote != nil) {
                listening = ListenRequest.roundUp({ session.store.notes }, now: Date())
            }
        }
    }

    @ViewBuilder private func row(_ note: Note) -> some View {
        if let chosen = selected {
            Button {
                selected = chosen.symmetricDifference([note.id])
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: chosen.contains(note.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen.contains(note.id) ? Color.accentColor : Color.secondary)
                    noteRow(note)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen.contains(note.id) ? .isSelected : [])
        } else {
            NavigationLink(value: note.id) { noteRow(note) }
                .contextMenu {
                    NoteProjectMenuItems(note: note, store: session.store) {
                        editing = ProjectEditing(project: nil, noteIds: [note.id])
                    }
                }
        }
    }

    private func noteRow(_ note: Note) -> some View {
        NoteRow(note: note, working: session.workingText(for: note.id),
                recording: session.isRecordingNote(note.id),
                match: words.isEmpty ? nil : searched?.matches[note.id]?.snippet)
    }

    /// The one quiet way to projects, and to Select. Before there is a project, person and date are here too.
    private var projectMenu: some View {
        Menu {
            if !projects.isEmpty {
                Button("Projects", systemImage: "folder") { path.append(ProjectRoute.all) }
            }
            Button("New project…", systemImage: "folder.badge.plus") { editing = ProjectEditing(project: nil) }
            if !session.store.notes.isEmpty {
                Button("Select notes", systemImage: "checkmark.circle") { selected = [] }
            }
            if projects.isEmpty {
                if !index.people.isEmpty {
                    Menu("Person") { PersonMenuItems(people: index.people, filter: $filter) }
                }
                Menu("Date") { DateMenuItems(filter: $filter) { choosingDates = true } }
            }
        } label: {
            Image(systemName: projects.isEmpty ? "folder.badge.plus" : "folder")
        }
        .accessibilityLabel("Projects")
    }

    private var addSelectedMenu: some View {
        // Only those on screen: one chosen and then filtered away is not put anywhere unseen.
        let ids = shown.map(\.id).filter { selected?.contains($0) == true }
        return Menu("Add to project") {
            ForEach(projects) { project in
                Button(project.name, systemImage: project.symbol.image) {
                    session.store.addToProject(ids, project.id)
                    selected = nil
                }
            }
            Button("New project…", systemImage: "plus") { editing = ProjectEditing(project: nil, noteIds: ids) }
        }
        .disabled(ids.isEmpty)
    }

    private var list: some View {
        List {
            Section { askRow }
            Section { questionRow }
            Section {
                weekRow
                roundUpRow
            }
            Section { filterRows }
                .listSectionSpacing(.compact)
            Section { projectPageRow }
            Section { filteredEmpty }
            Section { searchedEmpty }
            ForEach(NoteGrouping.byDay(shown), id: \.label) { group in
                Section(group.label) {
                    ForEach(group.notes) { note in
                        row(note)
                            // Not while it is being recorded, written up or compressed (audit M1).
                            .deleteDisabled(selected != nil || !session.canDelete(note.id))
                    }
                    .onDelete { offsets in
                        if let index = offsets.first, session.canDelete(group.notes[index].id) {
                            deleting = group.notes[index].id
                        }
                    }
                }
            }
        }
    }

    var body: some View {
        stack
            .onChange(of: quiet, initial: true) { _, now in quietTalk(now) }
            .onChange(of: path.count) { _, count in if count == 0 { askPushed = false } }
            // A screenshots launch opens on an answer.
            .task { if LaunchOptions.screen()?.opensAnswer == true, asking.question.isEmpty { ask() } }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            listWithBox
            // An empty list has a plain white ground of its own, a band down the middle of an iPad.
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .readableWidth()
            .overlay { emptyState }
            .whatsAppHowTo(isPresented: $showingHowTo)
            .alert("Delete this note from this device?", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                Button("Delete the note and its recording", role: .destructive) {
                    if let id = deleting, session.canDelete(id) {
                        session.store.delete(id)
                        CreditLedger.shared.charge(.deleteNote, noteId: id)
                    }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("A copy saved to a vault stays in the vault.")
            }
            .navigationTitle("Notes")
            .onChange(of: listAsked) { _, _ in path = NavigationPath() }
            .onChange(of: NoteOpener.shared.noteId, initial: true) { _, id in
                guard let id else { return }
                var opened = NavigationPath()
                opened.append(id)
                askPushed = false
                path = opened
                // Cleared after this update, so that the tab switch in `RootView` has seen it.
                Task { @MainActor in NoteOpener.shared.noteId = nil }
            }
            .task(id: Asked(words: words, notes: session.store.notes, rules: GlossaryStore.shared.rules,
                            projects: projects)) { await search() }
            .task(id: Indexed(notes: session.store.notes, contacts: RecipientStore.shared.added.map(\.name))) {
                index = NoteIndex.make(session.store.notes, contacts: RecipientStore.shared.added.map(\.name))
            }
            // A screenshots launch opens with its first invented project chosen.
            .task {
                if LaunchOptions.screen() == .libraryProjects { filter.project = projects.first?.id }
            }
            .sheet(item: $editing) { editing in
                ProjectEditorSheet(editing: editing) { made in
                    session.store.addToProject(editing.noteIds, made.id)
                    selected = nil
                }
            }
            .sheet(item: $listening) { ListenSheet(request: $0) }
            .sheet(isPresented: $choosingDates) { DateRangeSheet { filter.date = $0 } }
            // A count of searches, never the words.
            .onChange(of: words.isEmpty) { _, empty in
                if !empty { UsageLog.shared.action("notes.search") }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selected == nil { projectMenu } else { addSelectedMenu }
                }
                if selected != nil {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { selected = nil } }
                }
                ToolbarItem(placement: .topBarTrailing) { VersionBadge() }
                if features.shows(.credit) {
                    ToolbarItem(placement: .topBarTrailing) { CreditCounter() }
                }
            }
            .helpButton(.notes, placement: .topBarLeading, shown: showsHelp)
            .navigationDestination(for: String.self) { id in
                NoteDetailView(noteId: id, session: session, book: book)
                    // A view of its own for each note: what is on screen for one does not carry to the next.
                    .id(id)
            }
            .navigationDestination(for: WeekRoute.self) { route in
                WeekView(session: session, projectId: route.projectId)
            }
            .navigationDestination(for: ProjectRoute.self) { route in
                switch route {
                case .all: ProjectsView(store: session.store)
                case .page(let id): ProjectPageView(projectId: id, session: session) { go(.record) }
                }
            }
            .modifier(AskPages(session: session, book: book, asking: asking, seeInNotes: { seeInNotes($0) }))
        }
    }
}
