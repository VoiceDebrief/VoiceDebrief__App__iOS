import Foundation
import Testing
@testable import VoiceDebrief

/// A recorder with no microphone: it writes a few bytes and says what the test tells it to.
@MainActor
private final class FakeRecorder: VoiceRecording {
    var isRecording = false
    var resumes = true
    private(set) var starts = 0
    private(set) var stops = 0

    func start(writingTo file: URL) async throws {
        try Data([1, 2, 3, 4]).write(to: file)
        starts += 1
        isRecording = true
    }
    func decibels() -> Double { -30 }
    func pause() { isRecording = false }
    func resume() -> Bool {
        if resumes { isRecording = true }
        return resumes
    }
    func stop() {
        isRecording = false
        stops += 1
    }
}

/// Apple's speech model still downloading: each start of the live words waits until the test lets it go.
@MainActor
private final class SlowSpeechModel {
    private(set) var words: [@Sendable (String, String) -> Void] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var arrived = false

    var starter: DebriefSession.LiveStarter {
        { downloading, words in
            self.words.append(words)
            await downloading()
            if !self.arrived { await withCheckedContinuation { self.waiting.append($0) } }
        }
    }

    func arrive() {
        arrived = true
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }
}

/// The built-in lane's key with a vault and token that do not exist, so nothing here can reach a real lane.
@MainActor
private func maria() throws -> Recipient {
    var parts = DeveloperLane.builtInLink.split(separator: ".").map(String.init)
    try #require(parts.count == 4)
    parts[1] = "testvault0"
    parts[2] = String(repeating: "0", count: parts[2].count)
    return Recipient(name: "Maria", link: parts.joined(separator: "."))
}

@MainActor
private func until(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor
private func makeSession(free: Int64 = 50_000_000_000) -> (DebriefSession, FakeRecorder, SlowSpeechModel) {
    let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
    let recorder = FakeRecorder()
    let model = SlowSpeechModel()
    session.recorder = recorder
    session.liveStarter = model.starter
    session.freeBytes = { free }
    // Nothing leaves.
    session.deliver = { _, _, _ in }
    return (session, recorder, model)
}

@Suite("A recording while the speech model downloads")
@MainActor
struct SlowSpeechModelTests {
    @Test func theStartIsOverOnceTheRecorderRunsAndTheScreenSaysWhy() async throws {
        let (session, recorder, model) = makeSession()
        await session.startRecording(localeId: "en-GB")
        #expect(session.recordingNote != nil)
        #expect(recorder.starts == 1)
        await until { session.liveNote == DebriefSession.downloadingWords }
        #expect(session.liveNote == DebriefSession.downloadingWords)

        await until { !model.words.isEmpty }
        model.words.first?("hello", "there")
        await until { session.liveSettled == "hello" }
        #expect(session.liveNote.isEmpty)
        await session.discardRecording()
        model.arrive()
    }

    @Test func stopTakesEffectAtOnceAndWhatComesLateIsNotShown() async throws {
        let (session, recorder, model) = makeSession()
        await session.startRecording(localeId: "en-GB")
        let id = try #require(session.recordingNote)
        await until { session.liveNote == DebriefSession.downloadingWords }

        let stopped = await session.stopRecording()
        #expect(stopped == id)
        #expect(session.recordingNote == nil)
        #expect(recorder.stops == 1)

        model.words.first?("late words", "")
        model.arrive()
        await session.liveStart?.value
        try? await Task.sleep(for: .milliseconds(50))
        #expect(session.liveSettled.isEmpty)
        #expect(session.store.note(id) != nil)
    }

    @Test func pauseAndDiscardTakeEffectAtOnce() async throws {
        let (session, recorder, model) = makeSession()
        await session.startRecording(localeId: "en-GB")
        let id = try #require(session.recordingNote)
        await until { session.liveNote == DebriefSession.downloadingWords }

        await session.pauseRecording()
        #expect(session.paused)
        #expect(!recorder.isRecording)
        #expect(session.liveNote.isEmpty)

        await session.discardRecording()
        #expect(session.recordingNote == nil)
        #expect(session.store.note(id) == nil)
        model.arrive()
    }

    @Test func aCallDuringTheDownloadStillHoldsAContactsPartNote() async throws {
        let (session, _, model) = makeSession()
        await session.startRecording(localeId: "en-GB", for: try maria())
        let id = try #require(session.recordingNote)
        await until { session.liveNote == DebriefSession.downloadingWords }

        await session.recordingWasInterrupted()
        #expect(session.recordingNote == nil)
        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.notice?.contains("It has not been sent to Maria") == true)
        model.arrive()
    }

    @Test func aStartMadeBeforeAStopOpensNoMicrophoneAndNoBackup() async throws {
        let live = LiveTranscriber()
        let token = live.token
        await live.stop()
        var ran = false
        let stale = live.ifCurrent(token) { ran = true }
        #expect(!stale)
        #expect(!ran)
        let backup = FileManager.default.temporaryDirectory.appending(path: "late-\(UUID().uuidString).caf")
        try await live.start(localeId: "en-GB", backupTo: backup, generation: token) { _, _ in }
        #expect(live.backup.url == nil)
        #expect(!FileManager.default.fileExists(atPath: backup.path))
        let current = live.ifCurrent(live.token) { ran = true }
        #expect(current)
        #expect(ran)
    }
}

@Suite("A recorder that stopped, and a full device")
@MainActor
struct RecorderStoppedTests {
    /// A recording on screen with no meter running, so that the test counts the readings itself.
    private static func recording(for recipient: Recipient?) throws -> (DebriefSession, FakeRecorder, String) {
        let (session, recorder, _) = makeSession()
        let (note, audio) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        try Data([1, 2, 3, 4]).write(to: audio)
        recorder.isRecording = true
        session.showSample(phase: .recording(since: Date()), recordingNote: note.id)
        if let recipient { session.redirectRecording(to: recipient) }
        return (session, recorder, note.id)
    }

    private static func read(_ session: DebriefSession, times: Int) {
        for _ in 0..<times { session.pushLevel() }
    }

    @Test func itIsNoticedAfterAboutASecondAndTheNoteIsKept() async throws {
        let (session, recorder, id) = try Self.recording(for: nil)
        recorder.isRecording = false
        Self.read(session, times: DebriefSession.samplesBeforeStopped - 1)
        #expect(session.recorderStop == nil)
        #expect(session.recordingNote == id)

        Self.read(session, times: 1)
        await session.recorderStop?.value
        #expect(session.recordingNote == nil)
        #expect(session.store.note(id) != nil)
        #expect(session.notice?.hasPrefix("The recording stopped by itself") == true)
        // It is never started again over what was recorded.
        #expect(recorder.starts == 0)
        #expect(!recorder.isRecording)
    }

    @Test func aContactIsNotSentThePartAndClaudeIs() async throws {
        let (session, recorder, id) = try Self.recording(for: try maria())
        recorder.isRecording = false
        Self.read(session, times: DebriefSession.samplesBeforeStopped)
        await session.recorderStop?.value
        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.notice?.contains("It has not been sent to Maria") == true)

        let claude = Recipient(name: RecipientStore.builtInName, link: DeveloperLane.builtInLink)
        let (other, second, otherId) = try Self.recording(for: claude)
        second.isRecording = false
        Self.read(other, times: DebriefSession.samplesBeforeStopped)
        await other.recorderStop?.value
        #expect(other.store.note(otherId)?.pendingSend?.name == RecipientStore.builtInName)
        other.cancelQueuedSend(otherId)
    }

    @Test func aPausedRecordingIsNotTakenForStopped() async throws {
        let (session, _, id) = try Self.recording(for: nil)
        await session.pauseRecording()
        Self.read(session, times: DebriefSession.samplesBeforeStopped * 2)
        #expect(session.recorderStop == nil)
        #expect(session.recordingNote == id)
        await session.discardRecording()
    }

    @Test func aRecorderThatWillNotCarryOnFinishesTheNoteAndSaysSo() async throws {
        let (session, recorder, id) = try Self.recording(for: nil)
        recorder.resumes = false
        await session.pauseRecording()
        await session.resumeRecording()
        #expect(session.recordingNote == nil)
        #expect(session.store.note(id) != nil)
        #expect(session.notice?.hasPrefix("The recording stopped by itself") == true)
    }

    @Test func theMeterOfARealStartNoticesIt() async throws {
        let (session, recorder, model) = makeSession()
        await session.startRecording(localeId: "en-GB")
        let id = try #require(session.recordingNote)
        recorder.isRecording = false
        await until { session.recordingNote == nil }
        #expect(session.recordingNote == nil)
        #expect(session.store.note(id) != nil)
        model.arrive()
    }

    @Test func onlyNoRoomAtAllIsRefused() {
        #expect(StorageRoom.verdict(free: nil) == .enough)
        #expect(StorageRoom.verdict(free: 0) == .none)
        #expect(StorageRoom.verdict(free: StorageRoom.noRoomBytes - 1) == .none)
        #expect(StorageRoom.verdict(free: StorageRoom.noRoomBytes) == .little)
        #expect(StorageRoom.verdict(free: StorageRoom.littleBytes) == .enough)
    }

    @Test func withNoRoomNothingIsStartedOrDeleted() async throws {
        let (session, recorder, _) = makeSession(free: 1_000_000)
        let earlier = try #require(session.store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        await session.startRecording(localeId: "en-GB")
        #expect(session.recordingNote == nil)
        #expect(recorder.starts == 0)
        #expect(session.store.notes.map(\.id) == [earlier.id])
        #expect(session.store.audioURL(for: earlier.id) != nil)
        guard case .failed(let why) = session.phase else { Issue.record("expected a refusal"); return }
        #expect(why.contains("no room"))
    }

    @Test func withLittleRoomItRecordsAndWarnsUntilItStops() async throws {
        let (session, _, model) = makeSession(free: StorageRoom.noRoomBytes * 2)
        await session.startRecording(localeId: "en-GB")
        #expect(session.recordingNote != nil)
        #expect(session.notice?.contains("little free space") == true)
        _ = await session.stopRecording()
        #expect(session.notice == nil)
        model.arrive()
    }
}
