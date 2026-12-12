import BackgroundTasks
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
        events = LabLogFile.load(Self.logName)
        restored = !events.isEmpty
        for (name, text) in watched {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lifecycle(text) }
            }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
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
    /// How long the link works, in days, and how many downloads it allows (0: unlimited); set by the send sheet.
    var linkDays = 7
    var linkDownloads = 0
    /// When the link stops working, once the transfer exists.
    var linkEnds: Date?
    /// Downloads this phone made itself (Verify): the server counts each request for a download address.
    var ownDownloads = 0
    /// The speed once a second, from this transfer's start; kept in its journal.
    let speedLog = LabSpeedLog()
    /// Whom or what the send is for, as typed on the send sheet (optional); shown in history instead of the file name.
    var sendLabel = ""
    /// Set by the send sheet before start: the file's SHA-256, its original's when it is a copy, and the copy's words.
    var sendFileSHA256: String?
    var sendSourceSHA256: String?
    var sendCopyLabel: String?
    /// When iOS ends the continued task, resume by itself the next time the app is in front.
    var autoResume = true
    /// When the parts that gave up will be tried again (nil when none is waiting).
    var retryAt: Date?
    @ObservationIgnored private var retryRequested = false
    @ObservationIgnored private var resumeWhenBack = false
    @ObservationIgnored private var token: String?
    /// True when the log on screen is the last run's, read back from disk after the app was closed.
    var restored = false
    static let logName = "poc2-last-run"
    @ObservationIgnored private var keepOnServer = false
    /// POC 3: ask iOS to let the upload go on when the phone locks or the app goes to the background.
    var continueWhenLocked = true
    /// What iOS answered, for the screen.
    var continuedStatus: String?
    @ObservationIgnored private var continued: BGContinuedProcessingTask?
    @ObservationIgnored private var continuedLastReport = Date.distantPast
    @ObservationIgnored private var ramp: Task<Void, Never>?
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
    /// The average since this run started. After a resume, the parts sent before it are not counted: dividing them
    /// by the time since the resume gave 834 Mbit/s on the owner's 3.78 GB send (12 Dec 2026).
    var mbps: Double { elapsed > 0 ? Double(max(0, sentBytes - resumedBytes)) * 8 / elapsed / 1_000_000 : 0 }
    /// Bytes already on the server when this run started (a resume), left out of the average.
    var resumedBytes = 0
    var sentParts: Int { parts.filter { $0.state == .sent }.count }
    var sendingParts: Int { parts.filter { $0.state == .sending }.count }
    var inFlightBytes: Int { parts.filter { $0.state == .sending }.reduce(0) { $0 + $1.sentBytes } }
    var movedBytes: Int { sentBytes + inFlightBytes }
    var heldParts: Int { parts.filter { $0.state == .held }.count }
    /// The journal of the run on screen can be resumed from here (POC 2's Resume button).
    var canResumeLast: Bool { !running && token != nil && (journal?.canResume ?? false) }

    func log(_ level: Int, _ stage: String, _ text: String, part: Int? = nil) {
        let event = LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text, part: part)
        events.append(event)
        LabLogFile.append(Self.logName, event)
    }

    func networkChanged(_ summary: String) {
        guard running else { return }
        log(1, "network", "The network changed: \(summary)")
        if heldParts > 0 { retryRequested = true }
    }

    /// Tries the parts that gave up again now, instead of waiting for the next round.
    func retryNow() {
        guard running else { return }
        retryRequested = true
        log(1, "control", "Try again now, asked by you")
    }

    fileprivate func takeRetryRequest() -> Bool {
        defer { retryRequested = false }
        return retryRequested
    }

    /// Resumes the run on screen from its journal: only the parts without an ETag are sent.
    func resumeLast() {
        guard let journal, let token, canResumeLast else { return }
        resume(journal, token: token)
    }

    /// The app is in front again: if iOS ended the continued task, resume by itself.
    private func cameBack() {
        guard resumeWhenBack else { return }
        resumeWhenBack = false
        guard autoResume, canResumeLast else { return }
        log(1, "app", "Back in front after iOS ended the continued task: resuming by itself")
        resumeLast()
    }

    func start(file: URL, server: URL, token: String, policy chosen: LabNetworkPolicy? = nil) {
        guard !running else { return }
        self.token = token
        begin(fileName: file.lastPathComponent, server: server)
        let key = SymmetricKey(size: .bits256)
        self.key = key
        let partMiB = self.partMiB
        let client = LabSendClient(server: server, token: token)
        let throttle = self.throttle
        let policy = chosen ?? LabNetworkPolicy.current
        let days = max(1, linkDays), downloads = max(0, linkDownloads)
        linkEnds = Date().addingTimeInterval(TimeInterval(days) * 86400)
        log(1, "plan", "Sending \(fileName) to \(server.host() ?? server.absoluteString); network rule: \(policy.title)")
        startRamp(policy: policy)
        task = Task.detached { [weak self] in
            guard let self else { return }
            await self.run(file: file, client: client, key: key, throttle: throttle, partMiB: partMiB, policy: policy,
                           days: days, downloads: downloads)
        }
    }

    /// Resumes a paused upload from its journal: the same key and iv give the same bytes, so only the parts without
    /// an ETag are sent, then the whole is completed (POC 4).
    func resume(_ journal: LabJournal, token: String) {
        guard !running else { return }
        guard let serverText = journal.server, let server = URL(string: serverText), let path = journal.filePath,
              let key = LabKeychain.load(journal.transferId) else {
            problem = "This upload cannot be resumed: its file, server or key is missing."
            return
        }
        let file = URL(fileURLWithPath: path)
        self.token = token
        begin(fileName: file.lastPathComponent, server: server)
        self.key = key
        self.journal = journal
        fileBytes = journal.fileBytes
        ciphertextBytes = journal.ciphertextBytes
        partBytes = journal.partBytes
        transferId = journal.transferId
        parts = journal.parts.map { part in
            var copy = part
            if copy.etag.isEmpty { copy.state = .waiting; copy.sentBytes = 0 } else { copy.state = .sent }
            return copy
        }
        sentBytes = parts.filter { $0.state == .sent }.reduce(0) { $0 + $1.bytes }
        resumedBytes = sentBytes
        if let left = journal.urlSecondsLeft { expiresAt = Date().addingTimeInterval(left) }
        let client = LabSendClient(server: server, token: token)
        let throttle = self.throttle
        let policy = LabNetworkPolicy.current
        log(1, "plan", "Resuming \(fileName): \(journal.sentCount) of \(journal.parts.count) parts already on the server; network rule: \(policy.title)")
        startRamp(policy: policy)
        task = Task.detached { [weak self] in
            guard let self else { return }
            await self.continueRun(journal: journal, file: file, client: client, key: key, throttle: throttle, policy: policy)
        }
    }

    private func begin(fileName name: String, server: URL) {
        LabLogFile.archive(Self.logName)
        LabLogFile.reset(Self.logName)
        restored = false
        ownDownloads = 0
        speedLog.start { [weak self] in
            guard let self, self.running else { return nil }
            return self.liveMbps
        }
        keepOnServer = false
        events = []
        parts = []
        link = nil
        problem = nil
        transferId = nil
        verifyText = nil
        sentBytes = 0
        resumedBytes = 0
        encryptedBytes = 0
        clock = Date()
        startedAt = Date()
        finishedAt = nil
        phase = .preparing
        fileName = name
        self.server = server
        expiresAt = nil
        journal = nil
        if keepAwake { UIApplication.shared.isIdleTimerDisabled = true }
        samples = []
        liveMbps = 0
        lastPartLog = [:]
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "lab.upload") { [weak self] in
            MainActor.assumeIsolated { self?.backgroundExpired() }
        }
        continued = nil
        continuedStatus = nil
        retryAt = nil
        retryRequested = false
        resumeWhenBack = false
        if continueWhenLocked { askToContinue() }
    }

    // MARK: POC 3, keep going when the phone locks

    /// Submits a continued-processing task for this upload, which the person just started by pressing a button. iOS
    /// shows its title, subtitle and progress in a Live Activity, where the person can also cancel it.
    private func askToContinue() {
        let identifier = "ai.sgit.vaults.app.lab.upload.\(UUID().uuidString.prefix(8).lowercased())"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
            Task { @MainActor in self?.attach(task) }
        }
        guard registered else {
            continuedStatus = "iOS refused to register the task"
            log(1, "app", "Keep going when locked: iOS refused to register \(identifier)")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "Sending a file",
                                                       subtitle: "Encrypted on this phone, in parts")
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            continuedStatus = "Asked iOS to keep going when the phone locks"
            log(2, "app", "Keep going when locked: asked iOS (\(identifier))")
        } catch {
            continuedStatus = "iOS said no: \(error.localizedDescription)"
            log(1, "app", "Keep going when locked: iOS said no (\(error.localizedDescription)); the upload runs only while the app is in front")
        }
    }

    private func attach(_ task: BGContinuedProcessingTask) {
        guard running else { task.setTaskCompleted(success: true); return }
        continued = task
        continuedStatus = "iOS is keeping it going: progress on the Lock Screen"
        task.progress.totalUnitCount = Int64(max(ciphertextBytes, 1))
        task.progress.completedUnitCount = Int64(movedBytes)
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.continuedExpired() }
        }
        log(1, "app", "iOS started the continued task: the upload may go on while the phone is locked")
    }

    /// The person cancelled it from the Live Activity, or iOS needed the resources: pause, keeping what is sent.
    private func continuedExpired() {
        log(1, "app", "The continued task was ended (cancelled on the Lock Screen, or by iOS): pausing and keeping what is sent")
        continued = nil
        continuedStatus = "Ended by the Lock Screen or by iOS"
        if running {
            pause()
            if autoResume {
                resumeWhenBack = true
                log(1, "app", "It will resume by itself when the app is in front again (switch this off in POC 2)")
                if UIApplication.shared.applicationState == .active { Task { @MainActor in await self.cameBackSoon() } }
            }
        }
    }

    /// The task ended while the app was in front: wait for the pause to settle, then resume.
    private func cameBackSoon() async {
        for _ in 0..<50 where running { try? await Task.sleep(for: .milliseconds(200)) }
        cameBack()
    }

    /// Progress for the system's Live Activity: bytes confirmed plus bytes moving, at most a few times a second.
    @ObservationIgnored private var continuedLastTenth = -1

    private func reportContinued() {
        guard let continued, Date().timeIntervalSince(continuedLastReport) >= 0.5 else { return }
        continuedLastReport = Date()
        continued.progress.totalUnitCount = Int64(max(ciphertextBytes, 1))
        continued.progress.completedUnitCount = Int64(movedBytes)
        // What iOS is told, in the log at each tenth: on 12 Dec 2026 iOS asked to continue at "17% complete" while
        // 261 of 387 parts were sent, and this shows what the app had reported.
        let tenth = Int(continued.progress.fractionCompleted * 10)
        if tenth != continuedLastTenth {
            continuedLastTenth = tenth
            log(2, "app", "Told iOS: \(Int(continued.progress.fractionCompleted * 100))% (\(LabFormat.bytes(movedBytes)) of \(LabFormat.bytes(ciphertextBytes)))")
        }
        let held = heldParts > 0 ? " · \(heldParts) waiting to try again" : ""
        continued.updateTitle("Sending a file", subtitle: "\(sentParts) of \(parts.count) parts · \(String(format: "%.1f", liveMbps)) Mbit/s\(held)")
    }

    private func finishContinued(success: Bool) {
        guard let continued else { return }
        continued.progress.completedUnitCount = continued.progress.totalUnitCount
        continued.setTaskCompleted(success: success)
        self.continued = nil
    }

    /// With "slow on mobile data" and the phone on mobile data: one part in flight, then one more every 15 s.
    private func startRamp(policy: LabNetworkPolicy) {
        ramp?.cancel()
        let target = workers
        let throttle = self.throttle
        guard policy == .slowOnMobile, LabNetworkWatch.shared.now.onMobile, target > 1 else {
            Task { await throttle.set(target) }
            return
        }
        log(2, "network", "On mobile data: starting with 1 part in flight, one more every 15 s up to \(target)")
        ramp = Task { [weak self] in
            await throttle.set(1)
            var current = 1
            while current < target, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, self.running else { return }
                current += 1
                await throttle.set(current)
                self.log(2, "network", "Now \(current) parts in flight")
            }
        }
    }

    /// Stops and tells the server to drop the parts: nothing of it can be opened.
    func stop() {
        keepOnServer = false
        task?.cancel()
        log(1, "control", "Stopped by you")
    }

    /// Stops but keeps the parts on the server and the journal, so POC 4 can resume within the part URLs' time.
    func pause() {
        keepOnServer = true
        task?.cancel()
        log(1, "control", "Paused by you: the parts already sent stay on the server")
    }

    private func ended(_ phase: Phase) {
        self.phase = phase
        finishedAt = Date()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        ramp?.cancel()
        finishContinued(success: phase == .done)
        retryAt = nil
        if let id = transferId, phase == .done || journal?.dropped == true { LabSpool.drop(id) }
        journal?.finished = phase == .done
        journal?.paused = phase == .stopped && keepOnServer
        speedLog.stop()
        journal?.speeds = speedLog.compact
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
        reportContinued()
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

    private func opened(transferId: String, expires: Int?, count: Int, uploadId: String, iv: Data, urls: [Int: URL], filePath: String) {
        self.transferId = transferId
        if let expires { expiresAt = Date().addingTimeInterval(TimeInterval(expires)) }
        phase = .sending
        journal = LabJournal(file: fileName, fileBytes: fileBytes, ciphertextBytes: ciphertextBytes, partBytes: partBytes,
                             transferId: transferId, started: startedAt ?? Date(), urlExpiresSeconds: expires, parts: parts)
        journal?.uploadId = uploadId
        journal?.ivHex = iv.labHex
        journal?.partURLs = Dictionary(uniqueKeysWithValues: urls.map { ("\($0.key)", $0.value.absoluteString) })
        journal?.server = server?.absoluteString
        journal?.filePath = filePath
        journal?.urlsIssued = Date()
        journal?.linkEnds = linkEnds
        journal?.maxDownloads = linkDownloads
        let label = sendLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        journal?.label = label.isEmpty ? nil : label
        journal?.fileSHA256 = sendFileSHA256
        journal?.sourceSHA256 = sendSourceSHA256
        journal?.copyLabel = sendCopyLabel
        journal?.save()
        if let key { LabKeychain.save(transferId, key: key) }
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
        parts[number - 1].attempts += 1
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
        reportContinued()
        journal?.parts[number - 1] = part
        journal?.save()
        let check = part.etag == part.md5 ? "ETag = MD5 of the part" : "ETag differs from MD5"
        log(3, "upload", "part \(number) sent in \(ms) ms (\(String(format: "%.1f", part.mbps)) Mbit/s), ETag \(part.etag), \(check)", part: number)
    }

    private func partAlreadySent(_ number: Int, bytes: Int) {
        guard parts.indices.contains(number - 1) else { return }
        encryptedBytes += bytes
        log(3, "encrypt", "part \(number) encrypted again and checked: already on the server (ETag \(parts[number - 1].etag))", part: number)
    }

    private func partFailed(_ number: Int) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .waiting
        parts[number - 1].sentBytes = 0
    }

    private func partHeld(_ number: Int, why: String) {
        guard parts.indices.contains(number - 1) else { return }
        parts[number - 1].state = .held
        parts[number - 1].sentBytes = 0
        log(2, "upload", "part \(number) gave up for now (\(why)); kept encrypted on this phone, tried again soon", part: number)
    }

    private func waitingToRetry(_ count: Int, seconds: Int, round: Int) {
        retryAt = Date().addingTimeInterval(TimeInterval(seconds))
        log(1, "upload", "\(count) part\(count == 1 ? "" : "s") waiting: round \(round) of trying again in \(seconds) s, sooner if the network changes or you press Try again now")
    }

    private func retrying(_ numbers: [Int]) {
        retryAt = nil
        for number in numbers where parts.indices.contains(number - 1) { parts[number - 1].state = .ready }
        log(2, "upload", "Trying again: parts \(numbers.map(String.init).joined(separator: ", "))")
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
        LabSpeedMemory.remember(mbps: mbps, bytes: sentBytes, onMobile: LabNetworkWatch.shared.now.onMobile)
        log(1, "done", "Sent: \(LabFormat.bytes(ciphertextBytes)) in \(LabFormat.duration(elapsed)), \(String(format: "%.1f", mbps)) Mbit/s average")
    }

    private func failed(_ message: String, cancelled: Bool) {
        problem = message
        for index in parts.indices where parts[index].state == .sending || parts[index].state == .ready {
            parts[index].state = .waiting
            parts[index].sentBytes = 0
        }
        ended(cancelled ? .stopped : .failed)
        log(1, cancelled ? "stopped" : "failed", message)
    }

    private var failing: Bool { phase == .failed || phase == .stopped }

    // MARK: The upload

    private nonisolated func ms(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

    /// The URLSession the parts go through: with "Wi-Fi only", one that never uses mobile data and waits for Wi-Fi.
    /// The session the parts go through. Not `URLSession.shared`: on iPhone it opens at most 4 connections to one host,
    /// and S3 takes uploads over HTTP/1.1, one connection per part, so "5 parts in flight" moved 4 and queued one
    /// (seen on the owner's 3.78 GB send, 12 Dec 2026). Room for 16, the most the stepper allows.
    private nonisolated static func session(for policy: LabNetworkPolicy) -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 16
        if policy == .wifiOnly {
            configuration.allowsCellularAccess = false
            configuration.waitsForConnectivity = true
            configuration.timeoutIntervalForResource = 3600
        }
        return URLSession(configuration: configuration)
    }

    private nonisolated func run(file: URL, client: LabSendClient, key: SymmetricKey, throttle: LabThrottle, partMiB: Int,
                                 policy: LabNetworkPolicy, days: Int = 7, downloads: Int = 0) async {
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
            let expiresAt = Int(Date().addingTimeInterval(TimeInterval(days) * 86400).timeIntervalSince1970 * 1000)
            let stop = LabLinkControl.newStopSecret()
            let (createdData, _) = try await client.call("POST", "/api/transfers/create", json: [
                "file_size_bytes": cipherBytes, "content_type_hint": "application/octet-stream",
                "max_downloads": downloads, "expires_at": expiresAt, "delete_auth_hash": LabLinkControl.hash(stop)])
            let created = try client.decode(LabSendClient.Created.self, createdData, "transfers/create")
            LabLinkControl.keep(stop, for: created.transfer_id)
            transferId = created.transfer_id
            await log(3, "api", "POST /api/transfers/create 200 in \(ms(since: t)) ms: transfer \(created.transfer_id), expires in \(days) day\(days == 1 ? "" : "s")\(downloads > 0 ? ", \(downloads) downloads" : "")")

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
            let iv = Data(AES.GCM.Nonce())
            await opened(transferId: created.transfer_id, expires: expires, count: count, uploadId: initiated.upload_id,
                         iv: iv, urls: urls, filePath: file.path)

            let etags = try await pump(file: file, key: key, iv: iv, urls: urls, partBytes: partBytes, count: count,
                                       done: [:], throttle: throttle, session: Self.session(for: policy),
                                       spoolId: created.transfer_id,
                                       urlsExpire: expires.map { Date().addingTimeInterval(TimeInterval($0)) })
            try await complete(client: client, transferId: created.transfer_id, uploadId: initiated.upload_id, etags: etags,
                               count: count, key: key)
        } catch {
            await endWithError(error, client: client, transferId: transferId, uploadId: uploadId)
        }
    }

    /// POC 4: the same parts again, with what the journal says is already on the server.
    private nonisolated func continueRun(journal: LabJournal, file: URL, client: LabSendClient, key: SymmetricKey,
                                         throttle: LabThrottle, policy: LabNetworkPolicy) async {
        do {
            guard let uploadId = journal.uploadId, let ivHex = journal.ivHex, let iv = Data(labHex: ivHex),
                  let saved = journal.partURLs else {
                throw LabSendClient.Failure(path: "journal", status: 0, body: "this journal has no upload to resume")
            }
            guard (journal.urlSecondsLeft ?? 0) > 60 else {
                throw LabSendClient.Failure(path: "journal", status: 0,
                                            body: "the part URLs have expired (they last an hour): resuming later needs the server to sign them again")
            }
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw LabSendClient.Failure(path: "journal", status: 0, body: "the file is no longer in the lab")
            }
            var urls: [Int: URL] = [:]
            for (number, text) in saved { if let n = Int(number), let url = URL(string: text) { urls[n] = url } }
            var done: [Int: String] = [:]
            for part in journal.parts where !part.etag.isEmpty { done[part.number] = "\"\(part.etag)\"" }
            await resumed(missing: journal.parts.count - done.count)
            let etags = try await pump(file: file, key: key, iv: iv, urls: urls, partBytes: journal.partBytes,
                                       count: journal.parts.count, done: done, throttle: throttle, session: Self.session(for: policy),
                                       spoolId: journal.transferId,
                                       urlsExpire: journal.urlSecondsLeft.map { Date().addingTimeInterval($0) })
            try await complete(client: client, transferId: journal.transferId, uploadId: uploadId, etags: etags,
                               count: journal.parts.count, key: key)
        } catch {
            await endWithError(error, client: client, transferId: journal.transferId, uploadId: journal.uploadId)
        }
    }

    /// Encrypts the file a part at a time and sends every part not in `done`, several at once. Parts in `done` are
    /// encrypted again (the hashes and the tag need every byte) but not sent. A part that gives up after six attempts
    /// does not end the upload: it is kept, encrypted, on this phone and tried again in rounds (sooner when the network
    /// changes or the person asks), for as long as the part URLs are valid.
    private nonisolated func pump(file: URL, key: SymmetricKey, iv: Data, urls: [Int: URL], partBytes: Int, count: Int,
                                  done: [Int: String], throttle: LabThrottle, session: URLSession,
                                  spoolId: String, urlsExpire: Date?) async throws -> [Int: String] {
        let sealer = try LabSealer(file: file, filename: file.lastPathComponent, key: key, iv: iv, partBytes: partBytes)
        var etags = done
        try await withThrowingTaskGroup(of: (Int, String?).self) { group in
            var number = 1
            while let chunk = try sealer.next() {
                try Task.checkCancellation()
                if await failing { throw CancellationError() }
                let current = number
                number += 1
                if done[current] != nil {
                    await partAlreadySent(current, bytes: chunk.count)
                    continue
                }
                await partReady(current, bytes: chunk.count, sha256: LabHex.of(SHA256.hash(data: chunk)),
                                md5: LabHex.of(Insecure.MD5.hash(data: chunk)))
                try await enter(throttle)
                guard let url = urls[current] else { throw CancellationError() }
                group.addTask {
                    try await self.sendOne(chunk, to: url, number: current, session: session, throttle: throttle, spoolId: spoolId)
                }
            }
            let plain = LabHex.of(sealer.plainHash.finalize())
            let cipher = LabHex.of(sealer.cipherHash.finalize())
            await sealed(plain: plain, cipher: cipher, seconds: sealer.encryptSeconds)
            for try await (number, etag) in group { if let etag { etags[number] = etag } }
        }
        var missing = (1...count).filter { etags[$0] == nil }
        var round = 0
        while !missing.isEmpty {
            round += 1
            let wait = min(120, 15 * round)
            await waitingToRetry(missing.count, seconds: wait, round: round)
            let until = Date().addingTimeInterval(TimeInterval(wait))
            while Date() < until {
                try Task.checkCancellation()
                if await failing { throw CancellationError() }
                if await takeRetryRequest() { break }
                try await Task.sleep(for: .seconds(1))
            }
            if let urlsExpire, urlsExpire.timeIntervalSinceNow < 30 {
                throw LabSendClient.Failure(path: "parts", status: 0,
                                            body: "the part URLs have expired with \(missing.count) parts still to send; the server needs to sign them again (asked of the SG/Send team)")
            }
            await retrying(missing)
            try await withThrowingTaskGroup(of: (Int, String?).self) { group in
                for number in missing {
                    guard let chunk = LabSpool.read(spoolId, number), let url = urls[number] else {
                        throw LabSendClient.Failure(path: "part \(number)", status: 0,
                                                    body: "its encrypted copy on this phone is missing; Resume encrypts the file again")
                    }
                    try await enter(throttle)
                    group.addTask {
                        try await self.sendOne(chunk, to: url, number: number, session: session, throttle: throttle, spoolId: spoolId)
                    }
                }
                for try await (number, etag) in group {
                    if let etag { etags[number] = etag; LabSpool.drop(spoolId, number) }
                }
            }
            missing = (1...count).filter { etags[$0] == nil }
        }
        return etags
    }

    private nonisolated func enter(_ throttle: LabThrottle) async throws {
        while !(await throttle.tryEnter()) {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// One part through `put`. Giving up keeps the part (as ciphertext) for the next round; only cancellation and an
    /// expired URL end the upload.
    private nonisolated func sendOne(_ chunk: Data, to url: URL, number: Int, session: URLSession, throttle: LabThrottle,
                                     spoolId: String) async throws -> (Int, String?) {
        do {
            let etag = try await put(chunk, to: url, number: number, session: session)
            await throttle.leave()
            return (number, etag)
        } catch let failure as LabSendClient.Failure where failure.status == 403 {
            await throttle.leave()
            await partHeld(number, why: "the part URL has expired")
            throw failure
        } catch {
            await throttle.leave()
            if error is CancellationError || Task.isCancelled {
                await partFailed(number)
                throw CancellationError()
            }
            do {
                try LabSpool.keep(chunk, spoolId, number)
            } catch {
                await partFailed(number)
                throw LabSendClient.Failure(path: "part \(number)", status: 0, body: "could not keep it on this phone: \(error.localizedDescription)")
            }
            await partHeld(number, why: error.localizedDescription)
            return (number, nil)
        }
    }

    private nonisolated func complete(client: LabSendClient, transferId: String, uploadId: String, etags: [Int: String],
                                      count: Int, key: SymmetricKey) async throws {
        await setPhase(.completing)
        var t = Date()
        let list: [[String: Any]] = (1...count).map { ["part_number": $0, "etag": etags[$0] ?? ""] }
        let (doneData, _) = try await client.call("POST", "/api/presigned/complete", json: [
            "transfer_id": transferId, "upload_id": uploadId, "parts": list])
        await log(3, "api", "POST /api/presigned/complete 200 in \(ms(since: t)) ms: \(String(decoding: doneData.prefix(160), as: UTF8.self))")
        t = Date()
        _ = try await client.call("POST", "/api/transfers/complete/\(transferId)")
        await log(3, "api", "POST /api/transfers/complete 200 in \(ms(since: t)) ms")
        let link = "https://send.sgit.ai/open/#\(transferId)/\(LabKeyText.of(key))"
        await finishedUpload(link: link)
    }

    /// Only Stop drops the parts on the server. A pause keeps them, and so does a failure: never lose an upload.
    private nonisolated func endWithError(_ error: Error, client: LabSendClient, transferId: String?, uploadId: String?) async {
        let cancelled = error is CancellationError
        let keep = await keepOnServer
        if cancelled && keep {
            await failed("Paused. The parts sent so far stay on the server: press Resume before the part URLs expire.", cancelled: true)
            return
        }
        if cancelled {
            if let uploadId, let transferId {
                _ = try? await client.call("POST", "/api/presigned/cancel/\(transferId)/\(uploadId)")
                await log(3, "api", "POST /api/presigned/cancel sent: the parts on the server are dropped")
            }
            await markDropped()
            await failed("Stopped. Nothing of it can be opened.", cancelled: true)
            return
        }
        await failed(error.localizedDescription + ". The parts sent so far stay on the server: press Resume before the part URLs expire.",
                     cancelled: false)
    }

    private func markDropped() {
        journal?.dropped = true
        journal?.save()
    }

    private func resumed(missing: Int) {
        phase = .sending
        log(2, "upload", "\(missing) parts to send; the others are checked as they are encrypted again")
    }

    private func setPhase(_ value: Phase) { phase = value }

    /// One part: PUT to its signed URL, with progress, a watchdog that calls it stalled after 45 s without a byte
    /// moving, and up to six attempts. A part sent twice is safe: S3 keeps the last one, with the same ETag.
    private nonisolated func put(_ chunk: Data, to url: URL, number: Int, session: URLSession) async throws -> String {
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
            let attemptTask = Task { try await session.upload(for: request, from: chunk, delegate: watcher) }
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
        guard let transferId, let key, let server, !verifying, linkDownloads == 0 else { return }
        verifying = true
        ownDownloads += 1
        journal?.ownDownloads = ownDownloads
        journal?.save()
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
