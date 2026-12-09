import Foundation

// OAuth 2.0 device authorisation (RFC 8628), the way GitHub serves it, with no client secret
// (cell/decisions/002, cell/specs/github-sign-in.md). The network and the clock are passed in, so tests
// replay responses and never wait.

/// Posts a form and returns the status and body. The app's one is `URLSessionAuthHTTP`; tests pass a replay.
protocol AuthHTTP: Sendable {
    func postForm(_ url: URL, _ fields: [String: String]) async throws -> (status: Int, body: Data)
}

/// `URLSession`, asking for JSON (GitHub answers form-encoded otherwise). Nothing is logged.
struct URLSessionAuthHTTP: AuthHTTP {
    func postForm(_ url: URL, _ fields: [String: String]) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = DeviceFlow.form(fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// Where the device flow's answers come from, as typed events: GitHub over `AuthHTTP` in the app, a stand-in in
/// debug builds and tests. `GitHubAuth` runs the state machine over it.
protocol DeviceFlowSource: Sendable {
    func start(clientID: String) async throws -> DeviceCode
    func poll(clientID: String, code: DeviceCode) async throws -> DeviceFlow.PollReply
}

/// GitHub's endpoints, over a transport.
struct GitHubDeviceFlowSource: DeviceFlowSource {
    static let codeEndpoint = URL(string: "https://github.com/login/device/code")!
    static let tokenEndpoint = URL(string: "https://github.com/login/oauth/access_token")!
    var http: any AuthHTTP = URLSessionAuthHTTP()

    func start(clientID: String) async throws -> DeviceCode {
        try await DeviceFlow.start(http: http, endpoint: Self.codeEndpoint, clientID: clientID, scope: nil)
    }

    func poll(clientID: String, code: DeviceCode) async throws -> DeviceFlow.PollReply {
        let (status, body) = try await http.postForm(Self.tokenEndpoint, ["client_id": clientID,
                                                                         "device_code": code.deviceCode,
                                                                         "grant_type": DeviceFlow.deviceGrant])
        return DeviceFlow.parsePoll(status: status, body: body)
    }
}

/// What the person is shown: a code to enter at a page. `deviceCode` is the app's handle for the polls and is
/// never shown.
struct DeviceCode: Sendable, Equatable {
    let deviceCode: String
    let userCode: String
    let verificationURI: URL
    let expiresIn: Int
    let interval: Int
}

/// A user access token and, for an app whose tokens expire, its refresh token. Never printed.
struct DeviceToken: Sendable, Equatable {
    let accessToken: String
    let tokenType: String
    let scope: String
    let expiresIn: Int?
    let refreshToken: String?
    let refreshTokenExpiresIn: Int?
}

extension DeviceToken: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "DeviceToken(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

enum DeviceFlowFailure: Error, Equatable {
    /// The person did not enter the code in time (`expired_token`, or our own clock passed `expires_in`).
    case expired
    /// The person pressed Cancel on the provider's page (`access_denied`).
    case denied
    /// The app has the device flow switched off on the provider's side (`device_flow_disabled`).
    case disabled
    /// The client id is not known (`incorrect_client_credentials`) or the device code is wrong.
    case badClient
    /// Anything else: the provider's error code, or `status <n>` / `unreadable` when there was none.
    case refused(String)
}

enum DeviceFlow {
    /// The replies to a poll, as RFC 8628 section 3.5 names them.
    enum PollReply: Equatable {
        case granted(DeviceToken)
        case pending
        /// `slow_down`, with the new interval when the provider sends one (GitHub does).
        case slowDown(interval: Int?)
        case failed(DeviceFlowFailure)
    }

    /// What to do after a poll: wait this many seconds and poll again, or stop.
    enum Next: Equatable {
        case poll(after: Int)
        case done(DeviceToken)
        case stop(DeviceFlowFailure)
    }

    static let deviceGrant = "urn:ietf:params:oauth:grant-type:device_code"

    /// The state machine. `slow_down` adds 5 seconds to the interval (RFC 8628 3.5) unless the provider names
    /// a longer one; the interval never goes down.
    static func next(after reply: PollReply, interval: Int) -> (next: Next, interval: Int) {
        switch reply {
        case .granted(let token): return (.done(token), interval)
        case .pending: return (.poll(after: interval), interval)
        case .slowDown(let given):
            let longer = max(interval + 5, given ?? 0)
            return (.poll(after: longer), longer)
        case .failed(let failure): return (.stop(failure), interval)
        }
    }

    // MARK: Reading replies

    static func parseCode(status: Int, body: Data) throws -> DeviceCode {
        let json = object(body)
        if let error = json["error"] as? String { throw failure(error) }
        guard status == 200,
              let device = json["device_code"] as? String, !device.isEmpty,
              let user = json["user_code"] as? String, !user.isEmpty,
              let uri = (json["verification_uri"] as? String).flatMap(URL.init(string:)),
              uri.scheme == "https",
              let expires = int(json["expires_in"]) else {
            throw DeviceFlowFailure.refused(json.isEmpty ? "status \(status)" : "unreadable")
        }
        return DeviceCode(deviceCode: device, userCode: user, verificationURI: uri, expiresIn: expires,
                          interval: max(int(json["interval"]) ?? 5, 1))
    }

    /// GitHub answers a poll with status 200 and an `error` field while it waits; RFC 8628 says 400. Both are read.
    static func parsePoll(status: Int, body: Data) -> PollReply {
        let json = object(body)
        if let error = json["error"] as? String {
            switch error {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown(interval: int(json["interval"]))
            default: return .failed(failure(error))
            }
        }
        guard status == 200, let access = json["access_token"] as? String, !access.isEmpty else {
            return .failed(.refused(json.isEmpty ? "status \(status)" : "unreadable"))
        }
        return .granted(DeviceToken(accessToken: access,
                                    tokenType: (json["token_type"] as? String) ?? "bearer",
                                    scope: (json["scope"] as? String) ?? "",
                                    expiresIn: int(json["expires_in"]),
                                    refreshToken: json["refresh_token"] as? String,
                                    refreshTokenExpiresIn: int(json["refresh_token_expires_in"])))
    }

    static func failure(_ code: String) -> DeviceFlowFailure {
        switch code {
        case "expired_token": return .expired
        case "access_denied": return .denied
        case "device_flow_disabled": return .disabled
        case "incorrect_client_credentials", "incorrect_device_code", "invalid_client": return .badClient
        default: return .refused(code)
        }
    }

    // MARK: Running it

    /// Asks for a code.
    static func start(http: any AuthHTTP, endpoint: URL, clientID: String, scope: String?) async throws -> DeviceCode {
        var fields = ["client_id": clientID]
        if let scope, !scope.isEmpty { fields["scope"] = scope }
        let (status, body) = try await http.postForm(endpoint, fields)
        return try parseCode(status: status, body: body)
    }

    // MARK: Helpers

    static func form(_ fields: [String: String]) -> Data {
        // ASCII only: `CharacterSet.alphanumerics` would leave non-ASCII letters unencoded.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
    }

    private static func object(_ body: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    private static func int(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let s = value as? String { return Int(s) }
        return nil
    }
}
