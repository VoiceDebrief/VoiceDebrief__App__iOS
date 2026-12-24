import Foundation
import Testing
@testable import VoiceDebrief

/// Time asked of iOS, without iOS: what was asked for, and what was ended.
@MainActor
private final class FakeBackgroundTime: BackgroundTime {
    private(set) var begun = 0
    private(set) var ended: [Int] = []
    private var handlers: [Int: @MainActor @Sendable () -> Void] = [:]

    func begin(expired: @escaping @MainActor @Sendable () -> Void) -> Int? {
        begun += 1
        handlers[begun] = expired
        return begun
    }

    func end(_ task: Int) { ended.append(task) }
    func expire(_ task: Int) { handlers[task]?() }
}

/// What was said or asked, in order.
@MainActor
private final class Heard<Item> {
    var all: [Item] = []
}

/// Holds a transcription until the test lets it go.
private actor Gate {
    private var open = false
    private(set) var asked = 0
    func wait() async throws {
        asked += 1
        while !open { try await Task.sleep(for: .milliseconds(5)) }
    }
    func release() { open = true }
}

@MainActor
private final class QuietRecorder: VoiceRecording {
    var isRecording = false
    func start(writingTo file: URL) async throws {
        try Data([1, 2, 3, 4]).write(to: file)
        isRecording = true
    }
    func decibels() -> Double { -30 }
    func pause() { isRecording = false }
    func resume() -> Bool { isRecording = true; return true }
    func stop() { isRecording = false }
}

@Suite("Going on after the app is left")
@MainActor
struct BackgroundHoldTests {
    @Test func oneTaskIsHeldWhileThereIsWorkAndEndedOnce() {
        let time = FakeBackgroundTime()
        let hold = BackgroundHold()
        hold.time = time
        hold.work(true)
        hold.work(true)
        #expect(time.begun == 1)
        #expect(time.ended.isEmpty)
        hold.work(false)
        hold.work(false)
        time.expire(1)      // late: the task is already ended
        #expect(time.ended == [1])
    }

    @Test func whenTheTimeRunsOutItIsEndedThereAndNotAskedForAgainUntilTheAppIsBack() {
        let time = FakeBackgroundTime()
        let hold = BackgroundHold()
        hold.time = time
        let told = Heard<Int>()
        hold.onRanOut = { told.all.append(1) }
        hold.work(true)
        time.expire(1)
        #expect(time.ended == [1])
        #expect(told.all.count == 1)
        hold.work(true)
        #expect(time.begun == 1)
        hold.work(false)
        #expect(time.ended == [1])
        hold.appIsBack()
        hold.work(true)
        #expect(time.begun == 2)
        time.expire(1)      // an earlier task's handler ends nothing
        #expect(hold.isHeld)
    }

    private static func session(_ time: FakeBackgroundTime, gate: Gate) -> DebriefSession {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        session.hold.time = time
        session.keepScreenOn = { _ in }
        session.debriefChoice = { DebriefTierChoice(tier: .none, contextSize: nil, reason: "test") }
        session.transcribe = { _, _, _ in
            try await gate.wait()
            return Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: "Water the plants")])
        }
        return session
    }

    /// A note whose audio the pipeline reads as it is.
    static func note(in store: NoteStore) throws -> Note {
        let url = FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString).wav")
        try SampleData.silence(seconds: 1).write(to: url)
        return try #require(store.create(audioAt: url, source: "Recorded here", localeId: "en-GB"))
    }

    static func until(_ what: @MainActor () async -> Bool) async throws {
        for _ in 0..<600 {
            if await what() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("it did not happen")
    }

    @Test func theTaskIsHeldForThePipelineAndEndedWhenItIsDone() async throws {
        let time = FakeBackgroundTime()
        let gate = Gate()
        let session = Self.session(time, gate: gate)
        let awake = Heard<Bool>()
        session.keepScreenOn = { awake.all.append($0) }
        let note = try Self.note(in: session.store)
        session.reprocess(note.id, localeId: "en-GB")
        #expect(time.begun == 1)
        #expect(time.ended.isEmpty)
        #expect(awake.all == [true])
        await gate.release()
        try await Self.until { !time.ended.isEmpty && !session.isProcessing }
        #expect(time.ended == Array(1...time.begun))
        #expect(!session.hold.isHeld)
        #expect(awake.all == [true, false])
    }

    @Test func theScreenIsNotKeptOnForEver() async throws {
        let time = FakeBackgroundTime()
        let gate = Gate()
        let session = Self.session(time, gate: gate)
        let awake = Heard<Bool>()
        session.keepScreenOn = { awake.all.append($0) }
        session.awakeLimit = .milliseconds(20)
        let note = try Self.note(in: session.store)
        session.reprocess(note.id, localeId: "en-GB")
        try await Self.until { awake.all == [true, false] }
        #expect(session.isProcessing)
        await gate.release()
        try await Self.until { !session.isProcessing }
    }

    @Test func runningOutOfTimeIsSaidAndTheWorkIsStillThere() async throws {
        let time = FakeBackgroundTime()
        let gate = Gate()
        let session = Self.session(time, gate: gate)
        let note = try Self.note(in: session.store)
        session.reprocess(note.id, localeId: "en-GB")
        time.expire(1)
        #expect(time.ended == [1])
        #expect(session.notice == DebriefSession.ranOutOfTime)
        #expect(session.store.note(note.id)?.processing == true)
        session.appCameBack()
        #expect(time.begun == 2)
        await gate.release()
        try await Self.until { session.store.note(note.id)?.processing == false && !session.hold.isHeld }
        #expect(session.notice == nil)
    }

    @Test func aRecordingThatStopsByItselfIsSaidAloud() async {
        let session = Self.session(FakeBackgroundTime(), gate: Gate())
        session.recorder = QuietRecorder()
        session.freeBytes = { nil }
        session.liveStarter = { _, _ in }
        let said = Heard<String>()
        session.sayAloud = { said.all.append($0) }
        await session.startRecording(localeId: "en-GB")
        #expect(said.all.isEmpty)
        await session.recordingWasInterrupted()
        #expect(said.all.count == 1)
        #expect(said.all.first?.hasPrefix("The recording was interrupted") == true)
    }

    @Test func aFailureWhileTheAppWasAwayIsTriedOnceWhenItIsBack() async throws {
        final class Count: @unchecked Sendable { var value = 0 }
        struct Stopped: Error {}
        let session = Self.session(FakeBackgroundTime(), gate: Gate())
        session.appIsAway = { false }
        let count = Count()
        session.transcribe = { [weak session] _, _, _ in
            count.value += 1
            if count.value == 1 {
                await session?.appLeft()
                throw Stopped()
            }
            return Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: "Water the plants")])
        }
        let note = try Self.note(in: session.store)
        session.reprocess(note.id, localeId: "en-GB")
        try await Self.until { session.store.note(note.id)?.processing == false }
        #expect(count.value == 2)
        #expect(session.store.note(note.id)?.run.transcript?.isEmpty == false)
    }
}

@Suite("A transcript that failed is not a note with no words")
@MainActor
struct NotTranscribedTests {
    private static func note(_ steps: [StepRecord], words: [String] = [], processing: Bool = false) -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.transcript = words.isEmpty ? nil : Transcript(localeId: "en-GB", lines: words.map { TranscriptLine(startMs: 0, endMs: 900, text: $0) })
        run.steps = steps
        return Note(id: "n", createdAt: Date(timeIntervalSince1970: 0), run: run, audioName: "audio.m4a", processing: processing)
    }

    private static func step(_ name: String, _ outcome: StepRecord.Outcome, _ why: String) -> StepRecord {
        StepRecord(name: name, outcome: outcome, seconds: 0, note: why)
    }

    @Test func aFailedStepSaysSoWithItsReason() {
        for name in ["Transcript", "File"] {
            let note = Self.note([Self.step(name, .failed, "A reason.")])
            #expect(note.transcriptFailure == "A reason.")
            #expect(note.stateLine == "Not transcribed")
            #expect(note.title == "Voice note, not transcribed")
            #expect(NoteMark.of(note, working: nil) == .degraded("Not transcribed"))
        }
    }

    @Test func aNoteThatTrulyHasNoWordsKeepsItsWords() {
        let note = Self.note([Self.step("Transcript", .degraded, "No speech was found.")])
        #expect(note.transcriptFailure == nil)
        #expect(note.stateLine == "No words found")
        #expect(note.title == "Voice note with no words found")
        #expect(NoteMark.of(note, working: nil) == .degraded("No words found"))
    }

    @Test func aNoteWithWordsOrStillBeingMadeHasNoFailure() {
        let failed = Self.step("Transcript", .failed, "A reason.")
        #expect(Self.note([failed], words: ["Water the plants"]).transcriptFailure == nil)
        #expect(Self.note([failed], processing: true).transcriptFailure == nil)
    }

    @Test func itStaysInRecentAndCanBeTranscribedNow() async throws {
        struct NoModel: LocalizedError { var errorDescription: String? { "The speech model could not be had." } }
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        session.keepScreenOn = { _ in }
        session.debriefChoice = { DebriefTierChoice(tier: .none, contextSize: nil, reason: "test") }
        session.transcribe = { _, _, _ in throw NoModel() }
        let id = try BackgroundHoldTests.note(in: session.store).id
        session.reprocess(id, localeId: "en-GB", asked: false)
        try await BackgroundHoldTests.until { session.store.note(id)?.processing == false && !session.isProcessing }
        let failed = try #require(session.store.note(id))
        #expect(failed.transcriptFailure == "The speech model could not be had.")
        #expect(!RecordView.isEmptyRecording(failed, session: session))

        session.transcribe = { _, _, _ in
            Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: "Water the plants")])
        }
        session.transcribeNow(id, localeId: "en-GB")
        try await BackgroundHoldTests.until { session.store.note(id)?.processing == false && !session.isProcessing }
        #expect(session.store.note(id)?.transcriptFailure == nil)
        #expect(session.store.note(id)?.run.transcript?.lines.first?.text == "Water the plants")
    }
}

@Suite("What is said about a vault copy")
@MainActor
struct VaultCopyTests {
    private static func library(words: String = "Water the plants", audioBytes: Int? = nil) throws -> (NoteStore, String) {
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let audio = try NoteStoreTests.audioFile([UInt8](repeating: 1, count: audioBytes ?? 4))
        let made = try #require(store.create(audioAt: audio, source: "Recorded here", localeId: "en-GB"))
        var run = made.run
        run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: words)])
        store.update(made.id, run: run, processing: false)
        return (store, made.id)
    }

    private static func vault() async throws -> (VaultBook, SavedVault) {
        let book = Device(server: nil).book
        await book.create(name: "Home")
        return (book, try #require(book.vaults.first))
    }

    @Test func aRecordingLeftOutIsKeptOnTheSaveAndSaid() async throws {
        let (store, id) = try Self.library(audioBytes: VaultBook.largestAudio + 1)
        let (book, vault) = try await Self.vault()
        await AutoSave.run(noteId: id, store: store, book: book)
        let note = try #require(store.note(id))
        #expect(note.saves?.last?.audioLeftOut == true)
        #expect(note.saveAttempt == nil)
        #expect(NoteMark.of(note, working: nil) == .inVault("Home", withoutRecording: true))
        #expect(NoteDetailView.statusLine(note, deviceWord: "iPhone").hasSuffix("Saved to Home without the recording: it is too large"))
        let files = try await book.contents(of: vault).files
        #expect(!files.contains(where: { $0.path.hasSuffix("audio.m4a") }))
        // Kept on disk.
        #expect(NoteStore(root: store.root).note(id)?.saves?.last?.audioLeftOut == true)
    }

    @Test func aSaveFromBeforeTheFieldStillReads() throws {
        let old = Data(#"{"vaultId":"v","vaultName":"Home","at":0}"#.utf8)
        let save = try JSONDecoder().decode(NoteSave.self, from: old)
        #expect(save.audioLeftOut == nil)
        #expect(save.words == "Saved to Home")
    }

    @Test func aSaveByHandClearsAnEarlierFailure() async throws {
        let (store, id) = try Self.library()
        let (book, vault) = try await Self.vault()
        store.setSaveAttempt(id, SaveAttempt(vaultId: vault.id, folder: "abcd1234", at: Date()))
        store.recordSave(id, save: nil, problem: "No network")
        let note = try #require(store.note(id))
        _ = try await AutoSave.byHand(noteId: id, run: note.run, audioURL: store.audioURL(for: id), to: vault,
                                      store: store, book: book)
        let saved = try #require(store.note(id))
        #expect(saved.saveProblem == nil)
        #expect(saved.saveAttempt == nil)
        #expect(saved.saves?.count == 1)
    }

    @Test func aFailedSaveIsTriedAgainIntoTheSameFolderOnce() async throws {
        let (store, id) = try Self.library()
        let (book, vault) = try await Self.vault()
        let attempt = SaveAttempt(vaultId: vault.id, folder: "abcd1234", at: Date())
        // As if the save arrived and the app was closed before it heard.
        let note = try #require(store.note(id))
        _ = try await book.save(run: note.run, audioURL: store.audioURL(for: id), to: vault,
                                folder: attempt.folder, date: attempt.at)
        let files = try await book.contents(of: vault).files.count
        store.setSaveAttempt(id, attempt)

        await AutoSave.retry(store: store, book: book, online: false)
        await AutoSave.retry(store: store, book: book, online: false)
        #expect(try await book.contents(of: vault).files.count == files)
        #expect(store.note(id)?.saves?.count == 1)
        #expect(store.note(id)?.saveAttempt == nil)
    }

    @Test func theTriesRunOut() async throws {
        let (store, id) = try Self.library()
        let (book, vault) = try await Self.vault()
        store.setSaveAttempt(id, SaveAttempt(vaultId: vault.id, folder: "abcd1234", at: Date(), retried: AutoSave.retries))
        await AutoSave.retry(store: store, book: book, online: true)
        #expect(store.note(id)?.saves == nil)
        #expect(store.note(id)?.saveAttempt?.retried == AutoSave.retries)
    }
}
