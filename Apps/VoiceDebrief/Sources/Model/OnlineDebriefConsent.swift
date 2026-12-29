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

    /// Whether the page that asks is to be shown as the app opens: only on a device that cannot have Apple
    /// Intelligence, and only where the yes was to earlier wording. Where there is no answer yet, a note asks.
    static func needsPage(reach: DebriefReach, _ defaults: UserDefaults = .standard) -> Bool {
        reach == .notOnThisDevice && needsAskingAgain(defaults)
    }

    /// "Not now": written down as the answer, so nothing asks again by itself. A yes already given stands.
    static func decline(_ defaults: UserDefaults = .standard) {
        if !isCurrent(defaults) { withdraw(defaults) }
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
            ? String(localized: "Kept on this \(device) and not sent to a person. To write the debrief online, the transcript text, not the recording, is sent.")
            : String(localized: "Kept on this \(device). Not sent to a person.")
    }
}

/// The question asked before any words go online, and what is under Details: the one source of the words, so
/// that what is agreed to is the same on a note, in Settings, on the page at launch and by an infographic. The
/// receivers are named from `OnlineDebriefFacts`.
struct OnlineAsk: Equatable, Sendable {
    /// Where it is asked, which changes only what is true there: what is sent by this yes itself.
    enum About: CaseIterable, Sendable { case note, general, infographic }

    struct Group: Equatable, Identifiable, Sendable {
        let heading: String
        let lines: [String]
        var id: String { heading }
    }

    let title: String
    let lead: String
    let points: [String]
    let details: [Group]
    let yes: String

    static let detailsLabel = "Details"
    static let notNow = "Not now"
    /// Said on the page at launch, to somebody whose yes was to earlier words.
    static func whyAgain(limit: Int) -> String {
        "The words changed: they now say that shared voice notes are sent too, and the \(limit) uses a month."
    }

    /// `device` is "iPhone", "iPad" or "device".
    static func words(_ about: About, device: String, limit: Int) -> OnlineAsk {
        let cannot = "This \(device) cannot write one itself."
        let recording = "The recording is not sent for this."
        let receivers = "They go to our service, then through \(OnlineDebriefFacts.providerName) to \(OnlineDebriefFacts.modelMaker)'s Claude."
        let byThemselves = "notes, and voice notes you share into the app, are sent by themselves until you switch this off in Settings."
        let uses = "\(limit) uses a month on this \(device). A long note takes more than one."
        let title: String
        let lead: String
        let first: String
        let third: String
        let now: String
        let yes: String
        var retried = "it is tried again by itself"
        switch about {
        case .note:
            title = "Send the words for a summary?"
            lead = cannot
            first = "The words of this note go online as text. \(recording)"
            third = "After this, new \(byThemselves)"
            now = "This note is sent now. After that,"
            yes = "Yes, get a summary"
        case .general:
            title = "Send the words for a summary?"
            lead = cannot
            first = "The words of your notes go online as text. \(recording)"
            third = "New \(byThemselves)"
            now = "No note you already have is sent by this yes. After it,"
            yes = "Yes, get summaries"
        case .infographic:
            title = "Make this infographic online?"
            lead = "The words of this note, not the recording, are sent now to pick out the facts for its infographic. The picture is drawn on this \(device). Saying yes also agrees to summaries, as follows."
            first = "The words of your notes go online as text. \(recording)"
            third = "New \(byThemselves)"
            now = "This note's words are sent now, for its infographic. After that,"
            yes = "Yes, make it, and get summaries"
            // An infographic is not tried again, only a summary is.
            retried = "a summary is tried again by itself"
        }
        let details: [Group] = [
            Group(heading: "What is sent", lines: [
                "The words as text, with the time of each line.",
                "Any of Your words that are said in the note, so they are spelled right.",
                "A random number made by the app, to count your uses. It goes to our service only.",
            ]),
            Group(heading: "Who receives it", lines: [
                "Our service is \(OnlineDebriefFacts.serviceName). It passes the text to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName) to write the summary. \(OnlineDebriefFacts.providerName) may run the model on another company's servers, such as Amazon's.",
            ]),
            Group(heading: "What is kept", lines: [
                "The service keeps no copy of the text and is set to use providers that do not keep or train on it.",
                "It keeps a count of your uses against that number, and a log of times and sizes.",
                "The summary comes back and is kept with the note.",
            ]),
            Group(heading: "When it is sent", lines: [
                "\(now) each new note with no summary is sent by itself. An older note is sent only when you ask: with its button, or in Your week.",
                "A voice note someone else sent you holds their words. If you share it into the app, it is sent the same way.",
                "Not sent: a note you record for a person, or one you keep as transcript only. A note under \(DebriefPrompt.minimumWords) words goes only in Your week, if you ask for it.",
                "With no connection, \(retried), up to five times.",
            ]),
            Group(heading: "Uses and switching off", lines: [
                "Infographics and Your week, if you ask for them, use the same \(limit). They come back on the 1st of each month.",
                "To stop, switch off Write debriefs online in Settings.",
            ]),
        ]
        return OnlineAsk(title: title, lead: lead, points: [first, receivers, third, uses], details: details, yes: yes)
    }
}
