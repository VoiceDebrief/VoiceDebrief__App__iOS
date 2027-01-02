import Foundation
import Testing
@testable import VoiceDebrief

/// The words beside each button and switch that sends words online, and under Details.
@Suite("What is said before the words go online")
struct OnlineAskTests {
    @Test func theCardOnANoteWithNoSummary() {
        #expect(NoSummaryCard.title == "No summary yet")
        #expect(NoSummaryCard.message(device: "iPhone") == "This iPhone does not have Apple Intelligence. Your words are all here.")
        #expect(NoSummaryCard.get == "Get a summary")
        #expect(NoSummaryCard.keep == "Keep transcript only")
        #expect(WaitText.writingSummary("Writing the debrief") == "Writing your summary...")
        #expect(WaitText.summaryDetail == "A summary, decisions and tasks. The words, not the recording, are sent online. You can leave this screen.")
    }

    /// The press is the yes, so each line must name what goes, to whom, and that new notes follow.
    @Test func theLineSaysWhatGoesToWhomAndWhatFollows() {
        #expect(OnlineWords.line(.note) == "The words, not the recording, go online to Anthropic's Claude. New notes go too, until you switch it off in Settings.")
        #expect(OnlineWords.line(.infographic) == "The words, not the recording, go online to Anthropic's Claude. New notes go too, for summaries, until you switch it off in Settings.")
        #expect(OnlineWords.line(.email) == OnlineWords.line(.infographic))
        #expect(OnlineWords.line(.general) == "When this is on, the words of new notes and shared voice notes, not the recordings, go online to Anthropic's Claude.")
        for about in OnlineWords.About.allCases {
            let line = OnlineWords.line(about)
            #expect(line.contains("not the recording") && line.contains("online to Anthropic's Claude") && line.lowercased().contains("new notes"))
        }
    }

    @Test func detailsInOrder() {
        let details = OnlineWords.details(.note, device: "iPhone", limit: 30)
        #expect(details.map(\.heading) == ["What is sent", "Who receives it", "What is kept", "When it is sent", "Uses and switching off"])
        #expect(details.map(\.lines) == [
            ["The words as text, with the time of each line. The recording is not sent for this.",
             "Any of Your words that are said in the note, so they are spelled right.",
             "A random number made by the app, to count your uses. It goes to our service only."],
            ["Our own service, which passes the text to Anthropic's Claude Haiku 5.5 through OpenRouter to write the summary. OpenRouter may run the model on another company's servers, such as Amazon's."],
            ["The service keeps no copy of the text and is set to use providers that do not keep or train on it.",
             "It keeps a count of your uses against that number, and a log of times and sizes.",
             "The summary comes back and is kept with the note."],
            ["The button sends this note now. After that, each new note with no summary is sent by itself.",
             "An older note is sent only when you ask: with its button, or in Your week.",
             "A voice note someone else sent you holds their words. If you share it into the app, it is sent the same way.",
             "Not sent: a note you record for a person, or one you keep as transcript only. A note under 25 words goes only if you ask: in Your week, or to write an email.",
             "With no connection, a summary is tried again by itself, up to five times."],
            ["30 uses a month on this iPhone. A long note takes more than one. Infographics, emails and Your week, if you ask for them, count too. They come back on the 1st of each month.",
             "To stop, switch off Write debriefs online in Settings."],
        ])
        #expect(OnlineWords.details(.note, device: "iPad", limit: 50)[4].lines[0].hasPrefix("50 uses a month on this iPad."))
    }

    /// Only what the press itself sends differs from one place to another.
    @Test func whenItIsSentFitsWhereItIsSaid() {
        func when(_ about: OnlineWords.About) -> String { OnlineWords.details(about, device: "iPhone", limit: 30)[3].lines[0] }
        #expect(when(.general).hasPrefix("Switching it on sends no note you already have. After that, each new note"))
        #expect(when(.infographic).hasPrefix("The button sends this note's words now, for its infographic. After that, each new note"))
        #expect(when(.email).hasPrefix("The button sends this note's words now, to write the email. Changing the email sends the email's text."))
        let note = OnlineWords.details(.note, device: "iPhone", limit: 30)
        for about in OnlineWords.About.allCases {
            let other = OnlineWords.details(about, device: "iPhone", limit: 30)
            #expect(other.count == note.count)
            #expect(other.indices.allSatisfy { $0 == 3 ? other[$0].lines.dropFirst() == note[$0].lines.dropFirst() : other[$0] == note[$0] })
        }
    }
}

/// A yes to earlier words: nothing goes by any route until the person presses again.
@Suite("A yes to earlier words")
@MainActor
struct LapsedYesTests {
    /// Counts what is posted and answers as the service does when it is busy.
    private final class Counting: OnlineTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var posted: Int { lock.withLock { count } }
        func post(_ body: Data) async throws -> (status: Int, data: Data) {
            lock.withLock { count += 1 }
            return (429, Data(#"{"reason":"busy"}"#.utf8))
        }
    }

    private struct World {
        let root: URL
        let store: NoteStore
        let session: DebriefSession
        let service = Counting()
        let defaults: UserDefaults

        @MainActor init() {
            root = NoteStoreTests.temporaryRoot()
            store = NoteStore(root: root)
            session = DebriefSession(store: store)
            defaults = UserDefaults(suiteName: "vd.test.lapsed.\(UUID().uuidString)")!
            defaults.set(true, forKey: OnlineDebriefConsent.enabledKey)
            defaults.set(3, forKey: OnlineDebriefConsent.versionKey)
            defaults.set(Date(timeIntervalSinceNow: -3600).timeIntervalSince1970, forKey: OnlineDebriefConsent.sinceKey)
            session.consentDefaults = defaults
            session.onlineTransport = service
            session.isOnline = { true }
            let kept = defaults
            // As the app chooses it: online only on a current yes.
            session.debriefChoice = {
                DebriefTierRule.choose(appleContext: nil, appleReason: "Invented.", localDownloaded: false, localLoaded: false,
                                       availableMemory: nil, onlineReady: OnlineDebriefConsent.isCurrent(kept))
            }
        }

        @MainActor func note(made date: Date = Date()) throws -> String {
            let made = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB",
                                                 now: date))
            var run = made.run
            let text = (1...30).map { "word\($0)" }.joined(separator: " ")
            run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: text)])
            store.update(made.id, run: run, processing: false)
            return made.id
        }

        @MainActor func finished() async throws {
            for _ in 0..<500 {
                if !session.isProcessing && session.waiting.isEmpty { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("the pipeline did not finish")
        }
    }

    @Test func theVersionIsRaised() {
        #expect(OnlineDebriefFacts.consentVersion == 4)
        let world = World()
        #expect(!OnlineDebriefConsent.isCurrent(world.defaults))
        #expect(OnlineDebriefConsent.needsAskingAgain(world.defaults))
        #expect(OnlineDebriefConsent.since(world.defaults) == nil)
    }

    @Test func aButtonOnTheNoteSendsNothing() async throws {
        let world = World()
        let id = try world.note()
        world.session.writeDebrief(id)
        try await world.finished()
        #expect(world.service.posted == 0)
    }

    @Test func aWaitingNoteIsKeptAndNotTriedEvenAfterARelaunch() async throws {
        let world = World()
        let id = try world.note()
        let wait = DebriefWait(message: "No connection. The transcript is kept.", offline: true)
        world.store.setDebriefWait(id, wait)
        world.session.retryOnlineDebriefs()
        try await world.finished()
        let again = DebriefSession(store: NoteStore(root: world.root))
        again.consentDefaults = world.defaults
        again.onlineTransport = world.service
        again.isOnline = { true }
        again.debriefChoice = world.session.debriefChoice
        again.resumeInterrupted()
        again.retryOnlineDebriefs()
        #expect(world.service.posted == 0)
        #expect(again.waiting.isEmpty && !again.isProcessing)
        #expect(NoteStore(root: world.root).note(id)?.debriefWait == wait)
    }

    /// A voice note shared while the sheet of the old version still said online.
    @Test func aVoiceNoteSharedBeforeTheAnswerIsNotSent() async throws {
        let world = World()
        let inbox = ShareInboxTests.inbox()
        let audio = FileManager.default.temporaryDirectory.appending(path: "lapsed-\(UUID().uuidString).wav")
        try SampleData.silence(seconds: 1).write(to: audio)
        try inbox.keep(fileAt: audio, originalName: "invented.wav", typeIdentifier: "com.microsoft.waveform-audio",
                       seconds: 1, details: ShareDetails(told: .online))
        let text = (1...30).map { "word\($0)" }.joined(separator: " ")
        world.session.transcribe = { _, _, _ in
            Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: text)])
        }
        let made = world.session.takeShared(from: inbox, localeId: "en-GB")
        try await world.finished()
        #expect(made.count == 1)
        #expect(made.first.flatMap { world.store.note($0) }?.run.transcript != nil)
        #expect(world.service.posted == 0)
    }

    @Test func theRequestItselfIsRefused() async {
        let world = World()
        await #expect(throws: OnlineDebriefError.notConsented) {
            _ = try await OnlineDebrief.respond(to: "An invented transcript, long enough.", transport: world.service, defaults: world.defaults)
        }
        #expect(world.service.posted == 0)
    }

    @Test func anInfographicIsAskedForAgainAndNotMade() async throws {
        let world = World()
        let id = try world.note()
        let note = try #require(world.store.note(id))
        #expect(InfographicOffer.of(note, reach: .notOnThisDevice, consentSince: OnlineDebriefConsent.since(world.defaults))
                == .askOnline(localModel: false))
        // Even if something took this device for online, the request itself refuses.
        world.session.debriefChoice = { DebriefTierChoice(tier: .online, contextSize: OnlineDebriefFacts.contextSize, reason: "test") }
        await InfographicMaker().make(id, session: world.session, allowOnline: true)
        #expect(world.service.posted == 0)
        #expect(world.store.note(id)?.infographic == nil)
    }

    @Test func aSharedVoiceNoteIsNotToldItGoesOnline() {
        var record = ShareAppRecord(debriefs: .online)
        #expect(record.told == .askFirst)
        record.agreed = 3
        #expect(record.told == .askFirst)
        #expect(!ShareTold.askFirst.mayGoOnline)
        #expect(!ShareTold.askFirst.words(receivers: nil).contains("goes online"))
        let form = ShareForm()
        form.apply(record)
        #expect(form.told == .askFirst)
        record.agreed = ShareAppRecord.onlineWords
        #expect(record.told == .online)
        #expect(ShareAppRecord(debriefs: .onDevice).told == .onDevice)
    }

    @Test func aLapsedYesAloneSendsNoWeekAndTheWeeksOwnYesDoes() async throws {
        let world = World()
        let id = try world.note()
        let shelf = WeekStore(file: world.root.appending(path: "weeks.json"))
        await WeekMaker.shared.make(key: "lapsed", ids: [id], session: world.session, store: shelf, allowOnline: false)
        #expect(world.service.posted == 0)
        #expect(WeekMaker.shared.problems["lapsed"] == WeekMaker.notPromised)
        // The yes on the page that lists the week, for this once.
        await WeekMaker.shared.make(key: "lapsed", ids: [id], session: world.session, store: shelf, allowOnline: true)
        #expect(world.service.posted == 1)
        #expect(!OnlineDebriefConsent.isCurrent(world.defaults))
    }

    /// Apple Intelligence switched off or still downloading: nothing opens at launch, so the note says it.
    @Test func aNoteSaysWhyAndOffersTheButtonWhereAppleCannotWriteNow() throws {
        let world = World()
        let id = try world.note()
        let note = try #require(world.store.note(id))
        for reach in [DebriefReach.switchedOff, .downloading, .unavailable] {
            #expect(DebriefOffer.make(note, reach: reach, consentSince: nil,
                                      lapsedYes: OnlineDebriefConsent.needsAskingAgain(world.defaults)) == .lapsed(reach))
            // Somebody who never answered sees the card as it was.
            #expect(DebriefOffer.make(note, reach: reach, consentSince: nil) == .unavailable(reach))
        }
        #expect(NoSummaryCard.stopped == "Your words are all here. Online summaries have stopped. Get a summary starts them again.")
        var forSomebody = note
        forSomebody.heldFor = "Maria (invented)"
        #expect(DebriefOffer.make(forSomebody, reach: .switchedOff, consentSince: nil, lapsedYes: true) == .unavailable(.switchedOff))
        // Switched off in Settings: nothing is said to have stopped.
        OnlineDebriefConsent.withdraw(world.defaults)
        #expect(!OnlineDebriefConsent.needsAskingAgain(world.defaults))
    }

    @Test func aNewYesWritesThatNoteAndNoOlderOne() async throws {
        let world = World()
        let older = try world.note(made: Date(timeIntervalSinceNow: -600))
        world.store.setDebriefWait(older, DebriefWait(message: "No connection. The transcript is kept.", offline: true))
        let id = try world.note()
        OnlineDebriefConsent.accept(world.defaults)
        world.session.writeDebrief(id)
        try await world.finished()
        world.session.retryOnlineDebriefs()
        try await world.finished()
        #expect(world.service.posted == 1)
    }
}
