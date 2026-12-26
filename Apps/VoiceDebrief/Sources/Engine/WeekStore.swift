import Foundation
import Observation

/// What models added to weeks' pages, one JSON file of their own on this device. Never in a note, a vault or a
/// send.
@MainActor
@Observable
final class WeekStore {
    static let shared = WeekStore(file: LaunchOptions.sampleFile("week-pages.json") ?? WeekStore.defaultFile)

    /// The most weeks kept.
    static let most = 12

    let file: URL
    private(set) var all: [MadeWeek] = []

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "week-pages.json")
    }

    init(file: URL) {
        self.file = file
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // A file that cannot be read is only a page to be made again: nothing in it is the only copy of anything.
        all = (try? Data(contentsOf: file)).flatMap { try? decoder.decode([MadeWeek].self, from: $0) } ?? []
    }

    func made(_ key: String) -> MadeWeek? { all.first { $0.key == key } }

    func keep(_ week: MadeWeek) {
        all.removeAll { $0.key == week.key }
        all.insert(week, at: 0)
        all = Array(all.prefix(Self.most))
        write()
    }

    /// A note was deleted: its words leave every page kept.
    func forget(noteId: String) {
        var changed = false
        for index in all.indices where all[index].forget(noteId) { changed = true }
        if changed { write() }
    }

    /// A project was removed: the pages kept for it go.
    func forget(projectId: String) {
        let before = all.count
        all.removeAll { $0.key.split(separator: "|").dropFirst().first.map(String.init) == projectId }
        if all.count != before { write() }
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(all).write(to: file, options: .atomic)
    }
}
