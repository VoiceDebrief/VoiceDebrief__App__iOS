import SwiftUI

/// The words asked before a project is removed.
enum ProjectWords {
    static func removeTitle(_ name: String) -> String { "Remove the project \(name)?" }
    static let removeMessage = "Its notes stay in Notes. No note and no recording is deleted."
}

/// Every project: add, rename, reorder, remove.
struct ProjectsView: View {
    let store: NoteStore
    @State private var editing: ProjectEditing?
    @State private var removing: Project?

    var body: some View {
        List {
            ForEach(ProjectStore.shared.all) { project in
                row(project)
            }
            .onMove { ProjectStore.shared.move(from: $0, to: $1) }
            .onDelete { offsets in
                if let index = offsets.first { removing = ProjectStore.shared.all[index] }
            }
            Button("New project", systemImage: "plus") { editing = ProjectEditing(project: nil) }
        }
        .readableWidth()
        .navigationTitle("Projects")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        .sheet(item: $editing) { ProjectEditorSheet(editing: $0) }
        .alert(ProjectWords.removeTitle(removing?.name ?? ""), isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        )) {
            Button("Remove the project", role: .destructive) {
                if let id = removing?.id { ProjectStore.shared.remove(id) }
                removing = nil
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: {
            Text(ProjectWords.removeMessage)
        }
    }

    private func row(_ project: Project) -> some View {
        NavigationLink(value: ProjectRoute.page(project.id)) {
            HStack {
                ProjectLabel(project: project)
                Spacer()
                Text("\(ProjectRules.notes(in: project.id, of: store.notes).count)")
                    .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { editing = ProjectEditing(project: project) }
            Button("Remove", systemImage: "trash", role: .destructive) { removing = project }
        }
    }
}

/// One project: what is still to do across its notes, then the notes, newest first.
struct ProjectPageView: View {
    let projectId: String
    let session: DebriefSession
    /// Opens Record with this project chosen for the next note.
    let record: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tasks: [OpenTask] = []
    @State private var editing: ProjectEditing?
    @State private var removing = false

    private var notes: [Note] { ProjectRules.notes(in: projectId, of: session.store.notes) }

    var body: some View {
        if let project = ProjectStore.shared.project(projectId) {
            page(project, notes: notes)
        } else {
            ContentUnavailableView("This project has been removed", systemImage: "folder")
        }
    }

    private func page(_ project: Project, notes: [Note]) -> some View {
        List {
            Section {
                Button("Record a note for \(project.name)", systemImage: "mic.fill") {
                    NextProject.shared.projectId = project.id
                    record()
                }
                .disabled(session.recordingNote != nil)
                NavigationLink(value: WeekRoute(projectId: project.id)) {
                    Label("This project's week", systemImage: "calendar")
                }
            }
            taskSection
            noteSections(notes)
        }
        .readableWidth()
        .navigationTitle(project.name)
        .onAppear { readTasks(notes) }
        .onChange(of: notes) { _, now in readTasks(now) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { menu(project) }
        }
        .sheet(item: $editing) { ProjectEditorSheet(editing: $0) }
        .alert(ProjectWords.removeTitle(project.name), isPresented: $removing) {
            Button("Remove the project", role: .destructive) {
                ProjectStore.shared.remove(projectId)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ProjectWords.removeMessage)
        }
    }

    private func menu(_ project: Project) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") { editing = ProjectEditing(project: project) }
            Button("Remove the project", systemImage: "trash", role: .destructive) { removing = true }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More actions for this project")
    }

    @ViewBuilder private var taskSection: some View {
        if !tasks.isEmpty {
            Section("Still to do") {
                ForEach(tasks) { task in
                    Button { tick(task) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "circle").foregroundStyle(Color.secondary)
                            TaskLineText(task: words(task))
                        }
                    }
                    .accessibilityHint("Ticks this task off")
                }
            }
        }
    }

    private func words(_ task: OpenTask) -> (who: String, what: String) {
        TaskWords.shown(task.text, received: session.store.note(task.noteId)?.isReceived == true)
    }

    @ViewBuilder private func noteSections(_ notes: [Note]) -> some View {
        if notes.isEmpty {
            Section {
                Text("No notes in this project yet. Press and hold a note in Notes to put it here.")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(NoteGrouping.byDay(notes), id: \.label) { group in
            Section(group.label) {
                ForEach(group.notes) { note in
                    NavigationLink(value: note.id) {
                        NoteRow(note: note, working: session.workingText(for: note.id),
                                recording: session.isRecordingNote(note.id))
                    }
                }
            }
        }
    }

    private func readTasks(_ notes: [Note]) {
        tasks = OpenTask.of(notes) { Set(UserDefaults.standard.stringArray(forKey: TaskTicks.key($0)) ?? []) }
    }

    private func tick(_ task: OpenTask) {
        let key = TaskTicks.key(task.noteId)
        var ticked = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        ticked.insert(task.text)
        UserDefaults.standard.set(Array(ticked), forKey: key)
        readTasks(notes)
    }
}
