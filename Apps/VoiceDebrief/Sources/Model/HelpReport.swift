import Foundation

/// "Tell us what went wrong": the person's own words and, only if they choose, a few facts about the app. The
/// facts are versions, the way debriefs are written and counts of kinds of failure. No note's words, title,
/// name, address or id can reach them: a failure is only counted, never quoted.
struct HelpReportFacts: Equatable, Sendable {
    var app: String
    var device: String
    var system: String
    var debriefs: String
    var errors: [String]
}

enum HelpReport {
    /// App events that mean something went wrong. Only the name of one is reported, never its detail.
    static let events: Set<String> = [
        "record.start-failed", "record.start.no-room", "record.no-place-for-note", "record.silent-microphone",
        "record.recorder-stopped", "record.rescue-failed", "record.dropout-keep-failed", "background.ran-out"
    ]

    static func debriefWay(_ reach: DebriefReach) -> String {
        switch reach {
        case .ready: "Apple's model, on the device"
        case .online: "online, switched on by the user"
        case .localModel: "local model"
        case .notOnThisDevice: "none: no Apple Intelligence on this device"
        case .switchedOff: "none: Apple Intelligence switched off"
        case .downloading: "none: Apple's model downloading"
        case .unavailable: "none: Apple's model not available"
        }
    }

    /// Kinds of failure and how many of each.
    static func errorKinds(notes: [Note], events seen: [UsageLog.Event]) -> [String] {
        let noTranscript = notes.filter { $0.transcriptFailure != nil }.count
        let noDebrief = notes.filter { $0.run.debrief == nil && debriefFailed($0) }.count
        let notSent = notes.filter { $0.sendProblem != nil }.count
        let notSaved = notes.filter { $0.saveProblem != nil }.count
        var out: [String] = []
        for (kind, count) in [("Transcript failed", noTranscript), ("Debrief not written after a try", noDebrief),
                              ("Send failed", notSent), ("Save to vault failed", notSaved)] where count > 0 {
            out.append("\(kind): \(count)")
        }
        for name in events.sorted() {
            let count = seen.filter { $0.name == name }.count
            if count > 0 { out.append("\(name): \(count)") }
        }
        return out
    }

    /// What the app writes when a debrief was tried and did not arrive is a `.degraded` step, or a kept
    /// reason. A skip on purpose (too short, for a person, transcript only) says "Too short" or "Not written",
    /// and a device with no model is not a failure either.
    private static func debriefFailed(_ note: Note) -> Bool {
        guard note.transcriptOnly != true, let why = DebriefOffer.failureText(note) else { return false }
        // Asked online and never heard back: that one did fail.
        return !why.hasPrefix("Not written") || why.hasPrefix("Not written online again")
    }

    /// Why a report did not go, in words about a report and in Help's language.
    static func notSent(_ error: any Error, language: HelpLanguage) -> String {
        let english = language == .en
        switch error as? DeveloperLane.SendError {
        case .refused(404)?:
            return english ? "The inbox refused the report: its link may be out of date."
                : "A caixa de entrada recusou o relatório: a ligação pode estar desatualizada."
        case .refused(let status)?:
            return english ? "The inbox refused the report (status \(status))."
                : "A caixa de entrada recusou o relatório (estado \(status))."
        case .tooLarge?:
            return english ? "The report is too large for the inbox."
                : "O relatório é grande demais para a caixa de entrada."
        case nil:
            return english ? "The report did not go. Check the connection and try again."
                : "O relatório não seguiu. Verifique a ligação e tente outra vez."
        }
    }

    /// Exactly what goes.
    static func text(words: String, facts: HelpReportFacts?) -> String {
        var lines = ["VoiceDebrief: what went wrong", ""]
        let said = words.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append(said.isEmpty ? "(nothing written)" : said)
        if let facts {
            lines.append("")
            lines.append("About the app")
            lines.append("Version: \(facts.app)")
            lines.append("Device: \(facts.device)")
            lines.append("System: \(facts.system)")
            lines.append("Debriefs: \(facts.debriefs)")
            lines.append("Failures: \(facts.errors.isEmpty ? "none recorded" : "")")
            lines.append(contentsOf: facts.errors.map { "- \($0)" })
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
