import AVFoundation
import Foundation
import Observation
import UIKit

/// One voice note at a time, taken from audio to transcript to debrief. A note is written to the
/// library the moment its recording stops, and updated after every step, so nothing here is the
/// only copy of anything.
@MainActor
@Observable
final class DebriefSession {
    enum Phase: Equatable {
        case idle
        case recording(since: Date)
        case working(String)
        case failed(String)
    }

    /// Sending the last note to the developer's lane: nothing, in progress, done, or why it failed.
    enum Sharing: Equatable {
        case idle
        case sending(Int, Int)
        case sent(Int)
        /// A try failed; the next is at `next` (sooner if the network comes back).
        case retrying(attempt: Int, of: Int, next: Date, why: String)
        case failed(String)
    }

    let store: NoteStore
    /// Called once a note is finished and its audio is in its final form: the moment to save it elsewhere.
    var onNoteReady: ((String) -> Void)?
    /// Tells a person who is not looking that a debrief is ready (`ReadyNotice`). Replaced by tests.
    @ObservationIgnored var tellReady: @MainActor (Note, Bool) -> Void = { note, inFront in
        ReadyNotice.shared.noteReady(note, appInFront: inFront)
    }
    /// What the record screen shows. Recording and processing are kept apart, so that a recording can
    /// start while the last note is still being written up (review round 1, issue 030); a recording in
    /// progress is what the screen shows first.
    var phase: Phase {
        if let since = recordingSince { return .recording(since: since) }
        if let working { return .working(working) }
        if let failure { return .failed(failure) }
        return .idle
    }
    private var recordingSince: Date?
    /// What the pipeline is doing to `currentNoteId` right now, in words; nil when it is idle.
    private var working: String?
    private var failure: String?
    /// Notes waiting their turn for the pipeline, oldest first.
    private(set) var waiting: [String] = []
    /// The note being processed now, or the last one that was.
    private(set) var currentNoteId: String?
    private(set) var sharing: Sharing = .idle
    /// The note the `sharing` state is about.
    private(set) var sharingNoteId: String?

    // What a debrief is written with. Properties so that tests can answer for the device and the service.
    var onlineTransport: any OnlineTransport = URLSessionTransport()
    var consentDefaults: UserDefaults = .standard
    /// Your words: applied to the text a model reads, and listed for it where the note holds them.
    @ObservationIgnored var yourWords: @MainActor () -> [GlossaryTerm] = { GlossaryStore.shared.terms }
    /// What Your words changes in a note that is being sent. Replaced by tests.
    @ObservationIgnored var yourRules: @MainActor () -> WordRules = { GlossaryStore.shared.rules }
    var debriefChoice: @MainActor () -> DebriefTierChoice = { LocalModelHub.shared.debriefChoice() }
    var isOnline: @MainActor () -> Bool = { NetworkWatch.shared.online }
    var transcribe: @Sendable (URL, String, @escaping @Sendable (String) -> Void) async throws -> Transcript = { url, localeId, onStatus in
        try await SpeechFileTranscriber.transcribe(url: url, localeId: localeId, onStatus: onStatus)
    }
    /// Whether the app is in front, and whether it has gone to the background. Replaced by tests.
    var appIsInFront: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }
    var appIsAway: @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }
    /// Says aloud, with a tap, what a person who is not looking would miss. Replaced by tests.
    @ObservationIgnored var sayAloud: @MainActor (String) -> Void = { words in
        UIAccessibility.post(notification: .announcement, argument: words)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
    /// Time asked of iOS while a note is being written up, saved or sent (`workChanged`).
    let hold = BackgroundHold()
    /// Keeps the screen on while the note just asked about is written up, for no longer than `awakeLimit`.
    @ObservationIgnored var keepScreenOn: @MainActor (Bool) -> Void = { ScreenAwake.set("writing", $0) }
    @ObservationIgnored var awakeLimit: Duration = .seconds(180)
    @ObservationIgnored private var awakeFor: String?
    @ObservationIgnored private var awakeTimeout: Task<Void, Never>?
    /// Times the app has gone to the background.
    @ObservationIgnored private var timesLeft = 0
    /// Sends asked for and not yet in line, and work of others (a save to a vault) that needs the time too.
    @ObservationIgnored private var sendsStarting = 0
    @ObservationIgnored private var otherWork = 0
    /// Said when iOS stopped giving time before the work was done.
    static let ranOutOfTime = "VoiceDebrief was put to sleep before this was finished. It goes on when the app is open."
    /// The next try of a debrief that is waiting for its gap to pass.
    private var retryLater: Task<Void, Never>?
    /// Notes in line for a debrief only, from the transcript they already have.
    private var debriefJobs: [String: DebriefJob] = [:]
    /// Notes the person asked to have run again, and when, for as long as that run lasts.
    private var askedRuns: [String: Date] = [:]
    /// The microphone. Replaced by tests, so that a start can be run without one.
    @ObservationIgnored var recorder: any VoiceRecording = VoiceRecorder()
    /// The free space a new recording has. Replaced by tests.
    @ObservationIgnored var freeBytes: () -> Int64? = { StorageRoom.free() }
    /// Stands in for the live words in tests; nil for Apple's speech model.
    @ObservationIgnored var liveStarter: LiveStarter?
    /// Tells of a model download, then gives the words as they come.
    typealias LiveStarter = @MainActor (_ downloading: @escaping @Sendable () async -> Void,
                                        _ onText: @escaping @Sendable (String, String) -> Void) async throws -> Void

    /// The note being recorded now, and the language chosen for it.
    private var recordingNoteId: String? {
        // The local model does not run while a recording does (audit H2).
        didSet { LocalModelGuard.setRecording(recordingNoteId != nil) }
    }
    private var recordingLocaleId = ""
    /// The note made for a recording whose microphone is not open yet.
    private var startingNoteId: String?
    /// Who the recording being made is for, if anyone. The session sends it however the recording ends
    /// (the tick, a spoken finish, a call or Siri taking the microphone), not only the screen that started it.
    private(set) var recordingRecipient: Recipient?
    /// The picture and line added to the recording being made. They live here, not on a screen, so that
    /// whatever ends the recording (a screen, the Talk button, a call, another window) keeps them with that
    /// note and no other.
    private(set) var attachment = RecordingAttachment()
    /// Who writes the debrief being made now, once that is chosen; nil before that and when idle.
    private var debriefingOn: DebriefTier?
    /// Something the record screen should say once, such as a recording that was cut short.
    private(set) var notice: String?

    init(store: NoteStore) {
        self.store = store
        OnlineDebriefConsent.stampIfMissing()
        // Sends asked for before the app was closed, on notes that are already finished, go now.
        Task { @MainActor [weak self] in self?.resumePendingSends() }
        // A phone call, or another app taking the microphone, ends the recording. Keep what there is.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor [weak self] in await self?.recordingWasInterrupted() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appLeft() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appCameBack() }
        }
        hold.onRanOut = { [weak self] in self?.timeRanOut() }
    }

    // MARK: Going on after the app is left

    func appLeft() { timesLeft += 1 }

    func appCameBack() {
        hold.appIsBack()
        workChanged()
    }

    private func timeRanOut() {
        UsageLog.shared.action("background.ran-out")
        if notice == nil { notice = Self.ranOutOfTime }
    }

    /// The pipeline has a note, a send is under way, a recording is being compressed, or a save is being made.
    private var hasWork: Bool {
        working != nil || draining || sendsStarting > 0 || !compressing.isEmpty || otherWork > 0
    }

    /// Called wherever work starts or ends.
    private func workChanged() {
        if let id = awakeFor, !isBusyWith(id), !compressing.contains(id) { letScreenSleep() }
        hold.work(hasWork)
        if !hasWork, notice == Self.ranOutOfTime { notice = nil }
    }

    /// For work outside the session that should have the time too. Call what it returns when that is done.
    func keepGoing() -> @MainActor @Sendable () -> Void {
        otherWork += 1
        workChanged()
        return { [weak self] in
            guard let self else { return }
            self.otherWork -= 1
            self.workChanged()
        }
    }

    /// For the note the person has just finished or asked about, while it waits or is written up.
    private func keepScreenAwake(for noteId: String) {
        guard isBusyWith(noteId) else { return }
        awakeFor = noteId
        keepScreenOn(true)
        awakeTimeout?.cancel()
        let limit = awakeLimit
        awakeTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            self?.letScreenSleep()
        }
    }

    private func letScreenSleep() {
        guard awakeFor != nil else { return }
        awakeFor = nil
        awakeTimeout?.cancel()
        awakeTimeout = nil
        keepScreenOn(false)
    }

    /// Asks again, once, for something that failed while the app was not in front, after it is back: leaving
    /// the app must not turn a wait into a failure. Never used for a request the online service may count.
    private func againIfLeft<T: Sendable>(_ work: @MainActor () async throws -> T) async throws -> T {
        let before = timesLeft
        do {
            return try await work()
        } catch {
            guard !(error is CancellationError), timesLeft != before || appIsAway() else { throw error }
            while appIsAway() { try await Task.sleep(for: .seconds(1)) }
            return try await work()
        }
    }

    private func startShare(noteId: String, lane: DeveloperLane, to name: String) {
        sendsStarting += 1
        workChanged()
        Task {
            sendsStarting -= 1
            await share(noteId: noteId, lane: lane, to: name)
            workChanged()
        }
    }

    func recordingWasInterrupted() async {
        UsageLog.shared.action("record.interrupted")
        // One already being finished keeps the choice made by whoever finished it.
        guard recordingSince != nil, !recordingStopping else { return }
        let recipient = recordingRecipient
        // A cut-off note goes on its own only to Claude (developer). A contact gets a partial note only
        // when the owner says so: it is kept, and sent from the note with one tap.
        let sendsItself = recipient.map { Self.sendsWhenInterrupted($0) } ?? false
        if recordingStarting {
            // It stops as soon as it has started, with this choice, and the notice is written then.
            interruptedWhileStarting = true
            _ = await stopRecording(sending: sendsItself)
            return
        }
        notice = nil
        let stopped = await stopRecording(sending: sendsItself)
        sayInterrupted(stopped, for: recipient, sending: sendsItself)
    }

    /// Says what became of a recording that was cut off. With nothing kept there is nothing to add: `failure`
    /// says that nothing was recorded.
    private func sayInterrupted(_ stopped: String?, for recipient: Recipient?, sending: Bool,
                                because why: String = "The recording was interrupted (a call, or another app took the microphone).") {
        guard let stopped else { return }
        // Held back when its picture or line could not be saved.
        let goes = sending && !isHeld(stopped)
        // A picture or line that could not be kept, said after the rest.
        let unsaved = notice.map { " " + $0 } ?? ""
        let end: String
        if let recipient {
            end = goes ? ", and will be sent to \(recipient.name) once it is written up."
                       : ". It has not been sent to \(recipient.name): open the note to send it."
        } else {
            end = "."
        }
        notice = why + " What was recorded is kept and is being transcribed" + end + unsaved
        sayAloud(why + " What was recorded is kept.")
    }

    func clearNotice() { notice = nil }

    /// Adds a picture to the recording being made, or takes it off (nil).
    func attach(picture: UIImage?) {
        guard recordingNoteId != nil else {
            // Chosen after the recording had ended: it must not wait for the next one.
            if picture != nil { notice = "The recording had already ended, so the picture was not added." }
            return
        }
        attachment.picture = picture
    }

    /// A picture from the chooser, which can answer late: added only to the recording it was chosen for.
    func attach(picked image: UIImage, to noteId: String?) {
        guard let noteId, noteId == recordingNoteId else {
            notice = "That picture was chosen for a recording that has ended, so it was not added."
            return
        }
        attachment.picture = image
    }

    /// The line typed for the recording being made. A field still writing after the end changes nothing.
    func attach(line: String) {
        guard recordingNoteId != nil else { return }
        attachment.line = line
    }

    /// Puts what was added while recording into the note's folder, once, and clears it. From there it is
    /// sent only inside that note's own send, so it waits, retries and is cancelled with the note.
    /// False when something could not be saved: the note must not then go by itself without it.
    private func keepAttachment(with noteId: String) -> Bool {
        let added = attachment
        attachment = RecordingAttachment()
        var lost: [String] = []
        if let image = added.picture {
            if !(PictureSender.jpeg(image).map { store.keepPicture($0, for: noteId) } ?? false) { lost.append("picture") }
        }
        if !added.trimmedLine.isEmpty, !store.keepLine(added.trimmedLine, for: noteId) { lost.append("line") }
        guard !lost.isEmpty else {
            store.stopExpectingAttachment(noteId)
            return true
        }
        store.expectAttachment(noteId)
        notice = "The \(lost.joined(separator: " and ")) added to this recording could not be saved."
        return false
    }

    /// The run of the current note, for the diagnostics report.
    var run: DebriefRun? { currentNoteId.flatMap { store.note($0)?.run } }

    /// What is being done to a note right now, in words, if it is the one being processed.
    /// Goes up each time something other than a tap asks to finish the recording: a spoken command or
    /// a headphone, car or lock-screen button. The screen that owns the recording finishes it.
    var finishRequests = 0

    /// The phrase must be the last thing said for a moment: anything said after it cancels the finish,
    /// so a phrase in passing does not stop the recording.
    private var pendingFinish: Task<Void, Never>?
    private func heard(_ text: String) {
        // Only new words that undo the command ("... send it now, no wait") cancel it. A repeat of the same
        // words, or the recogniser settling them, keeps the timer already running rather than restarting it.
        guard VoiceCommand.detect(text) == .finish else {
            pendingFinish?.cancel(); pendingFinish = nil
            return
        }
        guard pendingFinish == nil else { return }
        pendingFinish = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.pendingFinish = nil
            guard self.recordingNote != nil else { return }
            self.finishRequests += 1
        }
    }

    /// The note whose recording is being made right now, if any.
    var recordingNote: String? { recordingNoteId }

    func workingText(for noteId: String) -> String? {
        if noteId == currentNoteId, let working { return working }
        if waiting.contains(noteId) { return "Waiting its turn" }
        return nil
    }

    /// Who is writing this note's debrief right now, if it is being written.
    func debriefTier(for noteId: String) -> DebriefTier? {
        noteId == currentNoteId && working != nil ? debriefingOn : nil
    }

    /// True while the pipeline is writing up a note: the record control stays live all the same.
    var isProcessing: Bool { working != nil }

    /// While recording: the words heard so far (settled, and still changing), recent loudness for the
    /// level display, and why there is no live text if there is none.
    private(set) var liveSettled = ""
    private(set) var liveVolatile = ""
    private(set) var liveNote = ""
    private(set) var levels: [Double] = []
    static let levelCount = 40
    private let live = LiveTranscriber()
    private var meter: Task<Void, Never>?

    /// Recording, or writing a note up: the language cannot be changed then.
    var isBusy: Bool { recordingSince != nil || working != nil }

    // MARK: Recording

    /// True from a start until the recorder runs, and from a stop until the note is handed on: a second start
    /// or stop in between (a double tap, a call ending as Stop is pressed, two presses of a headphone button)
    /// does nothing, instead of making a second note or saying "Nothing was recorded." about one that was kept.
    private var recordingStarting = false
    private var recordingStopping = false
    /// A finish asked for while the recording was still starting: it stops the moment it has started.
    /// It holds whether the note may then be sent by itself; nil when no finish was asked for.
    private var stopWhenStarted: Bool?
    /// That finish came from a call, or another app taking the microphone.
    private var interruptedWhileStarting = false

    func startRecording(localeId: String, for recipient: Recipient? = nil) async {
        guard !recordingStarting, !recordingStopping, recordingNoteId == nil else {
            UsageLog.shared.action("record.start.skipped-busy")
            return
        }
        recordingStarting = true
        let started = await beginRecording(localeId: localeId, for: recipient)
        recordingStarting = false
        await stopIfAsked(started: started)
    }

    /// Carries out a finish that was asked for while the recording was still starting.
    private func stopIfAsked(started: Bool) async {
        guard let sending = stopWhenStarted else { return }
        let interrupted = interruptedWhileStarting
        stopWhenStarted = nil
        interruptedWhileStarting = false
        guard started else { return }
        let recipient = recordingRecipient
        if interrupted { notice = nil }
        let stopped = await stopRecording(sending: sending)
        if interrupted { sayInterrupted(stopped, for: recipient, sending: sending) }
    }

    /// A recording stopped a reading, left it the audio session, and then did not start: other apps get their
    /// audio back. Never while a recording runs, and only if the session is still as the reading set it.
    private static func letGoOfListeningAudio() {
        let session = AVAudioSession.sharedInstance()
        guard !VoiceRecorder.noteRecording, session.category == .playback, session.mode == .spokenAudio else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Starts the recorder for a new note; false if it did not start.
    private func beginRecording(localeId: String, for recipient: Recipient?) async -> Bool {
        notice = nil
        attachment = RecordingAttachment()
        // Refused only when there is truly no room. Nothing is deleted to make any.
        let free = freeBytes()
        let room = StorageRoom.verdict(free: free)
        if room == .none {
            let why = "There is no room left on this device to record (\(ByteSize.text(free ?? 0)) free). Free some space and try again. Nothing was deleted."
            failure = why
            // A failure is not shown while a note is being written up; a notice is.
            if working != nil { notice = why }
            UsageLog.shared.action("record.start.no-room")
            return false
        }
        // A voice note always gets the microphone: whatever else is listening (a field's dictation, the Lab,
        // the game) is stopped first, and waited for, so that two clients never share the input. That is the
        // pattern behind the silent notes.
        let wasListening = ListenPlayer.active != nil
        await MicrophoneTurn.shared.takeBackForRecording()
        // The note and its file exist before recording starts: see NoteStore.begin.
        guard let (note, audio) = store.begin(source: "Recorded here", localeId: localeId) else {
            failure = store.problem ?? "A place for the recording could not be made."
            UsageLog.shared.action("record.no-place-for-note")
            if wasListening { Self.letGoOfListeningAudio() }
            return false
        }
        startingNoteId = note.id
        defer { startingNoteId = nil }
        do {
            try await recorder.start(writingTo: audio)
            let inputs = AVAudioSession.sharedInstance().currentRoute.inputs.map { "\($0.portType.rawValue) \($0.portName)" }
            inputRoute = inputs.isEmpty ? "none" : inputs.joined(separator: ", ")
            recordingNoteId = note.id
            recordingLocaleId = localeId
            recordingRecipient = recipient
            store.setHeldFor(note.id, recipient?.name)
            liveSettled = ""
            liveVolatile = ""
            liveNote = ""
            levels = []
            silentSince = nil
            microphoneSilent = false
            liveStoppedForSilence = false
            recorderDroppedOut = false
            loudestDecibels = -160
            failure = nil
            recordingSince = Date()
            samplesNotRunning = 0
            onLiveAudio = false
            recorderStop = nil
            spaceWarning = nil
            if room == .little {
                spaceWarning = "There is little free space on this device (\(ByteSize.text(free ?? 0))). Keep this recording short, or free some space."
                notice = spaceWarning
            }
            RemoteControl.begin(title: "Recording a voice note") { [weak self] in self?.finishRequests += 1 }
            UsageLog.shared.action("record.started", detail: "locale \(localeId), input \(AVAudioSession.sharedInstance().currentRoute.inputs.map { $0.portType.rawValue }.joined(separator: ","))")
        } catch {
            store.delete(note.id)
            failure = error.localizedDescription
            UsageLog.shared.action("record.start-failed", detail: UsageLog.facts(of: error))
            if wasListening { Self.letGoOfListeningAudio() }
            return false
        }
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                self?.pushLevel()
            }
        }
        liveCarry = ""
        paused = false
        pausedAt = nil
        // Not waited for: the recorder is running, so the start is over, whatever the speech model needs.
        startLive(localeId: localeId)
        return true
    }

    /// The words shown in the live card while Apple's speech model is being downloaded.
    static let downloadingWords = "Downloading Apple's speech model. The recording is being kept."
    /// Goes up with each start of the live words, and when a recording ends: what an earlier start says late
    /// is not shown, and cannot finish the recording.
    private var liveRun = 0
    /// The start of the live words, running beside the recording.
    @ObservationIgnored private(set) var liveStart: Task<Void, Never>?

    /// The live text is a preview. It starts in its own task, because it may have to download Apple's speech
    /// model first, and Stop, Pause and Discard must not wait for that. If it cannot start, the recording goes
    /// on without it. After a pause the words heard before it are carried in front of the new ones.
    private func startLive(localeId: String) {
        liveRun += 1
        let run = liveRun
        let carry = liveCarry
        let live = self.live
        // Read now, not inside the task: a stop before the task first runs must still count.
        let token = live.token
        let starter = liveStarter
        let backupURL = recordingNoteId.flatMap { store.audioURL(for: $0) }?
            .deletingLastPathComponent().appending(path: "engine-backup.caf")
        // Carried by the live audio, the take goes on in the file that is already open, whatever it is called.
        let writingTo = onLiveAudio ? (live.backup.url ?? backupURL) : backupURL
        let downloading: @Sendable () async -> Void = { [weak self] in await self?.speechModelDownloading(run) }
        let words: @Sendable (String, String) -> Void = { settled, volatile in
            Task { @MainActor [weak self] in
                guard let self, run == self.liveRun else { return }
                if self.liveNote == Self.downloadingWords { self.liveNote = "" }
                self.liveSettled = carry.isEmpty ? settled : (settled.isEmpty ? carry : carry + " " + settled)
                self.liveVolatile = volatile
                // "Send this now" at the end of what was said finishes the recording.
                self.heard(settled + " " + volatile)
            }
        }
        liveStart = Task { @MainActor [weak self] in
            do {
                if let starter {
                    try await starter(downloading, words)
                } else {
                    try await live.start(localeId: localeId, backupTo: writingTo, generation: token,
                                         onText: words, onDownload: downloading)
                }
                guard let self, run == self.liveRun else { return }
                if self.liveNote == Self.downloadingWords { self.liveNote = "" }
            } catch {
                guard let self, run == self.liveRun, self.recordingSince != nil, !self.paused else { return }
                self.liveNote = "No live text: \(error.localizedDescription). The recording is still running."
            }
        }
    }

    private func speechModelDownloading(_ run: Int) {
        guard run == liveRun, recordingSince != nil, !paused, !liveStoppedForSilence else { return }
        liveNote = Self.downloadingWords
    }

    // MARK: Pause (the owner, 15 November 2026: "a pause button and the finish button: I might want to pause,
    // change some settings, and carry on with the memo")

    /// True while a recording is paused: nothing is written, the live words are off, the file stays open.
    private(set) var paused = false
    private var pausedAt: Date?
    private var liveCarry = ""

    /// The seconds actually recorded so far, not counting pauses.
    var recordedSeconds: TimeInterval {
        guard let since = recordingSince else { return 0 }
        return (pausedAt ?? Date()).timeIntervalSince(since)
    }

    /// The words heard so far (the live preview), for the small counter.
    var wordsHeard: Int {
        (liveSettled + " " + liveVolatile).split(whereSeparator: { $0.isWhitespace }).count
    }

    func pauseRecording() async {
        guard recordingSince != nil, !paused else { return }
        if !onLiveAudio { recorder.pause() }
        paused = true
        pausedAt = Date()
        liveCarry = (liveSettled + " " + liveVolatile).trimmingCharacters(in: .whitespaces)
        if liveNote == Self.downloadingWords { liveNote = "" }
        await live.stop()
        UsageLog.shared.action("record.pause")
    }

    func resumeRecording() async {
        guard let since = recordingSince, paused, !recordingStopping, let at = pausedAt else { return }
        // The clock moves on by the length of the pause, so the timer shows recorded time only.
        recordingSince = since.addingTimeInterval(Date().timeIntervalSince(at))
        pausedAt = nil
        paused = false
        silentSince = nil
        samplesNotRunning = 0
        if onLiveAudio {
            waitForLiveAudio()
        } else if !recorder.resume() {
            // The recorder's file is left alone. If the live audio was being written, it can carry on.
            guard live.backup.frames > 0 else {
                await recorderStopped(recordingNoteId)
                return
            }
            keepFromLiveAudio(from: live.backup.secondsWritten)
            waitForLiveAudio()
        }
        UsageLog.shared.action("record.resume")
        startLive(localeId: recordingLocaleId)
    }

    // MARK: A recorder that stopped by itself

    /// How many readings in a row (80 ms apart, about a second) find the recorder not running before anything
    /// is done: a call also stops it, and its own notification must get there first. Also how long the live
    /// audio may go without growing before it is taken as stopped too.
    static let samplesBeforeStopped = 12
    /// How long the live audio has to start again after a pause (about five seconds).
    static let samplesToStartAgain = 60
    static let liveAudioNotice = "The recorder stopped. The recording is being kept from the live audio: finish when you are ready."
    private var samplesNotRunning = 0
    /// The recorder has stopped and the live audio is carrying the recording.
    private var onLiveAudio = false
    private var framesSeen: Int64 = 0
    private var samplesWithoutFrames = 0
    private var framesGrew = false
    /// How far into the live audio the recorder was found to have stopped.
    private var secondsWhenStopped = 0.0
    /// The step that says live audio is kept with the note and is not in its transcript.
    static let audioStep = "Audio"
    /// Said of a note whose live audio is not in its audio: on the screen, and in the note's run.
    static let keptApart = "Some audio is kept with this note but is not in the transcript."
    private var framePatience = 12
    /// The finishing of a recording whose recorder stopped.
    @ObservationIgnored private(set) var recorderStop: Task<Void, Never>?
    private var spaceWarning: String?
    /// The live audio's file for the take being recorded.
    var liveBackup: TapBackup { live.backup }

    /// The recorder is not writing and nobody asked it to stop. While the live audio is still being written
    /// (frames, not loudness: a silent room counts) the recording goes on, from that. It is finished when
    /// neither is writing, or the device is full. The recorder is never started again: `record()` on a stopped
    /// recorder begins its file afresh, over what was recorded.
    private func watchWithoutRecorder() {
        guard recorderStop == nil else { return }
        let frames = live.backup.frames
        if samplesNotRunning == 0, !onLiveAudio {
            framesSeen = frames
            secondsWhenStopped = live.backup.secondsWritten
            samplesWithoutFrames = 0
            framesGrew = false
            framePatience = Self.samplesBeforeStopped
        }
        samplesNotRunning += 1
        if frames > framesSeen {
            framesSeen = frames
            samplesWithoutFrames = 0
            framesGrew = true
            framePatience = Self.samplesBeforeStopped
        } else {
            samplesWithoutFrames += 1
        }
        guard samplesNotRunning >= Self.samplesBeforeStopped else { return }
        // The free space is not read at every reading.
        let full = samplesNotRunning % Self.samplesBeforeStopped == 0 && StorageRoom.verdict(free: freeBytes()) == .none
        if onLiveAudio {
            if full || samplesWithoutFrames >= framePatience { finishStopped() }
        } else {
            // Still being written: the take goes on from it, also when it is about to be finished for want of
            // room, so that what it has is joined on.
            let writing = framesGrew && samplesWithoutFrames < framePatience
            if writing { keepFromLiveAudio(from: secondsWhenStopped) }
            if full || !writing { finishStopped() }
        }
    }

    /// The recording goes on from the live audio. Its file is renamed, so that if the app dies now the
    /// pipeline, which may delete a leftover `engine-backup.caf`, leaves it alone.
    private func keepFromLiveAudio(from seconds: Double) {
        onLiveAudio = true
        levels = []
        // The level is no longer read from the recorder, so its silence is not what is being kept.
        microphoneSilent = false
        silentSince = nil
        notice = Self.liveAudioNotice
        if let from = live.backup.url, from.lastPathComponent != TapBackup.keptName {
            // Beside it, built the same way, so that the next start of the live words finds this file open.
            let to = from.deletingLastPathComponent().appending(path: TapBackup.keptName)
            if (try? FileManager.default.moveItem(at: from, to: to)) != nil { live.backup.moved(to: to) }
            // For a take that is never stopped: where the recorder's file ends, in this one.
            try? String(seconds).write(to: from.deletingLastPathComponent().appending(path: TapBackup.fromName),
                                       atomically: true, encoding: .utf8)
        }
        UsageLog.shared.action("record.kept-from-live-audio")
    }

    /// The live words are about to start again: give them time before the recording is taken as stopped.
    private func waitForLiveAudio() {
        framesSeen = live.backup.frames
        samplesWithoutFrames = 0
        framePatience = Self.samplesToStartAgain
    }

    private func finishStopped() {
        guard recorderStop == nil else { return }
        let id = recordingNoteId
        recorderStop = Task { await recorderStopped(id) }
    }

    /// Finishes the note `noteId` with what it has, and says so. Another recording is never finished.
    private func recorderStopped(_ noteId: String?) async {
        guard let noteId, noteId == recordingNoteId, recordingSince != nil, !recordingStarting, !recordingStopping else { return }
        UsageLog.shared.action("record.recorder-stopped")
        let recipient = recordingRecipient
        // As for a call: part of a note goes by itself only to Claude (developer).
        let sending = recipient.map { Self.sendsWhenInterrupted($0) } ?? false
        notice = nil
        let why = "The recording stopped by itself (the device may be out of space, or the microphone was lost)."
        if let stopped = await stopRecording(sending: sending) {
            sayInterrupted(stopped, for: recipient, sending: sending, because: why)
        } else {
            notice = why + " Nothing was recorded."
            sayAloud(why + " Nothing was recorded.")
        }
    }

    /// The level display, calmer (the owner, twice: too sensitive, "very noisy"): room noise below a small
    /// threshold shows as nothing, a rise is followed half way per sample and a fall a fifth of the way, so
    /// the bars move with the voice rather than with every sample.
    nonisolated static func smoothed(previous: Double, next: Double) -> Double {
        let target = next < 0.06 ? 0 : next
        let rate = target > previous ? 0.5 : 0.2
        let value = previous + (target - previous) * rate
        return value < 0.01 ? 0 : value
    }

    /// Since when the microphone has given nothing at all (true silence, not a quiet room).
    private var silentSince: Date?
    /// True when nothing at all has reached the microphone for three seconds: another app (a call,
    /// FaceTime, Siri, a car) may hold it. Three notes of pure silence came from build 0.1.72, unnoticed.
    private(set) var microphoneSilent = false
    private var liveStoppedForSilence = false
    /// The recorder wrote pure silence for more than a second while the live engine had heard sound: it lost
    /// the microphone for part of the take, so the engine's backup may hold the only copy of some of it.
    private var recorderDroppedOut = false
    /// The loudest the recorder's meter read during this take: below -100 dB it wrote nothing but zeros.
    private var loudestDecibels: Double = -160
    /// The microphone the recording started on, as the audio session named it.
    private var inputRoute = ""
    /// The live engine has heard sound in this take (its backup has more than a very quiet room).
    private var engineHearsSound: Bool { live.backup.peak > 0.001 }

    func pushLevel() {
        guard recordingSince != nil, !paused else { return }
        if !recordingStarting, !recordingStopping {
            if onLiveAudio || !recorder.isRecording {
                watchWithoutRecorder()
                return
            }
            samplesNotRunning = 0
        }
        let decibels = recorder.decibels()
        loudestDecibels = max(loudestDecibels, decibels)
        let raw = VoiceRecorder.level(decibels: decibels)
        if decibels > -120 { silentSince = nil; microphoneSilent = false }
        else if silentSince == nil { silentSince = Date() }
        else if engineHearsSound {
            // The recorder is silent but the live engine hears: its backup is the recording now, so the
            // engine keeps running and the note is made from the backup when it stops.
            if let since = silentSince, Date().timeIntervalSince(since) > 1 { recorderDroppedOut = true }
            if !liveStoppedForSilence && liveNote.isEmpty {
                liveNote = "The recording is being kept from the live audio."
                UsageLog.shared.action("record.recorder-silent-engine-hears")
            }
        }
        else if let since = silentSince, Date().timeIntervalSince(since) > 3, !microphoneSilent {
            microphoneSilent = true
            UsageLog.shared.action("record.silent-microphone")
            // The recording matters more than the preview. Every silent note so far was made while the live
            // words were running (en-US, the owner's iPhone): the preview's audio engine may hold the input
            // the recorder needs. Stop the preview and keep recording; if sound comes back, the warning goes.
            if !liveStoppedForSilence {
                liveStoppedForSilence = true
                Task { [live] in await live.stop() }
                liveNote = "Live words stopped so that the recording gets the microphone."
                liveSettled = ""; liveVolatile = ""
                UsageLog.shared.action("record.live-stopped-for-silence")
            }
        }
        levels.append(Self.smoothed(previous: levels.last ?? 0, next: raw))
        if levels.count > Self.levelCount { levels.removeFirst(levels.count - Self.levelCount) }
    }

    /// Whether a recording for this recipient is sent by itself when a call or Siri cuts it off: only the
    /// built-in Claude (developer) lane, never a contact.
    nonisolated static func sendsWhenInterrupted(_ recipient: Recipient) -> Bool {
        recipient.link == DeveloperLane.builtInLink
    }

    /// Who the recording being made is for now: someone else, or nobody (nil, "Just me"). Once it is being
    /// finished this does nothing, so it goes to whoever was shown when Send was pressed.
    func redirectRecording(to recipient: Recipient?) {
        guard let id = recordingNoteId, !recordingStopping else { return }
        recordingRecipient = recipient
        store.setHeldFor(id, recipient?.name)
    }

    /// The contact the recording is for has been removed: it is now for nobody, never for someone else.
    func dropRecipient(unlessIn known: [Recipient]) {
        guard !recordingStopping, let to = recordingRecipient, !known.contains(where: { $0.link == to.link }) else { return }
        redirectRecording(to: nil)
        notice = "\(to.name) was removed from Contacts, so this recording is now just for you."
    }

    /// Recording, starting to or stopping.
    var microphoneInUse: Bool { recordingStarting || recordingStopping || recordingNoteId != nil }

    /// True for the note being recorded now, or whose recording is just starting.
    func isRecordingNote(_ noteId: String) -> Bool { noteId == recordingNoteId || noteId == startingNoteId }

    /// Recording, being written up or waiting its turn: whatever its mark says, it was not interrupted.
    func isUnderWay(_ noteId: String) -> Bool { isRecordingNote(noteId) || workingText(for: noteId) != nil }

    /// Stops the recording and starts the transcript and debrief. The note has been in the library
    /// since the recording began. Returns its id at once, so the screen can show it while it fills in.
    func stopRecording(sending: Bool = true) async -> String? {
        // A second finish while the first is still closing the microphone has nothing more to do.
        guard !recordingStopping else { return nil }
        // A finish while the recording is still starting: it stops as soon as it has started.
        if recordingStarting {
            // Asked twice, by a person and by a call: a cut-off note is not sent if either says not to.
            stopWhenStarted = (stopWhenStarted ?? true) && sending
            return nil
        }
        // Nothing is being recorded (a repeat finish after the note was handed on): nothing to say.
        guard recordingNoteId != nil else {
            UsageLog.shared.action("record.stop-nothing-recorded")
            return nil
        }
        recordingStopping = true
        defer { recordingStopping = false }
        meter?.cancel()
        meter = nil
        liveRun += 1
        // A warning about space is about the recording being made.
        if let spaceWarning, notice == spaceWarning { notice = nil }
        if notice == Self.liveAudioNotice { notice = nil }
        // Only for a take that went on from the live audio; every other is dealt with as it always was.
        let takeSeconds = onLiveAudio ? recordedSeconds : nil
        await live.stop()
        recorder.stop()
        let backup = live.backup.finish()
        recordingSince = nil
        paused = false; pausedAt = nil; liveCarry = ""
        RemoteControl.end()
        let recipient = recordingRecipient
        recordingRecipient = nil
        guard let id = recordingNoteId else {
            failure = "Nothing was recorded."
            UsageLog.shared.action("record.stop-nothing-recorded")
            return nil
        }
        UsageLog.shared.action("record.stopped", detail: "loudest \(String(format: "%.0f", loudestDecibels)) dB, sending \(sending)")
        recordingNoteId = nil
        var check = String(format: "recorder loudest %.0f dB", loudestDecibels)
        if let backup {
            check += String(format: "; live engine peak %.4f", backup.peak)
            check += keepFromBackup(backup, noteId: id, takeSeconds: takeSeconds)
        } else {
            check += "; no live engine audio" + (liveNote.isEmpty ? "" : " (\(liveNote))")
        }
        check += "; input " + inputRoute
        if var run = store.note(id)?.run, let note = store.note(id) {
            run.microphoneCheck = check
            store.update(id, run: run, processing: note.processing)
        }
        guard store.audioURL(for: id) != nil else {
            // Nothing was recorded, so there is nothing to send: the recipient goes with the empty note.
            store.delete(id)
            failure = attachment.isEmpty ? "Nothing was recorded."
                : "Nothing was recorded, so the picture or line added to it was not kept."
            attachment = RecordingAttachment()
            // Anything that waited for the recording to end takes its turn.
            startNext()
            return nil
        }
        // Written down before the picture is encoded: if the app is killed in between, who it was for is kept,
        // and the marker holds the send back rather than letting the note go without the picture.
        if !attachment.isEmpty { store.expectAttachment(id) }
        let to = sending ? recipient : nil
        if let to, to.lane != nil { store.setPendingSend(id, to) }
        // Before the note is put in line or sent: what goes with it is on disk by then.
        let kept = keepAttachment(with: id)
        enqueue(id)
        keepScreenAwake(for: id)
        // Sent the moment it is written up, however the recording ended (audit M3).
        if let to {
            if !kept || store.isMissingAttachment(id) { holdSend(id) } else { send(noteId: id, to: to) }
        }
        return id
    }

    /// Decides what the live engine's backup is for once a take has stopped (`TapBackup.keep`), does it, and
    /// says what was done, for the note's microphone check. The backup is deleted only when it adds nothing.
    private func keepFromBackup(_ backup: (url: URL, peak: Float), noteId id: String, takeSeconds: Double?) -> String {
        let manager = FileManager.default
        let folder = store.folderURL(for: id)
        let audio = folder.appending(path: store.note(id)?.audioName ?? "audio.wav")
        let hasAudio = manager.fileExists(atPath: audio.path)
        // A recorder that died may not have written its lengths.
        if hasAudio, takeSeconds != nil { WAVRepair.repair(fileAt: audio) }
        let recordingSeconds = hasAudio ? (try? TapBackup.seconds(in: audio)) : nil
        let decision = TapBackup.keep(recorderLoudest: hasAudio ? loudestDecibels : -160, recorderDroppedOut: recorderDroppedOut,
                                      backupPeak: backup.peak, recordingSeconds: recordingSeconds,
                                      backupSeconds: try? TapBackup.seconds(in: backup.url), takeSeconds: takeSeconds)
        switch decision {
        case .join:
            let recorderCopy = folder.appending(path: TapBackup.recorderCopyName)
            do {
                if manager.fileExists(atPath: recorderCopy.path) { try manager.removeItem(at: recorderCopy) }
                try manager.copyItem(at: audio, to: recorderCopy)
                let tail = TapBackup.tailSeconds(take: takeSeconds ?? 0, recording: recordingSeconds ?? 0,
                                                 backup: try TapBackup.seconds(in: backup.url),
                                                 recorderDroppedOut: recorderDroppedOut)
                try TapBackup.join(audio, tailOf: backup.url, seconds: tail)
                UsageLog.shared.action("record.joined")
                return keepBeside(backup.url, in: folder,
                                  why: "the recorder stopped during the take: the note is its file followed by the end of the live audio, the recorder's own file kept as \(TapBackup.recorderCopyName)")
            } catch {
                if manager.fileExists(atPath: audio.path) { try? manager.removeItem(at: recorderCopy) }
                notice = Self.keptApart
                return keepBeside(backup.url, in: folder,
                                  why: "the recorder stopped during the take and the live audio could not be joined to its file (\(error.localizedDescription)). \(Self.keptApart)")
            }
        case .discard:
            try? manager.removeItem(at: backup.url)
            return ""
        case .replace:
            // The recorder wrote only zeros but the live engine heard sound: make the note from what it heard.
            do {
                try TapBackup.replace(audio, with: backup.url)
                try? manager.removeItem(at: backup.url)
                UsageLog.shared.action("record.rescued-from-engine")
                return "; rescued from the live audio"
            } catch {
                // Kept: it may be the only copy of the sound, and the pipeline tries again when it finds it.
                UsageLog.shared.action("record.rescue-failed")
                return "; rescue failed: \(error.localizedDescription); live audio kept"
            }
        case .replaceKeepingRecording:
            let recorderCopy = folder.appending(path: TapBackup.recorderCopyName)
            do {
                if manager.fileExists(atPath: recorderCopy.path) { try manager.removeItem(at: recorderCopy) }
                try manager.copyItem(at: audio, to: recorderCopy)
                try TapBackup.replace(audio, with: backup.url)
                try? manager.removeItem(at: backup.url)
                UsageLog.shared.action("record.rescued-dropout")
                return "; the recorder lost the microphone for part of the take: made from the live audio, the recorder's own file kept as \(TapBackup.recorderCopyName)"
            } catch {
                // The note's audio is still the recorder's: the copy is not needed, the live audio is.
                if manager.fileExists(atPath: audio.path) { try? manager.removeItem(at: recorderCopy) }
                return keepBeside(backup.url, in: folder,
                                  why: "the recorder lost the microphone for part of the take and the live audio could not replace it (\(error.localizedDescription))")
            }
        case .keepBeside:
            // After a take on live audio, this is a recorder's file that could not be read.
            if takeSeconds != nil {
                notice = Self.keptApart
                return keepBeside(backup.url, in: folder, why: "the recorder's file could not be read. \(Self.keptApart)")
            }
            return keepBeside(backup.url, in: folder, why: "the recorder lost the microphone for part of the take; the live audio is shorter")
        }
    }

    /// Keeps the backup in the note's folder under a name the pipeline leaves alone, and says so.
    private func keepBeside(_ backup: URL, in folder: URL, why: String) -> String {
        let kept = folder.appending(path: TapBackup.keptName)
        // Already there, under that name: removing it first would delete the only copy.
        if backup.lastPathComponent == kept.lastPathComponent { return "; \(why), kept as \(TapBackup.keptName)" }
        do {
            if FileManager.default.fileExists(atPath: kept.path) { try FileManager.default.removeItem(at: kept) }
            try FileManager.default.moveItem(at: backup, to: kept)
            UsageLog.shared.action("record.dropout-kept")
            return "; \(why), kept as \(TapBackup.keptName)"
        } catch {
            UsageLog.shared.action("record.dropout-keep-failed")
            return "; \(why), left as \(backup.lastPathComponent)"
        }
    }

    /// Throws the recording in progress away: the audio and its note. The one way a recording is
    /// lost on purpose, so the screen asks twice before calling it.
    func discardRecording() async {
        // A recording already being finished is being kept (by Finish, a call, or a recorder that stopped):
        // a Discard that arrives then does nothing, and never deletes the note just saved.
        guard !recordingStopping, recordingNoteId != nil else { return }
        // Nothing may carry the recording on while it is being thrown away.
        recordingStopping = true
        defer { recordingStopping = false }
        meter?.cancel()
        meter = nil
        liveRun += 1
        if let spaceWarning, notice == spaceWarning { notice = nil }
        if notice == Self.liveAudioNotice { notice = nil }
        await live.stop()
        recorder.stop()
        _ = live.backup.finish()
        paused = false; pausedAt = nil; liveCarry = ""
        if let id = recordingNoteId { store.delete(id) }
        recordingNoteId = nil
        recordingRecipient = nil
        recordingSince = nil
        attachment = RecordingAttachment()
        RemoteControl.end()
        startNext()
    }

    // MARK: Importing

    /// A file picked in the Files sheet. It is copied first: the picked URL is only readable for a moment.
    func importFile(_ picked: URL, localeId: String) -> String? {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-\(UUID().uuidString).\(picked.pathExtension)")
        do {
            try FileManager.default.copyItem(at: picked, to: copy)
        } catch {
            failure = "That file could not be opened."
            return nil
        }
        let source = AudioSniffer.sourceLine(name: picked.lastPathComponent, container: AudioSniffer.sniff(fileAt: copy))
        let id = begin(audioAt: copy, source: source, localeId: localeId)
        if id != nil {
            CreditLedger.shared.charge(.importFile, noteId: id)
        } else {
            // Not kept: the picked file is still where it was, so the copy is not needed.
            try? FileManager.default.removeItem(at: copy)
        }
        return id
    }

    // MARK: From the share sheet

    /// Takes every voice note waiting in the share inbox (put there by the share extension) into the library,
    /// one note each, in the order shared, and puts them in line for the pipeline: transcript, debrief, then
    /// saving or sending as the settings say (`onNoteReady`). A parcel leaves the inbox only once its note is
    /// written, so a file is never lost; if the app stops in between, the next opening may make the note twice,
    /// never zero times. One that cannot be read does not stop the others.
    @discardableResult
    func takeShared(from inbox: ShareInbox, localeId: String, shelf: ShareShelf? = nil, now: Date = Date()) -> [String] {
        var made: [String] = []
        let waiting = inbox.waiting()
        for (index, entry) in waiting.enumerated() {
            let (parcel, file) = entry
            var ext = file.pathExtension.lowercased()
            if ext.isEmpty { ext = OggOpus.looksLikeOgg(fileAt: file) ? "opus" : "m4a" }
            let copy = FileManager.default.temporaryDirectory.appending(path: "shared-\(parcel.id).\(ext)")
            try? FileManager.default.removeItem(at: copy)
            do {
                try FileManager.default.copyItem(at: file, to: copy)
            } catch {
                failure = "A shared voice note (\(parcel.originalName)) could not be read. It is kept and will be tried again."
                continue
            }
            let source = AudioSniffer.sourceLine(name: parcel.originalName, container: AudioSniffer.sniff(fileAt: copy), prefix: Received.sourcePrefix)
            let mine = parcel.mine == true
            let from = mine ? nil : ShareAppRecord.tidy(parcel.from)
            // The sheet's choice, else the one remembered for this name, else Record's.
            let remembered = from.flatMap { shelf?.read()?.sender(named: $0)?.localeId }
            let language = parcel.localeId ?? remembered ?? localeId
            let told = parcel.told.flatMap(ShareTold.init(rawValue:))
            let received = ReceivedNote(sharedAt: parcel.receivedAt, from: from, onlineByItself: told?.mayGoOnline == true,
                                        mine: mine ? true : nil)
            // A second apart, so that the library keeps the order they were shared in.
            let created = now.addingTimeInterval(Double(index - (waiting.count - 1)))
            guard let note = store.create(audioAt: copy, source: source, localeId: language, now: created,
                                          received: received, transcriptOnly: parcel.transcriptOnly == true) else {
                try? FileManager.default.removeItem(at: copy)
                failure = store.problem ?? "A shared voice note could not be kept. It will be tried again."
                continue
            }
            // Before the parcel goes, so that the choice made on the share sheet is not lost.
            if let project = parcel.projectId { store.addToProject([note.id], project) }
            inbox.remove(parcel.id)
            shelf?.change {
                $0.remember(sender: from, localeId: language)
                $0.remember(language: language)
            }
            CreditLedger.shared.charge(.importFile, noteId: note.id)
            enqueue(note.id)
            made.append(note.id)
        }
        if !made.isEmpty {
            notice = made.count == 1
                ? "A voice note shared from another app is in the library and is being written up."
                : "\(made.count) voice notes shared from other apps are in the library and are being written up."
        }
        return made
    }

    /// Keeps the audio as a new note, then processes it without making the caller wait.
    private func begin(audioAt url: URL, source: String, localeId: String) -> String? {
        guard let note = store.create(audioAt: url, source: source, localeId: localeId) else {
            failure = store.problem ?? "The recording could not be kept."
            return nil
        }
        enqueue(note.id)
        return note.id
    }

    /// Transcribes and debriefs a note again from its kept audio: for a note that was interrupted,
    /// or after changing the language or switching Apple Intelligence on.
    func reprocess(_ noteId: String, localeId: String, asked: Bool = true) {
        guard noteId != recordingNoteId, !isBusyWith(noteId), var run = store.note(noteId)?.run else { return }
        if asked { askedRuns[noteId] = Date() }
        // What the note holds now is kept until the new run has words (NoteStore.keepEarlierRun).
        store.keepEarlierRun(noteId)
        run = DebriefRun(source: run.source, localeId: localeId)
        run.microphoneCheck = store.note(noteId)?.run.microphoneCheck
        store.update(noteId, run: run, processing: true)
        enqueue(noteId)
        if asked { keepScreenAwake(for: noteId) }
    }

    /// "Transcribe now" on a note whose transcript failed. It is run as a note just made would be, so nothing
    /// goes online that would not have then.
    func transcribeNow(_ noteId: String, localeId: String) {
        reprocess(noteId, localeId: localeId, asked: false)
        keepScreenAwake(for: noteId)
    }

    /// Notes cut off by the app closing or dying while they were being written up are put back in line,
    /// once each (audit M4). The try is written down first: a note that crashes the app again is not
    /// tried a second time at the next launch, and stays in the library for a manual "Transcribe".
    func resumeInterrupted() {
        let ids = InterruptedNotes.toResume(store.notes) { [store] in store.audioURL(for: $0) != nil }
        for id in ids where id != recordingNoteId && !isBusyWith(id) {
            guard let note = store.note(id) else { continue }
            store.markResumeAttempt(id)
            reprocess(id, localeId: note.run.localeId, asked: false)
        }
        // Debriefs that waited for a connection, once the network watcher has had time to say there is one.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.retryOnlineDebriefs()
        }
    }

    /// Whether a note may be deleted now: not while it is being recorded, written up, waiting its turn
    /// or compressed (audit M1).
    func canDelete(_ noteId: String) -> Bool {
        !isBusyWith(noteId) && !compressing.contains(noteId)
    }

    /// Puts a note in line for the pipeline, and starts it if nothing is being written up.
    private func enqueue(_ noteId: String) {
        guard !waiting.contains(noteId), !(noteId == currentNoteId && working != nil) else { return }
        if isAutomatic(noteId) {
            waiting.append(noteId)
        } else {
            waiting.insert(noteId, at: waiting.firstIndex(where: { isAutomatic($0) }) ?? waiting.endIndex)
        }
        startNext()
    }

    private func startNext() {
        guard working == nil, let first = waiting.first else { return }
        // A debrief tried by itself does not start while a recording is made: that note's transcript comes first.
        if isAutomatic(first), recordingNoteId != nil { return }
        let next = waiting.removeFirst()
        currentNoteId = next
        working = debriefJobs[next] != nil ? "Writing the debrief" : "Transcribing"
        workChanged()
        Task { await process(noteId: next) }
    }

    /// The pipeline has finished with the current note: take the next one waiting.
    private func doneProcessing() {
        // A note that was run again keeps its earlier work if the new run found no words.
        if let id = currentNoteId { store.settleEarlierRun(id); askedRuns[id] = nil }
        working = nil
        debriefingOn = nil
        startNext()
        workChanged()
    }

    // MARK: The pipeline

    private func process(noteId: String) async {
        if let job = debriefJobs[noteId] {
            await writeDebriefOnly(noteId: noteId, job: job)
            return
        }
        guard let original = store.note(noteId) else {
            doneProcessing()
            return
        }
        guard var url = store.audioURL(for: noteId) else {
            // No audio at all: say so and stop marking it as in progress (audit L3).
            var run = original.run
            run.steps.append(StepRecord(name: "File", outcome: .failed, seconds: 0, note: "No audio"))
            store.update(noteId, run: run, processing: false)
            queuedSends[noteId] = nil; queuedLanes[noteId] = nil
            doneProcessing()
            return
        }
        // A take that was never stopped (no microphone check was written): the live audio that carried it, or
        // that reaches past the recorder's file, is joined on.
        if original.run.microphoneCheck == nil {
            let recording = url
            let recovery = await Task.detached(priority: .userInitiated) { TapBackup.recover(recording: recording) }.value
            if recovery != .nothing, var run = store.note(noteId)?.run {
                run.microphoneCheck = recovery == .joined
                    ? "made from the recorder's file and the live audio after an interruption; originals kept"
                    : Self.keptApart
                store.update(noteId, run: run, processing: true)
                if recovery == .keptApart { notice = Self.keptApart }
                UsageLog.shared.action(recovery == .joined ? "record.joined-after-interruption" : "record.kept-apart")
            }
        }
        // A take cut off by the app dying: if the recorder wrote silence but the live engine's backup heard
        // sound, the backup becomes the recording (audit M5). Either way the backup is then removed.
        let backup = store.folderURL(for: noteId).appending(path: "engine-backup.caf")
        if FileManager.default.fileExists(atPath: backup.path) {
            let wav = url
            // The backup is removed only when it is not needed: the rescue worked, the backup is silent, or it
            // is no longer than a recording that has sound. If reading or replacing fails, it is kept.
            let outcome = await Task.detached(priority: .userInitiated) { () -> String? in
                guard wav.pathExtension.lowercased() == "wav",
                      let wavPeak = try? TapBackup.loudest(in: wav),
                      let backupPeak = try? TapBackup.loudest(in: backup) else {
                    return "live audio found after an interruption could not be read; kept"
                }
                guard TapBackup.shouldRescue(recordingPeak: wavPeak, backupPeak: backupPeak) else {
                    // The recording has sound (or the backup has none). The backup goes only if it adds
                    // nothing: silent, or no longer than the recording. A longer one may hold the only copy
                    // of a tail the recorder never wrote, and is kept.
                    let longer = backupPeak > 0.001
                        && !TapBackup.isDuplicate(recordingSeconds: (try? TapBackup.seconds(in: wav)) ?? 0,
                                                  backupSeconds: (try? TapBackup.seconds(in: backup)) ?? 0)
                    if longer { return "live audio found after an interruption is longer than the recording; kept" }
                    try? FileManager.default.removeItem(at: backup)
                    return nil
                }
                do {
                    try TapBackup.replace(wav, with: backup)
                    try? FileManager.default.removeItem(at: backup)
                    return "rescued from the live audio after an interruption"
                } catch {
                    return "rescue from the live audio failed (\(error.localizedDescription)); kept"
                }
            }.value
            if let outcome, var run = store.note(noteId)?.run {
                run.microphoneCheck = (run.microphoneCheck.map { $0 + "; " } ?? "") + outcome
                store.update(noteId, run: run, processing: true)
                UsageLog.shared.action(outcome.hasPrefix("rescued") ? "record.rescued-after-interruption" : "record.rescue-after-interruption-failed")
            }
        }
        let note = store.note(noteId) ?? original
        let localeId = note.run.localeId
        var current = DebriefRun(source: note.run.source, localeId: localeId)
        current.microphoneCheck = note.run.microphoneCheck   // measured while recording; the pipeline keeps it
        if current.microphoneCheck?.contains(Self.keptApart) == true {
            current.steps.append(StepRecord(name: Self.audioStep, outcome: .degraded, seconds: 0, note: Self.keptApart))
        }

        // 0. Reading the file (AudioIntake): what it is, from its bytes. WhatsApp's Ogg Opus is decoded on the
        // device, and a video's soundtrack (or anything else AVFoundation reads but the pipeline cannot) is
        // taken out, into `audio.wav` in the note's folder, which then takes the original's place (and is
        // compressed to .m4a once the note is finished, like a recording). The original is removed only after
        // the WAV is written in full; if reading fails it stays, and the note says why. A recording made here
        // is a WAV already and passes straight through.
        if url.pathExtension.lowercased() != "wav" || AudioSniffer.sniff(fileAt: url) != .wave {
            working = "Reading the file"
            let started = Date()
            // Never write over the original (a file named .wav that is not WAV inside).
            let wavName = url.lastPathComponent == "audio.wav" ? "audio-read.wav" : "audio.wav"
            let wav = store.folderURL(for: noteId).appending(path: wavName)
            let source = url
            let result = await Task.detached(priority: .userInitiated) { () -> Result<AudioIntake.Prepared, Error> in
                do {
                    return .success(try await AudioIntake.prepare(source, wav: wav) { done in
                        Task { @MainActor [weak self] in self?.setWorking("Taking the sound out: \(Int(done * 100))%") }
                    })
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let prepared):
                if let made = prepared.wav {
                    store.replaceAudio(noteId, with: made.lastPathComponent)
                    url = made
                }
                current.steps.append(StepRecord(name: "File", outcome: .done, seconds: Date().timeIntervalSince(started),
                                                note: prepared.summary))
            case .failure(let error):
                current.steps.append(StepRecord(name: "File", outcome: .failed, seconds: Date().timeIntervalSince(started),
                                                note: error.localizedDescription))
                store.update(noteId, run: current, processing: false)
                // A send waiting on this note cannot happen: say so rather than wait forever (audit L2).
                queuedSends[noteId] = nil; queuedLanes[noteId] = nil
                if let pending = store.note(noteId)?.pendingSend {
                    store.setPendingSend(noteId, pending, problem: "the file could not be read")
                }
                doneProcessing()
                return
            }
        }
        current.audioSeconds = SpeechFileTranscriber.audioSeconds(url: url)
        UsageLog.shared.action("note.process.start", detail: note.run.source == "Recorded here" ? "recorded here" : "imported")
        /// Writes the run to the library; `finished` ends the note's processing and frees the recorder.
        func publish(finished: Bool = false) {
            store.update(noteId, run: current, processing: !finished)
            if finished {
                // Settled before the note is handed on (saved to a vault, sent), so what goes is what stays.
                store.settleEarlierRun(noteId)
                compressAudio(of: noteId)
                doneProcessing()
            }
        }
        publish()

        // 1. Transcript
        working = "Transcribing"
        var started = Date()
        current.steps.append(StepRecord(name: "Transcript", outcome: .running, seconds: 0, note: ""))
        UsageLog.shared.action("step.transcript.start", detail: "locale \(localeId), audio \(String(format: "%.1f", current.audioSeconds ?? 0))s")
        publish()
        do {
            let transcript = try await againIfLeft {
                try await transcribe(url, localeId) { status in
                    Task { @MainActor [weak self] in self?.setWorking(status) }
                }
            }
            current.transcript = transcript
            let note = transcript.isEmpty ? "No speech was found." : (transcript.lines.count == 1 ? "1 line" : "\(transcript.lines.count) lines")
            finish(&current, outcome: transcript.isEmpty ? .degraded : .done, since: started, note: note)
        } catch {
            finish(&current, outcome: .failed, since: started, note: error.localizedDescription)
            publish(finished: true)
            return
        }
        guard let transcript = current.transcript, !transcript.isEmpty else {
            publish(finished: true)
            return
        }
        CreditLedger.shared.charge(.transcript, quantity: current.audioSeconds ?? 0, noteId: noteId)
        publish()

        // 2. Debrief. A failure here degrades: the transcript stands on its own.
        working = "Writing the debrief"
        started = Date()
        current.steps.append(StepRecord(name: "Debrief", outcome: .running, seconds: 0, note: ""))
        UsageLog.shared.action("step.debrief.start")
        publish()
        // A note made for someone (a contact, an agent) goes as soon as its transcript is ready: they read
        // the transcript, and the debrief more than doubled the wait (the owner, 14 November 2026: "it is
        // taking too long, breaking the mojo, and you don't need it").
        if let recipient = store.note(noteId)?.pendingSend {
            finish(&current, outcome: .degraded, since: started,
                   note: "Not written: the note was for \(recipient.name), who reads the transcript.")
            publish(finished: true)
            return
        }
        let words = DebriefPrompt.wordCount(transcript.lines)
        if words < DebriefPrompt.minimumWords {
            finish(&current, outcome: .degraded, since: started,
                   note: "Too short to summarise (\(words) words): the transcript is the whole note.")
            publish(finished: true)
            return
        }
        // "Transcript only", chosen on the share sheet: no model writes one until the person asks
        // for the debrief itself. Running the note again, in another language for one, is not that.
        if store.note(noteId)?.keepsReceivedWordsOnly == true {
            finish(&current, outcome: .degraded, since: started,
                   note: "Not written: you chose the transcript only for this voice note.")
            publish(finished: true)
            return
        }
        // Apple's model when it is there; else the local model, if the person downloaded it (issue 054).
        let choice = debriefChoice()
        current.modelTier = choice.tier.rawValue
        guard let contextSize = choice.contextSize else {
            finish(&current, outcome: .degraded, since: started, note: choice.reason)
            publish(finished: true)
            return
        }
        // Nothing goes online that Details (`OnlineWords`) says does not. Read from the store now, not earlier.
        let askedAt = askedRuns[noteId]
        if choice.tier == .online, let why = onlineRefusal(noteId, askedAt: askedAt) {
            finish(&current, outcome: .degraded, since: started, note: why)
            publish(finished: true)
            return
        }
        current.modelContextSize = contextSize
        if choice.tier == .online {
            // Asked before and never heard back (the app was closed or put to sleep): it may have been counted.
            if askedAt == nil, store.note(noteId)?.onlineUnanswered == true {
                finish(&current, outcome: .degraded, since: started, note: Self.notAskedAgain)
                publish(finished: true)
                return
            }
            store.setOnlineUnanswered(noteId, true)
        }
        let written = await composeDebrief(of: transcript, tier: choice.tier, contextSize: contextSize,
                                           noteId: noteId, askedAt: askedAt)
        if choice.tier == .online { store.setOnlineUnanswered(noteId, false) }
        apply(written, tier: choice.tier, to: &current, since: started, noteId: noteId)
        publish(finished: true)
        if written.text != nil { store.setDebriefWords(noteId, written.words) }
        if choice.tier == .online, let error = written.error, !(error is OnlineRefusal) {
            store.setDebriefWait(noteId, DebriefWait(message: error.localizedDescription, offline: Self.isOffline(error),
                                                     askedAt: askedAt))
        }
    }

    static let notAskedAgain = "Not written online again by itself: the app was closed or put to sleep before an answer came, so the request may have been counted."

    private struct OnlineRefusal: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    /// Why this note's words may not go online now (`OnlineRule`), from the note as it is this moment.
    private func onlineRefusal(_ noteId: String, askedAt: Date?) -> String? {
        guard let note = store.note(noteId) else { return "Not written: the note is no longer on this device." }
        return OnlineRule.refusal(note, askedAt: askedAt, consentSince: OnlineDebriefConsent.since(consentDefaults))
    }

    /// What asking for a debrief gave: the text, or why there is none.
    private struct Written {
        var sections = 0
        var text: String?
        var error: (any Error)?
        var onlineModel: String?
        var localStats: LocalRunStats?
        /// Requests made to shorten the text first, and whether one of their answers was cut off.
        var shortening = 0
        var shorteningCut = false
        /// The words it was asked from (`InfographicWords.fingerprint`).
        var words = ""
    }

    /// Asks the chosen model for the debrief of a transcript, in parts when it is long.
    private func composeDebrief(of transcript: Transcript, tier: DebriefTier, contextSize: Int,
                                noteId: String, askedAt: Date?) async -> Written {
        var written = Written()
        // The words as the note shows them, so that a name is spelled right. The stored transcript is not touched.
        let terms = yourWords()
        let note = store.note(noteId)
        let rules = WordRules(terms: terms).forNote(fixes: note?.fixes ?? [:], kept: note?.keptAsHeard ?? [])
        let shown = ShownWords.make(transcript.lines, fixes: [:], keptKeys: [], rules: rules)
        written.words = InfographicWords.fingerprint(shown.lines)
        let names = WordPrompt.relevant(terms, in: shown.lines)
        let listed = WordPrompt.block(names)
        // The lines shown, so that what is sent, what is read on screen and the fingerprint are one.
        let asRead = Transcript(localeId: transcript.localeId, lines: shown.lines)
        debriefingOn = tier
        let hub = LocalModelHub.shared
        var localRuns: [LocalRunStats] = []
        var onlineModel: String?
        if tier == .local { await hub.begin() }  // waits while a test or another note holds the model
        func ask(_ question: String) async throws -> String {
            let prompt = WordPrompt.adding(names, to: question)
            if tier == .online {
                // Not started when iOS is about to put the app to sleep: it could be counted and never heard.
                while hold.ranOut && appIsAway() { try await Task.sleep(for: .seconds(1)) }
                // Before every request, so that a note sent to someone between two parts stops there.
                // `respond` may make several (a long text is shortened first), so it asks before each of them.
                let reply = try await OnlineDebrief.respond(to: prompt, transport: onlineTransport, defaults: consentDefaults) { @MainActor in
                    if let why = self.onlineRefusal(noteId, askedAt: askedAt) { throw OnlineRefusal(why: why) }
                }
                onlineModel = reply.model
                written.shortening += reply.shorteningRequests
                written.shorteningCut = written.shorteningCut || reply.cutOff
                return reply.text
            }
            guard tier == .local else { return try await againIfLeft { try await OnDeviceModel.respond(to: prompt) } }
            // The local model cannot run away from the screen: it waits for the app to be back in front.
            while !appIsInFront() { try await Task.sleep(for: .seconds(1)) }
            let reply = try await hub.respond(to: prompt)
            localRuns.append(reply.stats)
            return reply.text
        }
        // A voice note from another person is somebody else's words, and is asked about differently.
        let received = store.note(noteId)?.isReceived == true
        do {
            let voice = DebriefPrompt.voice(forLocale: asRead.localeId)
            let budget = max(1500, Chunker.characterBudget(contextSize: contextSize) - listed.count)
            // Online, the request has a size in bytes too: cut by that, rather than shorten the text later.
            let chunks = Chunker.chunks(asRead.lines, budget: budget,
                                        byteBudget: tier == .online ? OnlineDebriefFacts.partBytes - listed.utf8.count : .max)
            written.sections = chunks.count
            if chunks.count <= 1 {
                written.text = try await ask(received
                    ? DebriefPrompt.receivedDebrief(transcript: asRead.timedText, voice: voice)
                    : DebriefPrompt.debrief(transcript: asRead.timedText, voice: voice))
            } else {
                var notes: [String] = []
                for (index, chunk) in chunks.enumerated() {
                    setWorking("Reading part \(index + 1) of \(chunks.count)")
                    let text = Transcript.timedText(chunk)
                    let prompt = received
                        ? DebriefPrompt.receivedNotes(section: index + 1, of: chunks.count, transcript: text, voice: voice)
                        : DebriefPrompt.notes(section: index + 1, of: chunks.count, transcript: text, voice: voice)
                    let part = try await ask(prompt)
                    notes.append("Part \(index + 1):\n" + part)
                }
                setWorking("Writing the debrief")
                let joined = notes.joined(separator: "\n\n")
                written.text = try await ask(received
                    ? DebriefPrompt.receivedMerge(notes: joined, voice: voice)
                    : DebriefPrompt.merge(notes: joined, voice: voice))
            }
        } catch {
            written.error = error
        }
        written.onlineModel = onlineModel
        written.localStats = LocalRunStats.combine(localRuns)
        if tier == .local { await hub.finished() }
        return written
    }

    /// Puts what was written, or why nothing was, into the run whose last step is the debrief.
    private func apply(_ written: Written, tier: DebriefTier, to run: inout DebriefRun, since started: Date, noteId: String) {
        run.sections = written.sections
        guard let debrief = written.text else {
            run.localStats = written.localStats
            finish(&run, outcome: .degraded, since: started, note: written.error?.localizedDescription ?? "No answer.")
            return
        }
        run.debrief = debrief
        CreditLedger.shared.charge(.debrief, noteId: noteId)
        let received = store.note(noteId)?.isReceived == true
        run.debriefHasAllSections = DebriefPrompt.hasAllSections(debrief, of: received ? DebriefPrompt.receivedSections : DebriefPrompt.sections)
        run.onlineShortening = nil
        run.onlineShorteningCut = nil
        var note = OnlineDebrief.requestsText(parts: written.sections, shortening: written.shortening)
        if tier == .online {
            note += "; written online by \(written.onlineModel ?? OnlineDebriefFacts.modelName), only the transcript was sent"
            note += OnlineDebrief.shorteningText(requests: written.shortening, cut: written.shorteningCut)
            if written.shortening > 0 {
                run.onlineShortening = written.shortening
                run.onlineShorteningCut = written.shorteningCut
            }
        }
        if tier == .local, let stats = written.localStats {
            run.localStats = stats
            note += String(format: "; local model, loaded in %.1f s, ", stats.loadSeconds) + stats.speedText
        }
        finish(&run, outcome: run.debriefHasAllSections ? .done : .degraded, since: started,
               note: run.debriefHasAllSections ? note : note + "; the model did not keep the headings")
    }

    nonisolated static func isOffline(_ error: any Error) -> Bool {
        (error as? OnlineDebriefError) == .offline
    }

    // MARK: A debrief for a note that already has its words

    private struct DebriefJob {
        var askedAt: Date?
        /// Tried by itself, not pressed for.
        var automatic: Bool
        /// When the try was asked for.
        var at: Date
    }

    private func isAutomatic(_ noteId: String) -> Bool { debriefJobs[noteId]?.automatic == true }

    /// True while a note is only having its debrief written: the rest of its page stays as it is.
    func isWritingOnlyTheDebrief(_ noteId: String) -> Bool { debriefJobs[noteId] != nil }

    /// Writes a debrief from the transcript the note has, without transcribing again. It takes its turn in
    /// the same line as every other note. A debrief the note has is replaced only when the new one arrives.
    /// Only ever called from a button the person pressed.
    @discardableResult
    func writeDebrief(_ noteId: String) -> Bool {
        guard let note = store.note(noteId), !note.processing, !isBusyWith(noteId), note.hasEnoughWordsForDebrief else { return false }
        // A note for a person is not debriefed online; Apple's model and the local model may still write it.
        if note.isForAPerson, debriefChoice().tier == .online { return false }
        store.keepTranscriptOnly(noteId, false)
        debriefJobs[noteId] = DebriefJob(askedAt: Date(), automatic: false, at: Date())
        enqueue(noteId)
        keepScreenAwake(for: noteId)
        return true
    }

    /// Debriefs that failed for want of a connection, tried again (`DebriefRetry`), oldest first, behind
    /// anything else in line. Called when the network comes back and after the app is opened.
    func retryOnlineDebriefs(now: Date = Date()) {
        retryLater?.cancel()
        retryLater = nil
        guard isOnline(), let since = OnlineDebriefConsent.since(consentDefaults), debriefChoice().tier == .online else { return }
        var next: Date?
        for note in store.notes.sorted(by: { $0.createdAt < $1.createdAt })
        where DebriefRetry.isEligible(note, consentSince: since) && !isBusyWith(note.id) {
            guard DebriefRetry.isDue(note, consentSince: since, now: now) else {
                if let due = note.debriefWait?.lastTry?.addingTimeInterval(DebriefRetry.gap) { next = min(next ?? due, due) }
                continue
            }
            debriefJobs[note.id] = DebriefJob(askedAt: note.debriefWait?.askedAt, automatic: true, at: now)
            enqueue(note.id)
        }
        if let next {
            let seconds = max(1, next.timeIntervalSince(now))
            retryLater = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.retryOnlineDebriefs()
            }
        }
        startNext()
    }

    /// The connection is not back after all: the other tries made by themselves leave the line uncounted.
    private func dropAutomaticJobs() {
        let dropped = waiting.filter { isAutomatic($0) }
        waiting.removeAll { dropped.contains($0) }
        for id in dropped { debriefJobs[id] = nil }
    }

    private func writeDebriefOnly(noteId: String, job: DebriefJob) async {
        defer {
            debriefJobs[noteId] = nil
            doneProcessing()
        }
        guard let note = store.note(noteId), let transcript = note.run.transcript else { return }
        working = "Writing the debrief"
        let choice = debriefChoice()
        var tries = 0
        var lastTry: Date?
        if job.automatic {
            // Only ever online, only while still eligible, and counted before anything is sent.
            guard choice.tier == .online,
                  DebriefRetry.isEligible(note, consentSince: OnlineDebriefConsent.since(consentDefaults)),
                  var wait = note.debriefWait else { return }
            wait.tries += 1
            wait.lastTry = job.at
            store.setDebriefWait(noteId, wait)
            tries = wait.tries
            lastTry = job.at
        }
        func keepReason(_ message: String, offline: Bool) {
            store.setDebriefWait(noteId, DebriefWait(message: message, offline: offline, tries: tries,
                                                     askedAt: job.askedAt, lastTry: lastTry))
        }
        if choice.tier == .online, let why = onlineRefusal(noteId, askedAt: job.askedAt) {
            keepReason(why, offline: false)
            return
        }
        guard let contextSize = choice.contextSize else {
            keepReason(choice.reason, offline: false)
            return
        }
        var made = note.run
        made.debrief = nil
        made.localStats = nil
        made.modelTier = choice.tier.rawValue
        made.modelContextSize = contextSize
        made.steps = [StepRecord(name: "Debrief", outcome: .running, seconds: 0, note: "")]
        let started = Date()
        UsageLog.shared.action("step.debrief.start", detail: job.automatic ? "from the transcript, try \(tries)" : "from the transcript")
        if choice.tier == .online { store.setOnlineUnanswered(noteId, true) }
        let written = await composeDebrief(of: transcript, tier: choice.tier, contextSize: contextSize,
                                           noteId: noteId, askedAt: job.askedAt)
        if choice.tier == .online { store.setOnlineUnanswered(noteId, false) }
        apply(written, tier: choice.tier, to: &made, since: started, noteId: noteId)
        if let error = written.error {
            keepReason(error.localizedDescription, offline: Self.isOffline(error))
            if job.automatic, Self.isOffline(error) { dropAutomaticJobs() }
            return
        }
        // Saved to a vault as a run again is: as a new copy, if automatic saving is on.
        if store.addDebrief(noteId, from: made) {
            store.setDebriefWords(noteId, written.words)
            if let note = store.note(noteId) { tellReady(note, appIsInFront()) }
            onNoteReady?(noteId)
        }
    }

    /// Once a note is finished, its WAV recording is replaced by a small .m4a. The WAV stays if that fails.
    private func compressAudio(of noteId: String) {
        guard let wav = store.audioURL(for: noteId), wav.pathExtension.lowercased() == "wav" else {
            noteReady(noteId)
            return
        }
        let m4a = store.folderURL(for: noteId).appending(path: "audio.m4a")
        compressing.insert(noteId)
        Task {
            let done = await Task.detached(priority: .utility) { () -> Bool in
                (try? AudioCompressor.compress(wav: wav, to: m4a)) != nil
            }.value
            // A debrief being written from the words does not read the audio.
            if done, !isBusyWith(noteId) || debriefJobs[noteId] != nil { store.replaceAudio(noteId, with: "audio.m4a") }
            compressing.remove(noteId)
            noteReady(noteId)
            workChanged()
        }
    }

    /// True while this note is the one being recorded or processed: its audio must not be swapped then.
    private func isBusyWith(_ noteId: String) -> Bool {
        noteId == recordingNoteId || (noteId == currentNoteId && working != nil) || waiting.contains(noteId)
    }

    private func setWorking(_ text: String) {
        if working != nil { working = text }
    }

    private func finish(_ run: inout DebriefRun, outcome: StepRecord.Outcome, since: Date, note: String) {
        guard !run.steps.isEmpty else { return }
        let last = run.steps.count - 1
        run.steps[last].outcome = outcome
        run.steps[last].seconds = Date().timeIntervalSince(since)
        run.steps[last].note = note
        // The step's name, how it ended and how long it took: never its note, which can quote an error or a word.
        UsageLog.shared.action("step.\(run.steps[last].name.lowercased())", detail: "\(outcome.rawValue) \(String(format: "%.1f", run.steps[last].seconds))s")
    }

    /// Why the last start was refused, also while a note is being written up (when `phase` does not say).
    var startFailure: String? { failure }

    func clearFailure() {
        failure = nil
    }

    // MARK: Sending

    /// Notes waiting to be sent as soon as they are finished, and to whom: note id to recipient name.
    private(set) var queuedSends: [String: String] = [:]
    private var queuedLanes: [String: DeveloperLane] = [:]
    /// Notes whose recording is being compressed right now.
    private var compressing: Set<String> = []

    /// Sends a note to a recipient. A note that is still being recorded, transcribed or compressed is
    /// sent the moment it is finished, so the button can be pressed at once and the phone put away.
    func send(noteId: String, to recipient: Recipient) {
        guard let lane = recipient.lane, let note = store.note(noteId) else { return }
        cancelled.remove(noteId)
        // Asked for by the person, who has been told if something added to the note was not saved.
        store.stopExpectingAttachment(noteId)
        store.setPendingSend(noteId, recipient)
        // A note that is only having its debrief written is finished: it goes now, with what it has.
        if note.processing || (isBusyWith(noteId) && debriefJobs[noteId] == nil) || compressing.contains(noteId) {
            queuedLanes[noteId] = lane
            queuedSends[noteId] = recipient.name
        } else {
            startShare(noteId: noteId, lane: lane, to: recipient.name)
        }
    }

    static let missingAttachment = "the picture or line you added was not saved. To send the note without it, send it from the note"

    /// Not to go by itself: something added to it was not saved. The problem written on the note counts as well
    /// as the marker, because a full disk can refuse the marker.
    func isHeld(_ noteId: String) -> Bool {
        store.isMissingAttachment(noteId) || store.note(noteId)?.sendProblem == Self.missingAttachment
    }

    /// Keeps who the note was for and says why it has not gone.
    private func holdSend(_ noteId: String) {
        guard let note = store.note(noteId), let recipient = note.pendingSend, note.sendProblem == nil else { return }
        store.setPendingSend(noteId, recipient, problem: Self.missingAttachment)
    }

    /// "Do not send": the note, and with it its picture and line, which have no send of their own.
    func cancelQueuedSend(_ noteId: String) {
        cancelled.insert(noteId)
        store.setPendingSend(noteId, nil)
        store.setHeldFor(noteId, nil)
        queuedLanes[noteId] = nil
        queuedSends[noteId] = nil
        // A send already waiting behind another one is taken out of the line.
        outbox.removeAll { $0.noteId == noteId }
    }

    /// Notes whose send was called off since it was last asked for: a try waiting to run again stops.
    private var cancelled: Set<String> = []

    /// A note is finished and its audio is in its final form: send it if that was asked for, then tell
    /// whoever else is waiting (the automatic save to a vault).
    private func noteReady(_ noteId: String) {
        let name = queuedSends.removeValue(forKey: noteId) ?? ""
        if let lane = queuedLanes.removeValue(forKey: noteId) {
            startShare(noteId: noteId, lane: lane, to: name)
        } else if let waiting = store.note(noteId)?.pendingSend, let lane = waiting.lane {
            // Asked for before the app was last closed: send it now that the note is ready.
            if isHeld(noteId) {
                holdSend(noteId)
            } else {
                startShare(noteId: noteId, lane: lane, to: waiting.name)
            }
        }
        if let note = store.note(noteId) { tellReady(note, appIsInFront()) }
        onNoteReady?(noteId)
    }


    /// Sends the last note's audio, transcript and debrief to the developer's lane, encrypted to the
    /// developer's key. Only ever called from the button that says so.
    func share(noteId: String, lane: DeveloperLane, to name: String = "") async {
        // Sends go one at a time, in the order asked for: several notes finished and sent in quick
        // succession (issue 026) must all go, not only the first.
        outbox.append((noteId, lane, name))
        guard !draining else { return }
        draining = true
        workChanged()
        while !outbox.isEmpty {
            let job = outbox.removeFirst()
            await sendNow(noteId: job.noteId, lane: job.lane, name: job.name)
        }
        draining = false
        workChanged()
    }

    private var outbox: [(noteId: String, lane: DeveloperLane, name: String)] = []
    /// The notes whose send waits behind another one.
    var waitingSends: [String] { outbox.map(\.noteId) }
    private var watchingNetwork = false
    private var tryNowAsked = false

    /// While a send waits for its next try: try now instead. After the last try has failed: send again.
    func tryAgainNow(_ noteId: String) {
        if case .retrying = sharing(for: noteId) { tryNowAsked = true; return }
        guard let recipient = store.note(noteId)?.pendingSend else { return }
        send(noteId: noteId, to: recipient)
    }
    private var draining = false

    /// The one place a note leaves by. Replaced by tests, so that they can hold a send and count sends.
    var deliver: @Sendable (DeveloperLane, [Data], @escaping @Sendable (Int, Int) -> Void) async throws -> Void = { lane, messages, progress in
        try await lane.send(messages, onProgress: progress)
    }

    /// Who is being sent to over the network right now, for the screen that shows where work happens.
    private(set) var sendingTo: String?

    private func sendNow(noteId: String, lane: DeveloperLane, name: String) async {
        guard !cancelled.contains(noteId), let note = store.note(noteId), let url = store.audioURL(for: noteId) else { return }
        sendingTo = name.isEmpty ? "lane \(lane.vault)" : name
        defer { sendingTo = nil }
        sharingNoteId = noteId
        // Up to five tries, further apart each time, and at once when the network comes back: a send made
        // while driving through poor signal goes when the signal returns (the owner, 14 November 2026).
        var attempt = 1
        while true {
            sharing = .sending(0, 0)
            do {
                let audio = try Data(contentsOf: url)
                // Made ready afresh at each try, so a word put right while it waits goes with it.
                let messages = try sendMessages(for: withLatestFixes(note), audio: audio, audioName: url.lastPathComponent, at: Date())
                try await deliver(lane, messages) { done, total in
                    Task { @MainActor [weak self] in self?.sharing = .sending(done, total) }
                }
                sharing = .sent(messages.count)
                store.recordSend(noteId, to: name.isEmpty ? "lane \(lane.vault)" : name)
                CreditLedger.shared.charge(.send, noteId: noteId)
                UsageLog.shared.action("send.sent.try\(attempt)", detail: "\(messages.count) parts, \(audio.count) bytes of audio, to \(lane.vault == DeveloperLane.builtIn?.vault ? "built-in lane" : "contact")")
                return
            } catch {
                if cancelled.contains(noteId) { sharing = .idle; return }
                var why = error.localizedDescription
                if why.hasSuffix(".") { why.removeLast() }
                guard let wait = SendRetry.wait(before: attempt + 1), store.note(noteId)?.pendingSend != nil else {
                    let problem = attempt > 1 ? "not sent after \(attempt) tries (\(why))" : why
                    sharing = .failed(problem)
                    // Kept on the note, so the row and the briefing can say it did not go; it goes again
                    // when the network next comes back or the app next opens.
                    store.setPendingSend(noteId, store.note(noteId)?.pendingSend, problem: problem)
                    UsageLog.shared.action("send.gave-up", detail: "after \(attempt) tries, \(UsageLog.facts(of: error))")
                    return
                }
                let failedAt = Date()
                sharing = .retrying(attempt: attempt + 1, of: SendRetry.attempts, next: failedAt.addingTimeInterval(wait), why: why)
                UsageLog.shared.action("send.retry\(attempt + 1)", detail: UsageLog.facts(of: error))
                // Wait, one second at a time, until the next try is due or the network has come back.
                // Hazard: no screen offers "Do not send" during a retry. If one does, a cancel followed by a new
                // send within a second would leave this loop running with the old recipient's lane.
                let net = NetworkWatch.shared
                while Date() < failedAt.addingTimeInterval(wait) {
                    if let back = net.backOnlineAt, back > failedAt, net.online { break }
                    if cancelled.contains(noteId) { break }   // "Do not send" was pressed
                    if tryNowAsked { tryNowAsked = false; break }
                    try? await Task.sleep(for: .seconds(1))
                }
                if cancelled.contains(noteId) { sharing = .idle; return }
                attempt += 1
            }
        }
    }

    /// The note with its fixes as they are now. Not when it has been transcribed again since this send
    /// began: those fixes belong to other words.
    private func withLatestFixes(_ note: Note) -> Note {
        guard let latest = store.note(note.id), latest.run.transcript == note.run.transcript else { return note }
        var out = note
        out.fixes = latest.fixes
        out.keptAsHeard = latest.keptAsHeard
        return out
    }

    /// Everything one send of a note carries: its audio, run and clean text (with the person's words in
    /// place; the debrief as it was written), then the picture and line added while it was recorded, filed
    /// under the same note by the receiver.
    func sendMessages(for note: Note, audio: Data, audioName: String, at date: Date) throws -> [Data] {
        let rules = yourRules()
        var messages = try DeveloperLane.messages(audio: audio, audioName: audioName, run: note.runAsShown(rules), clean: note.cleanAsSent(rules),
                                                  noteId: note.id, app: AppInfo.versionLine(), at: date)
        let picture = try store.pictureURL(for: note.id).map { try Data(contentsOf: $0) }
        let line = store.line(for: note.id)
        if picture != nil || line != nil {
            messages += try DeveloperLane.imageMessages(image: picture ?? Data(), imageName: "screenshot.jpg", caption: line ?? "",
                                                        id: note.id, app: AppInfo.versionLine(), at: date)
        }
        return messages
    }

    private func resumePendingSends() {
        if !watchingNetwork {
            watchingNetwork = true
            NetworkWatch.shared.onBackOnline.append { [weak self] in
                self?.resumePendingSends()
                self?.retryOnlineDebriefs()
            }
        }
        for note in store.notes where note.pendingSend != nil && !note.processing {
            // Not one that is being sent or waiting its turn already.
            guard note.id != sharingNoteId || !draining, !outbox.contains(where: { $0.noteId == note.id }) else { continue }
            if isHeld(note.id) { holdSend(note.id); continue }
            if let recipient = note.pendingSend, let lane = recipient.lane {
                startShare(noteId: note.id, lane: lane, to: recipient.name)
            }
        }
    }

    /// The sending state as it applies to one note.
    func sharing(for noteId: String) -> Sharing {
        noteId == sharingNoteId ? sharing : .idle
    }
}

#if DEBUG
// A seam for the screenshots (issue 016, owned by the work/screens session). The states below are
// private(set), so sample values have to be set from this file. Called only by `SampleWorld`, which
// exists only when the app is launched with -VDSampleData; not compiled into a release build.
extension DebriefSession {
    /// Tests only: the moment between asking for a recording and the recorder and live text being ready.
    func holdSampleStart() { recordingStarting = true }
    func endSampleStart() async {
        recordingStarting = false
        await stopIfAsked(started: true)
    }

    func showSample(receiver: Recipient?) { recordingRecipient = receiver }

    func showSample(phase: Phase, noteId: String? = nil, waiting: [String] = [], recordingNote: String? = nil,
                    sendingTo: String? = nil,
                    liveSettled: String = "", liveVolatile: String = "", levels: [Double] = []) {
        switch phase {
        case .recording(let since): recordingSince = since; working = nil; failure = nil
        case .working(let text): recordingSince = nil; working = text; failure = nil
        case .failed(let why): recordingSince = nil; working = nil; failure = why
        case .idle: recordingSince = nil; working = nil; failure = nil
        }
        self.currentNoteId = noteId
        self.waiting = waiting
        self.recordingNoteId = recordingNote
        self.sendingTo = sendingTo
        if sendingTo != nil { sharing = .sending(2, 5) }
        self.liveSettled = liveSettled
        self.liveVolatile = liveVolatile
        self.levels = levels
    }
}
#endif
