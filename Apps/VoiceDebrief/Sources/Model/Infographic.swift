import CryptoKit
import Foundation

/// An infographic of one note: facts a model picked out as data, after the app's own check against the
/// transcript (`InfographicCheck`). The app draws it; no model draws anything.

enum InfoKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case numbers, plan, meeting, ideas

    var id: String { rawValue }
    var name: String {
        switch self {
        case .numbers: return "Numbers"
        case .plan: return "Plan"
        case .meeting: return "Meeting"
        case .ideas: return "Ideas"
        }
    }
}

struct InfoNumber: Codable, Equatable, Sendable {
    var value: String
    var label: String
    var atMs: Int? = nil
}

/// A part of a whole, both said in the note; the percentage is worked out by the app.
struct InfoRing: Codable, Equatable, Sendable {
    var percent: Int
    var part: String
    var whole: String
    var label: String
}

struct InfoStep: Codable, Equatable, Sendable {
    var when: String
    var what: String
    var who: String
    var atMs: Int? = nil
}

struct InfoPoint: Codable, Equatable, Sendable {
    var text: String
    var atMs: Int? = nil
}

struct InfoTask: Codable, Equatable, Sendable {
    var what: String
    var who: String
    var atMs: Int? = nil
}

struct InfoIdea: Codable, Equatable, Sendable {
    var text: String
    /// How many times the transcript holds these words, counted by the app.
    var times: Int
    var atMs: Int? = nil
}

struct Infographic: Codable, Equatable, Sendable {
    /// The kind the model said the note is.
    var kind: InfoKind = .meeting
    var headline = ""
    var numbers: [InfoNumber] = []
    var ring: InfoRing? = nil
    var facts: [InfoPoint] = []
    var steps: [InfoStep] = []
    var decisions: [InfoPoint] = []
    var questions: [InfoPoint] = []
    var tasks: [InfoTask] = []
    var centre = ""
    var ideas: [InfoIdea] = []
    /// The layout the person chose instead of the one the app would.
    var chosen: InfoKind? = nil
    /// `InfographicWords.fingerprint` of the words it was made from.
    var words = ""
    /// Written through the online service, not on the device.
    var online = false
    /// One of the invented notes the screenshots use.
    var sample = false
    /// Some of the note, or of an answer, could not be had.
    var partial = false

    /// Every time an item has.
    var times: [Int] {
        var out = numbers.compactMap(\.atMs) + facts.compactMap(\.atMs) + steps.compactMap(\.atMs)
        out += decisions.compactMap(\.atMs) + questions.compactMap(\.atMs)
        out += tasks.compactMap(\.atMs) + ideas.compactMap(\.atMs)
        return out
    }

    /// The most items of one sort that are drawn.
    static let most = 6

    init() {}

    /// Never throws: a field this build cannot read is left empty, so that an infographic saved by another
    /// build can never stop its note from opening.
    init(from decoder: any Decoder) {
        guard let box = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? box.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        kind = read(.kind, InfoKind.meeting)
        headline = read(.headline, "")
        numbers = read(.numbers, [InfoNumber]())
        ring = try? box.decodeIfPresent(InfoRing.self, forKey: .ring)
        facts = read(.facts, [InfoPoint]())
        steps = read(.steps, [InfoStep]())
        decisions = read(.decisions, [InfoPoint]())
        questions = read(.questions, [InfoPoint]())
        tasks = read(.tasks, [InfoTask]())
        centre = read(.centre, "")
        ideas = read(.ideas, [InfoIdea]())
        chosen = try? box.decodeIfPresent(InfoKind.self, forKey: .chosen)
        words = read(.words, "")
        online = read(.online, false)
        sample = read(.sample, false)
        partial = read(.partial, false)
    }

    /// Whether there is enough for this layout.
    func fits(_ layout: InfoKind) -> Bool {
        switch layout {
        case .numbers: return numbers.count >= 2 || ring != nil || (!numbers.isEmpty && !facts.isEmpty)
        case .plan: return steps.count >= 2
        case .meeting: return decisions.count + questions.count + tasks.count >= 2
        case .ideas: return ideas.count >= 2
        }
    }

    var layouts: [InfoKind] { InfoKind.allCases.filter { fits($0) } }

    /// The one drawn: the person's choice, else the model's kind, else one there is enough for.
    /// Nil when there is not enough in the note for any.
    var layout: InfoKind? {
        if let chosen, fits(chosen) { return chosen }
        if fits(kind) { return kind }
        return [InfoKind.meeting, .plan, .ideas, .numbers].first { fits($0) }
    }
}

enum InfographicWords {
    /// The transcript as the page shows it: hand fixes applied and hesitation marks left out.
    static func lines(of note: Note) -> [TranscriptLine] {
        let fixes = note.fixes ?? [:]
        return (note.run.transcript?.lines ?? []).map {
            TranscriptLine(startMs: $0.startMs, endMs: $0.endMs,
                           text: Corrections.apply(Note.withoutHesitations($0.text), fixes: fixes))
        }
    }

    /// Changes when the note is run again or a word is fixed.
    static func fingerprint(_ lines: [TranscriptLine]) -> String {
        let text = lines.map { "\($0.startMs) \($0.text)" }.joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// What the note's page offers about an infographic. Online refuses whatever `OnlineRule` refuses.
enum InfographicOffer: Equatable, Sendable {
    case hidden
    /// It can be made now; `online` when the transcript text would be sent.
    case make(online: Bool)
    /// Only the online service could, and the person has not agreed to it. `localModel` when the local model is here.
    case askOnline(localModel: Bool)
    case refused(String)
    case unavailable(String)

    static func of(_ note: Note, reach: DebriefReach, consentSince: Date?, now: Date = Date()) -> InfographicOffer {
        guard !note.processing, note.run.transcript?.isEmpty == false, note.hasEnoughWordsForDebrief else { return .hidden }
        switch reach {
        case .ready:
            return .make(online: false)
        case .online:
            if let why = refusal(note, askedAt: now, consentSince: consentSince) { return .refused(why) }
            return .make(online: true)
        case .notOnThisDevice, .localModel:
            if let why = refusal(note, askedAt: now, consentSince: nil) { return .refused(why) }
            return .askOnline(localModel: reach == .localModel)
        case .switchedOff:
            return .unavailable("An infographic needs Apple Intelligence, which is switched off in Settings.")
        case .downloading:
            return .unavailable("An infographic can be made when Apple's model has finished downloading.")
        case .unavailable:
            return .unavailable("Apple's model is not available right now, so no infographic can be made.")
        }
    }

    /// `OnlineRule`'s answer, in words about an infographic.
    static func refusal(_ note: Note, askedAt: Date, consentSince: Date?) -> String? {
        guard OnlineRule.refusal(note, askedAt: askedAt, consentSince: consentSince) != nil else { return nil }
        if let name = note.personName { return "No infographic is made online: this note is for \(name), so its words are not sent." }
        if note.transcriptOnly == true { return "No infographic is made online: you chose to keep only the transcript of this note." }
        return "No infographic is made online for this note."
    }
}

/// The words on the note's page about sending, from the service's facts.
enum InfographicWording {
    static let consentTitle = "Make this infographic online?"
    static let consentYes = "Send the transcript"
    /// Said in this alert only, before the sheet's own words.
    static var consentMessage: String {
        "This sends the text of this note's transcript, not the recording, to pick out the facts for its infographic. Saying yes also switches on online debriefs, as follows."
        + "\n\n" + OnlineDebriefConsent.sheetMessage
    }

    static var sends: String {
        "The text of this note's transcript, not the recording, goes to \(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName). It counts against this month's online debriefs, more than once for a long note."
    }

    static let checked = "A model picked these out. The app checked the numbers against the transcript, and names where it can tell them. It cannot check that they are used rightly, or that nothing was turned round: check what matters against the audio."
}
