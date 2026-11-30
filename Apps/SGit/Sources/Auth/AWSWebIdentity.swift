import Foundation

// One step's AWS session: `sts:AssumeRoleWithWebIdentity` with the Google ID token, straight into a role of the
// platform's catalogue (cell/specs/aws-access.md revision 2, decision 003). This file builds and checks the
// request; the call itself and reading STS's reply wait for a recorded response (decision 004).
//
// No role id, role name, ARN or account is written here: roles come from the platform's catalogue, steps and their
// demands from its behaviours, both read as data (bundled at build, never fetched), and the account and region from
// the app's settings. Only the floor is code, and it holds whatever the data says:
// - roles-admin and cfn-roles, and any role of risk admin, are never asked for from the device;
// - anything that is not a look role is exactly 900 seconds and never stored;
// - credentials are kept only for a look role on the app's keep-list that the catalogue also allows to be stored;
// - a look role lasts at most its catalogue duration and the hour;
// - every step names itself plan-<id>-s<step> and carries its demands, placeholders filled, as the session policy;
// - a placeholder value can never widen a demand (no wildcards, no ARN syntax).

/// A role's risk level, as the catalogue names it. A level the app does not know is read as admin, so it is refused.
enum AWSRisk: String, Sendable, CaseIterable, Decodable {
    case look
    case lookSensitive = "look-sensitive"
    case change
    case changeWide = "change-wide"
    case admin

    init(from decoder: any Decoder) throws {
        self = AWSRisk(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .admin
    }
}

/// Any JSON value, for IAM condition blocks carried through unchanged.
indirect enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), null, array([JSONValue]), object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// Every string inside, for placeholder checks.
    var strings: [String] {
        switch self {
        case .string(let s): return [s]
        case .array(let a): return a.flatMap(\.strings)
        case .object(let o): return o.keys.sorted() + o.values.flatMap(\.strings)
        default: return []
        }
    }

    func filling(_ fill: (String) throws -> String) rethrows -> JSONValue {
        switch self {
        case .string(let s): return .string(try fill(s))
        case .array(let a): return .array(try a.map { try $0.filling(fill) })
        case .object(let o):
            var out: [String: JSONValue] = [:]
            for (k, v) in o { out[try fill(k)] = try v.filling(fill) }
            return .object(out)
        default: return self
        }
    }
}

/// The platform's role catalogue (docs/iam/roles/catalogue.json), only the fields the app reads.
struct AWSCatalogue: Decodable, Sendable {
    struct Role: Decodable, Sendable, Equatable {
        let id: String
        let name: String
        let risk: AWSRisk
        let roleName: String
        let durationSeconds: Int?
        let stored: String?
        /// What it can do, in one line.
        let plain: String?

        enum CodingKeys: String, CodingKey {
            case id, name, risk, stored, plain
            case roleName = "role_name"
            case durationSeconds = "duration_seconds"
        }

        init(id: String, name: String, risk: AWSRisk, roleName: String, durationSeconds: Int?, stored: String?,
             plain: String? = nil) {
            self.id = id
            self.name = name
            self.risk = risk
            self.roleName = roleName
            self.durationSeconds = durationSeconds
            self.stored = stored
            self.plain = plain
        }
    }

    let roles: [Role]

    func role(_ id: String) -> Role? { roles.first { $0.id == id } }
}

/// The platform's behaviours (docs/iam/behaviours/behaviours.json), only the fields the app reads.
struct AWSBehaviours: Decodable, Sendable {
    struct Demand: Decodable, Sendable, Equatable {
        let actions: [String]
        let resource: String
        let conditions: JSONValue?
    }

    struct Step: Decodable, Sendable, Equatable {
        let n: Int
        let why: String
        let role: String
        let durationSeconds: Int
        let demands: [Demand]

        enum CodingKeys: String, CodingKey {
            case n, why, role, demands
            case durationSeconds = "duration_seconds"
        }
    }

    struct Behaviour: Decodable, Sendable, Equatable {
        let id: String
        let name: String
        let inputs: [String]
        let steps: [Step]
    }

    let behaviours: [Behaviour]

    func behaviour(_ id: String) -> Behaviour? { behaviours.first { $0.id == id } }
}

/// What one step asks STS for. The token is never printed.
struct AWSStepSession: Sendable, Equatable {
    var role: AWSCatalogue.Role
    var roleARN: String
    var sessionName: String
    var durationSeconds: Int
    /// The step's demands, as an IAM policy document (JSON).
    var policy: String
    var webIdentityToken: String
}

extension AWSStepSession: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "AWSStepSession(\(role.id), \(role.risk.rawValue), \(sessionName), \(durationSeconds) s, token redacted)"
    }
    var debugDescription: String { description }
    var customMirror: Mirror {
        Mirror(self, children: ["role": role.id, "risk": role.risk.rawValue, "sessionName": sessionName,
                                "durationSeconds": durationSeconds], displayStyle: .struct)
    }
}

enum AWSWebIdentity {
    enum Refusal: Error, Equatable {
        case notOnThisDevice(String)
        case unknownRole(String)
        case badRoleName(String)
        case badAccount
        case badRegion
        case badPlanID(String)
        case badSessionName(String)
        case badDuration(Int, allowed: ClosedRange<Int>)
        case noDemands
        case missingInput(String)
        case badInput(String)
        case unfilled(String)
        case policyTooLong(Int)
        case noToken
    }

    static let stsVersion = "2011-06-15"
    static let policyVersion = "2012-10-17"
    /// STS's shortest session.
    static let shortest = 900
    /// The longest any role is asked for from the device.
    static let longest = 3600
    /// STS's limit on a plain-text session policy.
    static let policyLimit = 2048
    /// Never asked for from the device, whatever the catalogue says. Matched as a role's id or the end of its name.
    static let neverOnDevice: [String] = ["roles-admin", "cfn-roles"]
    /// The one exception to "role ids are data" (security.aws.a's condition 4, the lead's decision): the only roles
    /// whose credentials may be kept after their step, and then only if the catalogue also allows it. Fails closed:
    /// a role renamed in the catalogue is simply not kept until this list is updated.
    static let keepList: Set<String> = ["read-billing", "read-dns", "read-stacks"]

    // MARK: The floor

    static func isForbidden(_ role: AWSCatalogue.Role) -> Bool {
        if role.risk == .admin { return true }
        let id = role.id.lowercased()
        let name = role.roleName.lowercased()
        return neverOnDevice.contains { id == $0 || name == $0 || name.hasSuffix("-" + $0) }
    }

    /// Whether a role's credentials may be kept after the step (in the Keychain, this device only, behind biometry):
    /// only a look role on `keepList` whose catalogue entry also says it may be stored. Everything else lives in
    /// memory for its step.
    static func mayKeep(_ role: AWSCatalogue.Role) -> Bool {
        guard role.risk == .look, keepList.contains(role.id), !isForbidden(role),
              let stored = role.stored?.lowercased() else { return false }
        return !stored.isEmpty && !stored.hasPrefix("never")
    }

    /// Exactly 900 s for anything but a look role; a look role from 900 s up to its catalogue duration and the hour.
    static func allowedDurations(_ role: AWSCatalogue.Role) -> ClosedRange<Int> {
        guard role.risk == .look, !isForbidden(role) else { return shortest...shortest }
        return shortest...max(shortest, min(longest, role.durationSeconds ?? shortest))
    }

    /// `plan-<id>-s<step>`, within STS's 2 to 64 characters.
    static func isSessionName(_ name: String) -> Bool {
        name.count >= 2 && name.count <= 64
            && name.range(of: #"^plan-[A-Za-z0-9]+-s[0-9]+$"#, options: .regularExpression) != nil
    }

    /// A value for a placeholder: letters, digits and `. _ -` only, so it can name one thing and never widen a
    /// demand (no `*` or `?`, no `:` or `/` to reach into another ARN).
    static func isInputValue(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 255
            && value.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
    }

    // MARK: Building a step

    static func roleARN(account: String, role: AWSCatalogue.Role) throws -> String {
        guard !isForbidden(role) else { throw Refusal.notOnThisDevice(role.id) }
        guard role.roleName.range(of: #"^[A-Za-z0-9+=,.@_-]{1,64}$"#, options: .regularExpression) != nil else {
            throw Refusal.badRoleName(role.roleName)
        }
        guard isAccount(account) else { throw Refusal.badAccount }
        return "arn:aws:iam::\(account):role/\(role.roleName)"
    }

    /// The session policy for a step: its demands, with `<account>`, `<region>` and the behaviour's inputs filled in.
    static func policy(for step: AWSBehaviours.Step, account: String, region: String,
                       inputs: [String: String]) throws -> String {
        guard !step.demands.isEmpty else { throw Refusal.noDemands }
        guard isAccount(account) else { throw Refusal.badAccount }
        guard isRegion(region) else { throw Refusal.badRegion }
        var values = ["account": account, "region": region]
        for (name, value) in inputs where values[name] == nil {
            guard isInputValue(value) else { throw Refusal.badInput(name) }
            values[name] = value
        }
        let fill: (String) throws -> String = { text in try fillPlaceholders(text, values) }
        var statements: [PolicyStatement] = []
        for demand in step.demands {
            statements.append(PolicyStatement(Effect: "Allow",
                                              Action: try demand.actions.map(fill),
                                              Resource: try fill(demand.resource),
                                              Condition: try demand.conditions?.filling(fill)))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(PolicyDocument(Version: policyVersion, Statement: statements))
        let text = String(decoding: data, as: UTF8.self)
        guard text.count <= policyLimit else { throw Refusal.policyTooLong(text.count) }
        return text
    }

    /// One step of a behaviour as a session, checked against the floor.
    static func session(for step: AWSBehaviours.Step, catalogue: AWSCatalogue, account: String, region: String,
                        inputs: [String: String], planID: String, webIdentityToken: String) throws -> AWSStepSession {
        guard let role = catalogue.role(step.role) else { throw Refusal.unknownRole(step.role) }
        guard !isForbidden(role) else { throw Refusal.notOnThisDevice(role.id) }
        guard planID.range(of: #"^[A-Za-z0-9]{1,40}$"#, options: .regularExpression) != nil else {
            throw Refusal.badPlanID(planID)
        }
        let session = AWSStepSession(role: role,
                                     roleARN: try roleARN(account: account, role: role),
                                     sessionName: "plan-\(planID)-s\(step.n)",
                                     durationSeconds: step.durationSeconds,
                                     policy: try policy(for: step, account: account, region: region, inputs: inputs),
                                     webIdentityToken: webIdentityToken)
        try check(session)
        return session
    }

    /// Checks a session against the floor, in the order a person would want to hear it.
    static func check(_ session: AWSStepSession) throws {
        guard !isForbidden(session.role) else { throw Refusal.notOnThisDevice(session.role.id) }
        guard isSessionName(session.sessionName) else { throw Refusal.badSessionName(session.sessionName) }
        let allowed = allowedDurations(session.role)
        guard allowed.contains(session.durationSeconds) else {
            throw Refusal.badDuration(session.durationSeconds, allowed: allowed)
        }
        guard !session.policy.isEmpty else { throw Refusal.noDemands }
        guard session.policy.count <= policyLimit else { throw Refusal.policyTooLong(session.policy.count) }
        guard !session.webIdentityToken.isEmpty else { throw Refusal.noToken }
    }

    /// The unsigned STS request for one step (no AWS credentials are needed to make it). Checked first.
    static func request(_ session: AWSStepSession, region: String) throws -> URLRequest {
        try check(session)
        guard isRegion(region) else { throw Refusal.badRegion }
        let fields: [(String, String)] = [
            ("Action", "AssumeRoleWithWebIdentity"),
            ("DurationSeconds", String(session.durationSeconds)),
            ("Policy", session.policy),
            ("RoleArn", session.roleARN),
            ("RoleSessionName", session.sessionName),
            ("Version", stsVersion),
            ("WebIdentityToken", session.webIdentityToken),
        ]
        var parts: [String] = []
        for (name, value) in fields { parts.append(name + "=" + SigV4.uriEncode(value)) }
        var request = URLRequest(url: URL(string: "https://sts.\(region).amazonaws.com/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(parts.joined(separator: "&").utf8)
        return request
    }

    // MARK: Helpers

    static func isAccount(_ account: String) -> Bool {
        account.range(of: #"^[0-9]{12}$"#, options: .regularExpression) != nil
    }

    static func isRegion(_ region: String) -> Bool {
        region.range(of: #"^[a-z]{2}(-[a-z]+)+-[0-9]$"#, options: .regularExpression) != nil
    }

    /// Replaces each `<name>` with its value; a placeholder without a value is refused, never left in.
    private static func fillPlaceholders(_ text: String, _ values: [String: String]) throws -> String {
        guard let regex = try? NSRegularExpression(pattern: "<([A-Za-z0-9_-]+)>") else { return text }
        var out = ""
        var last = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let nameRange = Range(match.range(at: 1), in: text) else { continue }
            let name = String(text[nameRange])
            guard let value = values[name] else { throw Refusal.missingInput(name) }
            out += String(text[last..<whole.lowerBound])
            out += value
            last = whole.upperBound
        }
        out += String(text[last...])
        if out.contains("<") || out.contains(">") { throw Refusal.unfilled(out) }
        return out
    }

    private struct PolicyDocument: Encodable {
        let Version: String
        let Statement: [PolicyStatement]
    }

    private struct PolicyStatement: Encodable {
        let Effect: String
        let Action: [String]
        let Resource: String
        let Condition: JSONValue?
    }
}
