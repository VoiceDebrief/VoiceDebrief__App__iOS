import AVFoundation
import Foundation
import MediaPlayer
import Observation

/// What says one item aloud, so that tests can stand one in.
@MainActor
protocol ListenVoicing: AnyObject {
    /// Called once for what is being said: true when it finished, false when the system cut it off.
    var ended: ((Bool) -> Void)? { get set }
    var isSpeaking: Bool { get }
    /// False when this device has no voice for the language.
    func say(_ text: String, voiceId: String?, language: String, rate: Float) -> Bool
    func silence()
}

/// The audio session while listening.
@MainActor
protocol ListenAudio: AnyObject {
    /// False when audio cannot be had now, as during a call.
    func begin() -> Bool
    /// Gives the session back, and puts its settings back as they were.
    func end()
    /// A recording is taking the session: nothing about it is touched again.
    func handOver()
}

enum ListenCommand: Sendable { case play, pause, toggle, next, previous, stop }

/// The lock screen's controls and the headphone buttons, while listening.
@MainActor
protocol ListenControlling: AnyObject {
    func show(title: String, playing: Bool, perform: @escaping @MainActor (ListenCommand) -> Void)
    func clear()
}

/// Reads a list of items aloud, one at a time. A recording always comes first: it stops this at once, this
/// does not start while one runs, and after that this leaves the audio session alone. A call, other audio or
/// headphones taken out pause it. Nothing is made into a file or sent.
@MainActor
@Observable
final class ListenPlayer {
    enum State: Equatable, Sendable { case idle, playing, paused }

    static let shared = ListenPlayer()

    /// The one that is playing or paused now, so that a recording or a note's player can stop it.
    private(set) static var active: ListenPlayer?

    static let recordingRefusal = "A voice note is being recorded. Listen when it is finished."
    static let stoppedForRecording = "Stopped: a recording started."
    static let noAudio = "The audio is in use, by a call for instance. Try again when it is free."

    private(set) var state = State.idle
    private(set) var items: [ListenItem] = []
    private(set) var index = 0
    private(set) var notice: String?
    /// The voice asked for, for the item being read, by name and quality; nil for the system's own.
    private(set) var askedVoice: String?
    /// The voice chosen for this language is not on the device any more.
    private(set) var chosenVoiceGone = false

    @ObservationIgnored private var lockTitle = ""
    @ObservationIgnored private var sampleVoice: String?
    @ObservationIgnored private var usesControls = true
    @ObservationIgnored private let voice: any ListenVoicing
    @ObservationIgnored private let audio: any ListenAudio
    @ObservationIgnored private let controls: any ListenControlling
    @ObservationIgnored private let turn: MicrophoneTurn
    @ObservationIgnored private let isRecording: @MainActor () -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let available: @MainActor () -> [ListenVoiceInfo]
    @ObservationIgnored private let turnId = UUID()

    init(voice: (any ListenVoicing)? = nil, audio: (any ListenAudio)? = nil, controls: (any ListenControlling)? = nil,
         turn: MicrophoneTurn? = nil, isRecording: (@MainActor () -> Bool)? = nil, defaults: UserDefaults = .standard,
         available: (@MainActor () -> [ListenVoiceInfo])? = nil) {
        self.voice = voice ?? DeviceListenVoice()
        self.audio = audio ?? DeviceListenAudio()
        self.controls = controls ?? DeviceListenControls()
        self.turn = turn ?? MicrophoneTurn.shared
        if let isRecording {
            self.isRecording = isRecording
        } else {
            self.isRecording = { VoiceRecorder.noteRecording || LabActionHost.shared.isRecording?() == true }
        }
        self.defaults = defaults
        self.available = available ?? { DeviceListenVoice.installed() }
        self.voice.ended = { [weak self] finished in self?.itemEnded(finished) }
        watch()
    }

    /// Takes what there is to read, stopping anything being read. It does not start by itself.
    func load(_ content: ListenContent) {
        stop()
        items = content.items
        lockTitle = content.lockTitle
        sampleVoice = nil
        usesControls = true
        notice = nil
    }

    /// A short sample of a voice, asked for in Settings.
    func sample(_ text: String, language: String, voiceId: String?) {
        stop()
        items = [ListenItem(kind: .line, text: text, language: language)]
        lockTitle = ""
        sampleVoice = voiceId ?? ""
        usesControls = false
        play()
    }

    /// Adds the suggested reply, which was asked for, and reads from it.
    func readReply(_ reply: [ListenItem]) {
        guard !reply.isEmpty else { return }
        let at = items.count
        items += reply
        jump(to: at)
    }

    /// Starts, or carries on: the item is said again from its beginning.
    func play() {
        guard state != .playing, items.indices.contains(index) else { return }
        guard !isRecording() else {
            notice = Self.recordingRefusal
            return
        }
        guard turn.take(turnId, stop: { [weak self] in await self?.stopForRecording() }) else {
            notice = MicrophoneTurn.busy
            return
        }
        // A recording being played and this do not talk over each other.
        NotePlayer.hush()
        guard audio.begin() else {
            if state == .idle { turn.giveBack(turnId) }
            notice = Self.noAudio
            return
        }
        notice = nil
        Self.active = self
        state = .playing
        speak()
    }

    func pause() {
        guard state == .playing else { return }
        state = .paused
        voice.silence()
        show()
    }

    func toggle() {
        if state == .playing { pause() } else { play() }
    }

    func next() { move(to: index + 1) }

    func previous() { move(to: index - 1) }

    func jump(to position: Int) {
        guard items.indices.contains(position) else { return }
        move(to: position)
        play()
    }

    private func move(to position: Int) {
        guard items.indices.contains(position) else { return }
        index = position
        guard state == .playing else { return }
        voice.silence()
        speak()
    }

    /// The speed or the voice was changed: the item is said again with it.
    func again() {
        guard state == .playing else { return }
        voice.silence()
        speak()
    }

    func stop() {
        guard state != .idle else {
            index = 0
            return
        }
        close()
        audio.end()
    }

    /// A recording is about to have the audio session, or has just taken it: quiet, and nothing of the
    /// session is touched.
    func recordingTakesOver() {
        guard state != .idle else { return }
        close()
        audio.handOver()
        notice = Self.stoppedForRecording
    }

    private func stopForRecording() async {
        recordingTakesOver()
        // The recording must not hear the voice: wait, a second at most, until the synthesiser is quiet.
        for _ in 0..<50 where voice.isSpeaking {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func close() {
        state = .idle
        index = 0
        voice.silence()
        controls.clear()
        turn.giveBack(turnId)
        if Self.active === self { Self.active = nil }
    }

    private func speak() {
        // Asked again before every item: a recording comes first.
        guard !isRecording() else {
            recordingTakesOver()
            return
        }
        let item = items[index]
        let wanted = sampleVoice ?? defaults.string(forKey: ListenVoices.key(item.language))
        // The list of voices is only read when one was chosen.
        let all = (wanted ?? "").isEmpty ? [] : available()
        let chosen = ListenVoices.choose(wanted, for: item.language, from: all)
        askedVoice = all.first { $0.id == chosen.id }.map { "\($0.name) (\($0.qualityName))" }
        chosenVoiceGone = chosen.gone
        let speed = ListenSpeed(rawValue: defaults.string(forKey: ListenSpeed.key) ?? "") ?? .normal
        guard voice.say(item.text, voiceId: chosen.id, language: item.language, rate: speed.rate) else {
            stop()
            notice = "This device has no voice for \(Locale(identifier: "en_GB").localizedString(forIdentifier: item.language) ?? item.language)."
            return
        }
        show()
    }

    private func itemEnded(_ finished: Bool) {
        guard state == .playing else { return }
        guard finished else {
            state = .paused
            show()
            return
        }
        if index + 1 < items.count {
            index += 1
            speak()
        } else {
            stop()
        }
    }

    private func show() {
        guard usesControls, state != .idle else { return }
        controls.show(title: lockTitle, playing: state == .playing) { [weak self] command in
            self?.perform(command)
        }
    }

    func perform(_ command: ListenCommand) {
        // Never while a recording runs: its own button has its own meaning.
        guard state != .idle, !isRecording() else { return }
        switch command {
        case .play: play()
        case .pause: pause()
        case .toggle: toggle()
        case .next: next()
        case .previous: previous()
        case .stop: stop()
        }
    }

    private func watch() {
        let center = NotificationCenter.default
        // A call, Siri or another app's audio.
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor [weak self] in self?.pause() }
        }
        // Headphones taken out: not suddenly out of the loudspeaker.
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in self?.pause() }
        }
    }
}

/// The system's own speech, on this device.
@MainActor
final class DeviceListenVoice: NSObject, ListenVoicing, AVSpeechSynthesizerDelegate {
    var ended: ((Bool) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    /// A callback about any other utterance is late news of one already stopped.
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    static func installed() -> [ListenVoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            ListenVoiceInfo(id: voice.identifier, name: voice.name, language: voice.language, quality: voice.quality.rawValue,
                            novelty: voice.voiceTraits.contains(.isNoveltyVoice),
                            personal: voice.voiceTraits.contains(.isPersonalVoice))
        }
    }

    func say(_ text: String, voiceId: String?, language: String, rate: Float) -> Bool {
        let locale = language.replacingOccurrences(of: "_", with: "-")
        var found = voiceId.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: locale)
        if found == nil {
            found = ListenVoices.offered(Self.installed(), for: locale).first.flatMap { AVSpeechSynthesisVoice(identifier: $0.id) }
        }
        guard let found else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = found
        utterance.rate = rate
        current = utterance
        synthesizer.speak(utterance)
        return true
    }

    func silence() {
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func report(_ utterance: ObjectIdentifier, finished: Bool) {
        guard let current, ObjectIdentifier(current) == utterance else { return }
        self.current = nil
        ended?(finished)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.report(id, finished: true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.report(id, finished: false) }
    }
}

/// Playback for spoken words. The recorder sets its own category and mode each time it starts; what was set
/// before listening is put back all the same.
@MainActor
final class DeviceListenAudio: ListenAudio {
    private var before: (category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions)?

    func begin() -> Bool {
        let session = AVAudioSession.sharedInstance()
        if before == nil { before = (session.category, session.mode, session.categoryOptions) }
        do {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            return true
        } catch {
            return false
        }
    }

    func end() {
        guard let was = before else { return }
        before = nil
        let session = AVAudioSession.sharedInstance()
        // Somebody else has set the session since: it is theirs.
        guard !VoiceRecorder.noteRecording, session.category == .playback, session.mode == .spokenAudio else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(was.category, mode: was.mode, options: was.options)
    }

    func handOver() {
        before = nil
    }
}

/// The lock screen and the headphone buttons. It takes away only what it added, so that a recording's own
/// button (`RemoteControl`) is as it was.
@MainActor
final class DeviceListenControls: ListenControlling {
    private var targets: [(command: MPRemoteCommand, target: Any)] = []
    private var perform: (@MainActor (ListenCommand) -> Void)?

    func show(title: String, playing: Bool, perform: @escaping @MainActor (ListenCommand) -> Void) {
        self.perform = perform
        if targets.isEmpty {
            let center = MPRemoteCommandCenter.shared()
            let wanted: [(MPRemoteCommand, ListenCommand)] = [
                (center.playCommand, .play), (center.pauseCommand, .pause), (center.togglePlayPauseCommand, .toggle),
                (center.nextTrackCommand, .next), (center.previousTrackCommand, .previous), (center.stopCommand, .stop),
            ]
            for (command, meaning) in wanted {
                command.isEnabled = true
                let target = command.addTarget { [weak self] _ in
                    Task { @MainActor [weak self] in self?.perform?(meaning) }
                    return .success
                }
                targets.append((command, target))
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "VoiceDebrief",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
    }

    func clear() {
        perform = nil
        guard !targets.isEmpty else { return }
        for added in targets { added.command.removeTarget(added.target) }
        targets = []
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = false
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
