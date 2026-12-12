import CryptoKit
import Foundation
import Observation
import QuickLook
import SGitVault
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

// POC 10: the other way. A send.sgit.ai link (typed, pasted or scanned) is downloaded in parts, in parallel, with the
// same dashboard as the upload, then decrypted on this phone, checked against its tag, and kept in the lab, from where
// it can be watched, saved to Photos or Files, or sent again.

/// Reads the SGMETA envelope at the start of a decrypted file: the file name, and where the file's bytes begin.
enum LabEnvelopeReader {
    enum Result: Equatable {
        case needMore
        case none
        case found(filename: String?, headerBytes: Int)
    }

    static func read(_ prefix: Data) -> Result {
        let magic = Data("SGMETA".utf8) + Data([0])
        if prefix.count < magic.count {
            return magic.starts(with: prefix) ? .needMore : .none
        }
        guard prefix.starts(with: magic) else { return .none }
        guard prefix.count >= magic.count + 4 else { return .needMore }
        let lengthBytes = prefix.subdata(in: (prefix.startIndex + magic.count)..<(prefix.startIndex + magic.count + 4))
        let length = lengthBytes.reduce(0) { $0 << 8 | Int($1) }
        guard length < 1 << 20 else { return .none }
        let total = magic.count + 4 + length
        guard prefix.count >= total else { return .needMore }
        let json = prefix.subdata(in: (prefix.startIndex + magic.count + 4)..<(prefix.startIndex + total))
        let name = (try? JSONSerialization.jsonObject(with: json) as? [String: Any])?["filename"] as? String
        return .found(filename: name.map(safeName), headerBytes: total)
    }

    /// A file name that cannot leave the lab's folder.
    static func safeName(_ name: String) -> String {
        let last = name.split(separator: "/").last.map(String.init) ?? ""
        let cleaned = last.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "received" : cleaned
    }
}

/// What is kept on disk about a download, so it can be resumed: which parts are already on this phone.
struct LabDownloadJournal: Codable, Sendable {
    var transferId: String
    var server: String
    var totalBytes: Int
    var partBytes: Int
    var done: [Int]
    var started: Date
    var finished = false
    var fileName: String?
    var fileBytes: Int?
    var plaintextSHA256: String?

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "lab/downloads", directoryHint: .isDirectory)
    }

    static func cipherURL(_ transferId: String) -> URL { folder.appending(path: "\(transferId).cipher") }
    static func keychainName(_ transferId: String) -> String { "rx.\(transferId)" }

    static func load(_ transferId: String) -> LabDownloadJournal? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: folder.appending(path: "\(transferId).json")))
            .flatMap { try? decoder.decode(LabDownloadJournal.self, from: $0) }
    }

    static func all() -> [LabDownloadJournal] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(LabDownloadJournal.self, from: Data(contentsOf: $0)) }
            .sorted { $0.started > $1.started }
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) {
            try? data.write(to: Self.folder.appending(path: "\(transferId).json"), options: .atomic)
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.folder.appending(path: "\(transferId).json"))
        try? FileManager.default.removeItem(at: Self.cipherURL(transferId))
        LabKeychain.remove(Self.keychainName(transferId))
    }

    var link: String? {
        LabKeychain.load(Self.keychainName(transferId)).map { "https://send.sgit.ai/open/#\(transferId)/\(LabKeyText.of($0))" }
    }
}

/// The downloaded ciphertext, written part by part at its offset.
actor LabCipherFile {
    private let handle: FileHandle

    init(url: URL, size: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try FileHandle(forUpdating: url)
        let current = try handle.seekToEnd()
        if Int(current) != size { try handle.truncate(atOffset: UInt64(size)) }
    }

    func write(_ data: Data, at offset: Int) throws {
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: data)
    }

    func close() throws {
        try handle.synchronize()
        try handle.close()
    }
}

/// Watches one download request: its task, so the bytes received can be read while it runs, and its metrics.
final class LabReceiveWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var collected: URLSessionTaskMetrics?

    var received: Int { lock.lock(); defer { lock.unlock() }; return Int(task?.countOfBytesReceived ?? 0) }
    var metrics: URLSessionTaskMetrics? { lock.lock(); defer { lock.unlock() }; return collected }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.lock(); self.task = task; lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock(); collected = metrics; lock.unlock()
    }
}

/// The download address, fetched again when S3 says it has expired.
actor LabDownloadAddress {
    private let client: LabSendClient
    private let transferId: String
    private var current: URL?

    init(client: LabSendClient, transferId: String) {
        self.client = client
        self.transferId = transferId
    }

    func url(fresh: Bool = false) async throws -> URL {
        if let current, !fresh { return current }
        let (data, _) = try await client.call("GET", "/api/presigned/download-url/\(transferId)", auth: false)
        let answer = try client.decode(LabSendClient.DownloadURL.self, data, "presigned/download-url")
        guard let url = URL(string: answer.download_url) else {
            throw LabSendClient.Failure(path: "presigned/download-url", status: 200, body: "no address")
        }
        current = url
        return url
    }
}

@MainActor
@Observable
final class LabDownloadRun: LabTransferShowing {
    static let shared = LabDownloadRun()
    static let logName = "poc10-last-download"
    nonisolated static let partBytes = 8 * 1024 * 1024

    enum Phase: String { case idle, preparing, downloading, decrypting, done, failed, stopped }

    var phase: Phase = .idle
    var parts: [LabPart] = []
    var events: [LabEvent] = []
    var transferId: String?
    var totalBytes = 0
    var receivedBytes = 0
    var liveMbps = 0.0
    /// The speed once a second, from this download's start.
    let speedLog = LabSpeedLog()
    var retryAt: Date?
    var problem: String?
    var output: URL?
    var plaintextSHA256 = ""
    var decrypted = 0
    var startedAt: Date?
    var finishedAt: Date?
    var workers = 4 {
        didSet {
            let value = workers
            let throttle = self.throttle
            Task { await throttle.set(value) }
        }
    }

    let throttle = LabThrottle(limit: 4)
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var clock = Date()
    @ObservationIgnored private var samples: [(Date, Int)] = []
    @ObservationIgnored private var retryRequested = false
    @ObservationIgnored private var link: LabLink?
    @ObservationIgnored private var server: URL?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() { events = LabLogFile.load(Self.logName) }

    var running: Bool { phase == .preparing || phase == .downloading || phase == .decrypting }
    var elapsed: TimeInterval { (finishedAt ?? Date()).timeIntervalSince(startedAt ?? Date()) }
    var inFlightBytes: Int { parts.filter { $0.state == .sending }.reduce(0) { $0 + $1.sentBytes } }
    var movedBytes: Int { receivedBytes + inFlightBytes }
    var averageMbps: Double { elapsed > 0 ? Double(receivedBytes) * 8 / elapsed / 1_000_000 : 0 }
    var lastLine: String? { events.last?.text }
    var doneWord: String { "received" }
    var finished: Bool { phase == .done }
    var active: Bool { running }
    var canResume: Bool { !running && link != nil && phase != .done && phase != .idle }
    var headline: String {
        switch phase {
        case .idle: "Ready"
        case .preparing: "Asking for the file"
        case .downloading: retryAt != nil ? "Waiting to try again" : "Downloading"
        case .decrypting: "Decrypting on this phone"
        case .done: output?.lastPathComponent ?? "Received"
        case .failed: "Stopped by a problem"
        case .stopped: "Paused"
        }
    }

    func log(_ level: Int, _ stage: String, _ text: String, part: Int? = nil) {
        let event = LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text, part: part)
        events.append(event)
        LabLogFile.append(Self.logName, event)
    }

    func start(_ link: LabLink, server: URL) {
        guard !running, let key = link.key else { return }
        self.link = link
        self.server = server
        LabLogFile.archive(Self.logName)
        LabLogFile.reset(Self.logName)
        events = []
        parts = []
        clock = Date()
        startedAt = Date()
        finishedAt = nil
        problem = nil
        output = nil
        plaintextSHA256 = ""
        decrypted = 0
        receivedBytes = 0
        totalBytes = 0
        samples = []
        liveMbps = 0
        retryAt = nil
        retryRequested = false
        transferId = link.transferId
        phase = .preparing
        speedLog.start { [weak self] in
            guard let self, self.running else { return nil }
            return self.liveMbps
        }
        LabKeychain.save(LabDownloadJournal.keychainName(link.transferId), key: key)
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "lab.download") { [weak self] in
            MainActor.assumeIsolated {
                self?.log(1, "app", "iOS ended the background time: the download waits until the app is opened again")
                self?.endBackgroundTask()
            }
        }
        log(1, "plan", "Downloading transfer \(link.transferId) from \(server.host() ?? server.absoluteString)")
        let client = LabSendClient(server: server, token: "")
        let throttle = self.throttle
        let id = link.transferId
        task = Task.detached { [weak self] in
            await self?.run(transferId: id, key: key, client: client, throttle: throttle, server: server)
        }
    }

    func resumeLast() {
        guard let link, let server, canResume else { return }
        start(link, server: server)
    }

    func pause() {
        task?.cancel()
        log(1, "control", "Paused by you: the parts already here are kept")
    }

    func retryNow() {
        guard running else { return }
        retryRequested = true
        log(1, "control", "Try again now, asked by you")
    }

    fileprivate func takeRetryRequest() -> Bool {
        defer { retryRequested = false }
        return retryRequested
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        backgroundTask = .invalid
    }

    // MARK: Called from the download task

    private func planned(total: Int, count: Int, done: [Int]) {
        totalBytes = total
        parts = (1...count).map { number in
            var part = LabPart(number: number)
            part.bytes = min(Self.partBytes, total - (number - 1) * Self.partBytes)
            if done.contains(number) { part.state = .sent }
            return part
        }
        receivedBytes = parts.filter { $0.state == .sent }.reduce(0) { $0 + $1.bytes }
        phase = .downloading
        log(1, "plan", "\(LabFormat.bytes(total)) of ciphertext in \(count) parts of \(LabFormat.bytes(Self.partBytes))\(done.isEmpty ? "" : "; \(done.count) already on this phone")")
    }

    private func partStarted(_ number: Int) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .sending
        parts[number - 1].sentBytes = 0
        parts[number - 1].attempts += 1
    }

    private func partProgress(_ number: Int, received: Int) {
        guard parts.indices.contains(number - 1), parts[number - 1].state == .sending else { return }
        parts[number - 1].sentBytes = min(received, parts[number - 1].bytes)
        let now = Date()
        samples.append((now, movedBytes))
        samples.removeAll { now.timeIntervalSince($0.0) > 10 }
        if let first = samples.first, let last = samples.last, last.0.timeIntervalSince(first.0) > 0.5 {
            liveMbps = Double(last.1 - first.1) * 8 / last.0.timeIntervalSince(first.0) / 1_000_000
        }
    }

    private func partDone(_ number: Int, ms: Int, sha256: String, journal: LabDownloadJournal) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .sent
        parts[number - 1].sentBytes = parts[number - 1].bytes
        parts[number - 1].ms = ms
        parts[number - 1].sha256 = sha256
        parts[number - 1].mbps = ms > 0 ? Double(parts[number - 1].bytes) * 8 / Double(ms) / 1000 : 0
        receivedBytes += parts[number - 1].bytes
        var updated = journal
        updated.done = parts.filter { $0.state == .sent }.map(\.number)
        updated.save()
        log(3, "download", "part \(number) received in \(ms) ms (\(String(format: "%.1f", parts[number - 1].mbps)) Mbit/s), sha256 \(sha256.prefix(16))…", part: number)
    }

    private func partHeld(_ number: Int, why: String) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .held
        parts[number - 1].sentBytes = 0
        log(2, "download", "part \(number) gave up for now (\(why)); tried again soon", part: number)
    }

    private func partCancelled(_ number: Int) {
        guard parts.indices.contains(number - 1), parts[number - 1].state == .sending else { return }
        parts[number - 1].state = .waiting
        parts[number - 1].sentBytes = 0
    }

    private func waitingToRetry(_ count: Int, seconds: Int, round: Int) {
        retryAt = Date().addingTimeInterval(TimeInterval(seconds))
        log(1, "download", "\(count) part\(count == 1 ? "" : "s") waiting: round \(round) of trying again in \(seconds) s")
    }

    private func retrying() { retryAt = nil }

    private func decrypting() {
        phase = .decrypting
        log(1, "decrypt", "Every part is here: decrypting on this phone and checking the tag")
    }

    private func decryptProgress(_ bytes: Int) { decrypted = bytes }

    private func completed(_ url: URL, sha256: String, seconds: Double, journal: LabDownloadJournal) {
        output = url
        plaintextSHA256 = sha256
        phase = .done
        finishedAt = Date()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        var updated = journal
        updated.finished = true
        updated.fileName = url.lastPathComponent
        updated.fileBytes = LabFiles.size(url)
        updated.plaintextSHA256 = sha256
        updated.done = parts.map(\.number)
        updated.save()
        try? FileManager.default.removeItem(at: LabDownloadJournal.cipherURL(journal.transferId))
        log(1, "done", "Received \(url.lastPathComponent): \(LabFormat.bytes(LabFiles.size(url))), tag valid, decrypted in \(LabFormat.duration(seconds)); sha256 \(sha256)")
    }

    private func ended(_ message: String, cancelled: Bool) {
        problem = message
        for index in parts.indices where parts[index].state == .sending {
            parts[index].state = .waiting
            parts[index].sentBytes = 0
        }
        phase = cancelled ? .stopped : .failed
        finishedAt = Date()
        retryAt = nil
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        log(1, cancelled ? "stopped" : "failed", message)
    }

    private var stopping: Bool { phase == .failed || phase == .stopped }

    // MARK: The download

    private nonisolated func ms(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

    private nonisolated func run(transferId: String, key: SymmetricKey, client: LabSendClient, throttle: LabThrottle,
                                 server: URL) async {
        do {
            let address = LabDownloadAddress(client: client, transferId: transferId)
            var t = Date()
            var url = try await address.url()
            await log(3, "api", "GET /api/presigned/download-url 200 in \(ms(since: t)) ms")
            t = Date()
            var probe = URLRequest(url: url)
            probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            var response = try await URLSession.shared.data(for: probe).1
            if (response as? HTTPURLResponse)?.statusCode == 403 {
                url = try await address.url(fresh: true)
                probe.url = url
                response = try await URLSession.shared.data(for: probe).1
            }
            let http = response as? HTTPURLResponse
            guard let range = http?.value(forHTTPHeaderField: "Content-Range"),
                  let total = range.split(separator: "/").last.flatMap({ Int($0) }), total > 28 else {
                throw LabSendClient.Failure(path: "download", status: http?.statusCode ?? 0, body: "the size of the file was not given")
            }
            await log(3, "api", "GET bytes=0-0 \(http?.statusCode ?? 0) in \(ms(since: t)) ms: \(range)")
            let partBytes = Self.partBytes
            let count = (total + partBytes - 1) / partBytes
            var loaded = LabDownloadJournal.load(transferId)
            if loaded == nil || loaded?.totalBytes != total || loaded?.partBytes != partBytes || loaded?.finished == true {
                loaded = LabDownloadJournal(transferId: transferId, server: server.absoluteString, totalBytes: total,
                                             partBytes: partBytes, done: [], started: Date())
                try? FileManager.default.removeItem(at: LabDownloadJournal.cipherURL(transferId))
            }
            guard let journal = loaded else { return }
            journal.save()
            await planned(total: total, count: count, done: journal.done)
            let file = try LabCipherFile(url: LabDownloadJournal.cipherURL(transferId), size: total)

            var missing = (1...count).filter { !journal.done.contains($0) }
            var round = 0
            while !missing.isEmpty {
                if round > 0 {
                    let wait = min(120, 15 * round)
                    await waitingToRetry(missing.count, seconds: wait, round: round)
                    let until = Date().addingTimeInterval(TimeInterval(wait))
                    while Date() < until {
                        try Task.checkCancellation()
                        if await stopping { throw CancellationError() }
                        if await takeRetryRequest() { break }
                        try await Task.sleep(for: .seconds(1))
                    }
                    await retrying()
                }
                round += 1
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for number in missing {
                        while !(await throttle.tryEnter()) {
                            try Task.checkCancellation()
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        group.addTask {
                            await self.fetch(number, total: total, partBytes: partBytes, address: address, file: file,
                                             journal: journal)
                            await throttle.leave()
                        }
                    }
                    try await group.waitForAll()
                }
                try Task.checkCancellation()
                let current = await self.parts
                let have = current.filter { $0.state == .sent }.map(\.number)
                missing = (1...count).filter { !have.contains($0) }
            }
            try await file.close()
            await decrypting()
            let started = Date()
            let (output, sha) = try Self.open(cipher: LabDownloadJournal.cipherURL(transferId), total: total, key: key,
                                              fallbackName: "received-\(transferId)") { done in
                Task { @MainActor [weak self] in self?.decryptProgress(done) }
            }
            await completed(output, sha256: sha, seconds: Date().timeIntervalSince(started), journal: journal)
        } catch {
            let cancelled = error is CancellationError || Task.isCancelled
            await ended(cancelled ? "Paused. The parts already here are kept: Resume gets only the missing ones."
                                  : error.localizedDescription + ". The parts already here are kept: Resume gets only the missing ones.",
                        cancelled: cancelled)
        }
    }

    /// One part: a ranged GET with a watchdog (45 s without a byte is a stall), six attempts, then it waits for the next
    /// round. An expired address is fetched again.
    private nonisolated func fetch(_ number: Int, total: Int, partBytes: Int, address: LabDownloadAddress, file: LabCipherFile,
                                   journal: LabDownloadJournal) async {
        let from = (number - 1) * partBytes
        let to = min(total, from + partBytes) - 1
        var lastError = "no answer"
        for attempt in 1...6 {
            if Task.isCancelled { await partCancelled(number); return }
            await partStarted(number)
            let started = Date()
            let watcher = LabReceiveWatcher()
            do {
                let target = try await address.url()
                let request: URLRequest = {
                    var made = URLRequest(url: target)
                    made.setValue("bytes=\(from)-\(to)", forHTTPHeaderField: "Range")
                    made.timeoutInterval = 120
                    return made
                }()
                let attemptTask = Task { try await LabDownloadSession.shared.data(for: request, delegate: watcher) }
                let dog = Task {
                    var seen = 0
                    var quietSince = Date()
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        let now = watcher.received
                        await self.partProgress(number, received: now)
                        if now != seen { seen = now; quietSince = Date() }
                        if Date().timeIntervalSince(quietSince) >= labStallSeconds { attemptTask.cancel(); return }
                    }
                }
                let (data, response) = try await withTaskCancellationHandler {
                    try await attemptTask.value
                } onCancel: {
                    attemptTask.cancel()
                }
                dog.cancel()
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 403 {
                    _ = try? await address.url(fresh: true)
                    lastError = "the address expired; asked for a new one"
                    await log(2, "download", "part \(number) attempt \(attempt): 403, asking for a new address", part: number)
                    continue
                }
                guard status == 206 || (status == 200 && from == 0 && to == total - 1), data.count == to - from + 1 else {
                    lastError = "answered \(status) with \(data.count) bytes"
                    await log(2, "download", "part \(number) attempt \(attempt): \(lastError)", part: number)
                    try await Task.sleep(for: .seconds(min(30, 1 << attempt)))
                    continue
                }
                try await file.write(data, at: from)
                let timing = LabTiming.from(watcher.metrics, name: "part \(number)", kind: "download", bytes: data.count,
                                            fallbackMs: ms(since: started))
                await log(3, "timing", timing.line, part: number)
                await partDone(number, ms: ms(since: started), sha256: LabHex.of(SHA256.hash(data: data)), journal: journal)
                return
            } catch {
                if Task.isCancelled { await partCancelled(number); return }
                lastError = error.localizedDescription
                await log(2, "download", "part \(number) attempt \(attempt) failed after \(ms(since: started)) ms and \(LabFormat.bytes(watcher.received)): \(lastError)", part: number)
                try? await Task.sleep(for: .seconds(min(30, 1 << attempt)))
            }
        }
        await partHeld(number, why: lastError)
    }

    /// Decrypts the downloaded ciphertext into the lab: iv(12) || ciphertext || tag(16). The SGMETA envelope gives the
    /// file name. Nothing is kept unless the tag matches.
    nonisolated static func open(cipher: URL, total: Int, key: SymmetricKey, fallbackName: String,
                                 progress: @escaping @Sendable (Int) -> Void) throws -> (URL, String) {
        let handle = try FileHandle(forReadingFrom: cipher)
        defer { try? handle.close() }
        guard let iv = try handle.read(upToCount: 12), iv.count == 12 else {
            throw LabSendClient.Failure(path: "decrypt", status: 0, body: "the file is too short")
        }
        let stream = try VaultGCMStream(key: key, iv: iv, direction: .open)
        let temp = FileManager.default.temporaryDirectory.appending(path: "lab-\(UUID().uuidString).part")
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        let out = try FileHandle(forWritingTo: temp)
        var hash = SHA256()
        var pending = Data()
        var header: LabEnvelopeReader.Result = .needMore
        var name: String?
        var offset = 12
        var reported = 0
        let end = total - 16
        do {
            while offset < end {
                let take = min(1 << 20, end - offset)
                guard let block = try handle.read(upToCount: take), block.count == take else {
                    throw LabSendClient.Failure(path: "decrypt", status: 0, body: "the file ended early")
                }
                offset += take
                var plain = try stream.update(block)
                if header == .needMore {
                    pending.append(plain)
                    header = LabEnvelopeReader.read(pending)
                    switch header {
                    case .needMore: continue
                    case .none: plain = pending
                    case .found(let filename, let bytes):
                        name = filename
                        plain = pending.subdata(in: bytes..<pending.count)
                    }
                    pending = Data()
                }
                hash.update(data: plain)
                try out.write(contentsOf: plain)
                if offset - reported >= 8 << 20 || offset == end {
                    reported = offset
                    progress(offset)
                }
            }
            if header == .needMore, !pending.isEmpty {
                hash.update(data: pending)
                try out.write(contentsOf: pending)
            }
            let tag = try handle.read(upToCount: 16) ?? Data()
            guard stream.finish() == tag else {
                throw LabSendClient.Failure(path: "decrypt", status: 0, body: "the authentication tag does not match: the bytes are not what was sent (or the key is wrong)")
            }
            try out.close()
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        let named = temp.deletingLastPathComponent().appending(path: name ?? fallbackName)
        try? FileManager.default.removeItem(at: named)
        try FileManager.default.moveItem(at: temp, to: named)
        let kept = try LabFiles.adopt(named)
        return (kept, LabHex.of(hash.finalize()))
    }
}

/// POC 10: download a send.sgit.ai link with the same dashboard as the upload.
struct LabDownloadView: View {
    var initialLink: String = ""
    @State private var run = LabDownloadRun.shared
    @State private var text = ""
    @State private var scanning = false
    @State private var preview: URL?
    @State private var saved: String?
    @State private var level = 2
    @AppStorage("lab.server") private var serverText = "https://dev.send.sgraph.ai"

    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }
    private var parsed: LabLink? { LabLink.parse(text) }

    var body: some View {
        List {
            if run.phase != .idle {
                Section { LabTransferDashboard(run: run) }
                if run.phase == .decrypting {
                    Section("Decrypting") {
                        ProgressView(value: Double(run.decrypted), total: Double(max(run.totalBytes, 1)))
                        Text("\(LabFormat.bytes(run.decrypted)) of \(LabFormat.bytes(run.totalBytes))").font(.caption.monospacedDigit())
                    }
                }
                controls
                if let problem = run.problem { Section { Text(problem).foregroundStyle(.red) } }
                if let output = run.output { received(output) }
            }
            Section {
                TextField("send.sgit.ai link, or id/key", text: $text, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                HStack {
                    Button("Paste", systemImage: "doc.on.clipboard") { text = UIPasteboard.general.string ?? "" }
                    Spacer()
                    if canScan { Button("Scan a QR code", systemImage: "qrcode.viewfinder") { scanning = true } }
                }
                .buttonStyle(.borderless)
                if !text.isEmpty && parsed == nil {
                    Text("Not a link: expected https://send.sgit.ai/open/#<id>/<key>").font(.caption).foregroundStyle(.red)
                }
                TextField("Server", text: $serverText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                Stepper("Parts in flight: \(run.workers)", value: $run.workers, in: 1...12)
                Button {
                    if let parsed, let server = URL(string: serverText) { run.start(parsed, server: server) }
                } label: {
                    Label("Download and decrypt", systemImage: "arrow.down.circle.fill")
                }
                .disabled(parsed == nil || run.running)
            } header: {
                Text("Receive")
            } footer: {
                Text("The key after the # never leaves this phone: only the id is sent to the server. Parts come in parallel, 8 MiB each, and are kept as they arrive, so a pause or a lost network loses nothing. The file is decrypted and checked once every part is here.")
            }
            if run.phase != .idle {
                Section {
                    Picker("Detail", selection: $level) {
                        Text("Simple").tag(1)
                        Text("Stages").tag(2)
                        Text("Everything").tag(3)
                    }
                    .pickerStyle(.segmented)
                }
                if level >= 3 {
                    Section("Parts") {
                        ForEach(run.parts.filter { $0.state != .waiting }) { part in
                            Text("Part \(part.number) · \(part.state.rawValue) · \(LabFormat.bytes(part.bytes))\(part.ms > 0 ? " · \(part.ms) ms" : "")\(part.attempts > 1 ? " · \(part.attempts) attempts" : "")\(part.sha256.isEmpty ? "" : " · sha256 \(part.sha256.prefix(16))…")")
                                .font(.caption2.monospaced())
                        }
                    }
                }
                Section("Latest") {
                    LabLogList(events: Array(run.events.filter { $0.level <= level }.suffix(8).reversed()))
                    NavigationLink {
                        LabLogScreen(title: "POC 10 log") { run.events }
                    } label: {
                        Label("The whole log (\(run.events.count) lines)", systemImage: "list.bullet.rectangle")
                    }
                }
            }
        }
        .navigationTitle("POC 10")
        .scrollDismissesKeyboard(.immediately)
        .onAppear { if text.isEmpty { text = initialLink } }
        .sheet(isPresented: $scanning) {
            QRScanner { found in
                text = found
                scanning = false
            }
            .ignoresSafeArea()
        }
        .quickLookPreview($preview)
    }

    private var controls: some View {
        Section {
            if run.running {
                if run.waitingParts > 0 {
                    Button { run.retryNow() } label: {
                        Label("Try the \(run.waitingParts) waiting parts again now", systemImage: "arrow.clockwise.circle.fill")
                    }
                }
                if run.phase == .downloading {
                    Button { run.pause() } label: { Label("Pause, keep what is here", systemImage: "pause.circle") }
                }
            } else if run.canResume {
                Button { run.resumeLast() } label: {
                    Label("Resume: get the \(run.parts.count - run.doneParts) missing parts", systemImage: "play.circle.fill")
                }
            }
        }
    }

    private func received(_ url: URL) -> some View {
        let type = UTType(filenameExtension: url.pathExtension)
        let isVideo = type?.conforms(to: .movie) ?? false
        let isImage = type?.conforms(to: .image) ?? false
        return Section("Received") {
            LabValue(name: "File", value: url.lastPathComponent)
            LabValue(name: "Size", value: LabFormat.bytes(LabFiles.size(url)))
            Text("sha256 \(run.plaintextSHA256)").font(.caption2.monospaced()).textSelection(.enabled)
            Button { preview = url } label: { Label("Open", systemImage: "eye") }
            if isVideo || isImage {
                Button {
                    Task {
                        do {
                            try await PhotoLibrary.save(url, isVideo: isVideo)
                            saved = "Saved to Photos"
                        } catch {
                            saved = "Photos said no: \(error.localizedDescription)"
                        }
                    }
                } label: {
                    Label("Save to Photos", systemImage: "photo.badge.plus")
                }
            }
            ShareLink(item: url) { Label("Save to Files, or share", systemImage: "square.and.arrow.up") }
            if let saved { Text(saved).font(.caption).foregroundStyle(.secondary) }
            Text("It is also in the lab now (POC 11), so it can be sent again or cut in POC 5.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Downloads' own session: room for 16 connections to the storage host (the shared session allows 4 on iPhone, so
/// ranges asked for in parallel queued behind each other).
enum LabDownloadSession {
    static let shared: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 16
        return URLSession(configuration: configuration)
    }()
}
