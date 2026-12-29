import Foundation

/// The words that say where work happens. A line here must be true whichever model writes the debrief and
/// whatever else uses the network: where the app cannot tell, it says less.
enum WorkPlaceText {
    /// Who receives the text, in the order it travels: the names the consent sheet uses.
    static var receivers: String {
        "\(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName)"
    }

    /// The same, in the app's language, for a line that is.
    private static var shownReceivers: String {
        String(localized: "\(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName)")
    }

    static var transcriptSent: String { String(localized: "The transcript text, not the recording, is sent to \(shownReceivers).") }

    /// Not "nothing is leaving this device": a server vault or a download can be using the network unseen.
    static let networkIdle = "No note send or online debrief in progress"

    static var explanation: String {
        "Green while in use. On this device: Apple's speech and language models, or the local model, running here. "
            + "Network: a note you send, encrypted; the online debrief, if you switched it on, which sends the transcript text, "
            + "not the recording, to \(receivers); and a vault being pushed, pulled or opened. Other network use, such as "
            + "saving to a vault kept only on a server or downloading a model, is not all shown here."
    }

    /// What happens to a recording once it stops, for the screens with no notes yet.
    static func afterStop(_ reach: DebriefReach) -> String {
        if reach == .online { return String(localized: "Saved as you speak, then transcribed on this device. The transcript text is sent to write the debrief online.") }
        return reach.canDebrief
            ? String(localized: "Saved as you speak, then transcribed and debriefed on this device.")
            : String(localized: "Saved as you speak, then transcribed on this device.")
    }

    /// The "This device" line, or nil when no model or recording is running here. `working` is what the
    /// pipeline says it is doing, `tier` who writes the debrief once that is chosen.
    static func onDevice(recording: Bool, working: String?, tier: DebriefTier?) -> String? {
        if recording { return "Listening and writing the words as you speak" }
        guard let working, !working.hasPrefix("Downloading") else { return nil }
        let doing = working.lowercased()
        switch tier {
        case .online?: return nil
        case .apple?: return working == "Writing the debrief" ? "Apple's model is writing the debrief" : "Apple's model: \(doing)"
        case .local?: return working == "Writing the debrief" ? "The local model is writing the debrief" : "The local model: \(doing)"
        default: return working == "Transcribing" ? "Apple's speech model: \(doing)" : working
        }
    }

    /// The "Network" line, or nil when none of the uses the app can see is running. `vault` is what the
    /// vault book is busy with; making a vault needs no network.
    static func network(sendingTo: String?, part: (Int, Int)?, working: String?, tier: DebriefTier?, vault: String?) -> String? {
        var lines: [String] = []
        if let sendingTo {
            let which = part.map { ", part \($0.0) of \($0.1)" } ?? ""
            lines.append("Sending to \(sendingTo)\(which), encrypted")
        }
        if tier == .online, working != nil { lines.append("Writing the debrief online. The transcript text, not the recording, is sent to \(receivers).") }
        if let working, working.hasPrefix("Downloading") { lines.append(working) }
        if let vault, vault != "Creating the vault" { lines.append(vault) }
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }
}
