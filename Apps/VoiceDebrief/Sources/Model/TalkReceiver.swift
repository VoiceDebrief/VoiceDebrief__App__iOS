import Foundation

/// Who the floating Talk button's next note goes to: any contact, Claude (developer) where it is shown, or
/// nobody ("Just me"). The choice is remembered. It is kept as a recipient's link, empty for "Just me".
enum TalkReceiver {
    static let key = "vd.talk.to"

    /// `stored` is nil when nothing was ever chosen: then it is Claude (developer) where offered, as the button
    /// always did. A contact that was removed, or a choice that is now hidden, is "Just me" (nil), never
    /// someone else.
    static func resolve(stored: String?, offered: [Recipient]) -> Recipient? {
        let link = stored ?? DeveloperLane.builtInLink
        return offered.first { $0.link == link }
    }
}

/// Every word of the Talk button that depends on who receives the note; nil is "Just me".
enum TalkWords {
    static let justMeChoice = "Just me (kept, not sent to a person)"

    static func name(_ to: String?) -> String { to ?? "Just me" }
    static func title(_ to: String?) -> String { to.map { "Talking to \($0)" } ?? "Recording, just for you" }
    /// The button before a tap, for VoiceOver.
    static func start(_ to: String?) -> String { to.map { "Talk to \($0)" } ?? "Record a note just for you" }
    /// The button while recording, for VoiceOver.
    static func finish(_ to: String?) -> String { to.map { "Send to \($0)" } ?? "Keep this note, not sent to a person" }
    /// The button on the card.
    static func finishButton(_ to: String?) -> String { to.map { "Send to \($0)" } ?? "Keep" }
    static func picture(_ to: String?) -> String { to.map { "Goes with the note to \($0)" } ?? "Kept with this note" }
    static func spokenHint(_ to: String?) -> String {
        to == nil ? "Or say \"stop recording\"." : "Or say \"send this now\"."
    }
}
