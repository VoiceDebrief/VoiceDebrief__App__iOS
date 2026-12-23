import SwiftUI

/// Every part of the app has one title, one symbol, one colour, one picture and one line, used
/// alike by the tab bar, the sidebar, the record screen's tiles and the section's own header.
extension RootTab: CaseIterable, Identifiable {
    static var allCases: [RootTab] {
        [.record, .library, .contacts, .vaults, .inbox, .agents, .play, .guide, .identity, .credit, .activity, .lab, .words, .about, .settings]
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .record: "Home"
        case .library: "Library"
        case .contacts: "Contacts"
        case .vaults: "Vaults"
        case .agents: "Agents"
        case .play: "Play"
        case .guide: "Guide"
        case .identity: "Identity"
        case .credit: "Credit"
        case .activity: "Your activity"
        case .lab: "Lab"
        case .words: "Your words"
        case .about: "What this build does"
        case .settings: "Settings"
        case .more: "More"
        case .inbox: "Inbox"
        }
    }

    var symbol: String {
        switch self {
        case .record: "house.fill"
        case .library: "tray.full"
        case .contacts: "person.2"
        case .vaults: "lock.shield"
        case .agents: "person.3"
        case .play: "gamecontroller"
        case .guide: "book"
        case .identity: "person.badge.key"
        case .credit: "sterlingsign.circle"
        case .activity: "chart.bar"
        case .lab: "flask"
        case .words: "character.book.closed"
        case .about: "checklist"
        case .settings: "gearshape"
        case .more: "ellipsis.circle"
        case .inbox: "tray.full"
        }
    }

    /// One line saying what is there, for a tile.
    var line: String {
        switch self {
        case .record: "A voice note in, a transcript and a debrief out"
        case .library: "Every note, by day"
        case .contacts: "Who notes go to; add one by QR code"
        case .vaults: "Encrypted copies that you own"
        case .agents: "Who is working for you; talk to them"
        case .play: "Games played by voice, on Apple's model"
        case .guide: "What is new, every idea, how things work"
        case .identity: "Your keys and your devices"
        case .credit: "What each thing costs"
        case .activity: "What you have used; send it"
        case .lab: "Try Apple's model, tools on and off"
        case .words: "Names the clean text should know"
        case .about: "Built, in test, not built"
        case .settings: "Language, saving, logs"
        case .more: "Every other part of the app"
        case .inbox: "Your memos, what came of them, and what waits for you"
        }
    }

    var tint: Color {
        switch self {
        case .record: DS.Palette.green
        case .library: Color(dsHex: 0x2F80ED)
        case .contacts: Color(dsHex: 0xE5577E)
        case .vaults: DS.Palette.indigo
        case .agents: Color(dsHex: 0xC94FD6)
        case .play: Color(dsHex: 0xF28C28)
        case .guide: Color(dsHex: 0x2BA3D9)
        case .identity: Color(dsHex: 0x8E5CF7)
        case .credit: Color(dsHex: 0xD4A12A)
        case .activity: Color(dsHex: 0xF08A4B)
        case .lab: Color(dsHex: 0x13A8C8)
        case .words: Color(dsHex: 0x2BB39A)
        case .about: Color(dsHex: 0x12C08A)
        case .settings: Color(dsHex: 0x8A9BB0)
        case .more: Color(dsHex: 0x8A9BB0)
        case .inbox: Color(dsHex: 0x2E9E8F)
        }
    }

    /// The section's drawing in the asset catalogue (drawn by tools/art).
    var art: String {
        switch self {
        case .more: "VDArt-settings"
        case .inbox: "VDArt-agents"   // no drawing of its own yet
        default: "VDArt-\(rawValue)"
        }
    }
}

/// A part of the app that the Advanced switch can hide (issue 061).
enum AppPart: CaseIterable, Sendable {
    /// Claude (developer): the Talk button, the contact and the note's menu item.
    case claude
    /// Inbox, Agents, the messages to and from Claude, and Claude's cards on iPad.
    case agents
    case play, credit, activity, lab, about, diagnostics
    /// The vault engine's steps and counters, and Tune this screen.
    case tools
}

/// The one rule for whether a part is shown: the "Show advanced features" switch, and whether the part is
/// in use. Every view asks this; hiding never deletes anything.
struct Features: Equatable, Sendable {
    static let key = "vd.advanced"

    var advanced: Bool
    var agentsVaultChosen = false
    /// A note has been sent, or is waiting to go, to Claude.
    var noteToClaude = false
    /// The local model's files are on the device, whole or in part, or on their way: Diagnostics looks after them.
    var localModel = false

    func shows(_ part: AppPart) -> Bool {
        if advanced { return true }
        switch part {
        case .agents: return agentsVaultChosen || noteToClaude
        case .diagnostics: return localModel
        case .claude, .play, .credit, .activity, .lab, .about, .tools: return false
        }
    }

    func showsTab(_ tab: RootTab) -> Bool {
        switch tab {
        case .inbox, .agents: shows(.agents)
        case .play: shows(.play)
        case .credit: shows(.credit)
        case .activity: shows(.activity)
        case .lab: shows(.lab)
        case .about: shows(.about)
        case .record, .library, .contacts, .vaults, .guide, .identity, .words, .settings, .more: true
        }
    }

    /// What a button that leads to a hidden part says instead.
    static func turnOn(to what: String) -> String {
        "Turn on Show advanced features in Settings to \(what)."
    }
}

extension Features {
    /// The facts as they are now. Looked at only while the switch is off.
    @MainActor
    static func current(advanced: Bool, store: NoteStore) -> Features {
        if advanced { return Features(advanced: true) }
        var downloading = false
        if case .downloading = LocalModelHub.shared.state { downloading = true }
        return Features(advanced: false,
                        agentsVaultChosen: !AgentsDesk.shared.vaultId.isEmpty,
                        noteToClaude: wentToClaude(store.notes),
                        localModel: downloading || LocalModelHub.shared.hasFiles)
    }

    @MainActor
    static func wentToClaude(_ notes: [Note]) -> Bool {
        notes.contains { note in
            (note.sends ?? []).contains { isToClaude($0.to) } || note.pendingSend.map { isToClaude($0.name) } == true
        }
    }

    /// The built-in contact, or a lane the person named "Claude" or "Claude (...)". Not a contact called Claudette.
    @MainActor
    static func isToClaude(_ name: String) -> Bool {
        name == RecipientStore.builtInName || name == "Claude" || name.hasPrefix("Claude (")
    }

    /// Decides the switch once, at the first launch of a version that has it: on for an install that was
    /// already in use (the welcome was dismissed, or there is a note, a saved contact or a vault folder), so an
    /// update takes nothing away; off for a new one. It must run before the welcome can appear. Files only: the
    /// Keychain outlives the app and can arrive from another device, so it does not say this install was used.
    @MainActor
    static func decideDefault(in defaults: UserDefaults = .standard, notes: URL = NoteStore.defaultRoot,
                              contacts: URL = RecipientStore.defaultFile, vaults: URL = VaultBook.localFolder,
                              key: String = Features.key, welcomedKey: String = WelcomeMemory.key) {
        guard defaults.object(forKey: key) == nil else { return }
        let inUse = defaults.bool(forKey: welcomedKey) || holdsEntries(notes) || holdsContacts(contacts) || holdsEntries(vaults)
        defaults.set(inUse, forKey: key)
    }

    /// Whether a folder holds anything. One that is there and cannot be listed counts as holding something:
    /// showing too much is the safer mistake.
    static func holdsEntries(_ folder: URL) -> Bool {
        let manager = FileManager.default
        var path = folder.path(percentEncoded: false)
        // With a trailing slash, a file where the folder should be would read as not there at all.
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard manager.fileExists(atPath: path) else { return false }
        guard let names = try? manager.contentsOfDirectory(atPath: path) else { return true }
        return names.contains { !$0.hasPrefix(".") }
    }

    /// Whether the contacts file holds anybody. One that cannot be read counts as holding somebody.
    static func holdsContacts(_ file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return false }
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode([Recipient].self, from: data) else { return true }
        return !saved.isEmpty
    }
}

extension EnvironmentValues {
    /// Set by `RootView` for every screen and sheet in it.
    @Entry var features = Features(advanced: true)
}
