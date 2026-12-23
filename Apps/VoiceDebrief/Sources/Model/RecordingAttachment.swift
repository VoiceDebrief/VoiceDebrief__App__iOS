import UIKit

/// A picture and a typed line added while a note is being recorded. They belong to that one recording:
/// `DebriefSession` holds them until it stops, then keeps them in the note's folder.
struct RecordingAttachment {
    var picture: UIImage? = nil
    var line: String = ""

    var trimmedLine: String { line.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { picture == nil && trimmedLine.isEmpty }
}
