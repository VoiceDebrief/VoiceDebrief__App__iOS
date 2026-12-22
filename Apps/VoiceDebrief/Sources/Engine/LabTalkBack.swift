import AVFoundation
import Foundation
import Observation
import UIKit

/// Says an answer aloud with the system's own voice, and reports how long it took. It does not
/// speak while a note is being recorded: speaking changes the audio session, which is the recording's,
/// and a recording that starts while it is speaking cuts it off.
@MainActor
final class LabSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let host: LabActionHost
    private let synthesizer = AVSpeechSynthesizer()
    private var done: CheckedContinuation<Void, Never>?
    /// What is being said now. A callback about any other utterance is late news of one already stopped.
    private var current: AVSpeechUtterance?
    private let turn: MicrophoneTurn
    /// Told when a voice note is about to record and takes the turn, before the voice is stopped.
    var onTakenBack: (@MainActor () async -> Void)?
    /// This speaker's claim on the app's one turn to listen or speak (MicrophoneTurn).
    private let turnId = UUID()
    /// Why the last answer was not said aloud, if it was not.
    private(set) var problem: String?

    init(host: LabActionHost? = nil, turn: MicrophoneTurn? = nil) {
        self.host = host ?? LabActionHost.shared
        self.turn = turn ?? MicrophoneTurn.shared
        super.init()
        synthesizer.delegate = self
    }

    /// Speaks the text and returns how long it took in milliseconds, or nil if it was not spoken.
    func speak(_ text: String, localeId: String) async -> Double? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        problem = nil
        guard !words.isEmpty, done == nil else { return nil }
        guard host.isRecording?() != true else {
            problem = "Not said aloud: a note is being recorded."
            return nil
        }
        let utterance = AVSpeechUtterance(string: words)
        guard begin(utterance) else {
            problem = MicrophoneTurn.busy
            return nil
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        if !localeId.isEmpty, let voice = AVSpeechSynthesisVoice(language: localeId) { utterance.voice = voice }
        let clock = ContinuousClock()
        let start = clock.now
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            done = continuation
            synthesizer.speak(utterance)
        }
        let elapsed = clock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }

    /// Takes the turn to say this utterance; false if something else holds it.
    func begin(_ utterance: AVSpeechUtterance) -> Bool {
        guard turn.take(turnId, stop: { [weak self] in await self?.stopForRecording() }) else { return false }
        current = utterance
        return true
    }

    private func stopForRecording() async {
        await onTakenBack?()
        stop()
        // The recording must not hear the voice: wait, a second at most, until the synthesiser is quiet.
        for _ in 0..<50 where synthesizer.isSpeaking {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Stops in the middle of a sentence.
    func stop() {
        // Always, not only while it is speaking: an utterance handed over a moment ago may not have started.
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    /// However speech ends, the turn goes back.
    private func finish() {
        current = nil
        turn.giveBack(turnId)
        done?.resume()
        done = nil
    }

    /// The synthesiser finished or cancelled an utterance.
    func ended(_ utterance: ObjectIdentifier) {
        guard let current, ObjectIdentifier(current) == utterance else { return }
        finish()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.ended(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.ended(id) }
    }
}

/// Experiment L05, talk back: a conversation by voice about the app's own data. The code owns the
/// state, and there are four: idle, listening, thinking, speaking. It listens, takes one settled
/// sentence as a question, stops listening, has the question answered (as L06 does), says the
/// answer, and listens again. It never listens while it speaks, so it does not hear itself.
@MainActor
@Observable
final class LabTalkBack {
    static let shared = LabTalkBack()

    enum State: String, Sendable {
        case idle
        case listening
        case thinking
        case speaking

        var words: String {
            switch self {
            case .idle: return "Not listening"
            case .listening: return "Listening for a question"
            case .thinking: return "Working out the answer"
            case .speaking: return "Saying the answer"
            }
        }
    }

    let desk: LabAskDesk
    private(set) var state = State.idle
    private(set) var running = false
    private(set) var settled = ""
    private(set) var volatile = ""
    private(set) var problem: String?
    var speakAnswers = true

    private let listener: LabListener
    private let speaker: LabSpeaker
    private var localeId = ""
    private var consumed = 0
    /// Goes up on every stop, so a turn that was under way when the conversation was stopped says nothing.
    private var epoch = 0

    init(desk: LabAskDesk? = nil, host: LabActionHost? = nil) {
        self.desk = desk ?? LabAskDesk.talk
        listener = LabListener(host: host)
        speaker = LabSpeaker(host: host)
        listener.onWords = { [weak self] settled, volatile in self?.heard(settled: settled, volatile: volatile) }
        // A voice note that cuts the answer off ends the conversation: it does not go back to listening.
        speaker.onTakenBack = { [weak self] in await self?.stop() }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.stop() }
        }
    }

    func start(localeId: String) async {
        guard !running else { return }
        self.localeId = localeId
        running = true
        await listen()
        if state != .listening { running = false }
    }

    func stop() async {
        running = false
        epoch += 1
        speaker.stop()
        await listener.stop()
        state = .idle
    }

    private func listen() async {
        settled = ""
        volatile = ""
        consumed = 0
        problem = await listener.start(localeId: localeId)
        state = listener.listening ? .listening : .idle
    }

    private func heard(settled: String, volatile: String) {
        guard state == .listening else { return }
        self.settled = settled
        self.volatile = volatile
        guard let piece = LabUtterances.fresh(settled: settled, consumed: consumed) else { return }
        consumed = piece.consumed
        // One word alone is more likely a cough than a question.
        guard LabTriggerMatcher.words(piece.text).count >= 2 else { return }
        Task { await answer(piece.text, source: "spoken") }
    }

    /// A question typed in place of speech.
    func type(_ question: String) async {
        await answer(question, source: "typed")
    }

    /// One turn: stop listening, answer, say it, listen again if the conversation is still on.
    private func answer(_ question: String, source: String) async {
        guard state == .listening || state == .idle else { return }
        let wasListening = state == .listening
        let mine = epoch
        state = .thinking
        if wasListening { await listener.stop() }
        if let turn = await desk.ask(question, source: source), mine == epoch {
            state = .speaking
            if speakAnswers {
                if let ms = await speaker.speak(turn.spoken, localeId: localeId) {
                    desk.spoke(turn.number, ms: ms)
                } else if let why = speaker.problem {
                    problem = why
                }
            }
        }
        if running, mine == epoch {
            await listen()
            if state != .listening { running = false }
        } else {
            state = .idle
        }
    }
}
