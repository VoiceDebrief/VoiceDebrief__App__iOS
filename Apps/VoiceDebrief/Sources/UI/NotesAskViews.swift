import SwiftUI
import UIKit

/// The answer page, pushed on Notes.
struct AskRoute: Hashable {}

/// A note opened from the answer page, at the words that were found.
struct AskPlace: Hashable {
    let noteId: String
    var atMs: Int? = nil
}

/// The answer page and the notes opened from it, on Notes' own path.
struct AskPages: ViewModifier {
    let session: DebriefSession
    let book: VaultBook
    let asking: NotesAskSession
    /// Shows these notes in the list.
    let seeInNotes: ([String]) -> Void

    func body(content: Content) -> some View {
        content
            .navigationDestination(for: AskRoute.self) { _ in
                NotesAnswerView(session: session, asking: asking, seeInNotes: seeInNotes)
            }
            .navigationDestination(for: AskPlace.self) { place in
                NoteDetailView(noteId: place.noteId, session: session, book: book, startAtMs: place.atMs)
                    .id(place)
            }
    }
}

/// The question and its answer, in memory only: kept while the app is open, so that a Back by mistake loses
/// nothing, and never written to disk or to a log.
@MainActor
@Observable
final class NotesAskSession {
    private(set) var question = ""
    private(set) var project: String?
    /// Person, date or "Received" is chosen in Notes: those narrow the list, not the asking.
    private(set) var otherFilters = false
    private(set) var answer: NotesAnswer?
    @ObservationIgnored private var made: AskRequest?
    @ObservationIgnored private var asker = NotesAsker()

    /// Every asking is worked out anew, because a tick or an added line is not in the request. The answer to
    /// the same question stays on the page until the new one is made.
    func ask(_ question: String, project: String?, otherFilters: Bool) {
        if question != self.question || project != self.project { answer = nil }
        made = nil
        self.question = question
        self.project = project
        self.otherFilters = otherFilters
    }

    /// Makes the answer, unless the one held was made from the same notes and words.
    func run(_ request: AskRequest, root: URL, ticked: [String: Set<String>]) async {
        guard request != made else { return }
        let found = await asker.answer(request, root: root, ticked: ticked)
        guard !Task.isCancelled, let found else { return }
        answer = found
        made = request
    }

    /// The box was emptied: the notes' words are let go. The last answer stays.
    func letGo() { asker = NotesAsker() }
}

/// The one box at the bottom of Notes: typing filters the notes, and only the Ask row or the keyboard's send
/// key asks.
struct NotesAskBox: View {
    @Binding var text: String
    let ask: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    static let prompt = String(localized: "Search or ask your notes")

    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.xs) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            field
                .voiceInput($text)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DS.Radius.hero, style: .continuous))
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.xs)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
    }

    /// The field and its clear button, which the microphone stands beside.
    private var field: some View {
        HStack(spacing: DS.Space.xxs) {
            TextField(typeSize.isAccessibilitySize ? String(localized: "Search or ask") : Self.prompt, text: $text)
                .submitLabel(.send)
                .onSubmit(ask)
                .frame(minHeight: 28)
                .accessibilityLabel(Self.prompt)
                .accessibilityHint("For example: what did I promise?")
            if !text.isEmpty {
                Button {
                    Task { await FieldDictation.shared.stop() }
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear")
            }
        }
    }
}

/// What was found, made by code from the notes on this device.
struct NotesAnswerView: View {
    let session: DebriefSession
    let asking: NotesAskSession
    let seeInNotes: ([String]) -> Void
    @State private var player = NotePlayer()
    /// The line being played.
    @State private var playing: String?
    /// The same ticks as on each note's page.
    @State private var ticked: [String: Set<String>] = [:]
    @State private var copied = false

    private var request: AskRequest {
        AskRequest(question: asking.question, notes: session.store.notes, rules: GlossaryStore.shared.rules,
                   projects: ProjectStore.shared.all, project: asking.project,
                   contacts: RecipientStore.shared.added.map(\.name),
                   day: Calendar.current.startOfDay(for: Date()), calendar: .current)
    }

    var body: some View {
        List {
            headerSection
            if let answer = asking.answer {
                linesSection(answer)
                tasksSection(answer)
                notesSection(answer)
                if !answer.more.isEmpty {
                    Section {
                        Button("See all in Notes", systemImage: "list.bullet") { seeInNotes(answer.more) }
                    }
                }
            } else {
                Section { ProgressView("Looking through your notes") }
            }
        }
        .readableWidth()
        .navigationTitle("Your notes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(copied ? "Copied" : "Copy") { copy() }
                    .disabled(asking.answer == nil)
            }
        }
        .task(id: request) {
            await asking.run(request, root: session.store.root, ticked: readTicks())
            copied = false
        }
        .onAppear { _ = readTicks() }
        .onDisappear {
            player.stop()
            playing = nil
        }
    }

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(asking.question).font(.title3.weight(.semibold))
                if let answer = asking.answer {
                    Text(answer.understood).font(.subheadline).foregroundStyle(.secondary)
                    ForEach(answer.remarks, id: \.self) { Text($0).font(.subheadline) }
                    if !answer.lines.isEmpty {
                        Text(NotesAnswer.caution).font(.footnote).foregroundStyle(.secondary)
                        if answer.lines.count > 1 {
                            Text(NotesAnswer.order).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if asking.otherFilters {
                    Text("The other filters on Notes do not limit the asking.").font(.footnote).foregroundStyle(.secondary)
                }
                Text("Found on this \(deviceWord). Nothing is sent.").font(.footnote).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
        }
    }

    // MARK: Lines

    @ViewBuilder private func linesSection(_ answer: NotesAnswer) -> some View {
        if !answer.lines.isEmpty {
            Section {
                ForEach(answer.lines) { lineRow($0) }
            }
            if let problem = player.problem {
                Section { Label(problem, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber) }
            }
        }
    }

    private func lineRow(_ line: AskLine) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            NavigationLink(value: AskPlace(noteId: line.noteId, atMs: line.atMs)) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(line.text)
                    caption(line.title, line.at, line.shownWho)
                }
            }
            .accessibilityHint("Opens the note at these words")
            playButton(line)
        }
    }

    /// Only where the words are in the recording and the recording is here.
    @ViewBuilder private func playButton(_ line: AskLine) -> some View {
        if let atMs = line.atMs, let url = session.store.audioURL(for: line.noteId),
           !session.isRecordingNote(line.noteId) {
            let on = playing == line.id && player.isPlaying
            Button {
                if on {
                    player.toggle()
                } else {
                    playing = line.id
                    player.load(url)
                    player.play(fromMs: atMs)
                }
            } label: {
                Label(on ? "Pause" : "Play from here", systemImage: on ? "pause.fill" : "play.fill")
                    .font(.subheadline)
            }
            .buttonStyle(.borderless)
        }
    }

    private func caption(_ title: String, _ at: Date, _ who: String) -> some View {
        Text("\(title) · \(Self.date(at)) · \(who)")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private static func date(_ at: Date) -> String { at.formatted(date: .abbreviated, time: .shortened) }

    // MARK: Tasks

    @ViewBuilder private func tasksSection(_ answer: NotesAnswer) -> some View {
        if !answer.tasks.isEmpty {
            Section("Still to do") {
                ForEach(answer.tasks) { taskRow($0) }
            }
        }
    }

    private func taskRow(_ task: AskTask) -> some View {
        let done = ticked[task.noteId]?.contains(task.raw) == true
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button { tick(task) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(done ? DS.Palette.green : Color.secondary)
                    TaskLineText(task: (task.who, task.what), done: done)
                }
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(done ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint("Ticks this task off")
            NavigationLink(value: AskPlace(noteId: task.noteId)) {
                Text("\(task.title) · \(Self.date(task.at))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Reads the ticks, and gives them back for the answer being made.
    private func readTicks() -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for note in session.store.notes where note.run.debrief != nil {
            let saved = UserDefaults.standard.stringArray(forKey: TaskTicks.key(note.id)) ?? []
            if !saved.isEmpty { out[note.id] = Set(saved) }
        }
        ticked = out
        return out
    }

    private func tick(_ task: AskTask) {
        let key = TaskTicks.key(task.noteId)
        var saved = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if saved.contains(task.raw) { saved.remove(task.raw) } else { saved.insert(task.raw) }
        UserDefaults.standard.set(Array(saved), forKey: key)
        ticked[task.noteId] = saved
    }

    // MARK: Notes

    @ViewBuilder private func notesSection(_ answer: NotesAnswer) -> some View {
        if !answer.notes.isEmpty {
            Section("Notes") {
                ForEach(answer.notes) { note in
                    NavigationLink(value: AskPlace(noteId: note.noteId)) {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(note.title)
                            Text("\(Self.date(note.at)) · \(note.who)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func copy() {
        guard let answer = asking.answer else { return }
        UIPasteboard.general.string = answer.text(ticked: ticked) { $0.formatted(date: .abbreviated, time: .shortened) }
        copied = true
    }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }
}
