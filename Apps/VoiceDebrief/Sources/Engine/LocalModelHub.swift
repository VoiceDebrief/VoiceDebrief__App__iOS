import Foundation
import LocalLLM
import Observation
import os
import UIKit

/// The local model (spike, issue 054): Qwen3 1.7B in 4 bits, run on this device's GPU through MLX, for
/// devices where Apple's model is not available. Nothing is downloaded until the person presses
/// Download under Settings, Diagnostics, which says how large it is. The model is loaded for a
/// debrief and let go afterwards, so it holds no memory while the app records.
@MainActor
@Observable
final class LocalModelHub {
    static let shared = LocalModelHub()

    enum State: Equatable {
        case absent
        case downloading(done: Int64, total: Int64)
        case downloaded
        case failed(String)
    }

    private(set) var state: State = .absent
    /// True while a run (a debrief or a test) holds the model. Runs take turns: a second waits in
    /// `begin()` until the first calls `finished()`, so two generations never share the GPU and memory.
    private(set) var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var lastStats: LocalRunStats?
    private(set) var lastTestAnswer: String?
    private(set) var lastTestError: String?

    private let folder: URL
    private let llm: LocalLLM
    private var downloadTask: Task<Void, Never>?
    private nonisolated static let revisionKey = "vd.localModel.revision"
    private nonisolated static let pendingRevisionKey = "vd.localModel.pendingRevision"

    /// The model's folder name under `models`; one constant, so the hub and `isDownloadedOnDisk` cannot drift.
    private nonisolated static let modelDirectoryName = "Qwen3-1.7B-4bit"
    private nonisolated static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    init(folder: URL = LocalModelHub.modelsFolder.appending(path: LocalModelHub.modelDirectoryName)) {
        self.folder = folder
        self.llm = LocalLLM(directory: folder)
        LocalModelGuard.start()
        if revision != nil, FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            state = .downloaded
        }
    }

    /// Application Support/models, kept out of iCloud and device backups: about 1 GB that can be fetched again.
    static var modelsFolder: URL {
        var url = applicationSupport.appending(path: "models")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    /// Whether the model's files are on this device, for code that is not on the main actor (`DebriefReach`).
    /// The same test the hub applies when it starts.
    nonisolated static var isDownloadedOnDisk: Bool {
        guard UserDefaults.standard.string(forKey: revisionKey) != nil else { return false }
        let folder = applicationSupport.appending(path: "models").appending(path: modelDirectoryName)
        return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    /// The Hugging Face commit the files came from, once the download has finished.
    var revision: String? { UserDefaults.standard.string(forKey: Self.revisionKey) }

    var isDownloaded: Bool { state == .downloaded }

    /// True when the model's folder is there, whole or not: a failed or cancelled download can leave files.
    var hasFiles: Bool { FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) }

    var statusText: String {
        switch state {
        case .absent: return "Not downloaded"
        case .downloading(let done, let total):
            return total > 0 ? "Downloading: \(ByteSize.text(done)) of \(ByteSize.text(total))" : "Downloading"
        case .downloaded: return busy ? "Working" : "Downloaded"
        case .failed(let why): return "Failed: \(why)"
        }
    }

    /// Which model a debrief would use on this device right now.
    func debriefChoice() -> DebriefTierChoice {
        DebriefTierRule.choose(appleContext: OnDeviceModel.contextSize, appleReason: OnDeviceModel.status.text,
                               localDownloaded: isDownloaded, localLoaded: busy,
                               availableMemory: DeviceMemory.available(), onlineReady: OnlineDebriefConsent.isCurrent())
    }

    // MARK: Download

    func download() {
        guard downloadTask == nil else { return }
        state = .downloading(done: 0, total: LocalModelFacts.approximateBytes)
        let folder = self.folder
        // Always the commit and hashes written into the app, so a retry after a cut cannot mix two revisions
        // and a changed file on Hugging Face is refused rather than run.
        downloadTask = Task {
            do {
                let sha = try await ModelDownload.fetch(repo: LocalModelFacts.repo, revision: LocalModelFacts.revision,
                                                        expectedSHA256: LocalModelFacts.sha256, into: folder) { done, total in
                    Task { @MainActor in
                        if case .downloading = LocalModelHub.shared.state {
                            LocalModelHub.shared.state = .downloading(done: done, total: total)
                        }
                    }
                }
                UserDefaults.standard.set(sha, forKey: Self.revisionKey)
                state = .downloaded
            } catch is CancellationError {
                state = .absent
            } catch {
                state = Task.isCancelled ? .absent : .failed(error.localizedDescription)
            }
            downloadTask = nil
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    /// Removes the model's files from this device (about 1 GB). While a run holds the model the call is ignored
    /// (Diagnostics disables the button then).
    func delete() {
        guard !busy else { return }
        downloadTask?.cancel()
        UserDefaults.standard.removeObject(forKey: Self.revisionKey)
        UserDefaults.standard.removeObject(forKey: Self.pendingRevisionKey)
        try? FileManager.default.removeItem(at: folder)
        state = .absent
        lastStats = nil
    }

    // MARK: Requests

    /// Waits for the model to be free and takes it. Every `begin()` is paired with one `finished()`.
    func begin() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        }
        busy = true
    }

    /// One request inside a run that has called `begin()`: load if needed, ask, keep the numbers. The parts of a
    /// long note share one load. Never while a recording is running: the request waits for it to end, and one
    /// that a new recording interrupts is asked again afterwards (audit H2: the model's memory on top of the
    /// recorder and the live speech model could make iOS end the app mid-recording).
    func respond(to prompt: String) async throws -> (text: String, stats: LocalRunStats) {
        guard isDownloaded else { throw ModelError.unavailable("The local model is not downloaded.") }
        while true {
            while LocalModelGuard.isRecording {
                try await Task.sleep(for: .seconds(1))
            }
            if let reply = try await respondOnce(to: prompt) { return reply }
            // nil: a recording started while it was writing; wait for it, then ask again.
        }
    }

    private static let backgroundMessage = "VoiceDebrief left the screen while the local model was writing, so it stopped. Locking the screen, another app, a notification pulled down or Control Center can each stop it. Keep VoiceDebrief open while the debrief is written, then run the note again."

    private func respondOnce(to prompt: String) async throws -> (text: String, stats: LocalRunStats)? {
        // iOS does not let an app use the GPU in the background, and MLX's error there cannot be caught (mlx#2670).
        guard UIApplication.shared.applicationState == .active, !LocalModelGuard.isInactive else {
            throw ModelError.failed(Self.backgroundMessage)
        }
        // The floor is checked again before every request, not only when the debrief chose the local model: a run
        // that waited for a test, another note or a recording chose earlier, and the memory may have gone since.
        // Before a load the whole floor is needed; once loaded (the later parts of a long note), the weights are
        // already counted in what iOS reports, and only room for the cache and buffers is.
        let loaded = await llm.isLoaded
        let needed = loaded ? LocalModelFacts.minimumAvailableLoadedBytes : LocalModelFacts.minimumAvailableBytes
        if let free = DeviceMemory.available(), free < needed {
            throw ModelError.failed("Not enough free memory for the local model (\(ByteSize.text(Int64(free))) free, \(ByteSize.text(Int64(needed))) needed). Close other apps and run the note again.")
        }
        // The screen stays on while the model works, so auto-lock cannot send the app to the background.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        do {
            let loadSeconds = try await llm.load()
            let reply = try await llm.respond(to: prompt, maxTokens: LocalModelFacts.maxAnswerTokens,
                                              shouldStop: { LocalModelGuard.isInactive || LocalModelGuard.isRecording })
            if reply.stopped {
                if LocalModelGuard.isInactive { throw ModelError.failed(Self.backgroundMessage) }
                return nil
            }
            let stats = LocalRunStats(loadSeconds: loadSeconds,
                                      promptTokens: reply.stats.promptTokens,
                                      generatedTokens: reply.stats.generatedTokens,
                                      promptSeconds: reply.stats.promptSeconds,
                                      generateSeconds: reply.stats.generateSeconds,
                                      peakMLXBytes: reply.stats.peakMemoryBytes,
                                      footprintBytes: DeviceMemory.footprint())
            lastStats = stats
            return (reply.text, stats)
        } catch let error as ModelError {
            throw error
        } catch {
            throw ModelError.failed("The local model failed: \(error.localizedDescription)")
        }
    }

    /// Ends a run: lets the model's memory go and hands the model to the next run waiting, if any.
    func finished() async {
        await llm.unload()
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()  // busy stays true: the next run holds it now
        }
    }

    /// Runs the debrief prompt on an invented note, so the numbers can be read without recording.
    func runTest(portuguese: Bool) async {
        guard !busy else { return }
        await begin()
        lastTestAnswer = nil
        lastTestError = nil
        let voice = DebriefPrompt.voice(forLocale: portuguese ? "pt-PT" : "en-GB")
        let transcript = portuguese ? LocalModelSamples.portuguese : LocalModelSamples.english
        do {
            let reply = try await respond(to: DebriefPrompt.debrief(transcript: transcript, voice: voice))
            lastTestAnswer = reply.text
        } catch {
            lastTestError = error.localizedDescription
        }
        await finished()
    }
}

/// Two facts the local model checks between tokens, readable from any thread.
/// `isInactive`: the app is leaving the screen (locked, another app, a call). Set on willResignActive, before
/// the app reaches the background: iOS does not let an app send work to the GPU in the background, and MLX's
/// error there cannot be caught (mlx#2670), so generation stops as soon as the app stops being active.
/// `isRecording`: a recording is running (set by `DebriefSession`), during which the model does not run.
enum LocalModelGuard {
    private static let inactive = OSAllocatedUnfairLock(initialState: false)
    private static let recording = OSAllocatedUnfairLock(initialState: false)
    @MainActor private static var observers: [NSObjectProtocol] = []

    static var isInactive: Bool { inactive.withLock { $0 } }
    static var isRecording: Bool { recording.withLock { $0 } }

    static func setRecording(_ value: Bool) { recording.withLock { $0 = value } }

    /// Called once, from the hub's init. The hub is made before any debrief can ask the local model
    /// (`debriefChoice()` comes first), and `start()` reads the current state, so an earlier change counts.
    @MainActor static func start() {
        guard observers.isEmpty else { return }
        inactive.withLock { $0 = UIApplication.shared.applicationState != .active }
        let centre = NotificationCenter.default
        observers.append(centre.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { _ in
            LocalModelGuard.inactive.withLock { $0 = true }
        })
        observers.append(centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            LocalModelGuard.inactive.withLock { $0 = false }
        })
    }
}

/// What iOS says about this app's memory.
enum DeviceMemory {
    /// The device's RAM in bytes.
    static var physical: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    /// How much more this app may use before iOS ends it, in bytes; nil when iOS does not say (a simulator).
    static func available() -> Int? {
        let free = os_proc_available_memory()
        return free > 0 ? Int(free) : nil
    }

    /// The app's memory footprint now, in bytes, as iOS counts it for its limit.
    static func footprint() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : nil
    }
}
