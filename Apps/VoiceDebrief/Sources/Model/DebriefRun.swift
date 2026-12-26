import Foundation

/// How long one step took and how it ended.
struct StepRecord: Codable, Equatable, Sendable, Identifiable {
    enum Outcome: String, Codable, Sendable {
        case running, done, degraded, failed
    }

    let name: String
    var outcome: Outcome
    var seconds: Double
    var note: String

    var id: String { name }
}

/// One voice note taken through the pipeline. Kept in memory only in this build: nothing is saved.
struct DebriefRun: Codable, Equatable, Sendable {
    var source: String                 // "Recorded here" or the imported file's name
    var localeId: String
    var audioSeconds: Double?
    var transcript: Transcript?
    var debrief: String?
    /// Sections of a long note, when the note was read in parts.
    var sections: Int
    var debriefHasAllSections: Bool
    var steps: [StepRecord]
    var modelContextSize: Int?
    /// What the microphone gave, measured while recording: the recorder's loudest reading, the live engine's
    /// loudest sample, and whether the note was rescued from the live audio. Sent with the note, so a silent
    /// recording can be diagnosed from the receiving end (four silent notes from the owner, 15 to 16 November).
    var microphoneCheck: String? = nil
    /// Which model wrote the debrief: a `DebriefTier` raw value ("apple", "online", "local", "none"); nil in runs
    /// from before the local model (issue 054).
    var modelTier: String? = nil
    /// How the local model did, when it wrote the debrief.
    var localStats: LocalRunStats? = nil
    /// Requests made to shorten the text before the online debrief was written from it; nil when none.
    var onlineShortening: Int? = nil
    /// One of those answers reached the length limit, so the end of a piece may be missing.
    var onlineShorteningCut: Bool? = nil

    init(source: String, localeId: String) {
        self.source = source
        self.localeId = localeId
        self.sections = 0
        self.debriefHasAllSections = false
        self.steps = []
    }

    /// The debrief and the transcript as one markdown document, for sharing.
    var markdown: String {
        var out = "# Voice debrief\n\n"
        out += "Source: \(source). Language: \(localeId).\n\n"
        if let debrief = leaving.debrief { out += debrief.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" }
        if let transcript, !transcript.isEmpty {
            out += "## Transcript\n\n" + transcript.timedText + "\n\n"
        }
        if debrief == nil {
            out += "Transcribed on this device by Apple's speech model. Written by a model, not a stenographer: check anything that matters against the audio.\n"
        } else if modelTier == DebriefTier.online.rawValue {
            out += "Transcribed on this device by Apple's speech model. The debrief was written online by \(OnlineDebriefFacts.modelName), through \(OnlineDebriefFacts.providerName); only the transcript text was sent. Written by a model, not a stenographer: check anything that matters against the audio.\n"
            if onlineShortening != nil {
                out += "The text was too long to send as it was, so it was first made shorter: some detail may be missing.\n"
            }
            if onlineShorteningCut == true {
                out += "A shortened piece was cut off by the length limit: something near its end may be missing.\n"
            }
        } else if modelTier == DebriefTier.local.rawValue {
            out += "Transcribed on this device by Apple's speech model and summarised on this device by \(LocalModelFacts.displayName), an open model run through MLX. Written by a model, not a stenographer: check anything that matters against the audio.\n"
        } else {
            out += "Transcribed and summarised on this device by Apple's models. Written by a model, not a stenographer: check anything that matters against the audio.\n"
        }
        return out
    }
}

extension DebriefRun {
    /// The run as it leaves the app (export, share, email, send, vault copy): without the suggested reply,
    /// and an earlier debrief kept beside a newer transcript says so at its head.
    var leaving: DebriefRun {
        guard let debrief else { return self }
        var run = self
        var told = DebriefPrompt.withoutSuggestedReply(debrief)
        if !told.hasPrefix(EarlierRun.keptDebrief), let step = steps.last(where: { $0.name == "Debrief" }),
           step.note.hasPrefix(EarlierRun.keptDebrief) {
            told = EarlierRun.keptDebrief + "\n\n" + told
        }
        run.debrief = told
        return run
    }
}
