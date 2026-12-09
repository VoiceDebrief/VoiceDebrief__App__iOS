import Foundation

/// What this device reports about Apple's models, and how the last run went. Exported as JSON so
/// that a run on a real device leaves evidence that can be read later.
struct Diagnostics: Codable, Equatable, Sendable {
    var appVersion: String
    var system: String
    var machine: String
    var preferredLanguages: [String]
    var speechAvailable: Bool
    var speechSupportedLocales: [String]
    var speechInstalledLocales: [String]
    var modelStatus: String
    var modelContextSize: Int?
    var modelLanguages: [String]
    var lastRun: DebriefRun?
    /// The local model spike (issue 054). Defaults, so that the memberwise initialiser can leave them out.
    var debriefTier: String = ""
    var debriefTierReason: String = ""
    var physicalMemoryBytes: Int64 = 0
    var availableMemoryBytes: Int? = nil
    var footprintBytes: Int? = nil
    var localModel: String = ""
    var localModelStatus: String = ""
    var localModelRevision: String? = nil
    var localModelLastStats: LocalRunStats? = nil

    @MainActor
    static func gather(lastRun: DebriefRun?) async -> Diagnostics {
        let hub = LocalModelHub.shared
        let choice = hub.debriefChoice()
        var report = Diagnostics(
            appVersion: AppInfo.versionLine(),
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            machine: machineIdentifier(),
            preferredLanguages: Locale.preferredLanguages,
            speechAvailable: SpeechFileTranscriber.isAvailable,
            speechSupportedLocales: await SpeechFileTranscriber.supportedLocaleIds(),
            speechInstalledLocales: await SpeechFileTranscriber.installedLocaleIds(),
            modelStatus: OnDeviceModel.status.text,
            modelContextSize: OnDeviceModel.contextSize,
            modelLanguages: OnDeviceModel.supportedLanguageIds,
            lastRun: lastRun.map(Diagnostics.withoutContent))
        report.debriefTier = choice.tier.label
        report.debriefTierReason = choice.reason
        report.physicalMemoryBytes = DeviceMemory.physical
        report.availableMemoryBytes = DeviceMemory.available()
        report.footprintBytes = DeviceMemory.footprint()
        report.localModel = LocalModelFacts.repo
        report.localModelStatus = hub.statusText
        report.localModelRevision = hub.revision
        report.localModelLastStats = hub.lastStats
        return report
    }

    /// A run with its words removed: the export says how the run went, not what was said.
    static func withoutContent(_ run: DebriefRun) -> DebriefRun {
        var copy = run
        if let transcript = run.transcript {
            copy.transcript = Transcript(localeId: transcript.localeId, lines: transcript.lines.map {
                TranscriptLine(startMs: $0.startMs, endMs: $0.endMs, text: "(\($0.text.count) characters)")
            })
        }
        if let debrief = run.debrief { copy.debrief = "(\(debrief.count) characters)" }
        copy.source = run.source == "Recorded here" ? run.source : "Imported file"
        // Names of headphones and contacts are not the run's business either (audit L1).
        if let check = run.microphoneCheck, let cut = check.range(of: "; input ") {
            // Only the input part goes: anything written after it (a rescue after a crash) stays.
            let rest = check[cut.upperBound...].range(of: "; ").map { String(check[$0.lowerBound...]) } ?? ""
            copy.microphoneCheck = String(check[..<cut.lowerBound]) + "; input (names removed)" + rest
        }
        copy.steps = run.steps.map { step in
            var step = step
            if step.note.hasPrefix("Not written: the note was for ") {
                step.note = "Not written: the note was for a contact, who reads the transcript."
            }
            return step
        }
        return copy
    }

    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// "iPhone17,1" and the like.
    static func machineIdentifier() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafePointer(to: &system.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
    }
}
