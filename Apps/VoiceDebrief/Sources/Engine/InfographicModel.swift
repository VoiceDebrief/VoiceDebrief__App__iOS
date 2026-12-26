import Foundation
#if canImport(FoundationModels)
import FoundationModels

/// Apple's model asked one small thing at a time, each filled in by guided generation, each in a new session.
@Generable(description: "What a voice note mostly is, and a headline for it")
struct GeneratedInfoHeading {
    @Guide(description: "numbers: amounts and counts. plan: steps in time order. meeting: what was decided and who does what. ideas: ideas around one centre",
           .anyOf(["numbers", "plan", "meeting", "ideas"]))
    var kind: String
    @Guide(description: "One sentence of at most twelve words, using only what is said")
    var headline: String
}

@Generable(description: "One amount or count said in the note")
struct GeneratedInfoNumber {
    @Guide(description: "The number exactly as written, with its currency or percent sign")
    var value: String
    @Guide(description: "A few words saying what it is")
    var label: String
    @Guide(description: "The number of the line it is on")
    var line: Int
}

@Generable(description: "The amounts in a voice note")
struct GeneratedInfoNumbers {
    @Guide(description: "Amounts and counts said. Empty when there are none", .maximumCount(6))
    var numbers: [GeneratedInfoNumber]
    @Guide(description: "When one amount said is part of another amount said, the part. Otherwise empty")
    var ringPart: String
    @Guide(description: "The whole amount that the part belongs to. Otherwise empty")
    var ringWhole: String
    @Guide(description: "One or two words for the part. Otherwise empty")
    var ringLabel: String
    @Guide(description: "Other short facts about these amounts", .maximumCount(3))
    var facts: [GeneratedInfoPoint]
}

@Generable(description: "One short statement from the note")
struct GeneratedInfoPoint {
    @Guide(description: "The statement in a few words")
    var text: String
    @Guide(description: "The number of the line it is on")
    var line: Int
}

@Generable(description: "One step of a plan")
struct GeneratedInfoStep {
    @Guide(description: "The day, date or time as said. Empty when none was said")
    var when: String
    @Guide(description: "What happens, in a few words")
    var what: String
    @Guide(description: "Who does it, as said. Empty when nobody was named")
    var who: String
    @Guide(description: "The number of the line it is on")
    var line: Int
}

@Generable(description: "The steps of a plan in a voice note")
struct GeneratedInfoSteps {
    @Guide(description: "Steps in time order. Empty when the note has no plan", .maximumCount(6))
    var steps: [GeneratedInfoStep]
}

@Generable(description: "What was decided and what is still open")
struct GeneratedInfoDecisions {
    @Guide(description: "Things the speaker says were decided. Empty when nothing was", .maximumCount(4))
    var decisions: [GeneratedInfoPoint]
    @Guide(description: "Questions left open. Empty when there are none", .maximumCount(3))
    var questions: [GeneratedInfoPoint]
}

@Generable(description: "One task")
struct GeneratedInfoTask {
    @Guide(description: "What is to be done, in a few words")
    var what: String
    @Guide(description: "Who does it, as said. Empty when nobody was named")
    var who: String
    @Guide(description: "The number of the line it is on")
    var line: Int
}

@Generable(description: "The tasks in a voice note")
struct GeneratedInfoTasks {
    @Guide(description: "Things somebody is to do. Empty when there are none", .maximumCount(6))
    var tasks: [GeneratedInfoTask]
}

@Generable(description: "The ideas in a voice note and what they are all about")
struct GeneratedInfoIdeas {
    @Guide(description: "What the ideas are for, in two or three words. Empty when there are no ideas")
    var centre: String
    @Guide(description: "Ideas or suggestions, each in one to three words used in the note. Empty when there are none", .maximumCount(6))
    var ideas: [GeneratedInfoPoint]
}
#endif

enum InfographicModel {
    /// The facts from Apple's model, a long note in parts.
    static func draft(lines: [TranscriptLine], contextSize: Int, names: [String] = []) async throws -> InfoDraft {
        #if canImport(FoundationModels)
        if case .unavailable(let why) = OnDeviceModel.status { throw ModelError.unavailable(why) }
        // Less than a debrief's part: the shape to be filled in takes room too.
        let budget = Chunker.characterBudget(contextSize: contextSize) * 2 / 3
        var parts: [InfoDraft] = []
        var first = 1
        var lost = false
        for chunk in Chunker.chunks(lines, budget: budget) {
            do {
                parts += try await ask(chunk, first: first, names: names)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The parts that worked are kept, and the card says it covers only part.
                if parts.isEmpty { throw error }
                lost = true
                break
            }
            first += chunk.count
        }
        var out = InfoDraft.merged(parts)
        out.partial = lost
        return out
        #else
        throw ModelError.unavailable("This build has no Foundation Models SDK.")
        #endif
    }

    #if canImport(FoundationModels)
    /// One part; one too long for the model is asked for in two halves.
    private static func ask(_ lines: [TranscriptLine], first: Int, names: [String]) async throws -> [InfoDraft] {
        do {
            return [try await questions(lines, first: first, names: names)]
        } catch ModelError.tooLong where lines.count > 1 {
            let half = lines.count / 2
            let start = try await ask(Array(lines[..<half]), first: first, names: names)
            let end = try await ask(Array(lines[half...]), first: first + half, names: names)
            return start + end
        }
    }

    private static func questions(_ lines: [TranscriptLine], first: Int, names: [String]) async throws -> InfoDraft {
        let note = WordPrompt.adding(names, to: InfographicPrompt.note(lines, first: first))
        let heading = try await one(GeneratedInfoHeading.self, "Say what this note mostly is and give it a headline.", note)
        var draft = InfoDraft(kind: heading?.kind ?? "", headline: heading?.headline ?? "")
        if let made = try await one(GeneratedInfoNumbers.self, "List the amounts and counts in this note.", note) {
            draft.numbers = made.numbers.map { InfoDraft.Number(value: $0.value, label: $0.label, line: $0.line) }
            draft.ring = InfoDraft.Ring(part: made.ringPart, whole: made.ringWhole, label: made.ringLabel)
            draft.facts = made.facts.map { InfoDraft.Point(text: $0.text, line: $0.line) }
        }
        if let made = try await one(GeneratedInfoSteps.self, "List the steps of the plan in this note.", note) {
            draft.steps = made.steps.map { InfoDraft.Step(when: $0.when, what: $0.what, who: $0.who, line: $0.line) }
        }
        if let made = try await one(GeneratedInfoDecisions.self, "List what was decided and what is still open in this note.", note) {
            draft.decisions = made.decisions.map { InfoDraft.Point(text: $0.text, line: $0.line) }
            draft.questions = made.questions.map { InfoDraft.Point(text: $0.text, line: $0.line) }
        }
        if let made = try await one(GeneratedInfoTasks.self, "List the tasks in this note.", note) {
            draft.tasks = made.tasks.map { InfoDraft.Job(what: $0.what, who: $0.who, line: $0.line) }
        }
        if let made = try await one(GeneratedInfoIdeas.self, "List the ideas in this note.", note) {
            draft.centre = made.centre
            draft.ideas = made.ideas.map { InfoDraft.Point(text: $0.text, line: $0.line) }
        }
        return draft
    }

    /// One question. Nil when the model declines it, so the others are still asked.
    private static func one<Answer: Generable>(_ type: Answer.Type, _ question: String, _ note: String) async throws -> Answer? {
        try Task.checkCancellation()
        do {
            let session = LanguageModelSession(instructions: InfographicPrompt.rules)
            return try await session.respond(to: question + "\n\n" + note, generating: Answer.self).content
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal:
                return nil
            case .exceededContextWindowSize:
                throw ModelError.tooLong
            default:
                throw ModelError.failed(error.localizedDescription)
            }
        }
    }
    #endif
}
