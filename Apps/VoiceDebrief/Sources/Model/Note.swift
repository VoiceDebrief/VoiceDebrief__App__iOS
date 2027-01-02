import Foundation

/// One recording and what was made from it, as the library keeps it. A note exists from the moment
/// the recording stops: before there is a transcript, and whether or not there is ever a debrief.
struct Note: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let createdAt: Date
    var run: DebriefRun
    /// The audio file's name inside the note's folder, if the audio is kept.
    var audioName: String?
    /// True from Stop until the pipeline finishes. A note still marked so after a relaunch was interrupted.
    var processing: Bool
    /// The note rewritten as clear sentences, if that has been asked for (an experiment, issue 024).
    var clean: CleanText? = nil
    /// Each time this note was saved into a vault, newest last.
    var saves: [NoteSave]? = nil
    /// Each time this note was sent to a recipient, newest last.
    var sends: [NoteSend]? = nil
    /// A send asked for and not yet done: kept on disk, so closing the app does not forget it (issue 043).
    var pendingSend: Recipient? = nil
    /// Why the last send did not go, in plain words.
    var sendProblem: String? = nil
    /// How many times this note was picked up again at launch after being cut off (audit M4). Reset when
    /// it finishes, so a later interruption gets its own try. Optional, so older notes still read.
    var resumeAttempts: Int? = nil
    /// Words the person fixed by hand: what was heard (lowercased) and what it should be. The stored
    /// transcript is not changed; these are applied when it is shown, copied or shared.
    var fixes: [String: String]? = nil
    /// What the person said to keep as heard on this note, though Your words or a fix would change it (the
    /// forms as `WordRules.key` compares them). Optional, so older notes still read.
    var keptAsHeard: [String]? = nil
    /// The words the debrief was written from (`InfographicWords.fingerprint`), to say when they have since
    /// changed. Optional, so older notes still read.
    var debriefWords: String? = nil

    func wasSent(to name: String) -> Bool { sends?.contains { $0.to == name } ?? false }
    /// Why the last automatic save did not happen, in plain words.
    var saveProblem: String? = nil
    /// The automatic save still to succeed, if there is one. Optional, so older notes still read.
    var saveAttempt: SaveAttempt? = nil
    /// The run, clean text and fixes from before the note was run again, kept on disk until the new run
    /// has a transcript: a run that fails (no speech model offline, a language with no words found) then
    /// gives the earlier work back instead of losing it. Optional, so older notes still read.
    var earlier: EarlierRun? = nil
    /// Who a recording was meant for, written when it starts, so that a cut-off or a dead app does not forget.
    /// It never sends anything: only `pendingSend` does. Optional, so older notes still read.
    var heldFor: String? = nil
    /// The title the person gave it. Optional, so older notes still read.
    var customTitle: String? = nil
    /// The person chose to keep this note as a transcript only: no debrief is offered or retried.
    var transcriptOnly: Bool? = nil
    /// A debrief that did not arrive, and what is needed to try again.
    var debriefWait: DebriefWait? = nil
    /// An online debrief was asked for and nothing has come back: one that may have been counted is not asked
    /// for again by itself. Optional, so older notes still read.
    var onlineUnanswered: Bool? = nil
    /// The infographic made on the person's press. It stays on this device: not in vaults or sends.
    var infographic: Infographic? = nil
    /// What came of the emails this note asks for (`EmailAsk`). On this device only: not in vaults or sends.
    var emails: EmailCards? = nil
    /// Set for a voice note that came through the share sheet. Optional, so older notes still read.
    var received: ReceivedNote? = nil
    /// The projects the person put this note in, by id, never by name. An id of a removed project counts for
    /// nothing. Optional, so older notes still read.
    var projectIds: [String]? = nil
    /// The person has answered "Put in ...?", or chosen projects by hand: not asked for this note again.
    var projectAsked: Bool? = nil

    /// The one title, on the note's page and in every list: the person's own, else the debrief's one
    /// sentence made short, else the first words spoken, else what state the note is in.
    var title: String {
        if let own = NoteTitle.tidied(customTitle) { return own }
        if let debrief = run.debrief, let sentence = Note.oneSentence(in: debrief) {
            let made = NoteTitle.fromSentence(sentence)
            // A sentence of marks only is no title.
            if made.contains(where: { $0.isLetter || $0.isNumber }) { return made }
        }
        if let first = run.transcript?.lines.first?.text {
            // Hesitation marks the speech model writes ("#um") are not words a person said.
            let all = first.split(separator: " ").filter { !Note.isHesitationMark($0) }
            let words = all.prefix(12).joined(separator: " ")
            if !words.isEmpty { return Note.cutAtWord(all.count > 12 ? words + "…" : words) }
        }
        if processing { return String(localized: "Voice note, not yet transcribed") }
        return transcriptFailure != nil ? String(localized: "Voice note, not transcribed") : String(localized: "Voice note with no words found")
    }

    /// Why there is no transcript, when making one failed: the file could not be read, or the speech model
    /// could not be had or does not support the language. Nil for a note that has words, is still being worked
    /// on, or was read and truly has none. Read from the run's steps, so older notes say it too.
    var transcriptFailure: String? {
        guard !processing, run.transcript?.isEmpty != false,
              let step = run.steps.last(where: { ($0.name == "Transcript" || $0.name == "File") && $0.outcome == .failed })
        else { return nil }
        return step.note.isEmpty ? "No reason was given." : step.note
    }

    /// The longest title made from a note's own content. A longer one is cut at the last whole word and
    /// marked, so a row never ends in the middle of a word (issue 036).
    static let titleLimit = 60

    static func cutAtWord(_ text: String, limit: Int = titleLimit) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
        return cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }

    /// "#um", "#uh": a mark for a hesitation, not a word.
    static func isHesitationMark(_ word: Substring) -> Bool {
        guard word.hasPrefix("#") else { return false }
        let core = word.dropFirst().trimmingCharacters(in: .punctuationCharacters)
        return !core.isEmpty && core.allSatisfy(\.isLetter)
    }

    /// A line of transcript for showing, without the marks ("#um") the speech model writes for hesitations.
    /// Display only: the stored transcript is not changed.
    static func withoutHesitations(_ text: String) -> String {
        let kept = text.split(separator: " ", omittingEmptySubsequences: true).filter { !isHesitationMark($0) }
        return kept.isEmpty ? text : kept.joined(separator: " ")
    }

    /// The whole transcript as copied or shared: in paragraphs, styled as the page shows it.
    func transcriptText(style: TextStyle, words: WordRules = .none) -> String {
        transcriptText(style: style, shown: shownWords(words).lines)
    }

    /// The same, from lines already made (`ShownWords`).
    func transcriptText(style: TextStyle, shown lines: [TranscriptLine]) -> String {
        var rest = lines[...]
        return Paragraphs.group(run.transcript?.lines ?? [])
            .map { paragraph in
                let part = Array(rest.prefix(paragraph.count))
                rest = rest.dropFirst(paragraph.count)
                return style.apply(pieces: part.map(\.text)).filter { !$0.isEmpty }.joined(separator: " ")
            }
            .joined(separator: "\n\n")
    }

    /// The line under "In one sentence", if the debrief has one.
    static func oneSentence(in debrief: String) -> String? {
        let lines = debrief.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let heading = lines.firstIndex(where: { $0.lowercased().hasSuffix("in one sentence") && $0.hasPrefix("#") }) else { return nil }
        for line in lines[(heading + 1)...] where !line.isEmpty {
            if line.hasPrefix("#") { return nil }
            let cleaned = DebriefMarkdown.clean(line.hasPrefix("- ") ? String(line.dropFirst(2)) : line)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }

    /// What is said of a note while its recording is being made: it is not finished, and not interrupted.
    static let recordingNow = String(localized: "Recording now")
    /// A finished note: its row says nothing more.
    static let onThisDevice = String(localized: "On this device")

    /// "On this device", or the plain reason the note is not finished. A note being recorded now is not known
    /// to the note itself: ask `DebriefSession.isRecordingNote`.
    var stateLine: String {
        if processing { return String(localized: "Interrupted: open it to run it again") }
        if transcriptFailure != nil { return String(localized: "Not transcribed") }
        if run.transcript == nil || run.transcript?.isEmpty == true { return String(localized: "No words found") }
        if run.debrief == nil {
            let why = run.steps.last(where: { $0.name == "Debrief" })?.note ?? ""
            if why.hasPrefix("Too short") { return String(localized: "Too short to summarise") }
            // No Apple Intelligence (an A16 iPad) is said as such, not as a fault (issue 036).
            if let reach = DebriefReach.recorded(why) { return reach.rowLine }
            if !why.isEmpty { return String(localized: "Transcript only: no debrief") }
            return String(localized: "Transcript only")
        }
        return Self.onThisDevice
    }
}

/// Notes cut off while being written up (the app closed or died) that should be tried again at launch:
/// still marked as in progress, not tried already, with their audio there. Oldest first.
enum InterruptedNotes {
    static func toResume(_ notes: [Note], hasAudio: (String) -> Bool) -> [String] {
        notes.filter { $0.processing && ($0.resumeAttempts ?? 0) < 1 && hasAudio($0.id) }
            .sorted { $0.createdAt < $1.createdAt }
            .map(\.id)
    }
}

/// What a note held before it was run again.
struct EarlierRun: Codable, Equatable, Sendable {
    /// Starts the debrief step of a run that has new words and the debrief from before.
    static let keptDebrief = "The debrief is from before this note was run again."

    var run: DebriefRun
    var clean: CleanText?
    var fixes: [String: String]?
    var keptAsHeard: [String]? = nil

    /// What a note holds after a new run. With no words, the earlier work, and a step that says the new try
    /// found none, and why. With words but no debrief where there was one, the new run keeps that debrief and
    /// says why. Otherwise nil: the new run stands.
    static func settle(new: DebriefRun, earlier: EarlierRun) -> EarlierRun? {
        if let transcript = new.transcript, !transcript.isEmpty {
            guard new.debrief == nil, earlier.run.debrief != nil else { return nil }
            var run = new
            run.debrief = earlier.run.debrief
            run.debriefHasAllSections = earlier.run.debriefHasAllSections
            run.sections = earlier.run.sections
            run.modelTier = earlier.run.modelTier
            run.modelContextSize = earlier.run.modelContextSize
            run.localStats = earlier.run.localStats
            run.onlineShortening = earlier.run.onlineShortening
            run.onlineShorteningCut = earlier.run.onlineShorteningCut
            let step = new.steps.last { $0.name == "Debrief" }
            let why = step?.note ?? ""
            run.steps.removeAll { $0.name == "Debrief" }
            run.steps.append(StepRecord(name: "Debrief", outcome: .degraded, seconds: step?.seconds ?? 0,
                                        note: why.isEmpty ? keptDebrief : "\(keptDebrief) \(why)"))
            return EarlierRun(run: run, clean: nil, fixes: nil)
        }
        var kept = earlier
        let why = new.steps.last { $0.outcome == .failed || $0.outcome == .degraded }
        let reason = why.map { $0.note.isEmpty ? $0.name : "\($0.name): \($0.note)" } ?? "no words were found"
        // One such step at most: a step's name is its identity on screen.
        kept.run.steps.removeAll { $0.name == "Run again" }
        kept.run.steps.append(StepRecord(name: "Run again", outcome: .failed, seconds: why?.seconds ?? 0,
                                         note: "Running it again (\(new.localeId)) gave no transcript (\(reason)). The earlier one is kept."))
        return kept
    }
}

/// One send of a note to a recipient.
struct NoteSend: Codable, Equatable, Sendable {
    let to: String
    let at: Date
}

/// One save of a note into a vault.
struct NoteSave: Codable, Equatable, Sendable {
    let vaultId: String
    let vaultName: String
    let at: Date
    /// The recording was too large to go with the save. Optional, so older notes still read.
    var audioLeftOut: Bool? = nil

    static let withoutRecordingWords = "Saved without the recording: it is too large"
    /// "Saved to Home", and what is not in it.
    var words: String {
        audioLeftOut == true ? String(localized: "Saved to \(vaultName) without the recording: it is too large") : String(localized: "Saved to \(vaultName)")
    }
}

/// An automatic save that has been started and has not succeeded: where it was going, so that trying again
/// writes the same folder.
struct SaveAttempt: Codable, Equatable, Sendable {
    let vaultId: String
    let folder: String
    let at: Date
    var retried = 0
}

enum NoteGrouping {
    /// Notes newest first, grouped by calendar day, each group labelled "Today", "Yesterday" or the date.
    static func byDay(_ notes: [Note], now: Date = Date(), calendar: Calendar = .current) -> [(label: String, notes: [Note])] {
        var groups: [(day: Date, notes: [Note])] = []
        for note in notes.sorted(by: { $0.createdAt > $1.createdAt }) {
            let day = calendar.startOfDay(for: note.createdAt)
            if let last = groups.indices.last, groups[last].day == day {
                groups[last].notes.append(note)
            } else {
                groups.append((day, [note]))
            }
        }
        let today = calendar.startOfDay(for: now)
        return groups.map { group in
            let days = calendar.dateComponents([.day], from: group.day, to: today).day ?? 0
            let label: String
            if days == 0 {
                label = String(localized: "Today")
            } else if days == 1 {
                label = String(localized: "Yesterday")
            } else {
                label = group.day.formatted(date: .complete, time: .omitted)
            }
            return (label, group.notes)
        }
    }
}
