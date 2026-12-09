import Foundation

/// Takes sign-in secrets out of text before it can reach the activity log, an error shown on screen, or a
/// report: GitHub tokens, AWS access key ids, bearer and AWS `Authorization` values, and token fields in JSON or
/// form bodies. What it cannot recognise it cannot remove, so callers still never pass a token on purpose; this
/// is the net under that rule.
enum Redact {
    static let mark = "[redacted]"

    /// Each pattern's whole match is replaced, except where a group 1 keeps a field's name.
    private static let patterns: [String] = [
        #"(?i)(authorization\s*[:=]\s*)[^\r\n]+"#,
        #"(?i)("?(?:access_token|refresh_token|id_token|device_code|client_secret|SessionToken|SecretAccessKey)"?\s*[:=]\s*"?)[^"&\s,}<]+"#,
        #"(?i)(<(?:SessionToken|SecretAccessKey)>)[^<]+"#,
        #"()\bgh[opusr]_[A-Za-z0-9_]{16,}"#,
        #"()\bgithub_pat_[A-Za-z0-9_]{20,}"#,
        #"()\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#,
        #"(?i)(\bbearer\s+)[A-Za-z0-9._~+/=-]{8,}"#,
    ]

    static func text(_ input: String) -> String {
        var out = input
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "$1\(mark)")
        }
        return out
    }
}
