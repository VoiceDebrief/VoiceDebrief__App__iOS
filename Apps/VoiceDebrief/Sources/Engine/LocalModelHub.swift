import Foundation
import LocalLLM
import Observation
import os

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
    /// True while a request (a debrief or a test) is using the model.
    private(set) var busy = false
    private(set) var lastStats: LocalRunStats?
    private(set) var lastTestAnswer: String?
    private(set) var lastTestError: String?

    private let folder: URL
    private let llm: LocalLLM
    private var downloadTask: Task<Void, Never>?
    private static let revisionKey = "vd.localModel.revision"

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "models/Qwen3-1.7B-4bit")) {
        self.folder = folder
        self.llm = LocalLLM(directory: folder)
        if revision != nil, FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            state = .downloaded
        }
    }

    /// The Hugging Face commit the files came from, once the download has finished.
    var revision: String? { UserDefaults.standard.string(forKey: Self.revisionKey) }

    var isDownloaded: Bool { state == .downloaded }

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
                               availableMemory: DeviceMemory.available())
    }

    // MARK: Download

    func download() {
        guard downloadTask == nil else { return }
        state = .downloading(done: 0, total: LocalModelFacts.approximateBytes)
        let folder = self.folder
        downloadTask = Task {
            do {
                let sha = try await ModelDownload.fetch(repo: LocalModelFacts.repo, into: folder) { done, total in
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

    /// Removes the model's files from this device (about 1 GB).
    func delete() {
        downloadTask?.cancel()
        UserDefaults.standard.removeObject(forKey: Self.revisionKey)
        try? FileManager.default.removeItem(at: folder)
        state = .absent
        lastStats = nil
    }

    // MARK: Requests

    /// One request: load, ask, keep the numbers. The caller unloads with `finished()` when its run is over,
    /// so the parts of a long note share one load.
    func respond(to prompt: String) async throws -> (text: String, stats: LocalRunStats) {
        guard isDownloaded else { throw ModelError.unavailable("The local model is not downloaded.") }
        busy = true
        do {
            let loadSeconds = try await llm.load()
            let reply = try await llm.respond(to: prompt, maxTokens: LocalModelFacts.maxAnswerTokens)
            let stats = LocalRunStats(loadSeconds: loadSeconds,
                                      promptTokens: reply.stats.promptTokens,
                                      generatedTokens: reply.stats.generatedTokens,
                                      promptSeconds: reply.stats.promptSeconds,
                                      generateSeconds: reply.stats.generateSeconds,
                                      peakMLXBytes: reply.stats.peakMemoryBytes,
                                      footprintBytes: DeviceMemory.footprint())
            lastStats = stats
            return (reply.text, stats)
        } catch {
            await finished()
            throw ModelError.failed("The local model failed: \(error.localizedDescription)")
        }
    }

    /// Lets the model's memory go.
    func finished() async {
        await llm.unload()
        busy = false
    }

    /// Runs the debrief prompt on an invented note, so the numbers can be read without recording.
    func runTest(portuguese: Bool) async {
        guard !busy else { return }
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
