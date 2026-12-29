import AVFoundation
import Foundation
import Testing
@testable import VoiceDebrief

/// The recording is deleted once its small copy is believed, so the copy must be whole.
struct AudioCompressorTests {
    @Test func aCopyMissingMoreThanASecondIsNotBelieved() {
        #expect(AudioCompressor.isWhole(copy: 4200, original: 4200))
        #expect(AudioCompressor.isWhole(copy: 4199.5, original: 4200))
        #expect(!AudioCompressor.isWhole(copy: 4198.5, original: 4200))
        // Three and a half minutes short of 70: this used to pass.
        #expect(!AudioCompressor.isWhole(copy: 3990, original: 4200))
        #expect(!AudioCompressor.isWhole(copy: 1, original: 2))
        #expect(!AudioCompressor.isWhole(copy: 0, original: 0.5))
        #expect(!AudioCompressor.isWhole(copy: 0, original: 0))
    }

    /// The real encoder still passes the stricter check, or every recording would stay large.
    @Test(arguments: [0.5, 3, 40.3])
    func aRealCopyPasses(seconds: Double) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = folder.appending(path: "audio.wav"), m4a = folder.appending(path: "audio.m4a")
        let rate = 16_000.0
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false))
        do {
            let file = try AVAudioFile(forWriting: wav, settings: [
                AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            let count = AVAudioFrameCount(seconds * rate)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
            buffer.frameLength = count
            let samples = try #require(buffer.floatChannelData)[0]
            for i in 0..<Int(count) { samples[i] = Float(sin(Double(i) * 2 * .pi * 440 / rate)) * 0.3 }
            try file.write(from: buffer)
            file.close()
        }
        try AudioCompressor.compress(wav: wav, to: m4a)
        #expect(FileManager.default.fileExists(atPath: m4a.path))
    }
}
