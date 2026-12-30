import Foundation

/// The rules of a note's page that need no screen: the title, the transcript set in paragraphs, the card
/// for a note with words and no debrief, who wrote a debrief, and when a debrief is tried again.

/// An online debrief (or one asked for on the note) that did not arrive: why, in plain words, and what is
/// needed to try it again. Kept with the note, so closing the app does not forget it.
struct DebriefWait: Codable, Equatable, Sendable {
    var message: String
    /// It failed for want of a connection: the one failure that is tried again by itself.
    var offline: Bool
    /// Tries made by itself since the failure the person saw.
    var tries: Int = 0
    /// When the person pressed for this debrief on the note; nil when the pipeline asked for it.
    var askedAt: Date? = nil
    /// When it was last tried by itself.
    var lastTry: Date? = nil
}

enum DebriefRetry {
    static let automaticTries = 5
    /// The least time between two tries made by itself, so that a connection coming and going does not use
    /// them all up.
    static let gap: TimeInterval = 600

    /// Whether this note's debrief will be tried by itself at all. `consentSince` is when the person's
    /// current yes to the online debrief was given; nil when there is none. A note made before it is left
    /// alone, unless the person pressed for its debrief since. A note for a person is never tried.
    static func isEligible(_ note: Note, consentSince: Date?) -> Bool {
        guard let since = consentSince, let wait = note.debriefWait, wait.offline, wait.tries < automaticTries,
              !note.processing, note.onlineUnanswered != true, note.run.debrief == nil, note.transcriptOnly != true, !note.isForAPerson,
              note.hasEnoughWordsForDebrief else { return false }
        return (wait.askedAt ?? note.createdAt) >= since
    }

    /// Eligible, and long enough after the last try made by itself.
    static func isDue(_ note: Note, consentSince: Date?, now: Date = Date()) -> Bool {
        guard isEligible(note, consentSince: consentSince) else { return false }
        guard let last = note.debriefWait?.lastTry else { return true }
        return now.timeIntervalSince(last) >= gap
    }
}

/// Whether a note's words may go to the online debrief. Details (`OnlineWords`) says a note sent to a person is not
/// debriefed, and that an older note goes only when its button is pressed.
enum OnlineRule {
    /// Why not, in plain words; nil when they may. `askedAt` is when the person pressed for it on this note.
    /// Without a current yes `consentSince` is nil, and the request itself refuses.
    static func refusal(_ note: Note, askedAt: Date?, consentSince: Date?) -> String? {
        if note.pendingSend == nil, let held = note.heldFor { return "Not written online: the note was for \(held) and has not been sent." }
        if let name = note.personName { return "Not written online: the note is for \(name), who reads the transcript." }
        if note.transcriptOnly == true { return "Not written online: you chose to keep only the transcript of this note." }
        if askedAt == nil, let received = note.received {
            // What the sheet said holds for the person's own voice as for anyone's.
            if !received.onlineByItself {
                return "Not written online by itself: the share sheet did not say this voice note would go online."
            }
            if let since = consentSince, received.sharedAt < since {
                return "Not written by itself: this voice note was shared before you said yes to the online debrief."
            }
        }
        if let since = consentSince, (askedAt ?? note.createdAt) < since {
            return "Not written by itself: this note was made before the app recorded your yes to the online debrief."
        }
        return nil
    }

    /// The card's one line for a note that is for a person.
    static func forAPersonLine(_ note: Note) -> String? {
        if note.pendingSend == nil, note.heldFor == nil, let sent = note.sends?.last { return "Sent to \(sent.to), so no online debrief is written." }
        if let pending = note.pendingSend { return "Waiting to be sent to \(pending.name), so no online debrief is written." }
        if let held = note.heldFor { return "This note was for \(held) and has not been sent, so no online debrief is written." }
        return nil
    }
}

extension Note {
    /// The note has been sent to somebody, is waiting to be, or was recorded for them.
    var isForAPerson: Bool { pendingSend != nil || heldFor != nil || sends?.isEmpty == false }
    var personName: String? { pendingSend?.name ?? heldFor ?? sends?.last?.to }

    /// The transcript as read, a paragraph at a time: hesitation marks left out, fixes applied, and the
    /// style applied to the paragraph, not to each phrase. One result for each phrase.
    static func shownPieces(_ paragraph: [TranscriptLine], style: TextStyle, fixes: [String: String]) -> [String] {
        style.apply(pieces: paragraph.map { Corrections.apply(Note.withoutHesitations($0.text), fixes: fixes) })
    }

    /// Why the debrief shown is an earlier one, if it is.
    var earlierDebriefReason: String? {
        if let wait = debriefWait { return "It was not written again, so this is the earlier one. \(wait.message)" }
        guard let step = run.steps.last(where: { $0.name == "Debrief" }),
              step.note.hasPrefix(EarlierRun.keptDebrief) else { return nil }
        return step.note
    }
}

extension Note {
    var wordCount: Int { DebriefPrompt.wordCount(run.transcript?.lines ?? []) }
    var hasEnoughWordsForDebrief: Bool { wordCount >= DebriefPrompt.minimumWords }
}

/// What a note with words and no debrief offers.
enum DebriefOffer: Equatable, Sendable {
    /// Nothing to say: there is a debrief, or no words, or the note is not finished.
    case hidden
    case tooShort(words: Int)
    /// The person chose the transcript only for this note.
    case keptOnly
    /// The online debrief is what this device would use, and the note is for a person: it is not offered.
    case forAPerson(String)
    /// This device can write one. `triedAgain` is true when it will also be tried by itself.
    case write(online: Bool, failure: String?, triedAgain: Bool)
    /// No Apple Intelligence, and the online debrief is off: keep the transcript, or switch it on.
    case choose(failure: String?)
    /// Apple's model could write one, but not now.
    case unavailable(DebriefReach)
    /// The same, for somebody whose yes was to earlier words: online summaries have stopped for them, so the
    /// card says so and asks. Somebody who never answered is not offered it in this state.
    case lapsed(DebriefReach)

    /// `lapsedYes` is `OnlineDebriefConsent.needsAskingAgain`.
    static func make(_ note: Note, reach: DebriefReach, consentSince: Date?, lapsedYes: Bool = false) -> DebriefOffer {
        guard !note.processing, note.run.debrief == nil, note.run.transcript?.isEmpty == false else { return .hidden }
        guard note.hasEnoughWordsForDebrief else { return .tooShort(words: note.wordCount) }
        if reach == .online || reach == .notOnThisDevice, let line = OnlineRule.forAPersonLine(note) { return .forAPerson(line) }
        if note.transcriptOnly == true { return .keptOnly }
        let failure = failureText(note)
        if reach.canDebrief {
            return .write(online: reach == .online, failure: failure,
                          triedAgain: reach == .online && DebriefRetry.isEligible(note, consentSince: consentSince))
        }
        if reach == .notOnThisDevice { return .choose(failure: failure) }
        if lapsedYes, OnlineRule.forAPersonLine(note) == nil { return .lapsed(reach) }
        return .unavailable(reach)
    }

    /// Why the last try did not give a debrief. "No model on this device" is not a failure: the card's
    /// own words say that.
    static func failureText(_ note: Note) -> String? {
        if let wait = note.debriefWait { return wait.message }
        guard let step = note.run.steps.last(where: { $0.name == "Debrief" }),
              step.outcome == .failed || step.outcome == .degraded,
              !step.note.isEmpty, DebriefReach.recorded(step.note) == nil,
              !step.note.hasPrefix("Too short") else { return nil }
        return step.note
    }
}

/// Who wrote a debrief and where, from the tier the run recorded.
enum DebriefAuthor {
    static let warning = String(localized: "A model wrote this. Check what matters against the audio.")

    /// Nil for a note from before the tier was recorded: it claims nothing.
    static func line(modelTier: String?, device: String, shortened: Bool = false) -> String? {
        guard let tier = modelTier.flatMap(DebriefTier.init(rawValue:)) else { return nil }
        switch tier {
        case .apple: return String(localized: "Written on this \(device) by Apple's model.")
        case .online:
            let line = String(localized: "Written online by \(OnlineDebriefFacts.modelName). Only the transcript text was sent.")
            return shortened ? line + " " + String(localized: "The text was too long, so it was shortened first. Some detail may be missing.") : line
        case .local: return String(localized: "Written on this \(device) by the local model (\(LocalModelFacts.displayName)).")
        case .none: return nil
        }
    }
}

/// A note's short title.
enum NoteTitle {
    /// The longest title given to the person's own words.
    static let customLimit = 120

    /// The debrief's one sentence as a title: without an opening that only says somebody spoke, without
    /// its full stop, and cut at a word.
    static func fromSentence(_ sentence: String) -> String {
        var text = withoutOpener(sentence)
        if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
        return Note.cutAtWord(text)
    }

    /// What the person typed, on one line; nil when there is nothing.
    static func tidied(_ typed: String?) -> String? {
        let words = (typed ?? "").split(whereSeparator: { $0.isWhitespace })
        let line = words.joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(customLimit))
    }

    private static let openers: [(opening: String, mustBeFollowedBy: [String])] = {
        var out: [(opening: String, mustBeFollowedBy: [String])] = []
        for subject in ["the speaker", "the user", "the narrator", "this note"] {
            for verb in ["says that", "notes that", "explains that", "mentions that", "reports that", "states that"] {
                out.append(("\(subject) \(verb) ", []))
            }
            // Without "that" these leave a question, which stands alone only after a question word.
            out.append(("\(subject) wants to know ", ["how", "what", "why", "when", "where", "whether", "who", "which"]))
        }
        for subject in ["o orador", "o falante", "o utilizador", "o narrador", "esta nota"] {
            for verb in ["diz que", "explica que", "refere que", "menciona que", "indica que"] {
                out.append(("\(subject) \(verb) ", []))
            }
            out.append(("\(subject) quer saber ", ["como", "o", "quando", "onde", "porque", "quem", "qual"]))
        }
        return out
    }()

    /// Words that would have nobody to refer to once the opening is gone: the sentence is then kept whole.
    private static let needsItsSubject: Set<String> = ["he", "she", "they", "his", "her", "their", "them"]

    static func withoutOpener(_ sentence: String) -> String {
        for (opening, followers) in openers {
            guard let range = sentence.range(of: opening, options: [.caseInsensitive, .anchored]) else { continue }
            let rest = sentence[range.upperBound...]
            let words = rest.split(separator: " ")
            guard words.count >= 2, let first = words.first?.lowercased(),
                  !needsItsSubject.contains(first),
                  followers.isEmpty || followers.contains(first) else { return sentence }
            return rest.prefix(1).uppercased() + String(rest.dropFirst())
        }
        return sentence
    }
}

/// The transcript's phrases joined into paragraphs. Every phrase is kept, once, in order.
enum Paragraphs {
    /// A pause this long starts a new paragraph, once there is something to leave behind.
    static let longPauseMs = 2000
    /// A pause this long does so whatever the paragraph holds.
    static let veryLongPauseMs = 5000
    /// A sentence end starts a new paragraph from this many words.
    static let comfortableWords = 40
    /// Nothing grows past this, so that speech with no full stops is still set in pieces.
    static let mostWords = 90
    /// Fewer words than this are not left as a paragraph of their own by a pause.
    static let fewestWords = 8

    static func group(_ lines: [TranscriptLine]) -> [[TranscriptLine]] {
        var out: [[TranscriptLine]] = []
        var current: [TranscriptLine] = []
        var words = 0
        for line in lines {
            if let last = current.last, breaks(after: last, before: line, words: words) {
                out.append(current)
                current = []
                words = 0
            }
            current.append(line)
            words += line.text.split(whereSeparator: { $0.isWhitespace }).count
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    private static func breaks(after last: TranscriptLine, before next: TranscriptLine, words: Int) -> Bool {
        let pause = next.startMs - last.endMs
        let ended = endsSentence(last.text)
        if words >= mostWords || pause >= veryLongPauseMs { return true }
        if pause >= longPauseMs && (ended || words >= fewestWords) { return true }
        return ended && (words >= comfortableWords || (pause >= 800 && words >= 12))
    }

    static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: CharacterSet(charactersIn: " \"'”’)")).last else { return false }
        return ".?!…".contains(last)
    }
}

extension TextStyle {
    /// The style over several phrases read as one text, one result for each phrase: a capital and a full
    /// stop belong to the sentence, not to every phrase the speech model cut it into.
    func apply(pieces: [String]) -> [String] {
        let mark: Character = "\u{1}"
        let styled = apply(pieces.joined(separator: " \(mark) "))
        let out = styled.split(separator: mark, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return out.count == pieces.count ? out : pieces.map { apply($0) }
    }
}
