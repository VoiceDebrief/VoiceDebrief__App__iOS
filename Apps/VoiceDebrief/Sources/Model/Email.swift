import Foundation

/// The decisions behind "Email" on a note, with no screen: what can go, what the message says, whether a
/// typed address looks right and what the app may say afterwards.
///
/// An email is not a send. It is never written into `Note.sends`, `pendingSend` or `heldFor`, so it neither
/// makes a note "for a person" (`Note.isForAPerson`, which the online debrief refuses) nor stops it being so.

/// Who an email is for. Nothing else of a picked contact is kept.
struct EmailPerson: Equatable, Sendable {
    var name: String
    var address: String
}

enum EmailRules {
    /// A note is offered for email when it has a debrief or an infographic.
    static func hasSomething(_ note: Note) -> Bool {
        debrief(of: note) != nil || note.infographic?.layout != nil
    }

    /// The debrief as it leaves the app, if there is one.
    static func debrief(of note: Note) -> String? {
        guard let text = note.run.leaving.debrief?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// Why no draft can be opened now; nil when one can. A note still being written up would go out half made,
    /// and Mail's keyboard can take the microphone from a recording.
    static func waitReason(_ note: Note, recordingRunning: Bool, writing: Bool) -> String? {
        if recordingRunning { return "A recording is running. Finish it, then open the draft." }
        if writing || note.processing { return "This note is still being written up. Open the draft when that is done." }
        return nil
    }

    static let neutralSubject = "Voice debrief"

    /// The subject offered. A title the person typed is theirs and stands. Otherwise the title is made from
    /// the debrief or the first words of the transcript, and it is used only if that text is switched on.
    static func suggestedSubject(_ note: Note, choice: EmailChoice, words: WordRules = .none) -> String {
        if let own = NoteTitle.tidied(note.customTitle) { return own }
        var going = note
        if !choice.debrief { going.run.debrief = nil }
        if !choice.transcript { going.run.transcript = nil }
        // A title made from neither is a line about the note's state, not a subject.
        var bare = note
        bare.run.debrief = nil
        bare.run.transcript = nil
        return going.title == bare.title ? neutralSubject : oneLine(going.title(using: words))
    }

    /// What goes: what was typed in the sheet, else the suggestion.
    static func subject(typed: String?, note: Note, choice: EmailChoice, words: WordRules = .none) -> String {
        let line = oneLine(typed ?? suggestedSubject(note, choice: choice, words: words))
        return line.isEmpty ? neutralSubject : line
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

/// The way an email leaves: Apple Mail's draft, or the share sheet and whichever app is chosen there.
enum EmailRoute: Equatable, Sendable {
    case mail, share

    /// The main button.
    static func main(mailReady: Bool) -> EmailRoute { mailReady ? .mail : .share }

    /// The quieter "Use another app", where the main button is Mail's.
    static func other(mailReady: Bool) -> EmailRoute? { mailReady ? .share : nil }

    /// Only Mail's draft is filled in with an address: in another app the person is chosen there.
    func canOpen(nothingChosen: Bool, hasPerson: Bool, waiting: Bool) -> Bool {
        !nothingChosen && !waiting && (self == .share || hasPerson)
    }
}

/// What a call of the share sheet's completion means.
enum EmailShareEnd {
    /// Nil when the person only backed out of the app they had chosen: the share sheet is still open, its
    /// files are still needed and there is nothing to report yet.
    static func outcome(completed: Bool, choseAnApp: Bool, failed: Bool) -> EmailOutcome? {
        if failed { return .shareFailed }
        if completed { return .shared }
        return choseAnApp ? nil : .shareClosed
    }
}

/// The names of the temporary folders a share uses. Each carries the time it was made, so that one left
/// behind can be told by its name (the files' dates are not read).
enum EmailLeftovers {
    static let prefix = "vd-email-"
    static let keptFor: TimeInterval = 3600

    static func folderName(made: Date, id: UUID = UUID()) -> String {
        "\(prefix)\(Int(made.timeIntervalSince1970))-\(id.uuidString)"
    }

    static func isLeftOver(_ name: String, now: Date, inUse: Set<String>) -> Bool {
        guard name.hasPrefix(prefix), !inUse.contains(name),
              let made = name.dropFirst(prefix.count).split(separator: "-").first.flatMap({ Int($0) }) else { return false }
        return now.timeIntervalSince1970 - Double(made) > keptFor
    }
}

/// What the person has switched on for one email. It starts the same every time the sheet opens: nothing of
/// it is stored, so the recording and the transcript never go because they went before.
struct EmailChoice: Equatable, Sendable {
    var debrief = true
    var infographic = true
    var recording = false
    var transcript = false

    /// Only what exists can go.
    func limited(to available: EmailAvailable) -> EmailChoice {
        EmailChoice(debrief: debrief && available.debrief, infographic: infographic && available.infographic,
                    recording: recording && available.recording, transcript: transcript && available.transcript)
    }

    var isEmpty: Bool { !debrief && !infographic && !recording && !transcript }

    /// The recording and the transcript were switched on for the person chosen then: they go off when that
    /// person is left for another, or for none.
    mutating func personChanged(from old: EmailPerson?, to new: EmailPerson?) {
        guard old != nil, old != new else { return }
        recording = false
        transcript = false
    }
}

struct EmailAvailable: Equatable, Sendable {
    var debrief: Bool
    var infographic: Bool
    var recording: Bool
    var transcript: Bool

    static func of(_ note: Note, hasRecording: Bool) -> EmailAvailable {
        EmailAvailable(debrief: EmailRules.debrief(of: note) != nil, infographic: note.infographic?.layout != nil,
                       recording: hasRecording, transcript: note.run.transcript?.isEmpty == false)
    }
}

/// The words of the email. Only what the person switched on, and one line saying what made it.
enum EmailText {
    static let madeWith = "Made with VoiceDebrief"

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func html(debrief: String?, transcript: String?) -> String {
        var body: [String] = []
        var inList = false
        func closeList() {
            if inList { body.append("</ul>") }
            inList = false
        }
        for block in DebriefMarkdown.blocks(debrief ?? "") {
            switch block {
            case .heading(let text):
                closeList()
                body.append("<h3>\(escape(DebriefMarkdown.clean(text)))</h3>")
            case .bullet(let text):
                if !inList { body.append("<ul>") }
                inList = true
                body.append("<li>\(escape(text))</li>")
            case .paragraph(let text):
                closeList()
                body.append("<p>\(escape(text))</p>")
            }
        }
        closeList()
        if let transcript, !transcript.isEmpty {
            body.append("<h3>Transcript</h3>")
            for paragraph in transcript.components(separatedBy: "\n\n") where !paragraph.isEmpty {
                body.append("<p>\(escape(paragraph).replacingOccurrences(of: "\n", with: "<br>"))</p>")
            }
        }
        body.append("<p style=\"color:#777777;font-size:12px\">\(madeWith)</p>")
        return "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"></head>"
            + "<body style=\"font-family:-apple-system,sans-serif\">\n" + body.joined(separator: "\n") + "\n</body></html>"
    }

    /// An email written as one: its own paragraphs, and nothing added.
    static func letter(_ text: String) -> String {
        let paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
            .map { "<p>\(escape($0).replacingOccurrences(of: "\n", with: "<br>"))</p>" }
        return "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"></head>"
            + "<body style=\"font-family:-apple-system,sans-serif\">\n" + paragraphs.joined(separator: "\n") + "\n</body></html>"
    }

    /// For the share sheet, which has no subject line of ours: the title comes first.
    static func plain(title: String, debrief: String?, transcript: String?) -> String {
        var parts = [title]
        let lines = DebriefMarkdown.blocks(debrief ?? "").map { block -> String in
            switch block {
            case .heading(let text): "\n" + DebriefMarkdown.clean(text)
            case .bullet(let text): "- " + text
            case .paragraph(let text): text
            }
        }
        if !lines.isEmpty { parts.append(lines.joined(separator: "\n").trimmingCharacters(in: .newlines)) }
        if let transcript, !transcript.isEmpty { parts.append("Transcript\n" + transcript) }
        parts.append(madeWith)
        return parts.joined(separator: "\n\n")
    }
}

/// What is attached, under which name and type.
enum EmailAttachment {
    static let infographicName = "Infographic.pdf"
    static let originalInfographicName = "Infographic (original).pdf"
    static let infographicType = "application/pdf"

    static func recordingName(for url: URL) -> String {
        let ending = url.pathExtension.lowercased()
        return ending.isEmpty ? "Voice note" : "Voice note.\(ending)"
    }

    /// Nil for an ending this app does not know: the system is asked then.
    static func knownType(ending: String) -> String? {
        switch ending.lowercased() {
        case "m4a", "mp4": "audio/mp4"
        case "wav": "audio/wav"
        case "mp3": "audio/mpeg"
        case "aac": "audio/aac"
        case "caf": "audio/x-caf"
        case "ogg", "opus": "audio/ogg"
        case "aif", "aiff": "audio/aiff"
        default: nil
        }
    }
}

/// How big the attachments are, and what to say about it. Nothing here promises that mail will take them.
enum EmailSize: Equatable, Sendable {
    case fine
    /// There is a report of attachments over about 3 MB staying in the Outbox on iPadOS 26.0.1.
    case large
    /// Attachments grow by about a third in an email, and many services refuse above about 20 to 25 MB.
    case tooLargeForMany

    static func of(bytes: Int) -> EmailSize {
        if bytes > 15_000_000 { return .tooLargeForMany }
        return bytes > 3_000_000 ? .large : .fine
    }

    var warning: String? {
        switch self {
        case .fine: nil
        case .large: "The attachments are large for email. The message may wait in the Outbox or be refused."
        case .tooLargeForMany: "The attachments are very large. Many mail services refuse messages above about 20 to 25 MB, so this one is likely not to go."
        }
    }
}

/// What the app may say once the draft or the share sheet has closed. Mail's "sent" means handed to its
/// outbox; for the share sheet the app does not know.
enum EmailOutcome: Equatable, Sendable {
    case sent, saved, cancelled, failed, shared, shareClosed, shareFailed

    var words: String {
        switch self {
        case .sent: "Handed to Mail, which sends it from its Outbox. This app does not know when or whether it arrives."
        case .saved: "Saved as a draft in Mail. It has not been sent."
        case .cancelled: "Cancelled. Nothing was handed to Mail."
        case .failed: "Mail reported a failure. The message was not handed over."
        case .shared: "Handed to what you chose in the share sheet. This app does not know whether it was sent."
        case .shareClosed: "The share sheet was closed. This app does not know of anything being sent."
        case .shareFailed: "The share sheet reported a failure. This app does not know of anything being sent."
        }
    }

    /// Something left this sheet, so the next email starts without the recording and the transcript.
    var handedOn: Bool { self == .sent || self == .saved || self == .shared }
}

/// A simple check that a typed address can be one. It does not say that anybody reads it.
enum EmailAddressCheck {
    static func tidied(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func isSound(_ text: String) -> Bool {
        let address = tidied(text)
        guard address.count <= 254,
              !address.contains(where: { $0.isWhitespace || $0.isNewline || "<>()[],;:\"\\".contains($0) })
        else { return false }
        let halves = address.split(separator: "@", omittingEmptySubsequences: false)
        guard halves.count == 2 else { return false }
        let local = halves[0]
        guard !local.isEmpty, local.count <= 64,
              !local.split(separator: ".", omittingEmptySubsequences: false).contains(where: \.isEmpty) else { return false }
        let labels = halves[1].split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let last = labels.last, last.count >= 2 else { return false }
        return labels.allSatisfy { !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") }
    }
}
