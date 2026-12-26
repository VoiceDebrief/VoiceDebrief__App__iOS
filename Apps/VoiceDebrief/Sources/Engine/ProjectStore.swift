import Foundation
import Observation

/// The person's projects, in their order, kept as one JSON file of their own. Which notes are in one is kept
/// on each note, by id.
@MainActor
@Observable
final class ProjectStore {
    static let shared: ProjectStore = {
        // A screenshots launch (debug builds only) keeps its invented ones in the sample's temporary folder.
        let store = ProjectStore(file: LaunchOptions.sampleFile("projects.json") ?? ProjectStore.defaultFile)
        // The share sheet offers the same names.
        store.onChange = { ShareRecordKeeper.keep(projects: $0) }
        return store
    }()

    let file: URL
    private(set) var all: [Project] = []
    @ObservationIgnored var onChange: (@MainActor ([Project]) -> Void)?

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "projects.json")
    }

    init(file: URL = ProjectStore.defaultFile) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode([Project].self, from: data) {
            all = saved
        } else {
            // Kept aside, so that the next write does not destroy the only copy of the names.
            let aside = file.deletingLastPathComponent().appending(path: "projects-unreadable-\(UUID().uuidString.lowercased().prefix(6)).json")
            try? FileManager.default.moveItem(at: file, to: aside)
        }
    }

    func project(_ id: String) -> Project? { all.first { $0.id == id } }

    /// A new project. A name that is already there gives that project back, never a second one; nil for no name.
    @discardableResult
    func add(name: String, colour: ProjectColour = .blue, symbol: ProjectSymbol = .folder) -> Project? {
        guard let tidied = ProjectRules.tidy(name) else { return nil }
        if let there = ProjectRules.clash(tidied, in: all) { return there }
        let made = Project(name: tidied, colour: colour, symbol: symbol)
        all.append(made)
        write()
        return made
    }

    /// False, and nothing changes, for no name or another project's name.
    @discardableResult
    func change(_ id: String, name: String, colour: ProjectColour, symbol: ProjectSymbol) -> Bool {
        guard let index = all.firstIndex(where: { $0.id == id }), let tidied = ProjectRules.tidy(name),
              ProjectRules.clash(tidied, in: all, except: id) == nil else { return false }
        all[index].name = tidied
        all[index].colour = colour
        all[index].symbol = symbol
        write()
        return true
    }

    /// The project goes; its notes stay as they are. The id left on them counts for nothing.
    func remove(_ id: String) {
        all.removeAll { $0.id == id }
        write()
        WeekStore.shared.forget(projectId: id)
    }

    func move(from offsets: IndexSet, to destination: Int) {
        all = ProjectRules.moved(all, from: offsets, to: destination)
        write()
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(all).write(to: file, options: .atomic)
        onChange?(all)
    }
}
