import Foundation
import Testing
@testable import VoiceDebrief

@MainActor
private final class FakeVoice: ListenVoicing {
    var ended: ((Bool) -> Void)?
    var isSpeaking = false
    var said: [String] = []

    func say(_ text: String, voiceId: String?, language: String, rate: Float) -> Bool {
        said.append(text)
        isSpeaking = true
        return true
    }

    func silence() { isSpeaking = false }

    func finish(_ whole: Bool = true) {
        isSpeaking = false
        ended?(whole)
    }
}

@MainActor
private final class FakeAudio: ListenAudio {
    var begun = 0
    var givenBack = 0
    var handedOver = 0

    func begin() -> Bool {
        begun += 1
        return true
    }

    func end() { givenBack += 1 }
    func handOver() { handedOver += 1 }
}

@MainActor
private final class FakeControls: ListenControlling {
    var title: String?

    func show(title: String, playing: Bool, perform: @escaping @MainActor (ListenCommand) -> Void) { self.title = title }
    func clear() { title = nil }
}

@MainActor
private final class Recording {
    var on = false
}

@MainActor
private struct Rig {
    let voice = FakeVoice()
    let audio = FakeAudio()
    let controls = FakeControls()
    let turn = MicrophoneTurn()
    let recording = Recording()
    let player: ListenPlayer

    init() {
        let recording = self.recording
        player = ListenPlayer(voice: voice, audio: audio, controls: controls, turn: turn,
                              isRecording: { recording.on },
                              defaults: UserDefaults(suiteName: "vd.listen.tests")!, available: { [] })
        player.load(ListenContent(heading: "Invented", lockTitle: "A debrief",
                                  items: ["One.", "Two.", "Three."].map { ListenItem(kind: .line, text: $0, language: "en-GB") }))
    }
}

@Suite("Listening, and a recording", .serialized)
@MainActor
struct ListenPlayerTests {
    @Test func itReadsInOrderAndGivesTheAudioBack() {
        let rig = Rig()
        rig.player.play()
        rig.voice.finish()
        rig.voice.finish()
        rig.voice.finish()
        #expect(rig.voice.said == ["One.", "Two.", "Three."])
        #expect(rig.player.state == .idle)
        #expect(rig.audio.givenBack == 1)
        #expect(rig.turn.holder == nil)
        #expect(rig.controls.title == nil)
    }

    @Test func pauseCarryOnBackAndOn() {
        let rig = Rig()
        rig.player.play()
        rig.player.next()
        rig.player.pause()
        rig.player.previous()
        #expect(rig.player.index == 0)
        rig.player.play()
        #expect(rig.voice.said == ["One.", "Two.", "One."])
        rig.player.stop()
        #expect(rig.player.index == 0)
    }

    @Test func itDoesNotStartWhileARecordingRuns() {
        let rig = Rig()
        rig.recording.on = true
        rig.player.play()
        #expect(rig.player.state == .idle)
        #expect(rig.voice.said.isEmpty)
        #expect(rig.audio.begun == 0)
        #expect(rig.player.notice == ListenPlayer.recordingRefusal)
    }

    @Test func aRecordingTakingItsTurnStopsItAndTheSessionIsLeftAlone() async {
        let rig = Rig()
        rig.player.play()
        await rig.turn.takeBackForRecording()
        #expect(rig.player.state == .idle)
        #expect(!rig.voice.isSpeaking)
        #expect(rig.audio.handedOver == 1)
        #expect(rig.audio.givenBack == 0)
        #expect(rig.turn.holder == nil)
        #expect(rig.controls.title == nil)
        #expect(rig.player.notice == ListenPlayer.stoppedForRecording)
    }

    @Test func aPausedReadingIsStoppedByARecordingToo() async {
        let rig = Rig()
        rig.player.play()
        rig.player.pause()
        await rig.turn.takeBackForRecording()
        #expect(rig.player.state == .idle)
        #expect(rig.audio.givenBack == 0)
    }

    @Test func nothingMoreIsSaidOnceARecordingRunsAndItsButtonIsNotOurs() {
        let rig = Rig()
        rig.player.play()
        rig.recording.on = true
        rig.player.perform(.toggle)
        #expect(rig.player.state == .playing)
        rig.voice.finish()
        #expect(rig.voice.said == ["One."])
        #expect(rig.player.state == .idle)
        #expect(rig.audio.handedOver == 1)
    }

    @Test func speechCutOffByTheSystemIsPaused() {
        let rig = Rig()
        rig.player.play()
        rig.voice.finish(false)
        #expect(rig.player.state == .paused)
        rig.player.play()
        #expect(rig.voice.said == ["One.", "One."])
        rig.player.stop()
    }

    @Test func itWaitsItsTurnWhileSomethingElseListens() {
        let rig = Rig()
        let taken = rig.turn.take(UUID())
        #expect(taken)
        rig.player.play()
        #expect(rig.player.state == .idle)
        #expect(rig.player.notice == MicrophoneTurn.busy)
    }
}
