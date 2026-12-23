/// What a send of a note carries, in words, from what the note really holds.
enum SendContents {
    static func describe(_ note: Note, picture: Bool, line: Bool) -> String {
        var parts = ["audio"]
        if note.processing || note.run.transcript?.isEmpty == false { parts.append("transcript") }
        if note.run.debrief != nil { parts.append("debrief") }
        if note.clean != nil { parts.append("clean text") }
        if picture { parts.append("picture") }
        if line { parts.append("typed line") }
        return list(parts)
    }

    /// What was added by hand, for the end of a menu entry; empty when there is nothing.
    static func extras(picture: Bool, line: Bool) -> String {
        let parts = (picture ? ["picture"] : []) + (line ? ["typed line"] : [])
        return parts.isEmpty ? "" : ", with the \(list(parts))"
    }

    private static func list(_ parts: [String]) -> String {
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }
}
