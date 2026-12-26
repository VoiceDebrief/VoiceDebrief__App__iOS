import SwiftUI

extension ProjectColour {
    var color: Color {
        switch self {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .purple: .purple
        case .red: .red
        case .teal: .teal
        }
    }
}

/// A project's symbol in its colour, and its name.
struct ProjectLabel: View {
    let project: Project

    var body: some View {
        Label {
            Text(project.name)
        } icon: {
            Image(systemName: project.symbol.image).foregroundStyle(project.colour.color)
        }
    }
}

/// Where the project screens are reached from Notes.
enum ProjectRoute: Hashable {
    case all
    case page(String)
}

/// What the name sheet is open for: a new project (and the notes to put in it), or one to change.
struct ProjectEditing: Identifiable {
    let project: Project?
    var noteIds: [String] = []
    var id: String { project?.id ?? "new" }
}

/// Name, colour and symbol.
struct ProjectEditorSheet: View {
    let editing: ProjectEditing
    var saved: (Project) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var colour: ProjectColour
    @State private var symbol: ProjectSymbol

    init(editing: ProjectEditing, saved: @escaping (Project) -> Void = { _ in }) {
        self.editing = editing
        self.saved = saved
        _name = State(initialValue: editing.project?.name ?? "")
        _colour = State(initialValue: editing.project?.colour ?? .blue)
        _symbol = State(initialValue: editing.project?.symbol ?? .folder)
    }

    private var clash: Project? {
        ProjectRules.clash(name, in: ProjectStore.shared.all, except: editing.project?.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                nameSection
                colourSection
                symbolSection
            }
            .navigationTitle(editing.project == nil ? "New project" : "Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(ProjectRules.tidy(name) == nil || clash != nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var nameSection: some View {
        Section {
            TextField("Name, such as Work or Friends", text: $name)
                .submitLabel(.done)
        } footer: {
            if let clash { Text("There is already a project called \(clash.name).") }
        }
    }

    private var colourSection: some View {
        Section("Colour") {
            HStack {
                ForEach(ProjectColour.allCases, id: \.self) { each in
                    Button { colour = each } label: {
                        Image(systemName: each == colour ? "checkmark.circle.fill" : "circle.fill")
                            .font(.title2)
                            .foregroundStyle(each.color)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(each.rawValue)
                    .accessibilityAddTraits(each == colour ? .isSelected : [])
                }
            }
        }
    }

    private var symbolSection: some View {
        Section("Symbol") {
            HStack {
                ForEach(ProjectSymbol.allCases, id: \.self) { each in
                    Button { symbol = each } label: {
                        Image(systemName: each.image)
                            .font(.title3)
                            .foregroundStyle(each == symbol ? colour.color : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(each.rawValue)
                    .accessibilityAddTraits(each == symbol ? .isSelected : [])
                }
            }
        }
    }

    private func save() {
        let store = ProjectStore.shared
        let made: Project?
        if let old = editing.project {
            made = store.change(old.id, name: name, colour: colour, symbol: symbol) ? store.project(old.id) : nil
        } else {
            made = store.add(name: name, colour: colour, symbol: symbol)
        }
        if let made { saved(made) }
        dismiss()
    }
}

/// The menu items that put one note in projects or take it out: a tick marks those it is in.
struct NoteProjectMenuItems: View {
    let note: Note
    let store: NoteStore
    let new: () -> Void

    var body: some View {
        ForEach(ProjectStore.shared.all) { project in
            Button {
                store.toggleProject(note.id, project.id)
            } label: {
                Label(project.name, systemImage: note.projectIds?.contains(project.id) == true ? "checkmark" : project.symbol.image)
            }
        }
        Button("New project…", systemImage: "plus", action: new)
    }
}

/// The note page's quiet row: the projects it is in, Add, and, when the rules find one, "Put in Work?".
struct NoteProjectsSection: View {
    let noteId: String
    let store: NoteStore
    @State private var editing: ProjectEditing?
    /// The project offered, worked out when the note or the projects change, not at each redraw.
    @State private var offered: String?

    private struct Asked: Equatable {
        let note: Note?
        let projects: [Project]
    }

    var body: some View {
        if let note = store.note(noteId) {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    chips(note)
                    question(note)
                }
                .task(id: Asked(note: note, projects: ProjectStore.shared.all)) { await offer() }
                .sheet(item: $editing) { editing in
                    ProjectEditorSheet(editing: editing) { store.addToProject(editing.noteIds, $0.id) }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
        }
    }

    private func chips(_ note: Note) -> some View {
        let mine = ProjectRules.projects(of: note, in: ProjectStore.shared.all)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(mine) { project in
                    Menu {
                        Button("Take out of \(project.name)", systemImage: "minus.circle") {
                            store.toggleProject(noteId, project.id)
                        }
                    } label: {
                        ProjectLabel(project: project)
                    }
                }
                Menu {
                    NoteProjectMenuItems(note: note, store: store) {
                        editing = ProjectEditing(project: nil, noteIds: [noteId])
                    }
                } label: {
                    Label(mine.isEmpty ? "Add to project" : "Add", systemImage: "plus")
                }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
            .tint(.secondary)
        }
        .contentMargins(.bottom, 0, for: .scrollContent)
    }

    @ViewBuilder private func question(_ note: Note) -> some View {
        if note.projectAsked != true, let id = offered, let project = ProjectStore.shared.project(id) {
            HStack(spacing: 12) {
                Text("Put in \(project.name)?").font(.callout)
                Spacer(minLength: 0)
                Button("Yes") { store.addToProject([noteId], project.id) }
                    .buttonStyle(.bordered)
                Button("No") { store.answerProjectQuestion(noteId) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func offer() async {
        let projects = ProjectStore.shared.all
        guard let note = store.note(noteId), ProjectSuggestion.mayAsk(note, projects: projects, now: Date()) else {
            offered = nil
            return
        }
        let notes = store.notes
        let contacts = RecipientStore.shared.added.map(\.name)
        // Away from the main thread: it reads every earlier note's words.
        let found = await Task.detached(priority: .utility) {
            ProjectSuggestion.suggest(for: note, among: notes, projects: projects, contacts: contacts)
        }.value
        guard !Task.isCancelled else { return }
        offered = found?.id
    }
}

/// On Record, before recording: a small choice that starts as none and is for the next note only. Not shown
/// until there is a project.
struct RecordProjectChoice: View {
    var body: some View {
        let projects = ProjectStore.shared.all
        if !projects.isEmpty {
            let chosen = NextProject.shared.projectId.flatMap { ProjectStore.shared.project($0) }
            Menu {
                Button("No project") { NextProject.shared.projectId = nil }
                ForEach(projects) { project in
                    Button(project.name, systemImage: project.symbol.image) { NextProject.shared.projectId = project.id }
                }
            } label: {
                label(chosen)
            }
            .tint(.primary)
            .accessibilityLabel("Project for the next note: \(chosen?.name ?? "none")")
        }
    }

    @ViewBuilder private func label(_ chosen: Project?) -> some View {
        if let chosen {
            RecordPill(title: "Next recording in \(chosen.name)", systemImage: chosen.symbol.image)
        } else {
            Label("Project: none", systemImage: "folder")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(minHeight: 32)
        }
    }
}

/// While recording: which project the note being made is in.
struct RecordingProjectLine: View {
    let noteId: String?
    let store: NoteStore

    var body: some View {
        if let noteId, let note = store.note(noteId) {
            ForEach(ProjectRules.projects(of: note, in: ProjectStore.shared.all)) { project in
                ProjectLabel(project: project)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
