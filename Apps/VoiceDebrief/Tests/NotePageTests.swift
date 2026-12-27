import Foundation
import Testing
@testable import VoiceDebrief

/// A stand-in for the online service: counts what is sent, and answers, refuses or has no connection.
private final class StubService: OnlineTransport, @unchecked Sendable {
    /// A real answer from the deployed service, recorded on 21 December 2026 from an invented note about leaflets.
    static let recorded = ###"{"text":"## Key points\n- The printer can produce 2,000 leaflets for £180 if the file is sent by Wednesday.\n- Sam still has to fix the map on the back of the leaflet.\n\n## Actions\n- [me] Email the printer tomorrow morning to confirm the price\n- [Sam] Fix the map on the back of the leaflet\n\n## In one sentence\nThe printer can produce 2,000 leaflets for £180 if the file arrives by Wednesday, pending a corrected map and price confirmation.","model":"anthropic/claude-haiku-5.5","provider":"Amazon Bedrock","inTokens":874,"outTokens":165,"used":1,"of":30}"###

    enum Answer { case debrief, offline, busy, lost }
    private let lock = NSLock()
    private var bodies: [Data] = []
    private var answer: Answer

    init(_ answer: Answer = .debrief) { self.answer = answer }

    /// Run once a request has arrived, before it is answered: what happens while it is in flight.
    var afterPost: (@Sendable () async -> Void)?

    var sent: [Data] { lock.lock(); defer { lock.unlock() }; return bodies }
    func now(_ answer: Answer) { lock.lock(); self.answer = answer; lock.unlock() }

    func post(_ body: Data) async throws -> (status: Int, data: Data) {
        lock.lock()
        bodies.append(body)
        let answer = self.answer
        lock.unlock()
        await afterPost?()
        switch answer {
        case .debrief: return (200, Data(Self.recorded.utf8))
        case .offline: throw URLError(.notConnectedToInternet)
        case .lost: throw URLError(.networkConnectionLost)
        case .busy: return (429, Data(#"{"reason":"busy"}"#.utf8))
        }
    }
}

/// A library on disk, a session that writes debriefs online through the stub, and its own stored switches.
@MainActor
private struct Desk {
    let root: URL
    let store: NoteStore
    let session: DebriefSession
    let service: StubService
    let defaults: UserDefaults

    init(_ answer: StubService.Answer = .debrief, consented: Date? = Date(timeIntervalSinceNow: -3600)) {
        root = NoteStoreTests.temporaryRoot()
        store = NoteStore(root: root)
        session = DebriefSession(store: store)
        service = StubService(answer)
        let name = "vd.test.notepage.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        if let consented { OnlineDebriefConsent.accept(defaults, now: consented) }
        session.onlineTransport = service
        session.consentDefaults = defaults
        session.isOnline = { true }
        session.debriefChoice = {
            DebriefTierChoice(tier: .online, contextSize: OnlineDebriefFacts.contextSize, reason: "test")
        }
    }

    /// An invented note that has its words and no debrief.
    func note(words: Int = 30, made date: Date = Date()) throws -> String {
        let made = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB", now: date))
        var run = made.run
        let lines = (0..<words).map { TranscriptLine(startMs: $0 * 500, endMs: $0 * 500 + 400, text: $0 == 0 ? "leaflets" : "word\($0)") }
        run.transcript = Transcript(localeId: "en-GB", lines: lines)
        run.steps = [StepRecord(name: "Transcript", outcome: .done, seconds: 1, note: "\(words) lines")]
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

@Suite("A debrief from the words a note has")
@MainActor
struct DebriefFromTranscriptTests {
    @Test func theFirstNoteThatNeedsItAsksAndAYesThereWritesIt() async throws {
        let desk = Desk(consented: nil)
        // Made before the yes, as the note that asks always is.
        let id = try desk.note(made: Date(timeIntervalSinceNow: -600))
        // Another older note: the yes on the first one is not a yes for this.
        let older = try desk.note(made: Date(timeIntervalSinceNow: -900))
        let note = try #require(desk.store.note(id))
        #expect(DebriefOffer.make(note, reach: .notOnThisDevice, consentSince: nil) == .choose(failure: nil))
        #expect(desk.service.sent.isEmpty)

        // What the note's yes does.
        OnlineDebriefConsent.accept(desk.defaults)
        #expect(desk.session.writeDebrief(id))
        try await desk.finished()
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        #expect(desk.store.note(id)?.run.debrief?.contains("## Key points") == true)
        #expect(desk.store.note(older)?.run.debrief == nil)
    }

    @Test func theDebriefIsAddedAndNothingElseChanges() async throws {
        let desk = Desk()
        let id = try desk.note()
        desk.store.setFixes(id, ["leaflets": "Leaflets"])
        desk.store.setClean(id, CleanText(passages: [], madeAt: Date(timeIntervalSince1970: 0), glossaryWords: [],
                                          contextSize: nil, finished: true))
        desk.store.recordSave(id, save: NoteSave(vaultId: "v", vaultName: "Home", at: Date(timeIntervalSince1970: 0)), problem: nil)
        let before = try #require(desk.store.note(id))
        var saved: [String] = []
        desk.session.onNoteReady = { saved.append($0) }

        #expect(desk.session.writeDebrief(id))
        #expect(desk.session.isWritingOnlyTheDebrief(id))
        try await desk.finished()

        let after = try #require(desk.store.note(id))
        #expect(after.run.debrief?.contains("## Key points") == true)
        #expect(after.run.modelTier == DebriefTier.online.rawValue)
        #expect(after.run.transcript == before.run.transcript)
        #expect(after.fixes == before.fixes)
        #expect(after.clean == before.clean)
        #expect(after.saves == before.saves)
        #expect(after.run.steps.map(\.name) == ["Transcript", "Debrief"])
        #expect(!after.processing)
        #expect(saved == [id])
        #expect(!desk.session.isWritingOnlyTheDebrief(id))
        // What was sent is the words as the person corrected them.
        #expect(desk.service.sent.count == 1)
        #expect(String(decoding: desk.service.sent[0], as: UTF8.self).contains("Leaflets"))
        #expect(NoteStore(root: desk.root).note(id)?.run.debrief == after.run.debrief)
    }

    @Test func aFailureKeepsEverythingAndSaysWhy() async throws {
        let desk = Desk(.busy)
        let id = try desk.note()
        desk.store.setFixes(id, ["leaflets": "Leaflets"])
        let before = try #require(desk.store.note(id))
        desk.session.writeDebrief(id)
        try await desk.finished()
        let after = try #require(desk.store.note(id))
        #expect(after.run == before.run)
        #expect(after.fixes == before.fixes)
        #expect(after.debriefWait?.message == OnlineDebriefError.busy.errorDescription)
        #expect(after.debriefWait?.offline == false)
    }

    @Test func aDebriefAlreadyThereStaysUntilTheNewOneArrives() async throws {
        let desk = Desk(.offline)
        let id = try desk.note()
        var run = try #require(desk.store.note(id)).run
        run.debrief = "## Key points\n- The earlier one."
        desk.store.update(id, run: run, processing: false)

        desk.session.writeDebrief(id)
        try await desk.finished()
        #expect(desk.store.note(id)?.run.debrief == "## Key points\n- The earlier one.")
        #expect(desk.store.note(id)?.debriefWait != nil)
        // It has a debrief, so nothing replaces it without being asked.
        desk.service.now(.debrief)
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)

        desk.session.writeDebrief(id)
        try await desk.finished()
        #expect(desk.store.note(id)?.run.debrief?.contains("leaflets") == true)
        #expect(desk.store.note(id)?.debriefWait == nil)
    }

    @Test func anOnlineRequestIsMarkedUntilSomethingComesBack() async throws {
        let desk = Desk()
        let id = try desk.note()
        let store = desk.store
        desk.service.afterPost = {
            await MainActor.run { #expect(store.note(id)?.onlineUnanswered == true) }
        }
        #expect(desk.session.writeDebrief(id))
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        #expect(desk.store.note(id)?.onlineUnanswered == nil)
    }

    @Test func aRequestCutOffByTheAppClosingIsNotSentAgainByItself() async throws {
        let desk = Desk()
        let id = try desk.note()
        // What is on disk when the app is closed while the request is out, with audio the pipeline can read.
        let url = FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString).wav")
        try SampleData.silence(seconds: 1).write(to: url)
        try FileManager.default.copyItem(at: url, to: desk.store.folderURL(for: id).appending(path: "audio.wav"))
        desk.store.replaceAudio(id, with: "audio.wav")
        let run = try #require(desk.store.note(id)).run
        desk.store.update(id, run: run, processing: true)
        desk.store.setOnlineUnanswered(id, true)
        desk.session.transcribe = { _, _, _ in run.transcript ?? Transcript(localeId: "en-GB", lines: []) }

        desk.session.resumeInterrupted()
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
        #expect(desk.store.note(id)?.run.steps.last?.note == DebriefSession.notAskedAgain)

        // Pressing for it is the person's own choice.
        #expect(desk.session.writeDebrief(id))
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        #expect(desk.store.note(id)?.onlineUnanswered == nil)
    }

    @Test func nothingIsSentWithoutACurrentYes() async throws {
        let desk = Desk(consented: nil)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
        #expect(desk.store.note(id)?.run.debrief == nil)
        #expect(desk.store.note(id)?.debriefWait?.message == OnlineDebriefError.notConsented.errorDescription)
    }

    @Test func aNoteTooShortIsNotAskedFor() throws {
        let desk = Desk()
        let id = try desk.note(words: 5)
        #expect(!desk.session.writeDebrief(id))
        #expect(desk.service.sent.isEmpty)
    }
}

@Suite("Trying an online debrief again")
@MainActor
struct DebriefRetryTests {
    @Test func aDebriefThatHadNoConnectionIsTriedAgain() async throws {
        let desk = Desk(.offline)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        // Remembered on disk.
        #expect(NoteStore(root: desk.root).note(id)?.debriefWait?.offline == true)

        desk.service.now(.debrief)
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.store.note(id)?.run.debrief != nil)
        #expect(desk.store.note(id)?.debriefWait == nil)
        #expect(desk.service.sent.count == 2)
    }

    @Test func triesAreCountedAndStop() async throws {
        let desk = Desk(.offline)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        var now = Date()
        for _ in 0..<(DebriefRetry.automaticTries + 3) {
            now += DebriefRetry.gap + 1
            desk.session.retryOnlineDebriefs(now: now)
            try await desk.finished()
        }
        #expect(desk.service.sent.count == 1 + DebriefRetry.automaticTries)
        #expect(desk.store.note(id)?.debriefWait?.tries == DebriefRetry.automaticTries)
    }

    @Test func busyIsNotTriedInALoop() async throws {
        let desk = Desk(.busy)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
    }

    @Test func nothingIsTriedWithoutAConnectionOrAfterTheYesIsWithdrawn() async throws {
        let desk = Desk(.offline)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        desk.session.isOnline = { false }
        desk.session.retryOnlineDebriefs()
        desk.session.isOnline = { true }
        OnlineDebriefConsent.withdraw(desk.defaults)
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        #expect(desk.store.note(id)?.debriefWait?.tries == 0)
    }

    @Test func aNoteFromBeforeTheYesWaitsForItsOwnButton() throws {
        let desk = Desk()
        let id = try desk.note()
        desk.store.setDebriefWait(id, DebriefWait(message: "No connection.", offline: true))
        let note = try #require(desk.store.note(id))
        let later = note.createdAt.addingTimeInterval(60)
        #expect(!DebriefRetry.isDue(note, consentSince: later))
        #expect(!DebriefRetry.isDue(note, consentSince: nil))
        #expect(DebriefRetry.isDue(note, consentSince: note.createdAt.addingTimeInterval(-60)))
        var asked = note
        asked.debriefWait?.askedAt = later.addingTimeInterval(1)
        #expect(DebriefRetry.isDue(asked, consentSince: later))
        var kept = asked
        kept.transcriptOnly = true
        #expect(!DebriefRetry.isDue(kept, consentSince: later))
        // A note for a person is not tried, pressed for or not.
        var forSomeone = asked
        forSomeone.sends = [NoteSend(to: "Maria", at: later)]
        #expect(!DebriefRetry.isDue(forSomeone, consentSince: later))
    }

    @Test func theTimeOfTheYesIsKeptAndRenewed() {
        let name = "vd.test.notepage.since"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        #expect(OnlineDebriefConsent.since(defaults) == nil)
        OnlineDebriefConsent.accept(defaults, now: Date(timeIntervalSince1970: 100.7))
        OnlineDebriefConsent.accept(defaults, now: Date(timeIntervalSince1970: 200))
        #expect(OnlineDebriefConsent.since(defaults) == Date(timeIntervalSince1970: 100))
        OnlineDebriefConsent.withdraw(defaults)
        #expect(OnlineDebriefConsent.since(defaults) == nil)
        OnlineDebriefConsent.accept(defaults, now: Date(timeIntervalSince1970: 300))
        #expect(OnlineDebriefConsent.since(defaults) == Date(timeIntervalSince1970: 300))
        // A yes from before its time was written down counts from when it is first seen.
        defaults.removeObject(forKey: OnlineDebriefConsent.sinceKey)
        OnlineDebriefConsent.stampIfMissing(defaults, now: Date(timeIntervalSince1970: 400))
        #expect(OnlineDebriefConsent.since(defaults) == Date(timeIntervalSince1970: 400))
    }
}

@Suite("The note's page")
@MainActor
struct NotePageRuleTests {
    private static func note(words: Int = 30, debrief: String? = nil, custom: String? = nil) -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        let text = (1...words).map { "w\($0)" }.joined(separator: " ")
        run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: text)])
        run.debrief = debrief
        var note = Note(id: "n", createdAt: Date(timeIntervalSince1970: 1000), run: run, audioName: nil, processing: false)
        note.customTitle = custom
        return note
    }

    @Test func theCardFollowsWhatTheDeviceCanDo() {
        let note = Self.note()
        #expect(DebriefOffer.make(note, reach: .ready, consentSince: nil) == .write(online: false, failure: nil, triedAgain: false))
        #expect(DebriefOffer.make(note, reach: .online, consentSince: nil) == .write(online: true, failure: nil, triedAgain: false))
        #expect(DebriefOffer.make(note, reach: .notOnThisDevice, consentSince: nil) == .choose(failure: nil))
        #expect(DebriefOffer.make(note, reach: .switchedOff, consentSince: nil) == .unavailable(.switchedOff))
        #expect(DebriefOffer.make(Self.note(words: 3), reach: .ready, consentSince: nil) == .tooShort(words: 3))
        #expect(DebriefOffer.make(Self.note(debrief: "x"), reach: .ready, consentSince: nil) == .hidden)
        var kept = note
        kept.transcriptOnly = true
        #expect(DebriefOffer.make(kept, reach: .notOnThisDevice, consentSince: nil) == .keptOnly)
    }

    @Test func keepingTheTranscriptOnlyIsRemembered() throws {
        let desk = Desk()
        let id = try desk.note()
        desk.store.keepTranscriptOnly(id, true)
        #expect(NoteStore(root: desk.root).note(id)?.transcriptOnly == true)
        desk.store.keepTranscriptOnly(id, false)
        #expect(NoteStore(root: desk.root).note(id)?.transcriptOnly == nil)
    }

    @Test func aDebriefSaysWhoWroteItOnlyWhenThatIsKnown() {
        #expect(DebriefAuthor.line(modelTier: "apple", device: "iPad") == "Written on this iPad by Apple's model.")
        #expect(DebriefAuthor.line(modelTier: "online", device: "iPad")?.contains(OnlineDebriefFacts.modelName) == true)
        #expect(DebriefAuthor.line(modelTier: "local", device: "iPad")?.contains("local model") == true)
        #expect(DebriefAuthor.line(modelTier: nil, device: "iPad") == nil)
        #expect(DebriefAuthor.line(modelTier: "none", device: "iPad") == nil)
    }

    @Test func anOpeningIsRemovedFromATitleOnlyWhenTheRestStandsAlone() {
        #expect(NoteTitle.withoutOpener("The speaker says that the shed needs a new roof.") == "The shed needs a new roof.")
        #expect(NoteTitle.withoutOpener("The speaker wants to know how the sync works.") == "How the sync works.")
        #expect(NoteTitle.withoutOpener("O utilizador diz que a obra começa segunda.") == "A obra começa segunda.")
        for kept in ["The speaker wants to know if it works.", "The speaker says that they will call.",
                     "The speaker wants a new roof.", "The shed needs a roof."] {
            #expect(NoteTitle.withoutOpener(kept) == kept)
        }
        #expect(NoteTitle.fromSentence("The shed needs a new roof.") == "The shed needs a new roof")
    }

    @Test func thePersonsOwnTitleWinsAndIsKept() throws {
        let debrief = "## In one sentence\nThe shed needs a new roof."
        #expect(Self.note(debrief: debrief).title == "The shed needs a new roof")
        #expect(Self.note(debrief: debrief, custom: "  Shed\nroof ").title == "Shed roof")
        #expect(Self.note(debrief: debrief, custom: "   ").title == "The shed needs a new roof")
        let desk = Desk()
        let id = try desk.note()
        desk.store.setTitle(id, "Printer")
        #expect(NoteStore(root: desk.root).note(id)?.title == "Printer")
        desk.store.setTitle(id, nil)
        #expect(desk.store.note(id)?.customTitle == nil)
    }

    @Test func aNoteWrittenBeforeThisStillOpens() throws {
        let old = #"{"id":"a","createdAt":"2026-12-01T10:00:00Z","processing":false,"run":{"source":"Recorded here","localeId":"en-GB","sections":0,"debriefHasAllSections":false,"steps":[]}}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let note = try decoder.decode(Note.self, from: Data(old.utf8))
        #expect(note.customTitle == nil && note.transcriptOnly == nil && note.debriefWait == nil && note.heldFor == nil)
    }

    private static func line(_ start: Int, _ end: Int, _ text: String) -> TranscriptLine {
        TranscriptLine(startMs: start, endMs: end, text: text)
    }

    @Test func paragraphsKeepEveryPhraseInOrder() {
        var lines: [TranscriptLine] = []
        var at = 0
        for index in 0..<120 {
            let pause = index % 17 == 0 ? 2500 : 200
            lines.append(Self.line(at + pause, at + pause + 900, index % 5 == 0 ? "and then \(index)." : "and then \(index)"))
            at += pause + 900
        }
        let paragraphs = Paragraphs.group(lines)
        #expect(paragraphs.flatMap { $0 } == lines)
        #expect(paragraphs.count > 1)
        #expect(Paragraphs.group([]).isEmpty)
    }

    @Test func aFragmentIsNotLeftOnItsOwn() {
        let lines = [Self.line(0, 500, "From"), Self.line(3000, 4000, "the office I will ring."),
                     Self.line(10_000, 11_000, "Then the other thing.")]
        let paragraphs = Paragraphs.group(lines)
        #expect(paragraphs.map { $0.count } == [2, 1])
    }

    @Test func theStyleBelongsToTheSentenceNotThePhrase() {
        #expect(TextStyle.work.apply(pieces: ["hello there", "from", "the office. i will ring", "tomorrow"])
                == ["Hello there", "from", "the office. I will ring", "tomorrow."])
        #expect(TextStyle.quick.apply(pieces: ["Hello,", "There."]) == ["hello", "there"])
    }

    @Test func eachPhraseOfAParagraphCanStillBeTapped() {
        let lines = [Self.line(0, 500, "ring the vote"), Self.line(600, 900, "today")]
        let text = TranscriptSection.text(lines, style: .work, fixes: ["vote": "plumber"], playable: true)
        #expect(String(text.characters) == "Ring the plumber today.")
        let starts = text.runs.compactMap { $0.link.flatMap { TranscriptSection.startMs(of: $0) } }
        #expect(starts == [0, 600])
    }

    @Test func thePromptForbidsTheOpeningInBothLanguages() {
        let english = DebriefPrompt.debrief(transcript: "", voice: DebriefPrompt.voice(forLocale: "en-GB"))
        #expect(english.contains("never with The speaker, The user or This note"))
        let portuguese = DebriefPrompt.debrief(transcript: "", voice: DebriefPrompt.voice(forLocale: "pt-PT"))
        #expect(portuguese.contains("O orador, O utilizador, Esta nota"))
    }
}

/// The consent sheet: a note sent to a person is not debriefed, and an older note goes only on its button.
@Suite("What does not go online")
@MainActor
struct OnlineRefusalTests {
    private static let maria = Recipient(name: "Maria", link: DeveloperLane.builtInLink)

    @Test func aNoteForAPersonIsNotSentByTheButtons() async throws {
        let desk = Desk()
        let sent = try desk.note()
        desk.store.recordSend(sent, to: "Maria")
        let waiting = try desk.note()
        desk.store.setPendingSend(waiting, Self.maria)
        #expect(!desk.session.writeDebrief(sent))
        #expect(!desk.session.writeDebrief(waiting))
        // "Write the debrief again" is the same call.
        var run = try #require(desk.store.note(sent)).run
        run.debrief = "## Key points\n- The earlier one."
        desk.store.update(sent, run: run, processing: false)
        #expect(!desk.session.writeDebrief(sent))
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
    }

    @Test func aNoteSentWhileItsDebriefWaitsIsNotSent() async throws {
        let desk = Desk()
        let id = try desk.note()
        #expect(desk.session.writeDebrief(id))
        desk.store.setPendingSend(id, Self.maria)
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
        #expect(desk.store.note(id)?.run.debrief == nil)
    }

    @Test func aNoteSentAfterAFailureIsNotTriedAgain() async throws {
        let desk = Desk(.offline)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        desk.store.recordSend(id, to: "Maria")
        desk.service.now(.debrief)
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
    }

    @Test func aLongNoteStopsBetweenPartsWhenItIsSent() async throws {
        let desk = Desk()
        desk.session.debriefChoice = { DebriefTierChoice(tier: .online, contextSize: 1800, reason: "test") }
        let id = try desk.note(words: 300)
        let store = desk.store
        desk.service.afterPost = { await MainActor.run { store.recordSend(id, to: "Maria") } }
        desk.session.writeDebrief(id)
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        #expect(desk.store.note(id)?.run.debrief == nil)
    }

    /// A note with a real (silent) WAV, so that the whole pipeline can run with invented words.
    private func recorded(_ desk: Desk, debrief: String? = nil) throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString).wav")
        try SampleData.silence(seconds: 1).write(to: url)
        let made = try #require(desk.store.create(audioAt: url, source: "Recorded here", localeId: "en-GB"))
        let text = (1...30).map { "word\($0)" }.joined(separator: " ")
        let words = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: text)])
        var run = made.run
        run.transcript = words
        run.debrief = debrief
        run.modelTier = debrief == nil ? nil : "apple"
        desk.store.update(made.id, run: run, processing: false)
        desk.session.transcribe = { _, _, _ in words }
        return made.id
    }

    private static let earlier = "## Key points\n- The earlier one."

    @Test func runningASentNoteAgainSendsNothingAndKeepsItsDebrief() async throws {
        let desk = Desk()
        let id = try recorded(desk, debrief: Self.earlier)
        desk.store.recordSend(id, to: "Maria")
        desk.session.reprocess(id, localeId: "en-GB")
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
        #expect(desk.store.note(id)?.run.debrief == Self.earlier)
        #expect(desk.store.note(id)?.run.modelTier == "apple")
        #expect(desk.store.note(id)?.earlierDebriefReason?.contains("Maria") == true)
    }

    @Test func runningATranscriptOnlyNoteAgainSendsNothing() async throws {
        let desk = Desk()
        let id = try recorded(desk)
        desk.store.keepTranscriptOnly(id, true)
        desk.session.reprocess(id, localeId: "en-GB")
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
        #expect(desk.store.note(id)?.transcriptOnly == true)
    }

    @Test func aRunWhoseDebriefFailsKeepsTheEarlierOne() async throws {
        let desk = Desk(.busy)
        let id = try recorded(desk, debrief: Self.earlier)
        desk.session.reprocess(id, localeId: "en-GB")
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        #expect(desk.store.note(id)?.run.debrief == Self.earlier)
        #expect(desk.store.note(id)?.earlier == nil)
        #expect(desk.store.note(id)?.earlierDebriefReason != nil)
    }

    @Test func aRunCutOffAndResumedSendsNothingOldAndKeepsTheEarlierDebrief() async throws {
        let desk = Desk(consented: Date(timeIntervalSinceNow: 3600))
        let id = try recorded(desk, debrief: Self.earlier)
        // As a run again leaves it when the app is killed: the earlier work aside, a fresh run in progress.
        desk.store.keepEarlierRun(id)
        desk.store.update(id, run: DebriefRun(source: "Recorded here", localeId: "en-GB"), processing: true)
        desk.session.resumeInterrupted()
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
        #expect(desk.store.note(id)?.run.debrief == Self.earlier)
        #expect(desk.store.note(id)?.run.transcript != nil)
    }

    @Test func theRuleSaysWhy() throws {
        let desk = Desk()
        let id = try desk.note()
        var note = try #require(desk.store.note(id))
        let before = note.createdAt.addingTimeInterval(-60)
        let after = note.createdAt.addingTimeInterval(60)
        #expect(OnlineRule.refusal(note, askedAt: nil, consentSince: before) == nil)
        #expect(OnlineRule.refusal(note, askedAt: nil, consentSince: after) != nil)
        #expect(OnlineRule.refusal(note, askedAt: after, consentSince: after) == nil)
        note.pendingSend = Self.maria
        #expect(OnlineRule.refusal(note, askedAt: after, consentSince: before)?.contains("Maria") == true)
        #expect(DebriefOffer.make(note, reach: .online, consentSince: before)
                == .forAPerson("Waiting to be sent to Maria, so no online debrief is written."))
        note.pendingSend = nil
        note.sends = [NoteSend(to: "Maria", at: after)]
        #expect(DebriefOffer.make(note, reach: .notOnThisDevice, consentSince: nil)
                == .forAPerson("Sent to Maria, so no online debrief is written."))
        // Apple's model and the local model may still write it.
        #expect(DebriefOffer.make(note, reach: .ready, consentSince: nil) == .write(online: false, failure: nil, triedAgain: false))
    }
}

@Suite("Tries made by themselves")
@MainActor
struct AutomaticTryTests {
    private func waitingNote(_ desk: Desk) throws -> String {
        let id = try desk.note()
        desk.store.setDebriefWait(id, DebriefWait(message: "No connection.", offline: true))
        return id
    }

    @Test func oneThatFindsNoConnectionStopsTheOthersUncounted() async throws {
        let desk = Desk(.offline)
        let first = try waitingNote(desk)
        let second = try waitingNote(desk)
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        let tries = [first, second].compactMap { desk.store.note($0)?.debriefWait?.tries }.sorted()
        #expect(tries == [0, 1])
    }

    @Test func theyGoBehindAnythingThePersonAsksFor() async throws {
        let desk = Desk()
        let first = try waitingNote(desk)
        let second = try waitingNote(desk)
        desk.session.retryOnlineDebriefs()
        let pressed = try desk.note()
        desk.session.writeDebrief(pressed)
        #expect(desk.session.waiting.first == pressed)
        #expect(desk.session.waiting.count == 2)
        try await desk.finished()
        #expect(desk.store.note(first)?.run.debrief != nil)
        #expect(desk.store.note(second)?.run.debrief != nil)
    }

    @Test func theyWaitWhileARecordingIsMade() async throws {
        let desk = Desk()
        let id = try waitingNote(desk)
        desk.session.showSample(phase: .idle, recordingNote: "recording")
        desk.session.retryOnlineDebriefs()
        #expect(desk.session.waiting == [id])
        #expect(!desk.session.isProcessing)
        #expect(desk.service.sent.isEmpty)
        // Discarding the recording is what lets it go: nothing else is called.
        await desk.session.discardRecording()
        try await desk.finished()
        #expect(desk.store.note(id)?.run.debrief != nil)
    }

    @Test func aRecordingThatCameToNothingLetsThemGo() async throws {
        let desk = Desk()
        let id = try waitingNote(desk)
        let (empty, _) = try #require(desk.store.begin(source: "Recorded here", localeId: "en-GB"))
        desk.session.showSample(phase: .recording(since: Date()), recordingNote: empty.id)
        desk.session.retryOnlineDebriefs()
        #expect(desk.session.waiting == [id])
        let kept = await desk.session.stopRecording()
        #expect(kept == nil)
        try await desk.finished()
        #expect(desk.store.note(empty.id) == nil)
        #expect(desk.store.note(id)?.run.debrief != nil)
    }

    @Test func aConnectionLostPartWayIsNotTriedAgain() async throws {
        let desk = Desk(.lost)
        let id = try desk.note()
        desk.session.writeDebrief(id)
        try await desk.finished()
        #expect(desk.store.note(id)?.debriefWait?.offline == false)
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
    }

    @Test func thereIsAGapBetweenTwoTries() async throws {
        let desk = Desk(.offline)
        _ = try waitingNote(desk)
        let now = Date()
        desk.session.retryOnlineDebriefs(now: now)
        try await desk.finished()
        desk.session.retryOnlineDebriefs(now: now.addingTimeInterval(60))
        try await desk.finished()
        #expect(desk.service.sent.count == 1)
        desk.session.retryOnlineDebriefs(now: now.addingTimeInterval(DebriefRetry.gap + 2))
        try await desk.finished()
        #expect(desk.service.sent.count == 2)
    }

    @Test func aTimeoutIsNotTriedAgain() async {
        struct Late: OnlineTransport {
            func post(_ body: Data) async throws -> (status: Int, data: Data) { throw URLError(.timedOut) }
        }
        let name = "vd.test.notepage.timeout"
        let defaults = UserDefaults(suiteName: name)!
        OnlineDebriefConsent.accept(defaults)
        await #expect(throws: OnlineDebriefError.noAnswer) {
            _ = try await OnlineDebrief.respond(to: "invented", transport: Late(), defaults: defaults)
        }
        #expect(!DebriefSession.isOffline(OnlineDebriefError.noAnswer))
    }
}

@Suite("A note recorded for somebody")
@MainActor
struct HeldNoteTests {
    private static let maria = Recipient(name: "Maria", link: DeveloperLane.builtInLink)

    /// As a cut-off recording for a contact leaves it: who it was for, and nothing waiting to be sent.
    @Test func itIsNeverPostedAndNeverSendsItself() async throws {
        let desk = Desk()
        let id = try desk.note()
        desk.session.showSample(phase: .idle, recordingNote: id)
        desk.session.redirectRecording(to: Self.maria)
        desk.session.showSample(phase: .idle)

        let note = try #require(NoteStore(root: desk.root).note(id))
        #expect(note.heldFor == "Maria")
        #expect(note.pendingSend == nil)
        #expect(DebriefOffer.make(note, reach: .online, consentSince: nil)
                == .forAPerson("This note was for Maria and has not been sent, so no online debrief is written."))
        #expect(OnlineRule.refusal(note, askedAt: Date(), consentSince: nil) != nil)
        #expect(!desk.session.writeDebrief(id))
        desk.store.setDebriefWait(id, DebriefWait(message: "No connection.", offline: true))
        desk.session.retryOnlineDebriefs()
        try await desk.finished()
        #expect(desk.service.sent.isEmpty)
    }

    @Test func sendingItOrSayingNotToClearsWhoItWasFor() throws {
        let desk = Desk()
        let sent = try desk.note()
        desk.store.setHeldFor(sent, "Maria")
        desk.store.recordSend(sent, to: "Maria")
        #expect(desk.store.note(sent)?.heldFor == nil)
        #expect(desk.store.note(sent)?.isForAPerson == true)
        let kept = try desk.note()
        desk.store.setHeldFor(kept, "Maria")
        desk.session.cancelQueuedSend(kept)
        #expect(desk.store.note(kept)?.isForAPerson == false)
    }

    @Test func aKeptEarlierDebriefSaysSoWhenItLeaves() throws {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.debrief = "## Key points\n- The earlier one."
        #expect(run.leaving == run)
        #expect(!run.markdown.contains(EarlierRun.keptDebrief))
        run.steps = [StepRecord(name: "Debrief", outcome: .degraded, seconds: 0, note: "\(EarlierRun.keptDebrief) Busy.")]
        #expect(run.markdown.contains(EarlierRun.keptDebrief))
        #expect(run.leaving.debrief?.hasPrefix(EarlierRun.keptDebrief) == true)
        #expect(run.debrief == "## Key points\n- The earlier one.")
        let files = VaultBook.files(for: run, audio: nil, audioName: nil, id: "a", date: Date(timeIntervalSince1970: 0))
        let debrief = try #require(files.first { $0.key.hasSuffix("/debrief.md") }?.value)
        #expect(String(decoding: debrief, as: UTF8.self).contains(EarlierRun.keptDebrief))
    }
}
