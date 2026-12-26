import Foundation

/// The small part of markdown a debrief uses, as blocks a view can draw as real text.
enum DebriefBlock: Equatable, Sendable {
    case heading(String)
    case bullet(String)
    case paragraph(String)
}

enum DebriefMarkdown {
    static func blocks(_ markdown: String) -> [DebriefBlock] {
        var out: [DebriefBlock] = []
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let text = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { out.append(.heading(text)) }
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                out.append(.bullet(clean(String(line.dropFirst(2)))))
            } else {
                out.append(.paragraph(clean(line)))
            }
        }
        return out
    }

    /// Bold markers are dropped: the debrief is drawn as plain text.
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
    }

    /// Whether a heading opens the tasks, in English or Portuguese.
    static func isActionsHeading(_ heading: String) -> Bool {
        let h = heading.lowercased().trimmingCharacters(in: .whitespaces)
        return h == "actions" || h == "ações" || h == "acoes" || h == "tasks"
            || h == DebriefPrompt.askedHeading.lowercased()
    }

    /// The bullet that says there is nothing to do: it is not a task to tick.
    static func isNoActions(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return t == "none mentioned" || t == "none" || t == "nothing asked" || t == "nada pedido" || t == "nenhuma" || t.hasPrefix("nenhuma ação") || t.hasPrefix("nenhuma acao")
    }

    /// A key point that starts with the decision word, split so the word can be drawn in bold.
    static func splitDecision(_ text: String) -> (label: String, rest: String)? {
        for label in ["Decision:", "Decisão:", "Decisao:"] where text.hasPrefix(label) {
            let rest = text.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
            return (label, rest)
        }
        return nil
    }

    /// The tasks of a debrief, in order: the bullets under its Actions heading, without the "none" line.
    static func tasks(in markdown: String) -> [String] {
        var inActions = false
        var out: [String] = []
        for block in blocks(markdown) {
            switch block {
            case .heading(let text): inActions = isActionsHeading(text)
            case .bullet(let text) where inActions && !isNoActions(text): out.append(text)
            default: break
            }
        }
        return out
    }
}
