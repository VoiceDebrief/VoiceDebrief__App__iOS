import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels

@Generable(description: "One short email, ready to read")
struct GeneratedEmail {
    @Guide(description: "A subject of a few words")
    var subject: String
    @Guide(description: "The email from its greeting to its closing, with an empty line between paragraphs and no name after the closing")
    var body: String
}
#endif

/// Writes the email of a note's card when the person presses for it, and only then, with the model the session
/// would use for a debrief. The local model is left out, as for an infographic. It sends no email: the person
/// does, in Mail.
@MainActor
@Observable
final class EmailWriter {
    static let shared = EmailWriter()

    /// The cards being written, by `key`.
    private(set) var working: Set<String> = []
    private(set) var problems: [String: String] = [:]
    /// Apple's model: the rules, then the question. Replaced by tests.
    @ObservationIgnored var onDevice: @Sendable (String, String) async throws -> EmailWords = { rules, prompt in
        try await EmailWriter.ask(rules, prompt)
    }

    static func key(_ noteId: String, _ cardId: String) -> String { noteId + "/" + cardId }

    /// `allowOnline` is what the screen said when the button was pressed: without it nothing is sent.
    func write(_ noteId: String, _ ask: EmailAsk, session: DebriefSession, allowOnline: Bool, now: Date = Date()) async {
        guard let note = session.store.note(noteId), !note.processing else { return }
        let terms = session.yourWords()
        let lines = InfographicWords.lines(of: note, words: WordRules(terms: terms))
        guard !lines.isEmpty else { return }
        let names = WordPrompt.relevant(terms, in: lines)
        await run(noteId, ask, session: session, allowOnline: allowOnline, now: now, rules: EmailPrompt.rules,
                  prompt: { WordPrompt.adding(names, to: EmailPrompt.write(ask, lines: lines, budget: $0)) }) { card in
            card.words = InfographicWords.fingerprint(lines)
            card.language = nil
            card.before = nil
            card.beforeLanguage = nil
        }
    }

    /// Writes the email again in another way, from the email as the person has it now.
    func change(_ noteId: String, _ ask: EmailAsk, from email: EmailWords, _ how: EmailChange, session: DebriefSession,
                allowOnline: Bool, now: Date = Date()) async {
        guard !email.isEmpty else { return }
        await run(noteId, ask, session: session, allowOnline: allowOnline, now: now, rules: EmailPrompt.changeRules,
                  prompt: { _ in EmailPrompt.change(email, how) }) { card in
            card.before = email
            card.beforeLanguage = card.language
            if case .language(let code) = how { card.language = code }
        }
    }

    private func run(_ noteId: String, _ ask: EmailAsk, session: DebriefSession, allowOnline: Bool, now: Date, rules: String,
                     prompt: (Int) -> String, finish: (inout EmailCard) -> Void) async {
        let key = Self.key(noteId, ask.id)
        guard !working.contains(key), session.workingText(for: noteId) == nil else { return }
        working.insert(key)
        problems[key] = nil
        let done = session.keepGoing()
        defer {
            working.remove(key)
            done()
        }
        do {
            let choice = session.debriefChoice()
            let made: EmailWords
            switch choice.tier {
            case .apple:
                let budget = Chunker.characterBudget(contextSize: choice.contextSize ?? LocalModelFacts.contextSize) * 2 / 3
                made = try await onDevice(rules, prompt(budget))
            case .online:
                guard allowOnline else { throw InfographicError.refused(InfographicMaker.notPromised) }
                made = try await online(noteId, session: session, askedAt: now, rules: rules, prompt: prompt)
            case .local:
                throw InfographicError.noModel(String(localized: "The local model cannot be relied on to write an email, so it is not used."))
            case .none:
                throw InfographicError.noModel(choice.reason)
            }
            guard let email = EmailPrompt.tidied(made) else { throw InfographicError.unreadable }
            session.store.setEmailCard(noteId, ask) { card in
                finish(&card)
                card.take(email)
            }
        } catch is CancellationError {
            return
        } catch {
            problems[key] = error.localizedDescription
        }
    }

    /// One request, never more. Asked just before it goes whether the note may still go.
    private func online(_ noteId: String, session: DebriefSession, askedAt: Date, rules: String,
                        prompt: (Int) -> String) async throws -> EmailWords {
        let store = session.store
        let defaults = session.consentDefaults
        let check: OnlineDebrief.Check = {
            guard let note = store.note(noteId) else { throw InfographicError.refused("The note is no longer on this device.") }
            if let why = EmailOffer.refusal(note, askedAt: askedAt, consentSince: OnlineDebriefConsent.since(defaults)) {
                throw InfographicError.refused(why)
            }
        }
        try check()
        let installId = OnlineDebriefConsent.installId(defaults)
        func whole(_ budget: Int) -> String { rules + "\n" + EmailPrompt.answerShape + "\n\n" + prompt(budget) }
        var budget = 20_000
        var request = whole(budget)
        while !OnlineDebrief.fits(request, installId: installId), budget > 1500 {
            budget /= 2
            request = whole(budget)
        }
        guard OnlineDebrief.fits(request, installId: installId) else { throw OnlineDebriefError.tooLong }
        let reply = try await OnlineDebrief.respond(to: request, transport: session.onlineTransport, defaults: defaults, maySend: check)
        if (reply.outTokens ?? 0) >= OnlineDebriefFacts.maxAnswerTokens { throw InfographicError.cutOff }
        guard let email = EmailPrompt.read(reply.text) else { throw InfographicError.unreadable }
        return email
    }

    private nonisolated static func ask(_ rules: String, _ prompt: String) async throws -> EmailWords {
        #if canImport(FoundationModels)
        if case .unavailable(let why) = OnDeviceModel.status { throw ModelError.unavailable(why) }
        do {
            let made = try await LanguageModelSession(instructions: rules).respond(to: prompt, generating: GeneratedEmail.self).content
            return EmailWords(subject: made.subject, body: made.body)
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal:
                throw InfographicError.refused(String(localized: "Apple's model declined to write this email. You can write it yourself."))
            case .exceededContextWindowSize:
                throw ModelError.tooLong
            default:
                throw ModelError.failed(error.localizedDescription)
            }
        }
        #else
        throw ModelError.unavailable("This build has no Foundation Models SDK.")
        #endif
    }
}
