import Foundation

enum OnlineDebriefError: LocalizedError, Equatable {
    case notConsented
    case offline
    /// The monthly allowance for this device is used (the limit, from the service).
    case allowanceUsed(Int?)
    case busy
    case switchedOff
    case tooLong
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notConsented: return "The online debrief is switched off."
        case .offline: return "No connection. The transcript is kept; run the note again when you are online."
        case .allowanceUsed(let limit):
            return "This device has used its \(limit.map(String.init) ?? "monthly") online debriefs for this month. The transcript is kept."
        case .busy: return "The online debrief is busy today. Run the note again tomorrow."
        case .switchedOff: return "The online debrief is switched off for now."
        case .tooLong: return "This note is too long for the online debrief."
        case .failed(let why): return "The online debrief did not work: \(why)"
        }
    }
}

struct OnlineReply: Equatable, Sendable {
    var text: String
    var model: String
    var provider: String?
    var used: Int?
    var of: Int?
}

/// How the request reaches the service. A protocol so a test can watch whether anything is sent.
protocol OnlineTransport: Sendable {
    func post(_ body: Data) async throws -> (status: Int, data: Data)
}

struct URLSessionTransport: OnlineTransport {
    func post(_ body: Data) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: OnlineDebriefFacts.endpoint, timeoutInterval: OnlineDebriefFacts.timeoutSeconds)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// The online debrief: the prompt (which holds the transcript text and nothing else) goes to the service,
/// the debrief comes back. Nothing is sent unless the person's yes is current.
enum OnlineDebrief {
    static func respond(to prompt: String, transport: OnlineTransport = URLSessionTransport(),
                        defaults: UserDefaults = .standard) async throws -> OnlineReply {
        guard OnlineDebriefConsent.isCurrent(defaults) else { throw OnlineDebriefError.notConsented }
        let id = OnlineDebriefConsent.installId(defaults)
        let sendable = try await fitted(prompt, installId: id, transport: transport, defaults: defaults)
        return try await send(sendable, installId: id, transport: transport)
    }

    /// The request body, as it is sent and as it is measured.
    static func body(_ prompt: String, installId: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["installId": installId, "prompt": prompt])
    }

    /// Whether the service would take this prompt.
    static func fits(_ prompt: String, installId: String) -> Bool {
        guard prompt.utf16.count <= OnlineDebriefFacts.maxPromptChars,
              let size = try? body(prompt, installId: installId).count else { return false }
        return size <= OnlineDebriefFacts.maxBodyBytes
    }

    /// Where a `DebriefPrompt`'s instructions end and its text begins.
    private static let textMarkers = ["(each line starts with its time):\n", "\nNotes:\n"]

    static let shortenInstructions = """
        Below is one piece of my own voice note, or of notes on it. Rewrite it much shorter, as bullets, each starting with a hyphen. Keep names, numbers, facts and decisions, and keep the word that starts a decision. Each task is a bullet starting with the word ACTION, then who does it in square brackets. Use only what is there. Write in the language of the text.

        Text:

        """

    /// The prompt as it can be sent. One that fits is unchanged. A longer one (a note in a script that takes
    /// more bytes a character, or the notes on very many parts) keeps its instructions, and its text is sent
    /// in pieces first to be made shorter: each of those is a request of its own, within the same limits.
    private static func fitted(_ prompt: String, installId: String, transport: OnlineTransport,
                               defaults: UserDefaults) async throws -> String {
        if fits(prompt, installId: installId) { return prompt }
        guard let marker = textMarkers.compactMap({ prompt.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound })
        else { throw OnlineDebriefError.tooLong }
        let head = String(prompt[..<marker.upperBound])
        var text = String(prompt[marker.upperBound...])
        for _ in 0..<3 {
            var shorter: [String] = []
            for piece in try pieces(of: text, after: shortenInstructions, installId: installId) {
                try Task.checkCancellation()
                // Switched off while the note was being read: nothing more goes.
                guard OnlineDebriefConsent.isCurrent(defaults) else { throw OnlineDebriefError.notConsented }
                shorter.append(try await send(shortenInstructions + piece, installId: installId, transport: transport).text)
            }
            let joined = shorter.joined(separator: "\n")
            guard joined.utf8.count < text.utf8.count else { break }
            text = joined
            if fits(head + text, installId: installId) { return head + text }
        }
        throw OnlineDebriefError.tooLong
    }

    /// The text cut at line ends into pieces that each fit behind `instructions`; a line too long for that
    /// on its own is cut inside.
    static func pieces(of text: String, after instructions: String, installId: String) throws -> [String] {
        // What a string adds to the body, escapes included: its own JSON, less the quotes and brackets.
        func bytes(_ string: String) throws -> Int {
            try JSONSerialization.data(withJSONObject: [string]).count - 4
        }
        let roomChars = OnlineDebriefFacts.maxPromptChars - instructions.utf16.count
        let taken = try body(instructions, installId: installId).count
        let roomBytes = OnlineDebriefFacts.maxBodyBytes - taken
        let newline = try bytes("\n")
        var out: [String] = []
        var current: [Substring] = []
        var chars = 0, size = 0
        var rest = Array(text.split(separator: "\n").reversed())
        while let line = rest.popLast() {
            let lineChars = line.utf16.count + 1
            let lineSize = try bytes(String(line)) + newline
            if lineChars > roomChars || lineSize > roomBytes {
                guard line.count > 1 else { throw OnlineDebriefError.tooLong }
                let middle = line.index(line.startIndex, offsetBy: line.count / 2)
                rest.append(line[middle...])
                rest.append(line[..<middle])
                continue
            }
            if !current.isEmpty, chars + lineChars > roomChars || size + lineSize > roomBytes {
                out.append(current.joined(separator: "\n"))
                current = []
                chars = 0
                size = 0
            }
            current.append(line)
            chars += lineChars
            size += lineSize
        }
        if !current.isEmpty { out.append(current.joined(separator: "\n")) }
        return out
    }

    private static func send(_ prompt: String, installId: String, transport: OnlineTransport) async throws -> OnlineReply {
        let payload = try body(prompt, installId: installId)
        let result: (status: Int, data: Data)
        do {
            result = try await transport.post(payload)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .timedOut,
                                             .cannotConnectToHost, .cannotFindHost].contains(error.code) {
            throw OnlineDebriefError.offline
        } catch {
            throw OnlineDebriefError.failed(error.localizedDescription)
        }
        return try decode(status: result.status, data: result.data)
    }

    /// The service's answer in words: 200 with the text, or an error with a short reason.
    static func decode(status: Int, data: Data) throws -> OnlineReply {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let reason = json?["reason"] as? String ?? ""
            switch (status, reason) {
            case (429, "allowance"): throw OnlineDebriefError.allowanceUsed(json?["limit"] as? Int)
            case (429, _): throw OnlineDebriefError.busy
            case (403, _), (503, _): throw OnlineDebriefError.switchedOff
            case (413, _): throw OnlineDebriefError.tooLong
            default: throw OnlineDebriefError.failed("the service said \(status)")
            }
        }
        guard let text = json?["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OnlineDebriefError.failed("an empty answer")
        }
        return OnlineReply(text: text, model: json?["model"] as? String ?? OnlineDebriefFacts.modelName,
                           provider: json?["provider"] as? String, used: json?["used"] as? Int, of: json?["of"] as? Int)
    }
}
