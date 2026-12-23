import Foundation

/// Splits a transcript into pieces the on-device model can read in one go. The model's context is
/// small (4,096 tokens on iOS 26, 8,192 on newer devices under iOS 27), so a long voice note has to
/// be read in sections and the sections merged.
enum Chunker {
    /// Tokens kept back for the instructions and for the model's answer.
    static let reservedTokens = 1300
    /// A cautious figure: English runs nearer four characters a token, Portuguese nearer three.
    static let charactersPerToken = 3

    /// How many characters of transcript fit in one request for a model of this context size.
    static func characterBudget(contextSize: Int) -> Int {
        max(1500, (contextSize - reservedTokens) * charactersPerToken)
    }

    /// Consecutive lines grouped so that each group's timed text fits the budget. A single line
    /// longer than the budget gets a group of its own rather than being cut. `byteBudget` bounds a group's
    /// size in UTF-8 as well, for a model reached by a request with a limit in bytes: Japanese and Chinese
    /// take three bytes a character. With one, characters are counted as such a service counts them (UTF-16).
    static func chunks(_ lines: [TranscriptLine], budget: Int, byteBudget: Int = .max) -> [[TranscriptLine]] {
        var out: [[TranscriptLine]] = []
        var current: [TranscriptLine] = []
        var size = 0
        var bytes = 0
        for line in lines {
            let characters = byteBudget == .max ? line.text.count : line.text.utf16.count
            let cost = characters + 9      // "[mm:ss] " and the newline
            let weight = line.text.utf8.count + 12      // "[h:mm:ss] " and the newline as JSON writes it
            if !current.isEmpty && (size + cost > budget || weight > byteBudget - bytes) {
                out.append(current)
                current = []
                size = 0
                bytes = 0
            }
            current.append(line)
            size += cost
            bytes += weight
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
