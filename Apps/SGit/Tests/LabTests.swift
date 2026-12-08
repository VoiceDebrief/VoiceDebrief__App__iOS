import CryptoKit
import Foundation
import Testing
@testable import SGit

@Suite("Large file lab")
struct LabTests {
    private func temporaryFile(bytes: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "lab-test-\(UUID().uuidString).bin")
        var data = Data(count: bytes)
        for index in 0..<bytes { data[index] = UInt8(truncatingIfNeeded: index &* 31 &+ 7) }
        try data.write(to: url)
        return url
    }

    @Test func theEnvelopeIsMagicLengthAndName() {
        let header = LabEnvelope.header(filename: "a.mov")
        #expect(header.prefix(7) == Data("SGMETA".utf8) + Data([0]))
        let length = header.dropFirst(7).prefix(4).reduce(0) { $0 << 8 | Int($1) }
        #expect(length == header.count - 11)
        let meta = try? JSONSerialization.jsonObject(with: header.dropFirst(11)) as? [String: String]
        #expect(meta?["filename"] == "a.mov")
    }

    /// The pipelined sealer must give exactly the bytes the one-shot client gives: iv || AES-GCM || tag.
    @Test func partsJoinedAreOneShotAESGCM() throws {
        let file = try temporaryFile(bytes: 2_500_000 + 123)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = SymmetricKey(size: .bits256)
        let nonce = AES.GCM.Nonce()
        let iv = Data(nonce)
        let partBytes = 1_000_000
        let sealer = try LabSealer(file: file, filename: "f.bin", key: key, iv: iv, partBytes: partBytes)
        var joined = Data()
        var sizes: [Int] = []
        while let part = try sealer.next() {
            sizes.append(part.count)
            joined.append(part)
        }
        let plain = LabEnvelope.header(filename: "f.bin") + (try Data(contentsOf: file))
        let expected = try AES.GCM.seal(plain, using: key, nonce: nonce).combined!
        #expect(joined == expected)
        #expect(joined.count == LabEnvelope.ciphertextBytes(fileBytes: 2_500_123, filename: "f.bin"))
        #expect(sizes.count == LabEnvelope.parts(ciphertextBytes: joined.count, partBytes: partBytes))
        #expect(sizes.dropLast().allSatisfy { $0 == partBytes })
        let plainHash = sealer.plainHash.finalize()
        #expect(plainHash == SHA256.hash(data: plain))
        #expect(sealer.cipherHash.finalize() == SHA256.hash(data: expected))
    }

    @Test func aFileOfExactlyOnePartStillEndsWithTheTag() throws {
        let file = try temporaryFile(bytes: 10)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = SymmetricKey(size: .bits256)
        let nonce = AES.GCM.Nonce()
        let sealer = try LabSealer(file: file, filename: "s", key: key, iv: Data(nonce), partBytes: 1 << 20)
        let only = try #require(try sealer.next())
        #expect(try sealer.next() == nil)
        let box = try AES.GCM.SealedBox(combined: only)
        let opened = try AES.GCM.open(box, using: key)
        #expect(opened.suffix(10) == (try Data(contentsOf: file)))
    }

    @Test func theThrottleHoldsItsLimitAndZeroPauses() async {
        let throttle = LabThrottle(limit: 2)
        #expect(await throttle.tryEnter())
        #expect(await throttle.tryEnter())
        #expect(!(await throttle.tryEnter()))
        await throttle.leave()
        #expect(await throttle.tryEnter())
        await throttle.set(0)
        await throttle.leave()
        #expect(!(await throttle.tryEnter()))
    }

    @Test func aLinkKeyIs43Base64URLCharacters() {
        let text = LabKeyText.of(SymmetricKey(size: .bits256))
        #expect(text.count == 43)
        #expect(!text.contains("+") && !text.contains("/") && !text.contains("="))
    }

    @Test func aTimingWithoutMetricsKeepsItsTotalAndSpeed() {
        let timing = LabTiming.from(nil, name: "part 1", kind: "upload", bytes: 1_000_000, fallbackMs: 1000)
        #expect(timing.totalMs == 1000)
        #expect(abs(timing.mbps - 8.0) < 0.001)
        #expect(timing.line.contains("total 1000 ms"))
    }

    @Test func theByteMeterCountsIdleTimeFromTheLastChange() {
        let meter = LabByteMeter()
        meter.update(10)
        #expect(meter.sent == 10)
        #expect(meter.idleSeconds < 1)
        #expect(!meter.stalled)
        meter.markStalled()
        #expect(meter.stalled)
    }

    @Test func byteCountsNeverSayZeroInWords() {
        #expect(!LabFormat.bytes(0).lowercased().contains("zero"))
    }
}
