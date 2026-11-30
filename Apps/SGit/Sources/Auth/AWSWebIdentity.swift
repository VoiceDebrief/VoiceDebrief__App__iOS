import Foundation

// One step's AWS session: `sts:AssumeRoleWithWebIdentity` with the Google ID token, straight into one of the
// platform's `sws-aws-platform-*` roles (cell/specs/aws-access.md revision 2, decision 003). This file builds
// and checks the request; the call itself and reading STS's reply wait for a recorded response (decision 004).
//
// The app keeps its own floor whatever a bundled catalogue or behaviour says (security.aws.a's conditions):
// - roles-admin and cfn-roles are never asked for from the device;
// - only read-billing, read-dns and read-stacks, and only while they are look roles, may last longer than
//   900 seconds or be kept after the step; every other role is exactly 900 seconds and never stored;
// - every step names itself plan-<id>-s<step> and carries its demands as the session policy.

/// A role's risk level, as the platform's catalogue names it.
enum AWSRisk: String, Sendable, CaseIterable {
    case look
    case lookSensitive = "look-sensitive"
    case change
    case changeWide = "change-wide"
    case admin
}

/// What one step asks STS for. The token is never printed.
struct AWSStepSession: Sendable, Equatable {
    var account: String
    var roleID: String
    var risk: AWSRisk
    /// The role's own MaxSessionDuration, from the catalogue.
    var roleCap: Int
    var sessionName: String
    var durationSeconds: Int
    /// The step's demands, as an IAM policy document (JSON).
    var policy: String
    var webIdentityToken: String
}

extension AWSStepSession: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "AWSStepSession(\(roleID), \(risk.rawValue), \(sessionName), \(durationSeconds) s, token redacted)"
    }
    var debugDescription: String { description }
    var customMirror: Mirror {
        Mirror(self, children: ["roleID": roleID, "risk": risk, "sessionName": sessionName,
                                "durationSeconds": durationSeconds], displayStyle: .struct)
    }
}

enum AWSWebIdentity {
    enum Refusal: Error, Equatable {
        case notOnThisDevice(String)
        case badRoleID(String)
        case badAccount
        case badRegion
        case badSessionName(String)
        case badDuration(Int, allowed: ClosedRange<Int>)
        case noPolicy
        case policyNotAnObject
        case policyTooLong(Int)
        case noToken
    }

    static let rolePrefix = "sws-aws-platform-"
    static let stsVersion = "2011-06-15"
    /// STS's shortest session.
    static let shortest = 900
    /// The longest any role is asked for from the device: an hour, for a keepable look role.
    static let longest = 3600
    /// STS's limit on a plain-text session policy.
    static let policyLimit = 2048

    /// Never asked for from the device, whatever a catalogue says.
    static let neverOnDevice: Set<String> = ["roles-admin", "cfn-roles"]
    /// The only roles whose credentials may last past one step or be kept, and only while they are look roles.
    static let keepable: Set<String> = ["read-billing", "read-dns", "read-stacks"]

    /// Whether this role's credentials may be kept (in the Keychain, this device only, behind biometry) for their
    /// hour. Everything else lives in memory for its step only.
    static func mayKeep(roleID: String, risk: AWSRisk) -> Bool {
        risk == .look && keepable.contains(roleID)
    }

    /// The durations the app allows for a role: exactly 900 s unless the role is keepable, then 900 s up to the
    /// role's own cap and the hour.
    static func allowedDurations(roleID: String, risk: AWSRisk, roleCap: Int) -> ClosedRange<Int> {
        guard mayKeep(roleID: roleID, risk: risk) else { return shortest...shortest }
        return shortest...max(shortest, min(longest, roleCap))
    }

    /// `plan-<id>-s<step>`, within STS's 2 to 64 characters.
    static func isSessionName(_ name: String) -> Bool {
        name.count >= 2 && name.count <= 64
            && name.range(of: #"^plan-[A-Za-z0-9]+-s[0-9]+$"#, options: .regularExpression) != nil
    }

    static func roleARN(account: String, roleID: String) throws -> String {
        guard !neverOnDevice.contains(roleID), risk(ofForbidden: roleID) == nil else {
            throw Refusal.notOnThisDevice(roleID)
        }
        guard roleID.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
              roleID.count <= 64 - rolePrefix.count else { throw Refusal.badRoleID(roleID) }
        guard account.range(of: #"^[0-9]{12}$"#, options: .regularExpression) != nil else { throw Refusal.badAccount }
        return "arn:aws:iam::\(account):role/\(rolePrefix)\(roleID)"
    }

    /// Checks every rule above, in the order a person would want to hear them.
    static func check(_ step: AWSStepSession) throws {
        if step.risk == .admin { throw Refusal.notOnThisDevice(step.roleID) }
        _ = try roleARN(account: step.account, roleID: step.roleID)
        guard isSessionName(step.sessionName) else { throw Refusal.badSessionName(step.sessionName) }
        let allowed = allowedDurations(roleID: step.roleID, risk: step.risk, roleCap: step.roleCap)
        guard allowed.contains(step.durationSeconds) else { throw Refusal.badDuration(step.durationSeconds, allowed: allowed) }
        let policy = step.policy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !policy.isEmpty else { throw Refusal.noPolicy }
        guard policy.count <= policyLimit else { throw Refusal.policyTooLong(policy.count) }
        guard let object = try? JSONSerialization.jsonObject(with: Data(policy.utf8)) as? [String: Any],
              object["Statement"] != nil else { throw Refusal.policyNotAnObject }
        guard !step.webIdentityToken.isEmpty else { throw Refusal.noToken }
    }

    /// The unsigned STS request for one step (no AWS credentials are needed to make it). Checked first.
    static func request(_ step: AWSStepSession, region: String) throws -> URLRequest {
        try check(step)
        guard region.range(of: #"^[a-z]{2}(-[a-z]+)+-[0-9]$"#, options: .regularExpression) != nil else {
            throw Refusal.badRegion
        }
        let fields: [(String, String)] = [
            ("Action", "AssumeRoleWithWebIdentity"),
            ("DurationSeconds", String(step.durationSeconds)),
            ("Policy", step.policy.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("RoleArn", try roleARN(account: step.account, roleID: step.roleID)),
            ("RoleSessionName", step.sessionName),
            ("Version", stsVersion),
            ("WebIdentityToken", step.webIdentityToken),
        ]
        var request = URLRequest(url: URL(string: "https://sts.\(region).amazonaws.com/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.map { "\($0.0)=\(SigV4.uriEncode($0.1))" }.joined(separator: "&").utf8)
        return request
    }

    /// A role id that is a forbidden one under another spelling (with the prefix, or in capitals).
    private static func risk(ofForbidden roleID: String) -> String? {
        let plain = roleID.lowercased().replacingOccurrences(of: rolePrefix, with: "")
        return neverOnDevice.contains(plain) ? plain : nil
    }
}
