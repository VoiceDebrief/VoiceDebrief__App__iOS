import Foundation
import Testing
@testable import VoiceDebrief

/// Counts what would be sent online, and fails as a phone with no connection does, so no answer is invented.
private final class Unreachable: OnlineTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []
    var sent: [Data] { lock.withLock { bodies } }

    func post(_ body: Data) async throws -> (status: Int, data: Data) {
        lock.withLock { bodies.append(body) }
        throw URLError(.notConnectedToInternet)
    }
}

/// A device with Apple Intelligence: its own library and switches, and Apple's model as the choice.
@MainActor
private struct AppleDesk {
    let store: NoteStore
    let session: DebriefSession
    let service = Unreachable()
    let defaults: UserDefaults

    init(agreed: Bool) {
        store = NoteStore(root: NoteStoreTests.temporaryRoot())
        session = DebriefSession(store: store)
        let name = "vd.test.applecannot.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        if agreed { OnlineDebriefConsent.accept(defaults, now: Date(timeIntervalSinceNow: -3600)) }
        session.onlineTransport = service
        session.consentDefaults = defaults
        session.isOnline = { true }
        session.debriefChoice = { DebriefTierChoice(tier: .apple, contextSize: 4096, reason: "test") }
    }

    /// An invented note with its words, whose debrief Apple's model refused.
    func refused() throws -> String {
        let made = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        var run = made.run
        let lines = (0..<30).map { TranscriptLine(startMs: $0 * 500, endMs: $0 * 500 + 400, text: "word\($0)") }
        run.transcript = Transcript(localeId: "en-GB", lines: lines)
        run.steps = [StepRecord(name: "Debrief", outcome: .degraded, seconds: 1, note: ModelError.cannotWrite[0])]
        store.update(made.id, run: run, processing: false)
        return made.id
    }

    func finished() async throws {
        for _ in 0..<500 {
            if !session.isProcessing && session.waiting.isEmpty { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the pipeline did not finish")
    }
}

@Suite("A note Apple's model cannot write")
@MainActor
struct AppleCannotTests {
    private static func note(_ said: String) -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        let text = (1...30).map { "w\($0)" }.joined(separator: " ")
        run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: text)])
        run.steps = [StepRecord(name: "Debrief", outcome: .degraded, seconds: 0, note: said)]
        return Note(id: "n", createdAt: Date(timeIntervalSince1970: 1000), run: run, audioName: nil, processing: false)
    }

    @Test func bothFailuresOfferTheOnlineDebriefAndOthersDoNot() {
        #expect(ModelError.cannotWrite.count == 2)
        for said in ModelError.cannotWrite {
            #expect(DebriefOffer.make(Self.note(said), reach: .ready, consentSince: nil) == .appleCannot(failure: said))
        }
        let tooLong = Self.note("This was too long for Apple's on-device model in one request.")
        #expect(DebriefOffer.make(tooLong, reach: .ready, consentSince: nil)
                == .write(online: false, failure: "This was too long for Apple's on-device model in one request.", triedAgain: false))
    }

    @Test func aNoteForAPersonIsNeverOfferedIt() throws {
        var note = Self.note(ModelError.cannotWrite[0])
        note.heldFor = "Maria"
        #expect(DebriefOffer.make(note, reach: .ready, consentSince: nil)
                == .write(online: false, failure: ModelError.cannotWrite[0], triedAgain: false))
        let desk = AppleDesk(agreed: true)
        let id = try desk.refused()
        desk.store.setHeldFor(id, "Maria")
        #expect(!desk.session.writeDebrief(id, online: true))
        #expect(desk.service.sent.isEmpty)
    }

    @Test func withoutAYesTheButtonSendsNothing() async throws {
        let desk = AppleDesk(agreed: false)
        let id = try desk.refused()
        #expect(!desk.session.writeDebrief(id, online: true))
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
    }

    @Test func nothingGoesByItselfAndAPressSendsOnce() async throws {
        let desk = AppleDesk(agreed: true)
        let id = try desk.refused()
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)

        #expect(desk.session.writeDebrief(id, online: true))
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        // It failed for want of a connection. With Apple's model here it is not tried again by itself,
        // and the card still offers the button.
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        let note = try #require(desk.store.note(id))
        #expect(DebriefOffer.make(note, reach: .ready, consentSince: OnlineDebriefConsent.since(desk.defaults))
                == .appleCannot(failure: OnlineDebriefError.offline.localizedDescription))
    }

    @Test func theQuestionSaysWhatTheYesCovers() {
        let words = OnlineDebriefConsent.appleCannotSheetMessage
        #expect(words.contains(OnlineDebriefFacts.serviceName))
        #expect(words.contains(OnlineDebriefFacts.providerName))
        #expect(words.contains("switches online debriefs on"))
        #expect(!words.contains("cannot write debriefs on its own"))
    }
}
