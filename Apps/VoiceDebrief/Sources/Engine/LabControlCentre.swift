import AVFoundation
import Foundation
import Observation
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The tools of experiment L02: one for each action. A tool carries nothing out. It records that
/// the model asked for the action, which is the model's answer.
struct LabControlToolkit: ModelDoorToolkit {
    static let reply = LabToolResult(text: "Noted. The person will be asked before anything is done.", ok: true)

    var definitions: [ModelDoorToolDefinition] {
        LabAction.allCases.map { ModelDoorToolDefinition(name: $0.rawValue, description: $0.summary) }
    }

    #if canImport(FoundationModels)
    func tools(named names: [String], recorder: ModelDoorRecorder) -> [any Tool] {
        LabAction.allCases.filter { names.contains($0.rawValue) }.map { action -> any Tool in
            switch action {
            case .recordFor: return LabRecordForTool(recorder: recorder)
            case .sendTo: return LabSendToTool(recorder: recorder)
            case .finishRecording: return LabFinishRecordingTool(recorder: recorder)
            case .cancelLast: return LabCancelLastTool(recorder: recorder)
            case .openSection: return LabOpenSectionTool(recorder: recorder)
            case .saveToVault: return LabSaveToVaultTool(recorder: recorder)
            case .findNote: return LabFindNoteTool(recorder: recorder)
            case .recordTo: return LabRecordToTool(recorder: recorder)
            }
        }
    }
    #endif
}

#if canImport(FoundationModels)
struct LabRecordForTool: Tool {
    let name = LabAction.recordFor.rawValue
    let description = LabAction.recordFor.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {
        @Guide(description: "How many minutes to record for", .range(1...120))
        let minutes: Int
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: ["minutes": "\(arguments.minutes)"]) { LabControlToolkit.reply }
    }
}

struct LabSendToTool: Tool {
    let name = LabAction.sendTo.rawValue
    let description = LabAction.sendTo.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {
        @Guide(description: "The name of the person to send the note to, as it was said")
        let recipient: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: ["recipient": arguments.recipient]) { LabControlToolkit.reply }
    }
}

struct LabRecordToTool: Tool {
    let name = LabAction.recordTo.rawValue
    let description = LabAction.recordTo.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {
        @Guide(description: "The name of the person the new note is for, as it was said")
        let recipient: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: ["recipient": arguments.recipient]) { LabControlToolkit.reply }
    }
}

struct LabFinishRecordingTool: Tool {
    let name = LabAction.finishRecording.rawValue
    let description = LabAction.finishRecording.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: [:]) { LabControlToolkit.reply }
    }
}

struct LabCancelLastTool: Tool {
    let name = LabAction.cancelLast.rawValue
    let description = LabAction.cancelLast.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: [:]) { LabControlToolkit.reply }
    }
}

struct LabOpenSectionTool: Tool {
    let name = LabAction.openSection.rawValue
    let description = LabAction.openSection.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {
        @Guide(description: "The section to show", .anyOf(["record", "library", "contacts", "vaults", "agents", "guide", "identity", "credit", "activity", "lab", "words", "about", "settings"]))
        let section: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: ["section": arguments.section]) { LabControlToolkit.reply }
    }
}

struct LabSaveToVaultTool: Tool {
    let name = LabAction.saveToVault.rawValue
    let description = LabAction.saveToVault.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: [:]) { LabControlToolkit.reply }
    }
}

struct LabFindNoteTool: Tool {
    let name = LabAction.findNote.rawValue
    let description = LabAction.findNote.summary
    let recorder: ModelDoorRecorder

    @Generable
    struct Arguments {
        @Guide(description: "The subject of the note to look for, in a few words")
        let words: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.measure(tool: name, arguments: ["words": arguments.words]) { LabControlToolkit.reply }
    }
}
#endif

/// Experiment L02, the control centre: sentences come in (spoken, typed or from the test set), each
/// is put to the fixed phrases and, one at a time, to the model, and each proposed action waits for
/// the person. The code owns the states. Two confirmed actions are carried out, the two that are
/// safe to undo: showing a section (through `LabActionHost`) and a search of the library that only
/// reads. The rest are recorded.
@MainActor
@Observable
final class LabControlCentre {
    static let shared = LabControlCentre()

    private static let triggersKey = "vd.lab.control.triggers"
    private static let automaticKey = "vd.lab.control.automatic"

    /// Newest first.
    private(set) var entries: [LabControlEntry] = []
    private(set) var triggers: [LabTrigger]
    private(set) var automatic: Set<String>
    var askModel = true

    private(set) var listening = false
    private(set) var liveSettled = ""
    private(set) var liveVolatile = ""
    private(set) var problem: String?
    private(set) var testing = false

    private let defaults: UserDefaults
    private let host: LabActionHost
    /// The library the find action reads. Set by the screen.
    var store: NoteStore?
    private let live = LiveTranscriber()
    /// L02's claim on the app's one microphone turn (MicrophoneTurn).
    private let turnId = UUID()
    private var consumed = 0
    private var waiting: [String] = []
    private var worker: Task<Void, Never>?
    private var heard = 0
    private var starting: Set<String> = []
    /// True from the press of Listen until a stop: a start that finds it false gives up.
    private var wantsToListen = false
    /// The action being carried out that takes time, if any: tests wait on it.
    private(set) var pendingAction: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, host: LabActionHost? = nil) {
        self.defaults = defaults
        self.host = host ?? LabActionHost.shared
        if let data = defaults.data(forKey: Self.triggersKey), let saved = try? JSONDecoder().decode([LabTrigger].self, from: data) {
            triggers = saved
        } else {
            triggers = LabTrigger.defaults
        }
        automatic = Set(defaults.stringArray(forKey: Self.automaticKey) ?? [])
        // Leaving the app ends the listening, whatever screen is showing.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.stopListening() }
        }
    }

    // MARK: The phrases and what runs by itself

    func addTrigger(phrase: String, action: String) {
        let cleaned = LabTriggerMatcher.words(phrase).joined(separator: " ")
        guard !cleaned.isEmpty, !triggers.contains(where: { $0.phrase == cleaned }) else { return }
        triggers.append(LabTrigger(phrase: cleaned, action: action))
        saveTriggers()
    }

    func removeTriggers(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where triggers.indices.contains(index) { triggers.remove(at: index) }
        saveTriggers()
    }

    func restoreTriggers() {
        triggers = LabTrigger.defaults
        saveTriggers()
    }

    private func saveTriggers() {
        if let data = try? JSONEncoder().encode(triggers) { defaults.set(data, forKey: Self.triggersKey) }
    }

    func setAutomatic(_ action: String, _ on: Bool) {
        if on, LabAction(rawValue: action)?.alwaysAsks == true { return }
        if on { automatic.insert(action) } else { automatic.remove(action) }
        defaults.set(automatic.sorted(), forKey: Self.automaticKey)
    }

    // MARK: Sentences in

    /// One sentence into the pipeline.
    @discardableResult
    func hear(_ words: String, source: String, expected: String? = nil, now: Date = Date()) -> String? {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !LabTriggerMatcher.words(text).isEmpty else { return nil }
        var entry = LabControlEntry(id: Note.newId(at: now), heardAt: now, words: text, source: source, expected: expected,
                                    triggers: triggers, askModel: askModel, automatic: automatic)
        heard += 1
        entry.number = heard
        entries.insert(entry, at: 0)
        takeUp(0)
        if entry.state == .asking {
            waiting.append(entry.id)
            startWorker()
        }
        return entry.id
    }

    /// The model is asked about one sentence at a time, in the order they were heard.
    private func startWorker() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, let id = self.waiting.first {
                self.waiting.removeFirst()
                guard let words = self.entries.first(where: { $0.id == id })?.words else { continue }
                let request = ModelDoorRequest(instructions: LabControlDefaults.instructions, prompt: words,
                                               policy: ModelDoorPolicy(allowedTools: LabAction.allCases.map(\.rawValue)))
                let record = await ModelDoor.ask(request, toolkit: LabControlToolkit())
                self.update(id) { $0.receive(record, automatic: self.automatic) }
            }
            self?.worker = nil
        }
    }

    private func update(_ id: String, _ change: (inout LabControlEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
        takeUp(index)
    }

    /// An action that has just been confirmed, by the person or by its switch, is taken up once.
    private func takeUp(_ index: Int) {
        guard entries[index].state == .done, entries[index].outcome == nil, let chosen = entries[index].chosen else { return }
        guard LabAction(rawValue: chosen.action) == .recordTo else {
            entries[index].outcome = carryOut(chosen)
            return
        }
        let id = entries[index].id
        guard !starting.contains(id) else { return }
        starting.insert(id)
        pendingAction = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.startRecording(for: chosen.argument)
            self.starting.remove(id)
            if let at = self.entries.firstIndex(where: { $0.id == id }) { self.entries[at].outcome = outcome }
        }
    }

    /// The recording is started by whoever owns recording, after the Lab has let go of the microphone.
    private func startRecording(for argument: String) async -> LabOutcome {
        let recipient = LabTriggerMatcher.words(argument).joined(separator: " ")
        guard !recipient.isEmpty else {
            return LabOutcome(carriedOut: false, words: "Not started: no one was named.")
        }
        guard let start = host.startRecording else {
            return LabOutcome(carriedOut: false, words: "Not started: this build has not connected the Lab to recording.")
        }
        await stopListening()
        let result = await start(recipient)
        return LabOutcome(carriedOut: result.started, words: result.words)
    }

    private func carryOut(_ proposal: LabControlProposal) -> LabOutcome {
        switch LabAction(rawValue: proposal.action) {
        case .openSection:
            let names = host.sectionNames.isEmpty ? LabSections.names : host.sectionNames
            guard let name = LabSections.name(in: proposal.argument, names: names) else {
                return LabOutcome(carriedOut: false, words: "Not opened: no section is named in the words \(proposal.argument).")
            }
            guard let open = host.openSection else {
                return LabOutcome(carriedOut: false, words: "Not opened: this build has not connected the Lab to the app's sections.")
            }
            guard open(name) else {
                return LabOutcome(carriedOut: false, words: "Not opened: there is no section called \(name).")
            }
            // The app has moved to another screen: the Lab stops listening, whether or not this one notices.
            Task { await stopListening() }
            return LabOutcome(carriedOut: true, words: "Opened \(name).")
        case .findNote:
            guard let store else {
                return LabOutcome(carriedOut: false, words: "Not searched: there is no library here.")
            }
            guard !LabNoteSearch.needles(proposal.argument).isEmpty else {
                return LabOutcome(carriedOut: false, words: "Not searched: no subject was given.")
            }
            let found = LabNoteSearch.find(proposal.argument, in: LabToolbox(store: store).notes)
            if found.isEmpty {
                return LabOutcome(carriedOut: true, words: "Searched: no note holds \(LabNoteSearch.needles(proposal.argument).joined(separator: " ")).")
            }
            return LabOutcome(carriedOut: true, words: "Found \(found.count): " + found.map { String($0.title.prefix(60)) }.joined(separator: "; "))
        default:
            return .recordedOnly
        }
    }

    func doIt(_ id: String) { update(id) { $0.doIt() } }
    func notThis(_ id: String) { update(id) { $0.notThis() } }
    /// A correction made on a card that is waiting is also the go-ahead. One made afterwards, in the
    /// log, only says what the sentence asked for: nothing is carried out.
    func edit(_ id: String, action: String, argument: String) {
        update(id) { entry in
            let wasWaiting = entry.state == .waiting
            entry.edit(action: action, argument: argument)
            if !wasWaiting, entry.state == .done, entry.outcome == nil { entry.outcome = .correctedLater }
        }
    }

    /// The test sentences, one after another, each judged against the action it asks for.
    func runTests() async {
        guard !testing else { return }
        testing = true
        defer { testing = false }
        for test in LabControlTest.all {
            hear(test.words, source: "test", expected: test.expected)
        }
        while worker != nil {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    func clear() {
        waiting = []
        entries = []
        heard = 0
    }

    // MARK: Listening

    /// Listening never outlives the screen that asked for it, and never touches a recording.
    ///
    /// Three notes from build 0.1.72 arrived as silence (14 November 2026). Two ways this screen could
    /// have done that are closed here. It used to switch the shared audio session off when it stopped,
    /// after an await: if a note's recording had started in the meantime, or was already running when
    /// Listen was pressed, that switched the microphone off underneath it. And a Listen still waiting
    /// for the microphone permission when the screen was left went on to start afterwards. Now the Lab
    /// never switches the audio session off (the recorder does that when a recording ends), does not
    /// listen while a note is being recorded, gives up a start that was overtaken by a stop, and
    /// stops when the app leaves the foreground.
    func startListening(localeId: String) async {
        guard !listening, !wantsToListen else { return }
        problem = nil
        if host.isRecording?() == true {
            problem = "A note is being recorded. The Lab does not listen at the same time."
            return
        }
        guard !localeId.isEmpty else {
            problem = "Choose the language spoken in Settings first."
            return
        }
        // A voice note that starts recording stops this listener first (MicrophoneTurn.takeBackForRecording).
        guard MicrophoneTurn.shared.take(turnId, stop: { [weak self] in await self?.stopListening() }) else {
            problem = MicrophoneTurn.busy
            return
        }
        wantsToListen = true
        guard await AVAudioApplication.requestRecordPermission() else {
            wantsToListen = false
            MicrophoneTurn.shared.giveBack(turnId)
            problem = "The microphone is not allowed for this app."
            return
        }
        // The screen was left, or a recording began, while the question was on the screen.
        guard wantsToListen, host.isRecording?() != true else {
            wantsToListen = false
            MicrophoneTurn.shared.giveBack(turnId)
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            liveSettled = ""
            liveVolatile = ""
            consumed = 0
            listening = true
            try await live.start(localeId: localeId) { [weak self] settled, volatile in
                Task { @MainActor [weak self] in self?.heardLive(settled: settled, volatile: volatile) }
            }
            if !wantsToListen {
                listening = false
                await live.stop()
                MicrophoneTurn.shared.giveBack(turnId)
            }
        } catch {
            wantsToListen = false
            listening = false
            await live.stop()
            MicrophoneTurn.shared.giveBack(turnId)
            problem = "Listening could not start: \(error.localizedDescription)"
        }
    }

    func stopListening() async {
        wantsToListen = false
        MicrophoneTurn.shared.giveBack(turnId)
        guard listening else { return }
        listening = false
        // The microphone tap and the engine stop before this first suspends. The audio session is
        // left as it is: switching it off here could silence a recording that has just begun.
        await live.stop()
        // What was said last and had not settled is still a sentence.
        let rest = (String(liveSettled.dropFirst(consumed)) + " " + liveVolatile).trimmingCharacters(in: .whitespacesAndNewlines)
        hear(rest, source: "spoken")
        liveVolatile = ""
    }

    private func heardLive(settled: String, volatile: String) {
        guard listening else { return }
        liveSettled = settled
        liveVolatile = volatile
        if let piece = LabUtterances.fresh(settled: settled, consumed: consumed) {
            consumed = piece.consumed
            hear(piece.text, source: "spoken")
        }
    }

    // MARK: Export

    var log: LabControlLog {
        LabControlLog(device: LabDevice(appVersion: AppInfo.versionLine(),
                                        system: ProcessInfo.processInfo.operatingSystemVersionString,
                                        machine: Diagnostics.machineIdentifier(),
                                        modelStatus: OnDeviceModel.status.text,
                                        modelContextSize: OnDeviceModel.contextSize),
                      instructions: LabControlDefaults.instructions,
                      triggers: triggers,
                      automatic: automatic.sorted(),
                      entries: entries)
    }
}
