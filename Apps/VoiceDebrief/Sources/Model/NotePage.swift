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
}

enum DebriefRetry {
    static let automaticTries = 5

    /// Whether this note's debrief may be tried again by itself. `consentSince` is when the person's current
    /// yes to the online debrief was given; nil when there is none. A note made before it is left alone,
    /// unless the person pressed for its debrief since.
    static func isDue(_ note: Note, consentSince: Date?) -> Bool {
        guard let since = consentSince, let wait = note.debriefWait, wait.offline, wait.tries < automaticTries,
              !note.processing, note.run.debrief == nil, note.transcriptOnly != true,
              note.hasEnoughWordsForDebrief else { return false }
        // A note made for someone, or already sent to them, is not debriefed unless the person asked.
        if wait.askedAt == nil, note.pendingSend != nil || note.sends?.isEmpty == false { return false }
        return (wait.askedAt ?? note.createdAt) >= since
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
    /// This device can write one. `triedAgain` is true when it will also be tried by itself.
    case write(online: Bool, failure: String?, triedAgain: Bool)
    /// No Apple Intelligence, and the online debrief is off: keep the transcript, or switch it on.
    case choose(failure: String?)
    /// Apple's model could write one, but not now.
    case unavailable(DebriefReach)

    static func make(_ note: Note, reach: DebriefReach, consentSince: Date?) -> DebriefOffer {
        guard !note.processing, note.run.debrief == nil, note.run.transcript?.isEmpty == false else { return .hidden }
        guard note.hasEnoughWordsForDebrief else { return .tooShort(words: note.wordCount) }
        if note.transcriptOnly == true { return .keptOnly }
        let failure = failureText(note)
        if reach.canDebrief {
            return .write(online: reach == .online, failure: failure,
                          triedAgain: reach == .online && DebriefRetry.isDue(note, consentSince: consentSince))
        }
        if reach == .notOnThisDevice { return .choose(failure: failure) }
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
    static let warning = "A model wrote this. Check what matters against the audio."

    /// Nil for a note from before the tier was recorded: it claims nothing.
    static func line(modelTier: String?, device: String) -> String? {
        guard let tier = modelTier.flatMap(DebriefTier.init(rawValue:)) else { return nil }
        switch tier {
        case .apple: return "Written on this \(device) by Apple's model."
        case .online: return "Written online by \(OnlineDebriefFacts.modelName). Only the transcript text was sent."
        case .local: return "Written on this \(device) by the local model (\(LocalModelFacts.displayName))."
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
