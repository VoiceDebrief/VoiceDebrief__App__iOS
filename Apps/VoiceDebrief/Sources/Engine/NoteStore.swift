import Foundation
import Observation

/// The library: every note on this device, one folder each, holding `note.json` and the audio.
/// A note is written the moment a recording stops, before anything else is done with it, so a
/// crash, a model that fails or closing the app cannot lose it.
@MainActor
@Observable
final class NoteStore {
    let root: URL
    private(set) var notes: [Note] = []
    private(set) var problem: String?

    /// The folder for the real library: Application Support, not a cache, so the system does not clear it.
    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "notes", directoryHint: .isDirectory)
    }

    init(root: URL = NoteStore.defaultRoot) {
        self.root = root
        load()
    }

    private func folder(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }
    private func file(_ id: String) -> URL { folder(id).appending(path: "note.json") }

    private func load() {
        let manager = FileManager.default
        try? manager.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var found: [Note] = []
        for folder in folders {
            let json = folder.appending(path: "note.json")
            if let data = try? Data(contentsOf: json), let note = try? decoder.decode(Note.self, from: data) {
                found.append(note)
            } else if let note = recover(folder, unreadable: manager.fileExists(atPath: json.path)) {
                found.append(note)
            }
        }
        notes = found.sorted { $0.createdAt > $1.createdAt }
        // A note still marked as in progress was cut off: the app closed or died while it was being
        // recorded or processed. If its recording was never closed, make it readable again.
        for note in notes where note.processing {
            if let name = note.audioName, name.hasSuffix(".wav") {
                WAVRepair.repair(fileAt: folder(note.id).appending(path: name))
            }
            // Its length was never measured (that happens once it is written up): measure it now, so its
            // row says how long it is like every other note's (issue 036).
            if note.run.audioSeconds == nil, let url = audioURL(for: note.id),
               let seconds = SpeechFileTranscriber.audioSeconds(url: url),
               let index = notes.firstIndex(where: { $0.id == note.id }) {
                notes[index].run.audioSeconds = seconds
                write(notes[index])
            }
        }
    }

    /// Writes a note's `note.json`, or throws why it could not.
    private func save(_ note: Note) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: folder(note.id), withIntermediateDirectories: true)
        try encoder.encode(note).write(to: file(note.id), options: .atomic)
    }

    /// Writes a note, and says in `problem` if that failed. False if it was not written.
    @discardableResult
    private func write(_ note: Note) -> Bool {
        do {
            try save(note)
            problem = nil
            return true
        } catch {
            problem = "This note could not be written to the device: \(error.localizedDescription)"
            return false
        }
    }

    /// Audio found in a note's folder with no `note.json` that can be read (a write that failed, a disk
    /// that was full, a file cut off) becomes a note again, so a recording on the device is never out of
    /// sight. An unreadable `note.json` is moved aside, not deleted. Nil if the folder holds no audio.
    private func recover(_ folder: URL, unreadable: Bool) -> Note? {
        let manager = FileManager.default
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              let names = try? manager.contentsOfDirectory(atPath: folder.path),
              let audioName = Self.recoverableAudio(in: names) else { return nil }
        if unreadable {
            let aside = folder.appending(path: "note-unreadable-\(UUID().uuidString.lowercased().prefix(6)).json")
            try? manager.moveItem(at: folder.appending(path: "note.json"), to: aside)
        }
        let made = (try? manager.attributesOfItem(atPath: folder.appending(path: audioName).path))?[.creationDate] as? Date
        let note = Self.recovered(id: folder.lastPathComponent, audioName: audioName, createdAt: made ?? Date(),
                                  localeId: UserDefaults.standard.string(forKey: "vd.localeId") ?? "")
        write(note)
        return note
    }

    /// The note made for recovered audio: in progress, so the library says it was interrupted and the
    /// launch picks it up once, like any note cut off while it was being written up.
    nonisolated static func recovered(id: String, audioName: String, createdAt: Date, localeId: String) -> Note {
        Note(id: id, createdAt: createdAt,
             run: DebriefRun(source: "Recovered: its details could not be read", localeId: localeId),
             audioName: audioName, processing: true)
    }

    /// Which file in a note's folder to recover as its audio: the note's own (`audio.*`) first, then any
    /// other audio kept there. Nil if there is none.
    nonisolated static func recoverableAudio(in names: [String]) -> String? {
        let kinds: Set<String> = ["wav", "m4a", "mp3", "aac", "caf", "opus", "ogg", "oga", "flac", "aif", "aiff",
                                  "mp4", "mov", "m4v", "3gp", "amr", "webm"]
        let audio = names.filter { name in
            let ext = name.split(separator: ".").dropFirst().last.map { $0.lowercased() } ?? ""
            return kinds.contains(ext)
        }.sorted()
        return audio.first { $0.hasPrefix("audio.") } ?? audio.first { $0.hasPrefix("audio") } ?? audio.first
    }

    /// A new note from an audio file, which is moved into the note's folder. Returns nil, and says
    /// why in `problem`, if the note or its audio could not be kept; the audio is then left where it was.
    func create(audioAt url: URL, source: String, localeId: String, now: Date = Date(),
                received: ReceivedNote? = nil, transcriptOnly: Bool = false) -> Note? {
        let id = Note.newId(at: now)
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
        let audioName = "audio.\(ext)"
        var note = Note(id: id, createdAt: now, run: DebriefRun(source: source, localeId: localeId),
                        audioName: audioName, processing: true)
        // In the first write, so that a note cut off here is never treated as one of the person's own.
        note.received = received
        note.transcriptOnly = transcriptOnly ? true : nil
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder(id), withIntermediateDirectories: true)
            // The note first, then the audio: a note that cannot be written (a full disk) leaves the audio
            // where it was, so the caller keeps it and can try again, instead of a recording nobody can see.
            try save(note)
            try manager.moveItem(at: url, to: folder(id).appending(path: audioName))
        } catch {
            if !manager.fileExists(atPath: folder(id).appending(path: audioName).path) {
                try? manager.removeItem(at: folder(id))
            }
            problem = "The recording could not be kept: \(error.localizedDescription)"
            return nil
        }
        problem = nil
        notes.insert(note, at: 0)
        return note
    }

    /// A new note for a recording that is about to start, and the file to record into. The note is
    /// in the library before a single sample exists, so nothing that happens next can leave a
    /// recording without a note. If the note cannot be written, the recording does not start.
    func begin(source: String, localeId: String, now: Date = Date()) -> (note: Note, audio: URL)? {
        let id = Note.newId(at: now)
        let audioName = "audio.wav"
        let note = Note(id: id, createdAt: now, run: DebriefRun(source: source, localeId: localeId),
                        audioName: audioName, processing: true)
        do {
            try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
            try save(note)
        } catch {
            try? FileManager.default.removeItem(at: folder(id))
            problem = "A place for the recording could not be made: \(error.localizedDescription)"
            return nil
        }
        problem = nil
        notes.insert(note, at: 0)
        return (note, folder(id).appending(path: audioName))
    }

    /// Swaps a finished note's audio for a compressed copy already written into its folder.
    func replaceAudio(_ id: String, with name: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), let old = notes[index].audioName, old != name else { return }
        notes[index].audioName = name
        write(notes[index])
        try? FileManager.default.removeItem(at: folder(id).appending(path: old))
    }

    func folderURL(for id: String) -> URL { folder(id) }

    /// Goes up when a note's picture or line is written or removed, so that screens showing them redraw.
    private var attachmentChanges = 0

    /// The picture added to a note (a screenshot), kept beside the audio: shown on the note and sent with it.
    @discardableResult
    func keepPicture(_ jpeg: Data, for id: String) -> Bool {
        attachmentChanges += 1
        return (try? jpeg.write(to: folder(id).appending(path: "picture.jpg"), options: .atomic)) != nil
    }

    /// The line typed for a note while it was recorded, kept the same way.
    @discardableResult
    func keepLine(_ line: String, for id: String) -> Bool {
        attachmentChanges += 1
        return (try? Data(line.utf8).write(to: folder(id).appending(path: "line.txt"), options: .atomic)) != nil
    }

    /// The kept picture's file, if this note has one.
    func pictureURL(for id: String) -> URL? {
        _ = attachmentChanges
        let url = folder(id).appending(path: "picture.jpg")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The kept line, if this note has one.
    func line(for id: String) -> String? {
        _ = attachmentChanges
        return (try? Data(contentsOf: folder(id).appending(path: "line.txt"))).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Marks a note as owed a picture or line that is not on disk yet. It outlives a killed app.
    func expectAttachment(_ id: String) {
        try? Data().write(to: folder(id).appending(path: "attachment.pending"), options: .atomic)
    }

    func stopExpectingAttachment(_ id: String) {
        try? FileManager.default.removeItem(at: folder(id).appending(path: "attachment.pending"))
    }

    func isMissingAttachment(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(id).appending(path: "attachment.pending").path)
    }

    /// Takes the picture and the line off a note, so that they are not sent with it.
    func removeAttachment(_ id: String) {
        try? FileManager.default.removeItem(at: folder(id).appending(path: "picture.jpg"))
        try? FileManager.default.removeItem(at: folder(id).appending(path: "line.txt"))
        attachmentChanges += 1
    }

    func note(_ id: String) -> Note? { notes.first { $0.id == id } }

    /// Replaces a note's run and whether it is still being processed, and writes it.
    func update(_ id: String, run: DebriefRun, processing: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if notes[index].run.transcript != run.transcript {
            notes[index].clean = nil; notes[index].fixes = nil; notes[index].debriefWait = nil   // made from the old words
            notes[index].keptAsHeard = nil; notes[index].debriefWords = nil
        }
        if run.debrief != nil { notes[index].debriefWait = nil; notes[index].transcriptOnly = nil }
        notes[index].run = run
        notes[index].processing = processing
        if !processing { notes[index].resumeAttempts = nil }
        write(notes[index])
    }

    /// Who the recording was meant for; nil once the person says "Do not send".
    func setHeldFor(_ id: String, _ name: String?) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].heldFor != name else { return }
        notes[index].heldFor = name
        write(notes[index])
    }

    /// Adds a debrief written for a note's own transcript. Only the debrief's parts of the run change: the
    /// transcript, the fixes, the clean text, the sends and the saves stay as they are. False, and nothing
    /// changes, when there is no debrief to add or it was written from other words.
    @discardableResult
    func addDebrief(_ id: String, from made: DebriefRun) -> Bool {
        guard let index = notes.firstIndex(where: { $0.id == id }), made.debrief != nil,
              notes[index].run.transcript == made.transcript else { return false }
        var run = notes[index].run
        run.debrief = made.debrief
        run.debriefHasAllSections = made.debriefHasAllSections
        run.sections = made.sections
        run.modelTier = made.modelTier
        run.modelContextSize = made.modelContextSize
        run.localStats = made.localStats
        run.onlineShortening = made.onlineShortening
        run.onlineShorteningCut = made.onlineShorteningCut
        if let step = made.steps.last(where: { $0.name == "Debrief" }) {
            run.steps.removeAll { $0.name == "Debrief" }
            run.steps.append(step)
        }
        notes[index].run = run
        notes[index].debriefWait = nil
        notes[index].transcriptOnly = nil
        return write(notes[index])
    }

    func setDebriefWait(_ id: String, _ wait: DebriefWait?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].debriefWait = wait
        write(notes[index])
    }

    func setInfographic(_ id: String, _ infographic: Infographic?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].infographic = infographic
        write(notes[index])
    }

    /// Changes one of a note's email cards, from how it is on disk now.
    func setEmailCard(_ noteId: String, _ ask: EmailAsk, _ change: (inout EmailCard) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == noteId }) else { return }
        var cards = notes[index].emails ?? EmailCards()
        var card = cards[ask.id]
        let before = card
        change(&card)
        guard card != before else { return }
        card.name = ask.name
        card.quote = ask.quote
        cards[ask.id] = card
        notes[index].emails = cards
        write(notes[index])
    }

    /// Written before an online debrief is asked for, and taken off when anything at all comes back.
    func setOnlineUnanswered(_ id: String, _ on: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].onlineUnanswered != (on ? true : nil) else { return }
        notes[index].onlineUnanswered = on ? true : nil
        write(notes[index])
    }

    /// "Keep transcript only", or taking that back.
    func keepTranscriptOnly(_ id: String, _ on: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].transcriptOnly = on ? true : nil
        if on { notes[index].debriefWait = nil }
        write(notes[index])
    }

    /// The person's own title; nil or blank goes back to the one made from the note.
    func setTitle(_ id: String, _ title: String?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].customTitle = NoteTitle.tidied(title)
        write(notes[index])
    }

    /// Marks a note as one from another app. For the sample notes.
    func setReceived(_ id: String, _ received: ReceivedNote) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].received = received
        write(notes[index])
    }

    /// The projects a note is in, by id. A choice made by hand also settles the question of a suggestion.
    func setProjects(_ id: String, _ projects: [String]) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var seen: Set<String> = []
        let kept = projects.filter { seen.insert($0).inserted }
        notes[index].projectIds = kept.isEmpty ? nil : kept
        notes[index].projectAsked = true
        write(notes[index])
    }

    /// Puts several notes in one project; those already in it stay as they are.
    func addToProject(_ ids: [String], _ projectId: String) {
        for id in ids {
            guard let there = note(id) else { continue }
            setProjects(id, (there.projectIds ?? []) + [projectId])
        }
    }

    /// In if it was out, out if it was in.
    func toggleProject(_ id: String, _ projectId: String) {
        guard let there = note(id) else { return }
        let now = there.projectIds ?? []
        setProjects(id, now.contains(projectId) ? now.filter { $0 != projectId } : now + [projectId])
    }

    /// "No" to a suggestion.
    func answerProjectQuestion(_ id: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].projectAsked = true
        write(notes[index])
    }

    /// Who a voice note from another app is from; nil or blank takes the name off.
    func setSender(_ id: String, _ name: String?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var received = notes[index].received
            ?? ReceivedNote(sharedAt: notes[index].createdAt, onlineByItself: false)
        received.from = ShareAppRecord.tidy(name)
        notes[index].received = received
        write(notes[index])
    }

    /// Marks a shared voice note as the person's own, or somebody else's. Nothing is run by this.
    func setMine(_ id: String, _ mine: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var received = notes[index].received
            ?? ReceivedNote(sharedAt: notes[index].createdAt, onlineByItself: false)
        received.mine = mine ? true : nil
        notes[index].received = received
        write(notes[index])
    }

    /// Keeps a note's run, clean text and fixes aside before it is run again, if it has any to keep. Only
    /// once: a run cut off and picked up again keeps the copy from before the first try.
    func keepEarlierRun(_ id: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].earlier == nil else { return }
        let note = notes[index]
        guard note.run.transcript?.isEmpty == false || note.run.debrief != nil || note.clean != nil || note.fixes != nil else { return }
        notes[index].earlier = EarlierRun(run: note.run, clean: note.clean, fixes: note.fixes, keptAsHeard: note.keptAsHeard)
        write(notes[index])
    }

    /// The pipeline has finished with a note that was run again: the earlier work comes back (with a step
    /// saying why) if the new run found no words, and the earlier debrief stays if the new run made none.
    func settleEarlierRun(_ id: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), let earlier = notes[index].earlier else { return }
        if let kept = EarlierRun.settle(new: notes[index].run, earlier: earlier) {
            // With new words, the clean text and fixes are the new run's; without, the earlier ones come back.
            let newWords = notes[index].run.transcript?.isEmpty == false
            notes[index].run = kept.run
            if !newWords {
                notes[index].clean = kept.clean
                notes[index].fixes = kept.fixes
                notes[index].keptAsHeard = kept.keptAsHeard
            }
        }
        notes[index].earlier = nil
        write(notes[index])
    }

    /// Writes down one more try at picking an interrupted note up again, before the try is made.
    func markResumeAttempt(_ id: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].resumeAttempts = (notes[index].resumeAttempts ?? 0) + 1
        write(notes[index])
    }

    /// Records that a note was sent to a recipient; the send is no longer waiting and nothing failed.
    func recordSend(_ id: String, to name: String, at date: Date = Date()) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].sends = (notes[index].sends ?? []) + [NoteSend(to: name, at: date)]
        notes[index].pendingSend = nil
        notes[index].sendProblem = nil
        notes[index].heldFor = nil
        write(notes[index])
    }

    /// A send that is waiting (or nil once it is done or cancelled), and why the last one failed.
    func setPendingSend(_ id: String, _ recipient: Recipient?, problem: String? = nil) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pendingSend = recipient
        notes[index].sendProblem = problem
        write(notes[index])
    }

    /// Records that a note was saved into a vault, or why it was not.
    func recordSave(_ id: String, save: NoteSave?, problem: String?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if let save {
            notes[index].saves = (notes[index].saves ?? []) + [save]
            notes[index].saveAttempt = nil
        }
        notes[index].saveProblem = problem
        write(notes[index])
    }

    /// The automatic save about to be tried.
    func setSaveAttempt(_ id: String, _ attempt: SaveAttempt) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].saveAttempt = attempt
        write(notes[index])
    }

    /// Sets or clears a note's clean text, and writes it.
    func setClean(_ id: String, _ clean: CleanText?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].clean = clean
        write(notes[index])
    }

    /// Sets the words fixed by hand in a note (nil clears them), and writes it.
    func setFixes(_ id: String, _ fixes: [String: String]?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].fixes = (fixes?.isEmpty ?? true) ? nil : fixes
        write(notes[index])
    }

    /// Sets what this note keeps as heard (nil clears it), and writes it.
    func setKeptAsHeard(_ id: String, _ kept: [String]?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].keptAsHeard = (kept?.isEmpty ?? true) ? nil : kept
        write(notes[index])
    }

    /// The words the note's debrief was just written from.
    func setDebriefWords(_ id: String, _ fingerprint: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].debriefWords = fingerprint
        write(notes[index])
    }

    func audioURL(for id: String) -> URL? {
        guard let name = note(id)?.audioName else { return nil }
        let url = folder(id).appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Removes a note and its audio from this device. A copy saved to a vault is not touched.
    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder(id))
        notes.removeAll { $0.id == id }
        // Its words leave any week's page that was made from it.
        WeekStore.shared.forget(noteId: id)
    }
}

extension Note {
    /// Sorts by time and does not collide: "20261113-160501-ab12cd".
    static func newId(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date) + "-" + UUID().uuidString.lowercased().prefix(6)
    }
}
