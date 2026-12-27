import Foundation
import Observation

enum WeekError: LocalizedError, Equatable {
    case nothingToRead
    case unreadable
    case nothingHeld
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .nothingToRead: return "There is nothing in these notes for a model to read."
        case .unreadable: return "The answer could not be read."
        case .nothingHeld: return "Nothing the model answered held up against your notes, so the page is as it was."
        case .refused(let why): return why
        }
    }
}

/// Asks a model for what a week's page cannot work out itself, when the person presses for it, and only then.
/// The local model is left out, as for infographics.
@MainActor
@Observable
final class WeekMaker {
    static let shared = WeekMaker()

    private(set) var working: Set<String> = []
    private(set) var problems: [String: String] = [:]
    /// Apple's model. Replaced by tests.
    @ObservationIgnored var onDevice: @Sendable (String) async throws -> WeekDraft = { try await WeekModel.draft($0) }

    static let notPromised = "The online service would be needed now, and the screen had not said so. Nothing was sent. Press again to go on."

    /// `ids` are the week's notes as the screen listed them. `allowOnline` is true only after the page that
    /// says what is sent and its button: that yes is for these notes, this once, and no setting or consent
    /// record is read or changed by it.
    func make(key: String, ids: [String], session: DebriefSession, store: WeekStore, allowOnline: Bool,
              now: Date = Date(), calendar: Calendar = .current) async {
        guard !working.contains(key) else { return }
        working.insert(key)
        problems[key] = nil
        let done = session.keepGoing()
        defer {
            working.remove(key)
            done()
        }
        do {
            let choice = session.debriefChoice()
            let online = choice.tier != .apple
            if online, !allowOnline { throw WeekError.refused(Self.notPromised) }
            let rules = WordRules(terms: session.yourWords())
            var materials: [WeekMaterial] = []
            var lines: [String: [TranscriptLine]] = [:]
            var locales: [String: String] = [:]
            for id in ids {
                guard let note = session.store.note(id), !online || WeekRules.leftOut(note) == nil else { continue }
                let words = InfographicWords.lines(of: note, words: rules)
                guard let material = WeekMaterial.of(note, lines: words, calendar: calendar) else { continue }
                materials.append(material)
                lines[id] = words
                locales[id] = note.run.transcript?.localeId ?? note.run.localeId
            }
            guard !materials.isEmpty else { throw WeekError.nothingToRead }
            var made = MadeWeek(key: key, at: now, online: online)
            // The line at the top comes from the person's own notes only, so that nobody else's words choose it.
            let own = Set(materials.filter { !$0.fromOthers }.map(\.noteId))
            let check = WeekCheck(lines: lines, locales: locales)
            let answered: [(WeekRequest, WeekDraft)]
            let ownRequests: Int
            var requests: [WeekRequest] = []
            var why: String?
            let ask: (String) async throws -> WeekDraft
            if online {
                let send = sender(materials.map(\.noteId), session: session, askedAt: now)
                ask = send
                let plan = WeekPrompt.plan(materials, budget: WeekLimits.onlineBudget, wrap: WeekPrompt.online,
                                           fits: WeekLimits.fitsOnline)
                ownRequests = plan.own
                requests = plan.requests
                answered = try await answers(plan.requests, why: &why, ask: send)
            } else {
                let onDevice = onDevice
                ask = { try await onDevice($0) }
                let budget = WeekLimits.deviceBudget(contextSize: choice.contextSize ?? LocalModelFacts.contextSize)
                var plan = WeekPrompt.plan(materials, budget: budget, wrap: WeekModel.wrap)
                do {
                    answered = try await answers(plan.requests, why: &why, ask: ask)
                } catch ModelError.tooLong {
                    plan = WeekPrompt.plan(materials, budget: budget / 2, wrap: WeekModel.wrap)
                    answered = try await answers(plan.requests, why: &why, ask: ask)
                }
                ownRequests = plan.own
                requests = plan.requests
            }
            var items: [String: WeekItem] = [:]
            for material in materials {
                for item in material.items { items[item.id] = item }
            }
            for (request, draft) in answered {
                check.apply(draft, request: request, to: &made)
                made.joins += WeekCheck.joins(draft.same, request: request, items: items)
            }
            let lineAnswers = answered.prefix(ownRequests).map(\.1.line)
            // A line written from only some of the person's own words would pass for the week's.
            let allOwn = answered.count >= ownRequests
            var line = allOwn ? lineAnswers.first ?? "" : ""
            if allOwn, lineAnswers.count > 1 {
                // One more request, for one line over the parts. Without it the page has no line, not a part's.
                let parts = lineAnswers.filter { !$0.isEmpty }
                let prompt = online ? WeekPrompt.combine(parts) : WeekModel.wrap(WeekPrompt.combine(parts))
                do {
                    line = try await ask(prompt).line
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    line = ""
                    why = Self.words(for: error)
                }
            }
            made.headline = WeekCheck(lines: lines.filter { own.contains($0.key) },
                                      locales: locales.filter { own.contains($0.key) }).headline(line)
            guard !made.headline.isEmpty || !made.figures.isEmpty || !made.open.isEmpty || !made.joins.isEmpty
            else {
                if let why { throw WeekError.refused(why) }
                throw WeekError.nothingHeld
            }
            // Read means every request that had some of the note was answered.
            let unread = Set(requests.dropFirst(answered.count).flatMap { $0.notes.values })
            for material in materials where !unread.contains(material.noteId) {
                made.sources[material.noteId] = material.fingerprint
            }
            made.partial = why != nil
            made.unread = unread.isEmpty ? nil : unread.sorted()
            // A note deleted while the model was reading takes its words with it.
            for material in materials where session.store.note(material.noteId) == nil { _ = made.forget(material.noteId) }
            store.keep(made)
            if let why { problems[key] = "Only part of the week was read. " + why }
        } catch {
            problems[key] = Self.words(for: error)
        }
    }

    /// Why it stopped, in words for a week's page: a note's own page speaks of "the transcript".
    static func words(for error: Error) -> String {
        guard let online = error as? OnlineDebriefError else { return error.localizedDescription }
        switch online {
        case .notConsented: return "The online service is switched off."
        case .offline: return "No connection."
        case .noAnswer: return "No answer came back from the online service. It may still have been counted."
        case .allowanceUsed(let limit):
            return "This device has used its \(limit.map(String.init) ?? "monthly") online uses for this month. "
                + "They come back on \(OnlineAllowance.comesBack(after: Date()))."
        case .busy: return "The online service is busy today. Try again tomorrow."
        case .switchedOff: return "The online service is switched off for now."
        case .tooLong: return "This week is too long for the online service."
        case .failed(let why): return "The online service did not work: \(why)"
        }
    }

    /// The requests in turn. What was already answered, and counted, is kept when a later one fails.
    private func answers(_ requests: [WeekRequest], why: inout String?,
                         ask: (String) async throws -> WeekDraft) async throws -> [(WeekRequest, WeekDraft)] {
        var out: [(WeekRequest, WeekDraft)] = []
        for request in requests {
            do {
                out.append((request, try await ask(request.prompt)))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if out.isEmpty { throw error }
                why = Self.words(for: error)
                break
            }
        }
        return out
    }

    /// One online request, asked before each whether every note in the week's text may still go.
    private func sender(_ ids: [String], session: DebriefSession, askedAt: Date) -> (String) async throws -> WeekDraft {
        let store = session.store
        let defaults = session.consentDefaults
        let transport = session.onlineTransport
        let check: OnlineDebrief.Check = {
            for id in ids {
                guard let note = store.note(id) else { throw WeekError.refused("A note of this week is no longer on this device, so nothing more was sent.") }
                // Pressed for, note by note: held, for a person and transcript only still refuse.
                if WeekRules.leftOut(note) != nil || OnlineRule.refusal(note, askedAt: askedAt, consentSince: nil) != nil {
                    throw WeekError.refused("A note of this week may no longer be sent, so nothing more was sent.")
                }
            }
        }
        return { prompt in
            // Never made shorter on the way: that would lose which note each thing came from.
            let reply = try await OnlineDebrief.respondThisOnce(to: prompt, transport: transport, defaults: defaults, maySend: check)
            guard let draft = WeekPrompt.read(reply.text) else { throw WeekError.unreadable }
            return draft
        }
    }
}
