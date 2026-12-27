import Foundation

/// Writes what the share sheet needs to know into the App Group (`ShareAppRecord`), and reads and edits the
/// names kept there. In a sample launch it is a temporary folder with invented names, never the real one.
@MainActor
enum ShareRecordKeeper {
    static var shelf: ShareShelf? {
        if let file = LaunchOptions.sampleFile("share-app") { return ShareShelf(root: file) }
        return ShareShelf.shared()
    }

    /// Where a voice note taken now would be debriefed.
    nonisolated static func debriefs(for reach: DebriefReach) -> ShareAppRecord.Debriefs {
        switch reach {
        case .ready, .localModel: return .onDevice
        case .online: return .online
        case .notOnThisDevice, .switchedOff, .downloading, .unavailable: return .cannot
        }
    }

    static var receivers: String {
        "\(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName)"
    }

    /// The project names the share sheet offers, written when they change and with the rest.
    static func keep(projects: [Project]) {
        let names = projects.map { ShareProject(id: $0.id, name: $0.name) }
        shelf?.change { $0.projects = names.isEmpty ? nil : names }
    }

    /// Called when the app opens and each time it is left or comes back. The settings are written at once,
    /// before the app can be put to sleep; the list of languages follows.
    static func refresh() {
        guard let shelf else { return }
        let debriefs = debriefs(for: DebriefReach.current)
        let localeId = UserDefaults.standard.string(forKey: "vd.localeId") ?? ""
        shelf.change {
            $0.debriefs = debriefs
            $0.receivers = receivers
            $0.agreed = debriefs == .online ? ShareAppRecord.onlineWords : nil
            $0.localeId = localeId.isEmpty ? nil : localeId
        }
        keep(projects: ProjectStore.shared.all)
        Task { @MainActor in
            let languages = await SpeechFileTranscriber.supportedLocaleIds()
            if !languages.isEmpty { shelf.change { $0.languages = languages } }
        }
    }
}
