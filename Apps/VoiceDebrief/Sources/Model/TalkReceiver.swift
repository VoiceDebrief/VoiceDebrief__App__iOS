import Foundation

/// Every word of the Talk button that depends on who receives the note; nil is "Just me". Every Talk note starts
/// as "Just me": who the last one went to is not remembered, so a private note cannot follow it there.
enum TalkWords {
    static let justMeChoice = "Just me (kept, not sent to a person)"

    static func name(_ to: String?) -> String { to ?? "Just me" }
    static func title(_ to: String?) -> String { to.map { "Talking to \($0)" } ?? "Recording, just for you" }
    /// The button before a tap, for VoiceOver.
    static let start = "Record a note just for you"
    /// The button while recording, for VoiceOver.
    static func finish(_ to: String?) -> String { to.map { "Send to \($0)" } ?? "Keep this note, not sent to a person" }
    /// The button on the card.
    static func finishButton(_ to: String?) -> String { to.map { "Send to \($0)" } ?? "Keep" }
    static func picture(_ to: String?) -> String { to.map { "Goes with the note to \($0)" } ?? "Kept with this note" }
    static func spokenHint(_ to: String?) -> String {
        to == nil ? "Or say \"stop recording\"." : "Or say \"send this now\"."
    }
}
