import Foundation

/// A project the person named, to sort notes into: "Work", "Friends", a client. A note keeps the project's id,
/// never its name, and can be in more than one. The names are the person's own and stay on this device (the
/// share sheet is given them through the App Group); they are not part of a note, a send or a vault copy.
struct Project: Codable, Identifiable, Equatable, Hashable, Sendable {
    /// Random: it says nothing about the project.
    let id: String
    var name: String
    var colour: ProjectColour = .blue
    var symbol: ProjectSymbol = .folder

    init(id: String = UUID().uuidString.lowercased(), name: String, colour: ProjectColour = .blue,
         symbol: ProjectSymbol = .folder) {
        self.id = id
        self.name = name
        self.colour = colour
        self.symbol = symbol
    }

    /// A colour or symbol this build does not know is the usual one, so that a newer build's file still reads.
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(String.self, forKey: .id)
        name = try box.decode(String.self, forKey: .name)
        colour = (try? box.decode(ProjectColour.self, forKey: .colour)) ?? .blue
        symbol = (try? box.decode(ProjectSymbol.self, forKey: .symbol)) ?? .folder
    }
}

enum ProjectColour: String, Codable, CaseIterable, Sendable {
    case blue, green, orange, purple, red, teal
}

enum ProjectSymbol: String, Codable, CaseIterable, Sendable {
    case folder, briefcase, people, house, star, leaf

    /// The system's symbol.
    var image: String {
        switch self {
        case .folder: return "folder"
        case .briefcase: return "briefcase"
        case .people: return "person.2"
        case .house: return "house"
        case .star: return "star"
        case .leaf: return "leaf"
        }
    }
}

enum ProjectRules {
    static let longestName = 40

    /// One line, trimmed, not too long; nil when nothing is left.
    static func tidy(_ name: String) -> String? {
        let line = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let cut = String(line.prefix(longestName)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    /// Two names with the same key are the same name: case, accents and width do not count.
    static func key(_ name: String) -> String {
        NoteSearch.fold(NoteSearch.flat(name))
    }

    /// The project that already has this name, other than the one being renamed.
    static func clash(_ name: String, in projects: [Project], except id: String? = nil) -> Project? {
        guard let tidied = tidy(name) else { return nil }
        let wanted = key(tidied)
        return projects.first { $0.id != id && key($0.name) == wanted }
    }

    /// The projects a note is in, in the person's order. The id of a removed project counts for nothing.
    static func projects(of note: Note, in all: [Project]) -> [Project] {
        guard let ids = note.projectIds else { return [] }
        return all.filter { ids.contains($0.id) }
    }

    static func notes(in projectId: String, of notes: [Note]) -> [Note] {
        notes.filter { $0.projectIds?.contains(projectId) == true }
    }

    /// The list after a drag, as the system's list gives it (offsets moved, and where they were dropped).
    static func moved(_ list: [Project], from offsets: IndexSet, to destination: Int) -> [Project] {
        let moving = offsets.filter { $0 < list.count }.map { list[$0] }
        var rest = list.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        let at = destination - offsets.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(at, 0), rest.count))
        return rest
    }
}

/// Where the ticks of a note's tasks are kept, for the note's page and a project's page.
enum TaskTicks {
    static func key(_ noteId: String) -> String { "vd.tasksDone.\(noteId)" }
}

/// A task from a note's debrief that has not been ticked off.
struct OpenTask: Identifiable, Equatable, Sendable {
    let noteId: String
    let text: String
    var id: String { noteId + "\n" + text }

    /// The open tasks of these notes, in the notes' order. The same words twice in one note are one task, as
    /// they share one tick on the note's page.
    static func of(_ notes: [Note], ticked: (String) -> Set<String>) -> [OpenTask] {
        notes.flatMap { note -> [OpenTask] in
            guard let debrief = note.run.debrief else { return [] }
            var seen = ticked(note.id)
            return DebriefMarkdown.tasks(in: DebriefPrompt.withoutSuggestedReply(debrief))
                .filter { seen.insert($0).inserted }
                .map { OpenTask(noteId: note.id, text: $0) }
        }
    }
}
