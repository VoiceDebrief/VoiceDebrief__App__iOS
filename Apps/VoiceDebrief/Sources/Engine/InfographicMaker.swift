import Foundation
import Observation

enum InfographicError: LocalizedError, Equatable {
    case unreadable
    case cutOff
    case notEnough
    case noModel(String)
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "The answer could not be read."
        case .cutOff: return "The answer was too long and was cut off."
        case .notEnough: return "There is not enough in this note for an infographic."
        case .noModel(let why), .refused(let why): return why
        }
    }
}

/// Makes a note's infographic when the person presses for it, and only then. It uses the model the
/// session would use for a debrief; the local model is left out, as it cannot be relied on for this.
@MainActor
@Observable
final class InfographicMaker {
    static let shared = InfographicMaker()

    private(set) var working: Set<String> = []
    private(set) var problems: [String: String] = [:]
    /// Apple's model. Replaced by tests.
    @ObservationIgnored var onDevice: @Sendable ([TranscriptLine], Int) async throws -> InfoDraft = { lines, contextSize in
        let names = await MainActor.run { WordPrompt.relevant(GlossaryStore.shared.terms, in: lines) }
        return try await InfographicModel.draft(lines: lines, contextSize: contextSize, names: names)
    }

    static let localModelLeftOut = "The local model cannot be relied on for the facts in an infographic, so it is not used."

    static let notPromised = "The online service would be needed now, and the screen had not said so. Nothing was sent. Press again to go on."

    /// `allowOnline` is what the screen said when the button was pressed: without it nothing is sent.
    func make(_ noteId: String, session: DebriefSession, allowOnline: Bool, now: Date = Date()) async {
        guard !working.contains(noteId), session.workingText(for: noteId) == nil,
              let note = session.store.note(noteId), !note.processing else { return }
        let terms = session.yourWords()
        let rules = WordRules(terms: terms)
        let lines = InfographicWords.lines(of: note, words: rules)
        guard !lines.isEmpty else { return }
        working.insert(noteId)
        problems[noteId] = nil
        let done = session.keepGoing()
        defer {
            working.remove(noteId)
            done()
        }
        do {
            let choice = session.debriefChoice()
            let draft: InfoDraft
            switch choice.tier {
            case .apple:
                draft = try await onDevice(lines, choice.contextSize ?? LocalModelFacts.contextSize)
            case .online:
                guard allowOnline else { throw InfographicError.refused(Self.notPromised) }
                draft = try await online(lines, noteId: noteId, session: session, askedAt: now,
                                         names: WordPrompt.relevant(terms, in: lines))
            case .local:
                throw InfographicError.noModel(Self.localModelLeftOut)
            case .none:
                throw InfographicError.noModel(choice.reason)
            }
            guard var made = InfographicCheck(lines: lines, localeId: note.run.transcript?.localeId ?? note.run.localeId)
                .make(draft, title: (session.store.note(noteId) ?? note).title(using: rules)) else { throw InfographicError.notEnough }
            made.online = choice.tier == .online
            session.store.setInfographic(noteId, made)
        } catch {
            problems[noteId] = error.localizedDescription
        }
    }

    /// One request for each part of a long note. The text is never made shorter first, as that would lose the
    /// lines and the exact numbers. Asked before every request whether the note may still go.
    private func online(_ lines: [TranscriptLine], noteId: String, session: DebriefSession, askedAt: Date,
                        names: [String]) async throws -> InfoDraft {
        let store = session.store
        let defaults = session.consentDefaults
        let transport = session.onlineTransport
        let check: OnlineDebrief.Check = {
            guard let note = store.note(noteId) else { throw InfographicError.refused("The note is no longer on this device.") }
            if let why = InfographicOffer.refusal(note, askedAt: askedAt, consentSince: OnlineDebriefConsent.since(defaults)) {
                throw InfographicError.refused(why)
            }
        }
        try check()
        var parts: [InfoDraft] = []
        var failure: (any Error)?
        for request in try Self.requests(lines, installId: OnlineDebriefConsent.installId(defaults), names: names) {
            do {
                let reply = try await OnlineDebrief.respond(to: request, transport: transport, defaults: defaults, maySend: check)
                let cut = (reply.outTokens ?? 0) >= OnlineDebriefFacts.maxAnswerTokens
                if var draft = InfographicPrompt.read(reply.text) {
                    draft.partial = draft.partial || cut
                    parts.append(draft)
                } else {
                    failure = cut ? InfographicError.cutOff : InfographicError.unreadable
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // What was already answered, and counted, is kept.
                failure = error
                break
            }
        }
        guard !parts.isEmpty else { throw failure ?? InfographicError.unreadable }
        var out = InfoDraft.merged(parts)
        if failure != nil { out.partial = true }
        return out
    }

    /// The prompts for a note, each within the service's limits.
    static func requests(_ lines: [TranscriptLine], installId: String, names: [String] = []) throws -> [String] {
        // Room is left for the instructions and the line numbers.
        let chunks = Chunker.chunks(lines, budget: Chunker.characterBudget(contextSize: OnlineDebriefFacts.contextSize) - 3000,
                                    byteBudget: OnlineDebriefFacts.partBytes - 6000)
        var out: [String] = []
        var first = 1
        func add(_ part: [TranscriptLine], first: Int) throws {
            let prompt = WordPrompt.adding(names, to: InfographicPrompt.online(part, first: first))
            if OnlineDebrief.fits(prompt, installId: installId) {
                out.append(prompt)
                return
            }
            guard part.count > 1 else { throw OnlineDebriefError.tooLong }
            let half = part.count / 2
            try add(Array(part[..<half]), first: first)
            try add(Array(part[half...]), first: first + half)
        }
        for chunk in chunks {
            try add(chunk, first: first)
            first += chunk.count
        }
        return out
    }
}
