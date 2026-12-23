import Foundation

enum OnlineDebriefError: LocalizedError, Equatable {
    case notConsented
    case offline
    /// The request went, or may have, and no answer came: the service may have counted it.
    case noAnswer
    /// The monthly allowance for this device is used (the limit, from the service).
    case allowanceUsed(Int?)
    case busy
    case switchedOff
    case tooLong
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notConsented: return "The online debrief is switched off."
        case .offline: return "No connection. The transcript is kept."
        case .noAnswer: return "No answer came back from the online debrief. It may still have been counted. The transcript is kept."
        case .allowanceUsed(let limit):
            return "This device has used its \(limit.map(String.init) ?? "monthly") online debriefs for this month. The transcript is kept."
        case .busy: return "The online debrief is busy today. The transcript is kept; try again tomorrow."
        case .switchedOff: return "The online debrief is switched off for now. The transcript is kept."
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
        let body = try JSONSerialization.data(withJSONObject: ["installId": OnlineDebriefConsent.installId(defaults), "prompt": prompt])
        let result: (status: Int, data: Data)
        do {
            result = try await transport.post(body)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where [.notConnectedToInternet, .dataNotAllowed,
                                             .cannotConnectToHost, .cannotFindHost].contains(error.code) {
            throw OnlineDebriefError.offline
        } catch let error as URLError where error.code == .timedOut || error.code == .networkConnectionLost {
            throw OnlineDebriefError.noAnswer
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
