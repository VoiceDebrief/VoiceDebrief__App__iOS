import Foundation

/// What the app leaves in the App Group for the share sheet, which cannot read the app's settings. Nothing
/// in it is secret: how debriefs are written here, the languages this device hears, and the names the person
/// gave to voice notes. The app is the only writer.
struct ShareAppRecord: Codable, Equatable, Sendable {
    static let format = "voicedebrief.ai/share-app/v1"

    enum Debriefs: String, Codable, Sendable { case onDevice, online, cannot }

    var format: String = ShareAppRecord.format
    /// Nil until the app has written it.
    var debriefs: Debriefs? = nil
    /// Who receives the text when debriefs are written online, in the app's own words.
    var receivers: String? = nil
    /// The language chosen on Record.
    var localeId: String? = nil
    /// The languages the speech model on this device can hear.
    var languages: [String] = []
    /// The languages of the last voice notes from other apps, newest first.
    var recentLanguages: [String] = []
    /// The last names given to voice notes, newest first.
    var senders: [ShareSender] = []

    static let mostSenders = 8
    static let mostRecentLanguages = 4

    func sender(named name: String) -> ShareSender? {
        senders.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    mutating func remember(sender name: String?, localeId: String?) {
        guard let name = ShareAppRecord.tidy(name) else { return }
        let before = sender(named: name)
        forget(sender: name)
        senders.insert(ShareSender(name: name, localeId: localeId ?? before?.localeId), at: 0)
        if senders.count > Self.mostSenders { senders.removeLast(senders.count - Self.mostSenders) }
    }

    mutating func forget(sender name: String) {
        senders.removeAll { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    mutating func remember(language id: String) {
        guard !id.isEmpty else { return }
        recentLanguages.removeAll { $0 == id }
        recentLanguages.insert(id, at: 0)
        if recentLanguages.count > Self.mostRecentLanguages { recentLanguages.removeLast(recentLanguages.count - Self.mostRecentLanguages) }
    }

    /// A name on one line, not too long; nil when there is none.
    static func tidy(_ name: String?) -> String? {
        let line = (name ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(60))
    }
}

struct ShareSender: Codable, Equatable, Sendable {
    var name: String
    /// The language their last voice note was heard in.
    var localeId: String?
}

/// The record's file, in the App Group container.
struct ShareShelf: Sendable {
    let root: URL

    private var file: URL { root.appending(path: "share-app.json") }

    /// Nil when this build is not entitled to the App Group.
    static func shared() -> ShareShelf? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ShareInbox.appGroup).map { ShareShelf(root: $0) }
    }

    /// Nil when the app has never written one, or it cannot be read.
    func read() -> ShareAppRecord? {
        guard let data = try? Data(contentsOf: file),
              let record = try? JSONDecoder().decode(ShareAppRecord.self, from: data),
              record.format == ShareAppRecord.format else { return nil }
        return record
    }

    func change(_ edit: (inout ShareAppRecord) -> Void) {
        var record = read() ?? ShareAppRecord()
        edit(&record)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(record).write(to: file, options: .atomic)
    }
}

/// What the share sheet said about where the debrief is written, kept with the parcel. A voice note goes
/// online by itself only if the sheet said it would, or could.
enum ShareTold: String, Sendable {
    case onDevice, online, cannot, unknown

    init(_ debriefs: ShareAppRecord.Debriefs?) {
        switch debriefs {
        case .onDevice?: self = .onDevice
        case .online?: self = .online
        case .cannot?: self = .cannot
        case nil: self = .unknown
        }
    }

    var mayGoOnline: Bool { self == .online || self == .unknown }

    /// The words under the button, true for what the app last wrote down. The person's own voice is treated as
    /// a note recorded in the app, so nothing is promised about it that is not promised of those.
    func words(receivers: String?, mine: Bool = false) -> String {
        if mine { return ownWords(receivers: receivers) }
        switch self {
        case .onDevice:
            return "The transcript and the debrief are made on this device, the next time VoiceDebrief is open. This voice note is not sent online by itself to be debriefed."
        case .online:
            let to = receivers ?? "the VoiceDebrief debrief service and a model run by another company"
            return "These are somebody else's words. The transcript is made on this device, the next time VoiceDebrief is open. Then its text, not the recording, goes online to be debriefed, to \(to)."
        case .cannot:
            return "The transcript is made on this device, the next time VoiceDebrief is open. When VoiceDebrief was last open it could not write debriefs here, so this voice note is not sent online by itself."
        case .unknown:
            return "The transcript is made on this device, the next time VoiceDebrief is open. The debrief follows VoiceDebrief's settings: if online debriefs are switched on, the transcript text, which is somebody else's words, goes online to be debriefed."
        }
    }

    private func ownWords(receivers: String?) -> String {
        let start = "The transcript is made on this device, the next time VoiceDebrief is open. "
        let same = " It is treated like a note you record in VoiceDebrief."
        switch self {
        case .onDevice:
            return start + "As VoiceDebrief was last set, the debrief is written on this device." + same
        case .online:
            let to = receivers ?? "the VoiceDebrief debrief service and a model run by another company"
            return start + "Then its text, not the recording, goes online to be debriefed, to \(to)." + same
        case .cannot:
            return start + "When VoiceDebrief was last open it could not write debriefs here." + same
        case .unknown:
            return start + "The debrief follows VoiceDebrief's settings: if online debriefs are switched on, the transcript text goes online to be debriefed." + same
        }
    }
}
