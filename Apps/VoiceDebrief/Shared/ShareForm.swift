import Foundation
import Observation

/// What the share sheet shows and what the person chooses on it. The extension fills it with the files; the
/// app's sample launch fills it with invented ones, for a picture.
@MainActor
@Observable
final class ShareForm {
    enum State: Equatable {
        case loading
        case ready
        /// How many were kept, and the names of any that could not be.
        case kept(Int, notKept: [String])
        case failed(String)
    }

    struct Item: Identifiable, Equatable, Sendable {
        /// Its place among the files shared.
        let id: Int
        var name: String
        var seconds: Double? = nil
        var bytes = 0
        /// Why this one cannot be taken; nil when it can.
        var problem: String? = nil

        var lengthText: String {
            guard let seconds, seconds.isFinite, seconds > 0 else { return "" }
            let whole = Int(seconds.rounded())
            return String(format: "%d:%02d", whole / 60, whole % 60)
        }

        var detail: String {
            [lengthText, ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    var state: State = .loading
    var items: [Item] = []
    var from = ""
    /// Empty: the app decides (the language remembered for the name, or Record's).
    var localeId = ""
    var transcriptOnly = false
    /// "Whose voice is it?": the person's own. Never remembered, so that each share starts at somebody else's
    /// and nobody's message is taken for one's own by accident.
    var mine = false
    /// Empty: no project. Never remembered.
    var projectId = ""
    private(set) var told: ShareTold = .unknown
    private(set) var record = ShareAppRecord()

    var usable: [Item] { items.filter { $0.problem == nil } }

    func apply(_ record: ShareAppRecord?) {
        self.record = record ?? ShareAppRecord()
        told = ShareTold(record?.debriefs)
    }

    /// A name was picked or typed: its remembered language is offered.
    func nameChanged() {
        guard let name = ShareAppRecord.tidy(from), let known = record.sender(named: name)?.localeId,
              record.languages.contains(known) else { return }
        localeId = known
    }

    /// The last used first, then every other, by name.
    var languages: [String] {
        let recent = record.recentLanguages.filter { record.languages.contains($0) }
        return recent + record.languages.filter { !recent.contains($0) }.sorted { Self.name($0) < Self.name($1) }
    }

    static func name(_ id: String) -> String { Locale.current.localizedString(forIdentifier: id) ?? id }

    func details(order: Int) -> ShareDetails {
        ShareDetails(from: mine ? nil : ShareAppRecord.tidy(from), localeId: localeId.isEmpty ? nil : localeId,
                     transcriptOnly: told.mayGoOnline && transcriptOnly, told: told, order: order, mine: mine,
                     projectId: projectId.isEmpty ? nil : projectId)
    }
}
