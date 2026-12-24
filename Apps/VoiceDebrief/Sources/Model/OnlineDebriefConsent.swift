import Foundation

/// The person's yes to the online debrief: transcript text goes to a model run by someone else to write the
/// debrief, only for notes without another way to debrief, only while this is on. Off until they switch it on,
/// and asked again whenever the receivers or the words change (`OnlineDebriefFacts.consentVersion`).
enum OnlineDebriefConsent {
    static let enabledKey = "vd.onlineDebrief.enabled"
    static let versionKey = "vd.onlineDebrief.consentVersion"
    static let installKey = "vd.onlineDebrief.installId"
    static let sinceKey = "vd.onlineDebrief.consentSince"

    /// True only when switched on and the yes was given to this version of the wording.
    static func isCurrent(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey) && defaults.integer(forKey: versionKey) == OnlineDebriefFacts.consentVersion
    }

    /// Switched on, but the yes was to earlier wording: ask again. Nothing is sent until then.
    static func needsAskingAgain(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey) && !isCurrent(defaults)
    }

    static func accept(_ defaults: UserDefaults = .standard, now: Date = Date()) {
        if !isCurrent(defaults) || defaults.object(forKey: sinceKey) == nil { remember(now, in: defaults) }
        defaults.set(true, forKey: enabledKey)
        defaults.set(OnlineDebriefFacts.consentVersion, forKey: versionKey)
    }

    /// When the current yes was given: nothing made before it is sent by itself. Nil without a current yes.
    static func since(_ defaults: UserDefaults = .standard) -> Date? {
        guard isCurrent(defaults), defaults.object(forKey: sinceKey) != nil else { return nil }
        return Date(timeIntervalSince1970: defaults.double(forKey: sinceKey))
    }

    /// A yes given before its time was written down counts from now: earlier notes are left alone.
    static func stampIfMissing(_ defaults: UserDefaults = .standard, now: Date = Date()) {
        if isCurrent(defaults), defaults.object(forKey: sinceKey) == nil { remember(now, in: defaults) }
    }

    /// Whole seconds, rounded down, as a note's own time is stored.
    private static func remember(_ date: Date, in defaults: UserDefaults) {
        defaults.set(date.timeIntervalSince1970.rounded(.down), forKey: sinceKey)
    }

    /// Switches it off. The install id stays, so switching off and on again does not reset the monthly allowance.
    static func withdraw(_ defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: enabledKey)
        defaults.removeObject(forKey: sinceKey)
    }

    /// A random id made once on this install. It is not who the person is: it only lets the service count debriefs.
    static func installId(_ defaults: UserDefaults = .standard) -> String {
        if let id = defaults.string(forKey: installKey), !id.isEmpty { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: installKey)
        return id
    }

    /// One short line under a note that is for nobody else. The transcript is sent only when the online debrief is
    /// what writes this device's debriefs (`DebriefReach.current == .online`). It does not say "nothing is sent":
    /// a vault kept on a server takes an encrypted copy of a saved note.
    static func sentLine(device: String, sendsTranscript: Bool) -> String {
        sendsTranscript
            ? "Kept on this \(device) and not sent to a person. To write the debrief online, the transcript text, not the recording, is sent."
            : "Kept on this \(device). Not sent to a person."
    }

    /// The consent sheet's wording, from the build's facts. The receivers are named in the order the text travels.
    static var sheetTitle: String { "Write debriefs online?" }
    static var yesLabel: String { "Send transcripts for debriefs" }
    ///
    /// 23 December 2026: the words now say new notes are sent and older ones only on their button. The consent
    /// version was not raised for it: this only narrows what an earlier yes covered, and nothing new is sent.
    static var sheetMessage: String {
        "This device can make transcripts but cannot write debriefs on its own.\n\n"
        + "If you switch this on, the text of each new note's transcript is sent automatically, when the note has no debrief, to \(OnlineDebriefFacts.serviceName). It passes the text to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName) to write the debrief. An older note is sent only when you press its button. Your recording is not sent to write the debrief.\n\n"
        + "The service keeps no copy of the text and is set to use providers that do not keep or train on it. The debrief comes back and is kept with the note. A note you send to a person is not debriefed.\n\n"
        + "You can switch this off at any time in Settings."
    }

    /// The same question asked from a note that Apple's model cannot write, on a device that has Apple
    /// Intelligence. The yes is the same one, so these words say what it covers here: this note now, nothing
    /// by itself while Apple's model is available, and new notes if it stops being. The consent version is not
    /// raised: an earlier yes sends nothing more because of these words.
    static var appleCannotSheetMessage: String {
        "Apple's model did not write a debrief for this note.\n\n"
        + "If you agree, the text of this note's transcript is sent now to \(OnlineDebriefFacts.serviceName). It passes the text to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName) to write the debrief. Your recording is not sent to write it.\n\n"
        + "This also switches online debriefs on. While Apple's model is available here, nothing is sent by itself: a note it cannot write has a button. If Apple's model stops being available on this device, the text of each new note's transcript is sent automatically, when the note has no debrief.\n\n"
        + "The service keeps no copy of the text and is set to use providers that do not keep or train on it. A note you send to a person is not debriefed.\n\n"
        + "You can switch this off at any time in Settings."
    }
}
