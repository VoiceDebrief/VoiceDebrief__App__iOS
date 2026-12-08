import CryptoKit
import Foundation
import Observation
import SGitVault
import UIKit

/// Reads a file and hands out its ciphertext a part at a time: iv, then AES-GCM over the envelope and the file,
/// then the tag. Memory holds one part and one read block. Used by one task only.
final class LabSealer {
    let partBytes: Int
    private let handle: FileHandle
    private let stream: VaultGCMStream
    private var buffer = Data()
    private var header: Data?
    private var finished = false
    private(set) var plainHash = SHA256()
    private(set) var cipherHash = SHA256()
    private(set) var encryptSeconds = 0.0
    private static let readBytes = 1 << 20

    init(file: URL, filename: String, key: SymmetricKey, iv: Data, partBytes: Int) throws {
        self.partBytes = partBytes
        handle = try FileHandle(forReadingFrom: file)
        stream = try VaultGCMStream(key: key, iv: iv, direction: .seal)
        header = LabEnvelope.header(filename: filename)
        buffer.append(iv)
        cipherHash.update(data: iv)
    }

    deinit { try? handle.close() }

    private func seal(_ plain: Data) throws {
        plainHash.update(data: plain)
        let started = Date()
        let sealed = try stream.update(plain)
        encryptSeconds += Date().timeIntervalSince(started)
        cipherHash.update(data: sealed)
        buffer.append(sealed)
    }

    /// The next part of the ciphertext, or nil when all of it has been handed out.
    func next() throws -> Data? {
        if let first = header {
            header = nil
            try seal(first)
        }
        while buffer.count < partBytes && !finished {
            if let block = try handle.read(upToCount: Self.readBytes), !block.isEmpty {
                try seal(block)
            } else {
                let tag = stream.finish()
                cipherHash.update(data: tag)
                buffer.append(tag)
                finished = true
            }
        }
        guard !buffer.isEmpty else { return nil }
        let take = min(partBytes, buffer.count)
        let part = buffer.prefix(take)
        buffer = Data(buffer.dropFirst(take))
        return Data(part)
    }
}

/// POC 2: one upload of one file as an SG/Send transfer, in parts, with every step on screen.
@MainActor
@Observable
final class LabUploadRun {
    /// One run for the whole app, so leaving the screen never loses an upload in progress.
    static let shared = LabUploadRun()

    private init() {
        let center = NotificationCenter.default
        let watched: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "The app went to the background"),
            (UIApplication.willEnterForegroundNotification, "The app came back to the front"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "The phone is locking"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "The phone was unlocked"),
        ]
        for (name, text) in watched {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lifecycle(text) }
            }
        }
    }

    enum Phase: String { case idle, preparing, sending, completing, done, failed, stopped }

    var phase: Phase = .idle
    var events: [LabEvent] = []
    var parts: [LabPart] = []
    var fileName = ""
    var fileBytes = 0
    var ciphertextBytes = 0
    var partBytes = 0
    var encryptedBytes = 0
    var sentBytes = 0
    var transferId: String?
    var link: String?
    var problem: String?
    var expiresAt: Date?
    var startedAt: Date?
    var finishedAt: Date?
    var plaintextSHA256 = ""
    var ciphertextSHA256 = ""
    var encryptSeconds = 0.0
    var verifyText: String?
    var verifying = false
    var keepAwake = true
    /// Part size in MiB: smaller parts show progress sooner and lose less when one must be sent again (S3's minimum is 5).
    var partMiB = 10
    /// Bytes per second over the last ten seconds, from what every request reports.
    var liveMbps = 0.0
    @ObservationIgnored private var samples: [(Date, Int)] = []
    @ObservationIgnored private var lastPartLog: [Int: Date] = [:]
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    var workers = 5 {
        didSet {
            let value = workers
            let throttle = self.throttle
            Task { await throttle.set(value) }
            log(2, "control", "parts in flight set to \(value)\(value == 0 ? " (paused)" : "")")
        }
    }

    let throttle = LabThrottle(limit: 5)
    private var task: Task<Void, Never>?
    private var clock = Date()
    private var key: SymmetricKey?
    private var server: URL?
    private var journal: LabJournal?

    var running: Bool { phase == .preparing || phase == .sending || phase == .completing }
    var elapsed: TimeInterval { (finishedAt ?? Date()).timeIntervalSince(startedAt ?? Date()) }
    var mbps: Double { elapsed > 0 ? Double(sentBytes) * 8 / elapsed / 1_000_000 : 0 }
    var sentParts: Int { parts.filter { $0.state == .sent }.count }
    var sendingParts: Int { parts.filter { $0.state == .sending }.count }
    var inFlightBytes: Int { parts.filter { $0.state == .sending }.reduce(0) { $0 + $1.sentBytes } }
    var movedBytes: Int { sentBytes + inFlightBytes }

    func log(_ level: Int, _ stage: String, _ text: String, part: Int? = nil) {
        events.append(LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text, part: part))
    }

    func start(file: URL, server: URL, token: String) {
        guard !running else { return }
        events = []
        parts = []
        link = nil
        problem = nil
        transferId = nil
        verifyText = nil
        sentBytes = 0
        encryptedBytes = 0
        clock = Date()
        startedAt = Date()
        finishedAt = nil
        phase = .preparing
        fileName = file.lastPathComponent
        self.server = server
        let key = SymmetricKey(size: .bits256)
        self.key = key
        if keepAwake { UIApplication.shared.isIdleTimerDisabled = true }
        samples = []
        liveMbps = 0
        lastPartLog = [:]
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "lab.upload") { [weak self] in
            MainActor.assumeIsolated { self?.backgroundExpired() }
        }
        let partMiB = self.partMiB
        let client = LabSendClient(server: server, token: token)
        let throttle = self.throttle
        let workers = self.workers
        log(1, "plan", "Sending \(fileName) to \(server.host() ?? server.absoluteString)")
        task = Task.detached { [weak self] in
            guard let self else { return }
            await throttle.set(workers)
            await self.run(file: file, client: client, key: key, throttle: throttle, partMiB: partMiB)
        }
    }

    func stop() {
        task?.cancel()
        log(1, "control", "Stopped by you")
    }

    private func ended(_ phase: Phase) {
        self.phase = phase
        finishedAt = Date()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        journal?.finished = phase == .done
        journal?.save()
    }

    private func lifecycle(_ text: String) {
        guard running else { return }
        var line = text
        if UIApplication.shared.applicationState == .background {
            let remaining = UIApplication.shared.backgroundTimeRemaining
            line += remaining < 10_000 ? String(format: "; iOS allows about %.0f s more in the background", remaining) : "; iOS has not yet set a time limit"
        }
        log(1, "app", line)
    }

    private func backgroundExpired() {
        log(1, "app", "iOS ended the background time: requests in flight will be stopped until the app is opened again")
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        backgroundTask = .invalid
    }

    // MARK: Called from the upload task

    private func partProgress(_ number: Int, sent: Int) {
        guard parts.indices.contains(number - 1), parts[number - 1].state == .sending else { return }
        parts[number - 1].sentBytes = sent
        let now = Date()
        samples.append((now, movedBytes))
        samples.removeAll { now.timeIntervalSince($0.0) > 10 }
        if let first = samples.first, let last = samples.last, last.0.timeIntervalSince(first.0) > 0.5 {
            liveMbps = Double(last.1 - first.1) * 8 / last.0.timeIntervalSince(first.0) / 1_000_000
        }
        if now.timeIntervalSince(lastPartLog[number] ?? .distantPast) >= 10 {
            lastPartLog[number] = now
            log(3, "upload", "part \(number): \(LabFormat.bytes(sent)) of \(LabFormat.bytes(parts[number - 1].bytes)) sent", part: number)
        }
    }

    private func planned(fileBytes: Int, ciphertextBytes: Int, partBytes: Int, count: Int) {
        self.fileBytes = fileBytes
        self.ciphertextBytes = ciphertextBytes
        self.partBytes = partBytes
        parts = (1...count).map { LabPart(number: $0) }
        log(1, "plan", "\(LabFormat.bytes(fileBytes)) file, \(LabFormat.bytes(ciphertextBytes)) encrypted, \(count) parts of \(LabFormat.bytes(partBytes))")
    }

    private func opened(transferId: String, expires: Int?, count: Int) {
        self.transferId = transferId
        if let expires { expiresAt = Date().addingTimeInterval(TimeInterval(expires)) }
        phase = .sending
        journal = LabJournal(file: fileName, fileBytes: fileBytes, ciphertextBytes: ciphertextBytes, partBytes: partBytes,
                             transferId: transferId, started: startedAt ?? Date(), urlExpiresSeconds: expires, parts: parts)
        journal?.save()
        log(2, "upload", "Transfer \(transferId) opened; \(count) part URLs, each valid for \(expires.map { "\($0) s" } ?? "an unknown time")")
    }

    private func partReady(_ number: Int, bytes: Int, sha256: String, md5: String) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].bytes = bytes
        parts[number - 1].sha256 = sha256
        parts[number - 1].md5 = md5
        parts[number - 1].state = .ready
        encryptedBytes += bytes
        log(3, "encrypt", "part \(number) encrypted: \(LabFormat.bytes(bytes)), sha256 \(sha256.prefix(16))…, md5 \(md5)", part: number)
    }

    private func partSending(_ number: Int, attempt: Int) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .sending
        parts[number - 1].sentBytes = 0
        parts[number - 1].attempts = attempt
        log(3, "upload", "part \(number) PUT to S3, attempt \(attempt)", part: number)
    }

    private func partSent(_ number: Int, etag: String, ms: Int) {
        guard parts.indices.contains(number - 1) else { return }
        var part = parts[number - 1]
        part.state = .sent
        part.etag = etag.replacingOccurrences(of: "\"", with: "")
        part.ms = ms
        part.mbps = ms > 0 ? Double(part.bytes) * 8 / Double(ms) / 1000 : 0
        parts[number - 1] = part
        sentBytes += part.bytes
        journal?.parts[number - 1] = part
        journal?.save()
        let check = part.etag == part.md5 ? "ETag = MD5 of the part" : "ETag differs from MD5"
        log(3, "upload", "part \(number) sent in \(ms) ms (\(String(format: "%.1f", part.mbps)) Mbit/s), ETag \(part.etag), \(check)", part: number)
    }

    private func partFailed(_ number: Int) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .failed
    }

    private func sealed(plain: String, cipher: String, seconds: Double) {
        plaintextSHA256 = plain
        ciphertextSHA256 = cipher
        encryptSeconds = seconds
        journal?.plaintextSHA256 = plain
        journal?.ciphertextSHA256 = cipher
        log(2, "encrypt", "All encrypted (AES time \(String(format: "%.2f", seconds)) s); plaintext sha256 \(plain), ciphertext sha256 \(cipher)")
    }

    private func finishedUpload(link: String) {
        self.link = link
        ended(.done)
        log(1, "done", "Sent: \(LabFormat.bytes(ciphertextBytes)) in \(LabFormat.duration(elapsed)), \(String(format: "%.1f", mbps)) Mbit/s average")
    }

    private func failed(_ message: String, cancelled: Bool) {
        problem = message
        for index in parts.indices where parts[index].state == .sending { parts[index].state = .failed }
        ended(cancelled ? .stopped : .failed)
        log(1, cancelled ? "stopped" : "failed", message)
    }

    private var failing: Bool { phase == .failed || phase == .stopped }

    // MARK: The upload

    private nonisolated func ms(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

    private nonisolated func run(file: URL, client: LabSendClient, key: SymmetricKey, throttle: LabThrottle, partMiB: Int) async {
        var uploadId: String?
        var transferId: String?
        do {
            let name = file.lastPathComponent
            let fileBytes = try VaultFileCipher.byteCount(of: file)
            let cipherBytes = LabEnvelope.ciphertextBytes(fileBytes: fileBytes, filename: name)

            var t = Date()
            let (capsData, _) = try await client.call("GET", "/api/presigned/capabilities", auth: false)
            await log(3, "api", "GET /api/presigned/capabilities 200 in \(ms(since: t)) ms")
            let caps = try client.decode(LabSendClient.Capabilities.self, capsData, "capabilities")
            guard caps.multipart_upload == true else {
                throw LabSendClient.Failure(path: "capabilities", status: 200, body: "this server cannot take uploads in parts")
            }
            let wanted = partMiB * 1024 * 1024
            let partBytes = min(caps.max_part_size ?? wanted, max(caps.min_part_size ?? 5 * 1024 * 1024, wanted))
            let count = LabEnvelope.parts(ciphertextBytes: cipherBytes, partBytes: partBytes)
            await planned(fileBytes: fileBytes, ciphertextBytes: cipherBytes, partBytes: partBytes, count: count)

            t = Date()
            let expiresAt = Int(Date().addingTimeInterval(7 * 86400).timeIntervalSince1970 * 1000)
            let (createdData, _) = try await client.call("POST", "/api/transfers/create", json: [
                "file_size_bytes": cipherBytes, "content_type_hint": "application/octet-stream",
                "max_downloads": 0, "expires_at": expiresAt])
            let created = try client.decode(LabSendClient.Created.self, createdData, "transfers/create")
            transferId = created.transfer_id
            await log(3, "api", "POST /api/transfers/create 200 in \(ms(since: t)) ms: transfer \(created.transfer_id), expires in 7 days")

            t = Date()
            let (initData, _) = try await client.call("POST", "/api/presigned/initiate", json: [
                "transfer_id": created.transfer_id, "file_size_bytes": cipherBytes, "num_parts": count])
            let initiated = try client.decode(LabSendClient.Initiated.self, initData, "presigned/initiate")
            uploadId = initiated.upload_id
            var urls: [Int: URL] = [:]
            for part in initiated.part_urls { urls[part.part_number] = URL(string: part.upload_url) }
            guard urls.count == count else {
                throw LabSendClient.Failure(path: "presigned/initiate", status: 200, body: "\(urls.count) part URLs for \(count) parts")
            }
            let expires = urls[1].flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.first { $0.name == "X-Amz-Expires" }?.value.flatMap { Int($0) }
            await log(3, "api", "POST /api/presigned/initiate 200 in \(ms(since: t)) ms; server part size \(initiated.part_size.map { "\($0)" } ?? "not given")")
            await opened(transferId: created.transfer_id, expires: expires, count: count)

            let iv = Data(AES.GCM.Nonce())
            let sealer = try LabSealer(file: file, filename: name, key: key, iv: iv, partBytes: partBytes)
            var etags: [Int: String] = [:]
            try await withThrowingTaskGroup(of: (Int, String).self) { group in
                var number = 1
                while let chunk = try sealer.next() {
                    try Task.checkCancellation()
                    if await failing { throw CancellationError() }
                    let current = number
                    number += 1
                    await partReady(current, bytes: chunk.count, sha256: LabHex.of(SHA256.hash(data: chunk)),
                                    md5: LabHex.of(Insecure.MD5.hash(data: chunk)))
                    while !(await throttle.tryEnter()) {
                        try Task.checkCancellation()
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    guard let url = urls[current] else { throw CancellationError() }
                    group.addTask {
                        do {
                            let etag = try await self.put(chunk, to: url, number: current)
                            await throttle.leave()
                            return (current, etag)
                        } catch {
                            await throttle.leave()
                            await self.partFailed(current)
                            throw error
                        }
                    }
                }
                let plain = LabHex.of(sealer.plainHash.finalize())
                let cipher = LabHex.of(sealer.cipherHash.finalize())
                await sealed(plain: plain, cipher: cipher, seconds: sealer.encryptSeconds)
                for try await (number, etag) in group { etags[number] = etag }
            }
            guard etags.count == count else {
                throw LabSendClient.Failure(path: "parts", status: 0, body: "\(etags.count) of \(count) parts confirmed")
            }

            await setPhase(.completing)
            t = Date()
            let list: [[String: Any]] = (1...count).map { ["part_number": $0, "etag": etags[$0] ?? ""] }
            let (doneData, _) = try await client.call("POST", "/api/presigned/complete", json: [
                "transfer_id": created.transfer_id, "upload_id": initiated.upload_id, "parts": list])
            await log(3, "api", "POST /api/presigned/complete 200 in \(ms(since: t)) ms: \(String(decoding: doneData.prefix(160), as: UTF8.self))")
            t = Date()
            _ = try await client.call("POST", "/api/transfers/complete/\(created.transfer_id)")
            await log(3, "api", "POST /api/transfers/complete 200 in \(ms(since: t)) ms")
            let link = "https://send.sgit.ai/open/#\(created.transfer_id)/\(LabKeyText.of(key))"
            await finishedUpload(link: link)
        } catch {
            let cancelled = error is CancellationError
            if let uploadId, let transferId {
                _ = try? await client.call("POST", "/api/presigned/cancel/\(transferId)/\(uploadId)")
                await log(3, "api", "POST /api/presigned/cancel sent: the parts on the server are dropped")
            }
            await failed(cancelled ? "Stopped. Nothing of it can be opened." : error.localizedDescription, cancelled: cancelled)
        }
    }

    private func setPhase(_ value: Phase) { phase = value }

    /// One part: PUT to its signed URL, with progress, a watchdog that calls it stalled after 45 s without a byte
    /// moving, and up to six attempts. A part sent twice is safe: S3 keeps the last one, with the same ETag.
    private nonisolated func put(_ chunk: Data, to url: URL, number: Int) async throws -> String {
        let request: URLRequest = {
            var made = URLRequest(url: url)
            made.httpMethod = "PUT"
            made.timeoutInterval = 120
            made.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            return made
        }()
        for attempt in 1...6 {
            try Task.checkCancellation()
            await partSending(number, attempt: attempt)
            let started = Date()
            let watcher = LabTaskWatcher { [weak self] sent in
                Task { @MainActor in self?.partProgress(number, sent: sent) }
            }
            let meter = watcher.meter
            let attemptTask = Task { try await URLSession.shared.upload(for: request, from: chunk, delegate: watcher) }
            let dog = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    if meter.idleSeconds >= labStallSeconds {
                        meter.markStalled()
                        attemptTask.cancel()
                        return
                    }
                }
            }
            do {
                let (_, response) = try await withTaskCancellationHandler {
                    try await attemptTask.value
                } onCancel: {
                    attemptTask.cancel()
                }
                dog.cancel()
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                let timing = LabTiming.from(watcher.metrics, name: "part \(number)", kind: "upload", bytes: chunk.count,
                                            fallbackMs: ms(since: started))
                await log(3, "timing", timing.line, part: number)
                if (200..<300).contains(status), let etag = http?.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                    await partSent(number, etag: etag, ms: ms(since: started))
                    return etag
                }
                await log(2, "upload", "part \(number) attempt \(attempt): S3 answered \(status) in \(ms(since: started)) ms", part: number)
                if status == 403 {
                    throw LabSendClient.Failure(path: "part \(number)", status: 403, body: "the part URL has expired or was refused")
                }
            } catch let failure as LabSendClient.Failure {
                dog.cancel()
                throw failure
            } catch {
                dog.cancel()
                if Task.isCancelled { throw CancellationError() }
                if meter.stalled {
                    await log(2, "upload", "part \(number) attempt \(attempt): no byte moved for \(Int(labStallSeconds)) s after \(LabFormat.bytes(meter.sent)); trying again", part: number)
                } else {
                    await log(2, "upload", "part \(number) attempt \(attempt) failed after \(ms(since: started)) ms and \(LabFormat.bytes(meter.sent)): \(error.localizedDescription)", part: number)
                }
            }
            try await Task.sleep(for: .seconds(min(30, 1 << attempt)))
        }
        throw LabSendClient.Failure(path: "part \(number)", status: 0, body: "gave up after 6 attempts")
    }

    // MARK: Verify: download in ranges, decrypt, compare hashes

    func verify(token: String) {
        guard let transferId, let key, let server, !verifying else { return }
        verifying = true
        verifyText = "Downloading…"
        let client = LabSendClient(server: server, token: token)
        let total = ciphertextBytes
        let partBytes = self.partBytes
        let expected = plaintextSHA256
        Task.detached { [weak self] in
            guard let self else { return }
            let result = await self.check(client: client, transferId: transferId, key: key, total: total, partBytes: partBytes,
                                          expected: expected)
            await self.verified(result)
        }
    }

    private func verified(_ text: String) {
        verifying = false
        verifyText = text
        log(1, "verify", text)
    }

    private nonisolated func check(client: LabSendClient, transferId: String, key: SymmetricKey, total: Int, partBytes: Int,
                                   expected: String) async -> String {
        do {
            let started = Date()
            let (data, _) = try await client.call("GET", "/api/presigned/download-url/\(transferId)", auth: false)
            let answer = try client.decode(LabSendClient.DownloadURL.self, data, "presigned/download-url")
            guard let url = URL(string: answer.download_url) else { return "No download address" }
            var stream: VaultGCMStream?
            var plainHash = SHA256()
            var tag = Data()
            var offset = 0
            while offset < total {
                let end = min(total, offset + partBytes) - 1
                var request = URLRequest(url: url)
                request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
                let t = Date()
                let (chunk, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                await log(3, "verify", "GET bytes \(offset)-\(end): \(status), \(LabFormat.bytes(chunk.count)) in \(ms(since: t)) ms")
                guard status == 206 || status == 200, chunk.count == end - offset + 1 else { return "Range \(offset)-\(end) answered \(status)" }
                // The first 12 bytes are the iv, the last 16 the tag; everything between is ciphertext.
                let lower = max(offset, 12)
                let upper = min(end + 1, total - 16)
                if stream == nil {
                    stream = try VaultGCMStream(key: key, iv: Data(chunk.prefix(12)), direction: .open)
                }
                if upper > lower {
                    let slice = chunk.subdata(in: (lower - offset)..<(upper - offset))
                    plainHash.update(data: try stream!.update(slice))
                }
                if end + 1 > total - 16 {
                    let from = max(offset, total - 16)
                    tag.append(chunk.subdata(in: (from - offset)..<chunk.count))
                }
                offset = end + 1
            }
            let computed = stream?.finish() ?? Data()
            let plain = LabHex.of(plainHash.finalize())
            let seconds = Date().timeIntervalSince(started)
            guard computed == tag else { return "The authentication tag does not match: the bytes are not what was sent" }
            return plain == expected
                ? "Verified: downloaded \(LabFormat.bytes(total)) in \(LabFormat.duration(seconds)), tag valid, plaintext sha256 matches"
                : "Tag valid but the plaintext sha256 differs (\(plain))"
        } catch {
            return "Verify failed: \(error.localizedDescription)"
        }
    }
}

enum LabFormat {
    static func bytes(_ value: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(value))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        let whole = Int(seconds)
        return whole >= 3600 ? "\(whole / 3600) h \(whole % 3600 / 60) min" : "\(whole / 60) min \(whole % 60) s"
    }
}
