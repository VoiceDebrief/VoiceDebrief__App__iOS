import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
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

    @Test func hexRoundTrips() {
        let bytes = Data([0, 1, 0xab, 0xff])
        #expect(bytes.labHex == "0001abff")
        #expect(Data(labHex: "0001abff") == bytes)
        #expect(Data(labHex: "abc") == nil)
    }

    @Test func aJournalFromTheFirstBuildStillReads() throws {
        let old = #"{"file":"a.mov","fileBytes":1,"ciphertextBytes":29,"partBytes":10485760,"transferId":"t1","started":"2026-12-08T19:00:00Z","urlExpiresSeconds":3600,"parts":[],"plaintextSHA256":"","ciphertextSHA256":"","finished":false}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let journal = try decoder.decode(LabJournal.self, from: Data(old.utf8))
        #expect(journal.uploadId == nil)
        #expect(journal.urlSecondsLeft == nil)
    }

    @Test func theLogFileKeepsEveryLine() {
        let name = "test-\(UUID().uuidString)"
        LabLogFile.reset(name)
        LabLogFile.append(name, LabEvent(ms: 1, level: 1, stage: "a", text: "one"))
        LabLogFile.append(name, LabEvent(ms: 2, level: 3, stage: "b", text: "two"))
        let back = LabLogFile.load(name)
        #expect(back.map(\.text) == ["one", "two"])
        try? FileManager.default.removeItem(at: LabLogFile.url(name))
    }

    /// Resuming must give the very same bytes: the same key and iv seal the file identically.
    @Test func theSameKeyAndIvGiveTheSameParts() throws {
        let file = try temporaryFile(bytes: 1_500_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = SymmetricKey(size: .bits256)
        let iv = Data(AES.GCM.Nonce())
        func parts() throws -> [Data] {
            let sealer = try LabSealer(file: file, filename: "r.bin", key: key, iv: iv, partBytes: 600_000)
            var out: [Data] = []
            while let part = try sealer.next() { out.append(part) }
            return out
        }
        #expect(try parts() == (try parts()))
    }

    // MARK: Build C: links, the envelope read back, the download's decryption

    @Test func aLinkGivesItsIdAndKey() {
        let key = SymmetricKey(size: .bits256)
        let text = LabKeyText.of(key)
        let link = LabLink.parse("https://send.sgit.ai/open/#200fd77b9fa5/\(text)")
        #expect(link?.transferId == "200fd77b9fa5")
        #expect(link?.key == key)
        #expect(LabLink.parse("200fd77b9fa5/\(text)") == link)
        #expect(LabLink.parse("  https://send.sgit.ai/open/#200fd77b9fa5/\(text)\n") == link)
        #expect(link?.url == "https://send.sgit.ai/open/#200fd77b9fa5/\(text)")
    }

    @Test func notALinkIsRefused() {
        #expect(LabLink.parse("") == nil)
        #expect(LabLink.parse("https://send.sgit.ai/open/") == nil)
        #expect(LabLink.parse("abc/short") == nil)
        #expect(LabLink.parse("a b/\(String(repeating: "A", count: 43))") == nil)
    }

    @Test func theEnvelopeReadsBackWhateverTheSplit() {
        let header = LabEnvelope.header(filename: "talk 480p.mov")
        let body = Data("file bytes".utf8)
        let whole = header + body
        #expect(LabEnvelopeReader.read(whole) == .found(filename: "talk 480p.mov", headerBytes: header.count))
        for cut in [0, 3, 7, 10, header.count - 1] {
            #expect(LabEnvelopeReader.read(whole.prefix(cut)) == .needMore)
        }
        #expect(LabEnvelopeReader.read(Data("plain file".utf8)) == .none)
    }

    @Test func aReceivedNameCannotLeaveTheFolder() {
        #expect(LabEnvelopeReader.safeName("../../etc/passwd") == "passwd")
        #expect(LabEnvelopeReader.safeName("..") == "received")
        #expect(LabEnvelopeReader.safeName("") == "received")
        #expect(LabEnvelopeReader.safeName("a.mov") == "a.mov")
    }

    /// What the upload makes, the download opens: same name, same bytes, tag checked.
    @Test func sealedPartsOpenBackToTheFile() throws {
        let file = try temporaryFile(bytes: 3_000_000 + 77)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = SymmetricKey(size: .bits256)
        let name = "lab-roundtrip-\(UUID().uuidString.prefix(6)).bin"
        let sealer = try LabSealer(file: file, filename: name, key: key, iv: Data(AES.GCM.Nonce()), partBytes: 1_000_000)
        var cipher = Data()
        while let part = try sealer.next() { cipher.append(part) }
        let cipherURL = FileManager.default.temporaryDirectory.appending(path: "lab-test-\(UUID().uuidString).cipher")
        try cipher.write(to: cipherURL)
        defer { try? FileManager.default.removeItem(at: cipherURL) }

        let (opened, sha) = try LabDownloadRun.open(cipher: cipherURL, total: cipher.count, key: key, fallbackName: "x") { _ in }
        defer { try? FileManager.default.removeItem(at: opened) }
        #expect(opened.lastPathComponent == name)
        #expect(try Data(contentsOf: opened) == Data(contentsOf: file))
        #expect(sha == LabHex.of(SHA256.hash(data: try Data(contentsOf: file))))
    }

    @Test func theWrongKeyKeepsNothing() throws {
        let file = try temporaryFile(bytes: 200_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let sealer = try LabSealer(file: file, filename: "never-kept.bin", key: SymmetricKey(size: .bits256),
                                   iv: Data(AES.GCM.Nonce()), partBytes: 1_000_000)
        var cipher = Data()
        while let part = try sealer.next() { cipher.append(part) }
        let cipherURL = FileManager.default.temporaryDirectory.appending(path: "lab-test-\(UUID().uuidString).cipher")
        try cipher.write(to: cipherURL)
        defer { try? FileManager.default.removeItem(at: cipherURL) }
        #expect(throws: (any Error).self) {
            _ = try LabDownloadRun.open(cipher: cipherURL, total: cipher.count, key: SymmetricKey(size: .bits256), fallbackName: "x") { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: LabFiles.folder.appending(path: "never-kept.bin").path))
    }

    @Test func aPartsColourSaysHowManyAttempts() {
        var part = LabPart(number: 1)
        part.bytes = 100
        part.state = .sending
        part.sentBytes = 25
        part.attempts = 1
        #expect(LabPartLook.colour(part) == LabPartLook.good)
        #expect(LabPartLook.fill(part) == 0.25)
        part.attempts = 3
        #expect(LabPartLook.colour(part) == LabPartLook.serious)
        part.state = .held
        #expect(LabPartLook.colour(part) == LabPartLook.critical)
    }

    @Test func journalsFromOlderBuildsStillRead() throws {
        let json = #"{"number":4,"bytes":10,"sentBytes":0,"state":"failed","sha256":"","md5":"","etag":"","attempts":6,"ms":0,"mbps":0}"#
        let part = try JSONDecoder().decode(LabPart.self, from: Data(json.utf8))
        #expect(part.state == .failed)
        #expect(LabPartLook.fill(part) == 0)
    }

    @Test func theGridSaysItInWords() {
        var parts = (1...5).map { LabPart(number: $0) }
        parts[0].state = .sent; parts[0].attempts = 1
        parts[1].state = .sent; parts[1].attempts = 2
        parts[2].state = .held; parts[2].attempts = 6
        parts[3].state = .sending; parts[3].attempts = 3
        #expect(LabPartLook.summary(parts) == "5 parts: 2 done, 1 moving, 1 waiting; 1 needed a second try, 1 needed a third, 1 needed four or more")
    }

    @Test func theHomeThumbnailBucketsPartsIntoTwentyFour() {
        #expect(LabThumb.cells([]).filter { $0.fill == 1 }.count == 16)
        var parts = (1...48).map { LabPart(number: $0) }
        for index in 0..<24 { parts[index].state = .sent; parts[index].attempts = 1; parts[index].bytes = 10 }
        parts[30].state = .held
        parts[47].state = .sent; parts[47].attempts = 4; parts[47].bytes = 10
        let cells = LabThumb.cells(parts)
        #expect(cells.count == 24)
        #expect(cells[0].fill == 1 && cells[11].fill == 1)
        #expect(cells[15].waiting)
        #expect(cells[23].attempts == 4 && cells[23].fill == 0.5)
    }

    @Test func theClockReadsLikeAClock() {
        #expect(LabFormat.clock(42) == "0:42")
        #expect(LabFormat.clock(725) == "12:05")
        #expect(LabFormat.clock(3725) == "1:02:05")
    }

    // MARK: POC 9, the numbers the design pins down

    @Test func theMedianOfRepeats() {
        #expect(LabStats.median([]) == nil)
        #expect(LabStats.median([3, 1, 2]) == 2)
        #expect(LabStats.median([4, 1, 3, 2]) == 2.5)
    }

    /// Four in parallel: earliest fetch start to latest response end, never the sum.
    @Test func wallTimeIsFirstStartToLastEnd() {
        let t0 = Date(timeIntervalSince1970: 1000)
        func timing(_ start: Double, _ end: Double) -> LabTiming {
            var made = LabTiming.from(nil, name: "p", kind: "upload", bytes: 1, fallbackMs: 1)
            made.fetchStart = t0.addingTimeInterval(start)
            made.responseEnd = t0.addingTimeInterval(end)
            return made
        }
        let wall = LabStats.wall([timing(0, 1.0), timing(0.1, 1.5), timing(0.05, 1.2), timing(0.2, 0.9)],
                                 labels: ["Part 1", "Part 2", "Part 3", "Part 4"], fallback: 99)
        #expect(abs(wall.seconds - 1.5) < 0.0001)
        #expect(wall.lanes.count == 4)
        #expect(abs(wall.lanes[1].start - 0.1) < 0.0001)
        #expect(LabStats.wall([LabTiming.from(nil, name: "p", kind: "upload", bytes: 1, fallbackMs: 1)], labels: ["x"], fallback: 7).seconds == 7)
    }

    @Test func fasterOrSlowerInWords() {
        #expect(LabStats.compare(40, 72) == "1.8× faster")
        #expect(LabStats.compare(40, 36) == "0.9×, slower")
        #expect(LabStats.speed(41.04) == "41.0")
        #expect(LabStats.speed(121.9) == "122")
    }

    @Test func aRenameKeepsTheExtensionAndCleansTheName() {
        let old = URL(fileURLWithPath: "/tmp/IMG_1894.mov")
        #expect(LabFiles.cleanName("Interview with the mayor", keeping: old) == "Interview with the mayor.mov")
        #expect(LabFiles.cleanName("  clip.mp4 ", keeping: old) == "clip.mp4")
        #expect(LabFiles.cleanName("a/b:c", keeping: old) == "a-b-c.mov")
        #expect(LabFiles.cleanName("..hidden", keeping: old) == "hidden.mov")
        #expect(LabFiles.cleanName("   ", keeping: old) == "")
    }

    @Test func aRenameRefusesATakenName() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lab-rename-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appending(path: "a.mov"), second = folder.appending(path: "b.mov")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        #expect(throws: LabFiles.NameTaken.self) { try LabFiles.rename(first, to: "b") }
        let renamed = try LabFiles.rename(first, to: "c")
        #expect(renamed.lastPathComponent == "c.mov")
        #expect(try Data(contentsOf: renamed) == Data([1]))
        #expect(!FileManager.default.fileExists(atPath: first.path))
    }

    @Test func theCopyIsExactAndCountsEveryByte() throws {
        let source = try temporaryFile(bytes: (8 << 20) * 2 + 12_345)
        let target = FileManager.default.temporaryDirectory.appending(path: "lab-copy-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
        var reports: [Int64] = []
        try LabCopy.copy(source, to: target) { reports.append($0) }
        #expect(reports == [8 << 20, 16 << 20, (16 << 20) + 12_345])
        #expect(try Data(contentsOf: source) == Data(contentsOf: target))
    }

    @Test func theMeterGivesAFractionOnlyWhenItKnows() {
        let meter = LabCopyMeter()
        #expect(meter.fraction == nil)
        meter.set(total: 200)
        meter.set(done: 50)
        #expect(meter.fraction == 0.25)
        meter.reset()
        let progress = Progress(totalUnitCount: 10)
        progress.completedUnitCount = 4
        meter.watch(progress)
        #expect(meter.fraction == 0.4)
    }

    @Test func aPhotosBarThatDoesNotMoveBecomesASpinner() {
        let meter = LabCopyMeter()
        let start = Date(timeIntervalSince1970: 1_000)
        let progress = Progress(totalUnitCount: 100)
        meter.watch(progress, at: start)
        #expect(meter.fraction(at: start) == 0)
        #expect(meter.fraction(at: start.addingTimeInterval(1.5)) == 0)
        #expect(meter.fraction(at: start.addingTimeInterval(2.5)) == nil)
        progress.completedUnitCount = 50
        #expect(meter.fraction(at: start.addingTimeInterval(3)) == nil)
    }

    @Test func aRecordFollowsItsFileAndPicturesNameTheirSize() {
        #expect(LabFileFacts.resolutionLabel(width: 3840, height: 2160) == "4K")
        #expect(LabFileFacts.resolutionLabel(width: 1080, height: 1920) == "1080p")
        #expect(LabFileFacts.resolutionLabel(width: 854, height: 480) == "480p")
        #expect(LabFileFacts.fpsText(59.94) == "59.94 fps")
        #expect(LabFileFacts.fpsText(30.0) == "30 fps")
        #expect(LabFiles.recordURL(URL(fileURLWithPath: "/x/lab/files/a.mov")).lastPathComponent == "a.mov.json")
    }

    @Test func codecsAndLengthsReadPlainly() {
        #expect(LabFileFacts.codecName(0x6876_6331) == "HEVC (H.265)")
        #expect(LabFileFacts.codecName(0x6176_6331) == "H.264")
        #expect(LabFileFacts.codecName(0x7A7A_7A7A) == "zzzz")
        #expect(LabFileFacts.clock(65.4) == "1:05")
        #expect(LabFileFacts.clock(3725) == "1:02:05")
        #expect(LabFileFacts.rate(12_400_000) == "12.4 Mbit/s")
        #expect(LabFileFacts.rate(128_000) == "128 kbit/s")
    }

    @Test func timesAreSaidInWordsAndNeverInvented() {
        #expect(LabSpeedMemory.words(30) == "under a minute")
        #expect(LabSpeedMemory.words(25 * 60) == "about 25 minutes")
        #expect(LabSpeedMemory.words(130 * 60) == "about 2 hours 10 min")
        #expect(LabSpeedMemory.seconds(bytes: 100_000_000, mbps: 8) == 100)
        LabSpeedMemory.remember(mbps: 50, bytes: 1_000, onMobile: true)
        #expect(LabSpeedMemory.mbps(onMobile: true) != 50)
    }

    @Test func strippingAPhotoRemovesItsLocation() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lab-strip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "place.jpg")
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 38.72, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 9.14, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        #expect(LabStrip.hasLocation(url))
        let stripped = try LabStrip.image(url)
        #expect(stripped.lastPathComponent == "place.jpg")
        #expect(!LabStrip.hasLocation(stripped))
    }

    @Test func aLinkIsStoppedWithASecretWhoseHashTheServerKeeps() {
        #expect(LabLinkControl.hash("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let secret = LabLinkControl.newStopSecret()
        #expect(secret.count == 43)
        #expect(!secret.contains("+") && !secret.contains("/") && !secret.contains("="))
        #expect(LabLinkControl.newStopSecret() != secret)
    }

    @Test func aSharedLinkComesWithPlainWords() {
        let text = LabSentSheet.message("https://send.sgit.ai/open/#abc/def", fileName: "IMG_1894.MOV", ends: Date())
        #expect(text.hasPrefix("I've sent you a video with SGit."))
        #expect(text.contains("It works until"))
        #expect(LabSentSheet.message("x", fileName: "contract.pdf").hasPrefix("I've sent you a file"))
        #expect(text.contains("https://send.sgit.ai/open/#abc/def"))
        #expect(text.contains("Only people with this link can open it."))
    }

    private func sent(finished: Bool = true, ends: Date?, max: Int? = 0, stopped: Date? = nil, own: Int = 0) -> LabTransferRecord {
        LabTransferRecord(way: .sent, transferId: "t1", file: "a.mov", bytes: 10, date: Date(timeIntervalSince1970: 0), status: "Sent",
                          link: "https://send.sgit.ai/open/#t1/k", sha256: "", finished: finished, linkEnds: ends, maxDownloads: max,
                          stoppedAt: stopped, ownDownloads: own, percent: 41)
    }

    @Test func aLinkSaysItsStateInWords() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(7 * 86400)), now: now).kind == .working)
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(3600)), now: now).kind == .endingSoon)
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(-60)), now: now).kind == .ended)
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(86400 * 3), stopped: now), now: now).kind == .stopped)
        #expect(LabLinkState.of(sent(finished: false, ends: nil), now: now).words.hasPrefix("Sending stopped at 41%"))
        let used = try JSONDecoder().decode(LabLinkControl.Info.self, from: Data(
            #"{"status":"completed","download_count":3,"max_downloads":2,"expires_at":1900000000000,"is_expired":false}"#.utf8))
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(86400 * 3), max: 2, own: 1), info: used, now: now).kind == .usedUp)
        let gone = try JSONDecoder().decode(LabLinkControl.Info.self, from: Data(#"{"status":"deleted"}"#.utf8))
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(86400 * 3)), info: gone, now: now).kind == .ended)
        let once = try JSONDecoder().decode(LabLinkControl.Info.self, from: Data(
            #"{"status":"completed","download_count":2,"max_downloads":0,"expires_at":1900000000000,"is_expired":false}"#.utf8))
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(86400 * 3), own: 1), info: once, now: now).words.hasSuffix("downloaded once"))
        let purged = LabLinkControl.Info(status: "gone", download_count: nil, max_downloads: nil, expires_at: nil, is_expired: true)
        #expect(LabLinkState.of(sent(ends: now.addingTimeInterval(86400 * 3)), info: purged, now: now).words == "No longer on the server")
    }

    @Test func aFileFindsItsLinksByHashThenByName() {
        var mine = sent(ends: nil)
        mine.fileSHA256 = "aaa"
        var copy = sent(ends: nil)
        copy.sourceSHA256 = "aaa"
        copy.copyLabel = "720p copy"
        var other = sent(ends: nil)
        other.fileSHA256 = "bbb"
        let old = sent(ends: nil)
        let url = URL(fileURLWithPath: "/lab/files/a.mov")
        #expect(mine.belongs(to: url, sha256: "aaa"))
        #expect(copy.belongs(to: url, sha256: "aaa"))
        #expect(!other.belongs(to: url, sha256: "aaa"))
        #expect(old.belongs(to: url, sha256: "aaa"))
        #expect(!old.belongs(to: URL(fileURLWithPath: "/lab/files/b.mov"), sha256: nil))
        #expect(copy.titleOnFilePage.hasPrefix("720p copy · Sent"))
    }

    @Test func aSendInProgressSaysSoNotStopped() {
        var record = sent(finished: false, ends: nil)
        #expect(LabLinkState.of(record).kind == .partWay)
        record.sendingNow = true
        record.percent = 62
        #expect(LabLinkState.of(record).words == "Sending now · 62%")
    }

    @Test func timeLeftComesFromTheSpeedGiven() {
        #expect(LabTransferEstimate.secondsLeft(total: 100_000_000, moved: 0, mbps: 8) == 100)
        #expect(LabTransferEstimate.secondsLeft(total: 100, moved: 100, mbps: 8) == nil)
        #expect(LabTransferEstimate.secondsLeft(total: 100, moved: 0, mbps: nil) == nil)
    }

    @MainActor @Test func theWholeTransferIsDrawnInFewPointsAndGapsStayGaps() {
        let log = LabSpeedLog()
        let start = Date(timeIntervalSince1970: 0)
        for second in 0..<600 { log.add(Double(second % 30), at: start.addingTimeInterval(Double(second))) }
        log.add(5, at: start.addingTimeInterval(700))
        #expect(log.points.last?.stretch == 1)
        let whole = LabSpeedLog.shown(log.points, whole: true, limit: 100)
        #expect(whole.count <= 102)
        #expect(whole.last?.stretch == 1)
        let recent = LabSpeedLog.shown(log.points, whole: false)
        #expect(recent.allSatisfy { start.addingTimeInterval(700).timeIntervalSince($0.date) <= 120 })
        #expect(log.compact.first == [0, 0])
    }
}
