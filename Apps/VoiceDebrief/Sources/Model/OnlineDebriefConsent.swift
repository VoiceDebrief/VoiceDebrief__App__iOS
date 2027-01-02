import Foundation

/// The person's yes to the online debrief: transcript text goes to a model run by someone else to write the
/// debrief, only for notes without another way to debrief, only while this is on. Off until they press Get a
/// summary or Make an infographic, or switch it on in Settings. `OnlineWords.line` stands beside each of the
/// three, so the press is the yes and no question follows (the owner, 30 December 2026). The yes lapses when the
/// receivers change (`OnlineDebriefFacts.consentVersion`): the next press is then a new one.
enum OnlineDebriefConsent {
    static let enabledKey = "vd.onlineDebrief.enabled"
    static let versionKey = "vd.onlineDebrief.consentVersion"
    static let installKey = "vd.onlineDebrief.installId"
    static let sinceKey = "vd.onlineDebrief.consentSince"

    /// True only when switched on and the yes was given to this version of the wording.
    static func isCurrent(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey) && defaults.integer(forKey: versionKey) == OnlineDebriefFacts.consentVersion
    }

    /// Switched on, but the yes was to earlier wording: nothing is sent until the next press.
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
            ? String(localized: "Kept on this \(device) and not sent to a person. To write the debrief online, the transcript text, not the recording, is sent.")
            : String(localized: "Kept on this \(device). Not sent to a person.")
    }
}

/// What is said where words can go online: one line beside the button or switch that starts it, and the rest
/// under Details. The one source of the words, so that a note, an infographic and Settings say the same. The
/// receivers are named from `OnlineDebriefFacts`.
enum OnlineWords {
    /// Where it is said, which changes only what is true there: what the press itself sends.
    enum About: CaseIterable, Sendable { case note, general, infographic, email }

    struct Group: Equatable, Identifiable, Sendable {
        let heading: String
        let lines: [String]
        var id: String { heading }
    }

    static let detailsLabel = String(localized: "Details")
    static let detailsTitle = String(localized: "What goes online")

    static func line(_ about: About) -> String {
        let maker = OnlineDebriefFacts.modelMaker
        switch about {
        case .note:
            return String(localized: "The words, not the recording, go online to \(maker)'s Claude. New notes go too, until you switch it off in Settings.")
        case .infographic, .email:
            return String(localized: "The words, not the recording, go online to \(maker)'s Claude. New notes go too, for summaries, until you switch it off in Settings.")
        case .general:
            return String(localized: "When this is on, the words of new notes and shared voice notes, not the recordings, go online to \(maker)'s Claude.")
        }
    }

    /// `device` is "iPhone", "iPad" or "device".
    static func details(_ about: About, device: String, limit: Int) -> [Group] {
        let provider = OnlineDebriefFacts.providerName
        let maker = OnlineDebriefFacts.modelMaker
        let model = OnlineDebriefFacts.modelName
        let shortest = DebriefPrompt.minimumWords
        let now: String
        switch about {
        case .note: now = String(localized: "The button sends this note now. After that, each new note with no summary is sent by itself.")
        case .general: now = String(localized: "Switching it on sends no note you already have. After that, each new note with no summary is sent by itself.")
        case .infographic: now = String(localized: "The button sends this note's words now, for its infographic. After that, each new note with no summary is sent by itself.")
        case .email: now = String(localized: "The button sends this note's words now, to write the email. Changing the email sends the email's text. After that, each new note with no summary is sent by itself.")
        }
        return [
            Group(heading: String(localized: "What is sent"), lines: [
                String(localized: "The words as text, with the time of each line. The recording is not sent for this."),
                String(localized: "Any of Your words that are said in the note, so they are spelled right."),
                String(localized: "A random number made by the app, to count your uses. It goes to our service only."),
            ]),
            Group(heading: String(localized: "Who receives it"), lines: [
                String(localized: "Our own service, which passes the text to \(maker)'s \(model) through \(provider) to write the summary. \(provider) may run the model on another company's servers, such as Amazon's."),
            ]),
            Group(heading: String(localized: "What is kept"), lines: [
                String(localized: "The service keeps no copy of the text and is set to use providers that do not keep or train on it."),
                String(localized: "It keeps a count of your uses against that number, and a log of times and sizes."),
                String(localized: "The summary comes back and is kept with the note."),
            ]),
            Group(heading: String(localized: "When it is sent"), lines: [
                now,
                String(localized: "An older note is sent only when you ask: with its button, or in Your week."),
                String(localized: "A voice note someone else sent you holds their words. If you share it into the app, it is sent the same way."),
                String(localized: "Not sent: a note you record for a person, or one you keep as transcript only. A note under \(shortest) words goes only if you ask: in Your week, or to write an email."),
                String(localized: "With no connection, a summary is tried again by itself, up to five times."),
            ]),
            Group(heading: String(localized: "Uses and switching off"), lines: [
                String(localized: "\(limit) uses a month on this \(device). A long note takes more than one. Infographics, emails and Your week, if you ask for them, count too. They come back on the 1st of each month."),
                String(localized: "To stop, switch off Write debriefs online in Settings."),
            ]),
        ]
    }
}
