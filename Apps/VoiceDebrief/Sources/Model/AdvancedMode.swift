import Foundation

/// The "Show advanced parts" switch. Off, the app is the voice-note app: Home, Library, Contacts, Guide and
/// Settings. On, every part is there as before. Nothing is deleted or stopped by the switch: it decides what the
/// screens show. Vault sync, saving to a vault, the keys and the lane work the same either way.
///
/// Three choices that are easy to change are made here and nowhere else:
/// - which parts are advanced: `hiddenParts`;
/// - what a fresh install starts with: `startsOn(existingUser:)`;
/// - whether the Claude (developer) lane is shown: it follows the switch (`RecipientStore.builtIn`).
enum AdvancedMode {
    static let key = "vd.advanced"

    /// The parts the switch hides. Settings keeps a link to Your words, Contacts and Guide stay.
    static let hiddenParts: Set<RootTab> = [.vaults, .agents, .play, .inbox, .identity, .credit, .activity, .lab, .about, .words]

    /// Unset reads as on, so a device that has not been seeded (an update in flight, a test) shows everything.
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func hides(_ part: RootTab, advanced: Bool) -> Bool {
        !advanced && hiddenParts.contains(part)
    }

    /// What a first launch of this version starts with. Anyone who already has notes, people, vaults or a language
    /// chosen keeps every part; a fresh install starts with the smaller app.
    static func startsOn(existingUser: Bool) -> Bool { existingUser }

    /// Writes the starting value once. Never changes a choice that has been made.
    static func seedIfNeeded(existingUser: Bool, defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: key) == nil else { return }
        defaults.set(startsOn(existingUser: existingUser), forKey: key)
    }

    /// Words for a part that is hidden, for the alert that offers the switch.
    static func hiddenMessage(for part: RootTab) -> String {
        "\(part.title) is one of the advanced parts. Show them to open it. Nothing is lost: you can hide them again in Settings."
    }
}
