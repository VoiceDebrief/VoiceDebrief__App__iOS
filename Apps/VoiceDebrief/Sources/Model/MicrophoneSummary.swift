import Foundation

/// What a note's card says about the microphone. The run keeps the measurements ("recorder loudest -30 dB;
/// live engine peak 0.1051; input ...") for Diagnostics and a note's full details; a card shows nothing when
/// the sound was fine, and one plain sentence when it was not (the design review, 9 December 2026).
enum MicrophoneSummary {
    /// Below this the recorder heard almost nothing a person said.
    static let quietDecibels = -50.0
    /// At or below this the file holds silence (the recorder wrote zeros).
    static let silentDecibels = -100.0

    static func line(_ check: String?) -> String? {
        guard let check, !check.isEmpty else { return nil }
        let lower = check.lowercased()
        if lower.contains("rescue") && (lower.contains("failed") || lower.contains("could not")) {
            return "Some sound could not be recovered. What there is was kept."
        }
        if lower.contains("live audio found after an interruption") {
            return "Some live audio is kept beside the recording."
        }
        if lower.contains("rescued") { return "Recovered from the live audio after a problem with the recorder." }
        guard let loudest = loudestDecibels(in: check) else { return nil }
        if loudest <= silentDecibels { return "No sound was recorded: check the microphone isn't covered or in use by another app." }
        if loudest < quietDecibels { return "Very quiet: check the microphone isn't covered." }
        return nil
    }

    /// The number after "recorder loudest", in dB.
    static func loudestDecibels(in check: String) -> Double? {
        guard let range = check.range(of: "recorder loudest ") else { return nil }
        let rest = check[range.upperBound...]
        if rest.hasPrefix("-inf") { return -.infinity }   // a file of zeros, written as "%.0f" of -infinity
        let number = rest.prefix { $0 == "-" || $0 == "." || $0.isNumber }
        return Double(number)
    }
}
