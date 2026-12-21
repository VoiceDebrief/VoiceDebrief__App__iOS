import Foundation

/// The person's yes to the online debrief: transcript text goes to a model run by someone else to write the
/// debrief, only for notes without another way to debrief, only while this is on. Off until they switch it on,
/// and asked again whenever the receivers or the words change (`OnlineDebriefFacts.consentVersion`).
enum OnlineDebriefConsent {
    static let enabledKey = "vd.onlineDebrief.enabled"
    static let versionKey = "vd.onlineDebrief.consentVersion"
    static let installKey = "vd.onlineDebrief.installId"

    /// True only when switched on and the yes was given to this version of the wording.
    static func isCurrent(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey) && defaults.integer(forKey: versionKey) == OnlineDebriefFacts.consentVersion
    }

    static func accept(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: enabledKey)
        defaults.set(OnlineDebriefFacts.consentVersion, forKey: versionKey)
    }

    /// Switches it off. The install id stays, so switching off and on again does not reset the monthly allowance.
    static func withdraw(_ defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: enabledKey)
    }

    /// A random id made once on this install. It is not who the person is: it only lets the service count debriefs.
    static func installId(_ defaults: UserDefaults = .standard) -> String {
        if let id = defaults.string(forKey: installKey), !id.isEmpty { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: installKey)
        return id
    }

    /// One short line for the places that say "Nothing is sent": true of the recording always, of the transcript only when this is on.
    static func sentLine(device: String, defaults: UserDefaults = .standard) -> String {
        isCurrent(defaults)
            ? "Kept on this \(device). Only the transcript text is sent, to write the debrief online."
            : "Kept on this \(device). Nothing is sent."
    }

    /// The consent sheet's wording, from the build's facts.
    static var sheetTitle: String { "Write debriefs online?" }
    static var sheetMessage: String {
        "This device can make transcripts but cannot write debriefs on its own.\n\n"
        + "If you switch this on, the text of the transcript is sent to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName), through \(OnlineDebriefFacts.providerName), to write the debrief. Your recording never leaves this device.\n\n"
        + "The text is sent only for notes you debrief, and only while this is on. The service is set to use providers that do not keep or train on it, and does not store it. The debrief comes back and is kept with the note.\n\n"
        + "You can switch this off at any time in Settings."
    }
}
