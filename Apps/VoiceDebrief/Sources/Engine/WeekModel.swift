import Foundation
#if canImport(FoundationModels)
import FoundationModels

@Generable(description: "One amount or count said in a note")
struct GeneratedWeekFigure {
    @Guide(description: "The number exactly as written, with its currency or percent sign")
    var value: String
    @Guide(description: "A few words saying what it is")
    var label: String
    @Guide(description: "The number of its note")
    var note: Int
}

@Generable(description: "One question left open")
struct GeneratedWeekOpen {
    @Guide(description: "The question in a few words used in the note")
    var text: String
    @Guide(description: "The number of its note")
    var note: Int
}

@Generable(description: "Two item tags that are the same thing said twice")
struct GeneratedWeekPair {
    var first: String
    var second: String
}

@Generable(description: "What matters in some voice notes of one week")
struct GeneratedWeek {
    @Guide(description: "One sentence of at most twelve words saying what mattered most, using only what is said")
    var line: String
    @Guide(description: "The amounts or counts that matter most. Empty when there are none", .maximumCount(3))
    var figures: [GeneratedWeekFigure]
    @Guide(description: "Questions the notes leave open. Empty when there are none", .maximumCount(3))
    var open: [GeneratedWeekOpen]
    @Guide(description: "Items that are the same task or decision said twice. Empty when none are", .maximumCount(4))
    var same: [GeneratedWeekPair]
}
#endif

enum WeekModel {
    /// Apple's model on one request's notes, in a session of its own.
    static func draft(_ prompt: String) async throws -> WeekDraft {
        #if canImport(FoundationModels)
        if case .unavailable(let why) = OnDeviceModel.status { throw ModelError.unavailable(why) }
        do {
            let session = LanguageModelSession(instructions: WeekPrompt.rules)
            let made = try await session.respond(to: prompt, generating: GeneratedWeek.self,
                                                 options: GenerationOptions(maximumResponseTokens: OnlineDebriefFacts.maxAnswerTokens)).content
            var draft = WeekDraft(line: made.line)
            draft.figures = made.figures.map { WeekDraft.Figure(value: $0.value, label: $0.label, note: $0.note) }
            draft.open = made.open.map { WeekDraft.Open(text: $0.text, note: $0.note) }
            draft.same = made.same.map { [$0.first, $0.second] }
            return draft
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: throw ModelError.declined
            case .exceededContextWindowSize: throw ModelError.tooLong
            default: throw ModelError.failed(error.localizedDescription)
            }
        }
        #else
        throw ModelError.unavailable("This build has no Foundation Models SDK.")
        #endif
    }

    /// The question that goes with the notes; the rules are the session's instructions.
    static func wrap(_ notes: String) -> String { WeekPrompt.question + "\n\n" + notes }
}
