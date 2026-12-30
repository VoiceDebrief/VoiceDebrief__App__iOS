import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether this device can write a debrief, and what a person should be told when it cannot.
/// The transcript comes from Apple's speech model and the debrief from Apple Intelligence, so a
/// device without Apple Intelligence (an iPad with an A16, an older iPhone) still gets every
/// recording and its transcript, and no debrief. The screens say so before the first recording,
/// on the note, and on its row, instead of leaving "Transcript only" to explain itself.
enum DebriefReach: Equatable, Sendable {
    case ready
    /// The device cannot run Apple Intelligence at all.
    case notOnThisDevice
    /// The device can, and it is switched off in Settings.
    case switchedOff
    /// The model is still downloading.
    case downloading
    /// Anything else: the build has no SDK, or a reason the SDK does not name.
    case unavailable
    /// Apple's model cannot write it, and the local model (issue 054) is downloaded and will.
    case localModel
    /// Apple's model cannot write it, and the person switched on the online debrief (transcript text only).
    case online

    /// This device, now.
    static var current: DebriefReach {
        let apple = appleReach
        if apple != .ready, OnlineDebriefConsent.isCurrent() { return .online }
        if apple != .ready, LocalModelHub.isDownloadedOnDisk { return .localModel }
        return apple
    }

    /// What Apple's model alone says. `current` adds the local model, as `LocalModelHub.debriefChoice()` does.
    static var appleReach: DebriefReach {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available: return .ready
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .notOnThisDevice
            case .appleIntelligenceNotEnabled: return .switchedOff
            case .modelNotReady: return .downloading
            @unknown default: return .unavailable
            }
        }
        #else
        return .unavailable
        #endif
    }

    /// The reason a past note's debrief step recorded, read back from its words
    /// (`OnDeviceModel.status.text`, written when the note was run). Nil when the step was skipped
    /// for another reason (too short, sent to someone) or the words are not ones the model writes.
    static func recorded(_ stepNote: String) -> DebriefReach? {
        let note = stepNote.lowercased()
        if note.contains("does not support apple intelligence") { return .notOnThisDevice }
        if note.contains("switched off") { return .switchedOff }
        if note.contains("still downloading") { return .downloading }
        if note.contains("not available right now") || note.contains("no foundation models sdk") { return .unavailable }
        return nil
    }

    /// The welcome's one line on what comes after talking. It uses the app's own word, debrief, once.
    func welcomeLine(device: String) -> String {
        switch self {
        case .ready, .localModel:
            return String(localized: "You get a debrief, a short summary, written on this \(device).")
        case .online:
            return String(localized: "You get a debrief, a short summary, written online from the text, not the recording.")
        case .notOnThisDevice:
            return String(localized: "Your words are typed out on this \(device). For a debrief, a short summary, the note has a button that writes it online.")
        case .switchedOff:
            return String(localized: "You get your words. For a debrief, a short summary, switch on Apple Intelligence in Settings.")
        case .downloading:
            return String(localized: "You get your words. Debriefs, short summaries, start once Apple's model has downloaded.")
        case .unavailable:
            return String(localized: "You get your words. A debrief, a short summary, cannot be written right now.")
        }
    }

    /// A note's row says only "Transcript": why there is no debrief is said once, on the note itself and on
    /// the record screen's card, not again on every row (the design review, 9 December 2026).
    var rowLine: String { String(localized: "Transcript") }

    /// A card's heading, for the record screen. `device` is "iPad", "iPhone" or "device".
    func headline(device: String) -> String {
        switch self {
        case .ready: return ""
        case .notOnThisDevice: return String(localized: "No Apple Intelligence on this \(device)")
        case .switchedOff: return String(localized: "Apple Intelligence is switched off")
        case .downloading: return String(localized: "Apple's model is still downloading")
        case .unavailable: return String(localized: "Debriefs are not available right now")
        case .localModel, .online: return ""
        }
    }

    /// What it means and what still works, in two sentences.
    func message(device: String) -> String {
        switch self {
        case .ready:
            return ""
        case .notOnThisDevice:
            return String(localized: "Every recording is still kept and transcribed here. A debrief needs Apple Intelligence, which this \(device) does not have.")
        case .switchedOff:
            return String(localized: "Notes are recorded and transcribed, with no debrief. To get debriefs, switch on Apple Intelligence in Settings, then run a note again.")
        case .downloading:
            return String(localized: "Notes are recorded and transcribed now. Debriefs start once the download finishes; run a note again to add one.")
        case .unavailable:
            return String(localized: "Notes are recorded and transcribed, with no debrief. Run a note again later to add one.")
        case .localModel, .online:
            return ""
        }
    }

    /// For a note that has no debrief because of this: why, and the next step if there is one.
    func noteMessage(device: String) -> String {
        switch self {
        case .ready:
            return "Apple Intelligence is available now: run this note again to add a debrief."
        case .notOnThisDevice:
            return "No debrief: it needs Apple Intelligence, which this \(device) does not have."
        case .switchedOff:
            return "Apple Intelligence was switched off when this note was made. Switch it on in Settings, then run the note again to add a debrief."
        case .downloading:
            return "Apple's model was still downloading when this note was made. Run the note again to add a debrief."
        case .unavailable:
            return "Apple's model was not available when this note was made. Run the note again later to add a debrief."
        case .localModel:
            return "The local model is on this \(device) now: run this note again to add a debrief."
        case .online:
            return "The online debrief is on: run this note again to write one. Only the transcript text is sent."
        }
    }

    /// Record says why there is no debrief only where Apple Intelligence may yet write one. A device that
    /// cannot have it is told on the welcome and on each note, which also asks about the online debrief.
    var saidOnRecord: Bool { self == .switchedOff || self == .downloading || self == .unavailable }

    /// True when running a note again could add a debrief on this device.
    var canDebrief: Bool { self == .ready || self == .localModel || self == .online }
}
