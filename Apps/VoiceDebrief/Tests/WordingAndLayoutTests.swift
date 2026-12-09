import AVFoundation
import Foundation
import Testing
@testable import VoiceDebrief

/// Plain words on the record screen, rows and cards (issues 031, 036, and the design review of 9 December 2026).
@Suite("Wording and layout")
@MainActor
struct WordingAndLayoutTests {
    @Test func aLengthIsMarkedSoItIsNotReadAsATime() {
        #expect(Timecode.length(seconds: 49) == "00:49 long")
        #expect(Timecode.length(seconds: 3725) == "1:02:05 long")
    }

    @Test func theLastCheckIsSaidInMinutesNotSeconds() {
        let at = Date(timeIntervalSince1970: 1_000_000)
        #expect(WaitText.checked(at: at, now: at.addingTimeInterval(12)) == "Checked just now")
        #expect(WaitText.checked(at: at, now: at.addingTimeInterval(160)) == "Checked 2 minutes ago")
        #expect(WaitText.checked(at: at, now: at.addingTimeInterval(65)) == "Checked 1 minute ago")
        #expect(WaitText.checked(at: at, now: at.addingTimeInterval(2 * 3600 + 5)) == "Checked 2 hours ago")
        #expect(WaitText.checked(at: at, now: at.addingTimeInterval(3 * 86_400)) == "Checked 3 days ago")
    }

    @Test func aCardSaysNothingAboutTheMicrophoneWhenTheSoundWasFine() {
        #expect(MicrophoneSummary.line("recorder loudest -30 dB; live engine peak 0.1051; input MicrophoneBuiltIn iPad Microphone") == nil)
        #expect(MicrophoneSummary.line(nil) == nil)
        #expect(MicrophoneSummary.line("recorder loudest -62 dB; no live engine audio; input MicrophoneBuiltIn") == "Very quiet: check the microphone isn't covered.")
        #expect(MicrophoneSummary.line("recorder loudest -160 dB; live engine peak 0.0000; input MicrophoneBuiltIn")?.hasPrefix("No sound was recorded") == true)
        #expect(MicrophoneSummary.line("recorder loudest -inf dB; input MicrophoneBuiltIn")?.hasPrefix("No sound was recorded") == true)
        #expect(MicrophoneSummary.line("recorder loudest -160 dB; live engine peak 0.2000; rescued from the live audio; input X")?.hasPrefix("Recovered") == true)
        #expect(MicrophoneSummary.line("recorder loudest -160 dB; rescue failed: disk full; live audio kept; input X")?.hasPrefix("Some sound could not") == true)
        #expect(MicrophoneSummary.line("recorder loudest -20 dB; input X; live audio found after an interruption is longer than the recording; kept") == "Some live audio is kept beside the recording.")
        #expect(MicrophoneSummary.line("recorder loudest -20 dB; input X; live audio found after an interruption could not be read; kept") == "Some live audio is kept beside the recording.")
        #expect(MicrophoneSummary.loudestDecibels(in: "recorder loudest -30 dB; input X") == -30)
    }

    @Test func anInterruptedNoteGetsItsLengthWhenTheLibraryOpens() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let settings: [String: Any] = [AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: 16_000.0,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let wav = FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString).wav")
        do {
            let file = try AVAudioFile(forWriting: wav, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000))
            buffer.frameLength = 32_000
            try file.write(from: buffer)
        }
        let root = NoteStoreTests.temporaryRoot()
        let created = try #require(NoteStore(root: root).create(audioAt: wav, source: "Recorded here", localeId: "en-GB"))
        #expect(created.processing)
        #expect(created.run.audioSeconds == nil)
        let seconds = try #require(NoteStore(root: root).note(created.id)?.run.audioSeconds)
        #expect(abs(seconds - 2) < 0.05)
    }

    @Test func aContactIsClearedOnlyAfterARecordingForThatContact() {
        #expect(AddresseeChoice.clearsAfterRecording(for: "sgi1.maria", chosen: "sgi1.maria"))
        // A Talk recording for Claude while Maria is chosen on Record leaves Maria chosen.
        #expect(!AddresseeChoice.clearsAfterRecording(for: "sgi1.claude", chosen: "sgi1.maria"))
        #expect(!AddresseeChoice.clearsAfterRecording(for: nil, chosen: "sgi1.maria"))
        #expect(!AddresseeChoice.clearsAfterRecording(for: "sgi1.maria", chosen: ""))
    }
}
