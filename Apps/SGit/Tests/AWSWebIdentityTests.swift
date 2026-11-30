import Foundation
import Testing
@testable import SGit

// The request and the app's own floor. No STS reply is parsed here: that waits for a recording (decision 004).

@Suite("AWS step sessions: the app's floor")
struct AWSWebIdentityTests {
    static let policy = #"{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"ce:GetCostAndUsage","Resource":"*"}]}"#

    static func step(_ roleID: String = "read-billing", risk: AWSRisk = .look, cap: Int = 3600,
                     name: String = "plan-7f3a9c-s1", seconds: Int = 900, policy: String = policy,
                     token: String = "id-token-part") -> AWSStepSession {
        AWSStepSession(account: "123456789012", roleID: roleID, risk: risk, roleCap: cap, sessionName: name,
                       durationSeconds: seconds, policy: policy, webIdentityToken: token)
    }

    @Test func onlyThreeLookRolesMayBeKeptOrLastTheHour() {
        for id in ["read-billing", "read-dns", "read-stacks"] {
            #expect(AWSWebIdentity.mayKeep(roleID: id, risk: .look))
            #expect(AWSWebIdentity.allowedDurations(roleID: id, risk: .look, roleCap: 3600) == 900...3600)
        }
        // Look roles that are not on the app's list, look-sensitive ones (read-activity is), and change roles.
        let others: [(String, AWSRisk)] = [("read-iam", .look), ("read-s3-list", .look), ("read-activity", .lookSensitive),
                                           ("read-logs", .lookSensitive), ("dns-edit-records", .changeWide), ("s3-set-cors", .change)]
        for (id, risk) in others {
            #expect(!AWSWebIdentity.mayKeep(roleID: id, risk: risk))
            #expect(AWSWebIdentity.allowedDurations(roleID: id, risk: risk, roleCap: 3600) == 900...900)
        }
    }

    @Test func theFloorHoldsWhateverTheBundleSays() throws {
        // A bundle that calls read-activity a look role, or read-billing a change role, does not lengthen anything.
        #expect(throws: AWSWebIdentity.Refusal.badDuration(3600, allowed: 900...900)) {
            try AWSWebIdentity.check(Self.step("read-activity", risk: .look, seconds: 3600))
        }
        #expect(!AWSWebIdentity.mayKeep(roleID: "read-billing", risk: .change))
        #expect(throws: AWSWebIdentity.Refusal.badDuration(1800, allowed: 900...900)) {
            try AWSWebIdentity.check(Self.step("read-billing", risk: .change, seconds: 1800))
        }
        // The role's own cap and the hour both bound a keepable role.
        #expect(AWSWebIdentity.allowedDurations(roleID: "read-dns", risk: .look, roleCap: 1200) == 900...1200)
        #expect(AWSWebIdentity.allowedDurations(roleID: "read-dns", risk: .look, roleCap: 43_200) == 900...3600)
        #expect(throws: AWSWebIdentity.Refusal.badDuration(899, allowed: 900...3600)) {
            try AWSWebIdentity.check(Self.step(seconds: 899))
        }
        try AWSWebIdentity.check(Self.step(seconds: 3600))
    }

    @Test func adminRolesCanNeverBeAskedForFromTheDevice() {
        for id in ["roles-admin", "cfn-roles", "sws-aws-platform-roles-admin", "ROLES-ADMIN"] {
            #expect(throws: AWSWebIdentity.Refusal.self) { try AWSWebIdentity.roleARN(account: "123456789012", roleID: id) }
        }
        #expect(throws: AWSWebIdentity.Refusal.notOnThisDevice("read-billing")) {
            try AWSWebIdentity.check(Self.step(risk: .admin))
        }
        #expect(throws: AWSWebIdentity.Refusal.notOnThisDevice("roles-admin")) {
            try AWSWebIdentity.request(Self.step("roles-admin", risk: .look), region: "eu-west-2")
        }
    }

    @Test func theRoleArnIsThePlatformsAndNothingElse() throws {
        #expect(try AWSWebIdentity.roleARN(account: "123456789012", roleID: "read-dns")
                == "arn:aws:iam::123456789012:role/sws-aws-platform-read-dns")
        #expect(throws: AWSWebIdentity.Refusal.badAccount) { try AWSWebIdentity.roleARN(account: "1234", roleID: "read-dns") }
        for id in ["read dns", "../admin", "read-dns*", "", "Read-DNS"] {
            #expect(throws: AWSWebIdentity.Refusal.badRoleID(id)) { try AWSWebIdentity.roleARN(account: "123456789012", roleID: id) }
        }
    }

    @Test func everySessionIsNamedForItsPlanAndStep() {
        #expect(AWSWebIdentity.isSessionName("plan-7f3a9c-s2"))
        #expect(AWSWebIdentity.isSessionName("plan-A1-s10"))
        for name in ["", "plan--s1", "plan-7f3a9c", "plan-7f3a9c-s", "plan-7f_3a-s1", "dinis", "plan-7f3a9c-s1 ",
                     "plan-" + String(repeating: "a", count: 60) + "-s1"] {
            #expect(!AWSWebIdentity.isSessionName(name), "\(name)")
            #expect(throws: AWSWebIdentity.Refusal.badSessionName(name)) { try AWSWebIdentity.check(Self.step(name: name)) }
        }
    }

    @Test func everyStepCarriesItsDemandsAsAPolicy() {
        #expect(throws: AWSWebIdentity.Refusal.noPolicy) { try AWSWebIdentity.check(Self.step(policy: "  ")) }
        #expect(throws: AWSWebIdentity.Refusal.policyNotAnObject) { try AWSWebIdentity.check(Self.step(policy: "[]")) }
        #expect(throws: AWSWebIdentity.Refusal.policyNotAnObject) { try AWSWebIdentity.check(Self.step(policy: #"{"Version":"2012-10-17"}"#)) }
        let long = #"{"Statement":[],"Pad":""# + String(repeating: "x", count: 2100) + #""}"#
        #expect(throws: AWSWebIdentity.Refusal.policyTooLong(long.count)) { try AWSWebIdentity.check(Self.step(policy: long)) }
        #expect(throws: AWSWebIdentity.Refusal.noToken) { try AWSWebIdentity.check(Self.step(token: "")) }
    }

    @Test func theRequestIsAnUnsignedFormPostToRegionalSTS() throws {
        let request = try AWSWebIdentity.request(Self.step(seconds: 3600), region: "eu-west-2")
        #expect(request.url?.absoluteString == "https://sts.eu-west-2.amazonaws.com/")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            fields[kv[0]] = kv[1].removingPercentEncoding
        }
        let expected: [String: String] = [
            "Action": "AssumeRoleWithWebIdentity",
            "Version": "2011-06-15",
            "RoleArn": "arn:aws:iam::123456789012:role/sws-aws-platform-read-billing",
            "RoleSessionName": "plan-7f3a9c-s1",
            "DurationSeconds": "3600",
            "Policy": Self.policy,
            "WebIdentityToken": "id-token-part",
        ]
        #expect(fields == expected)
        #expect(throws: AWSWebIdentity.Refusal.badRegion) { try AWSWebIdentity.request(Self.step(), region: "eu-west-2; x") }
    }

    @Test func aStepNeverShowsItsToken() {
        let step = Self.step()
        var dumped = ""
        dump(step, to: &dumped)
        for shown in ["\(step)", String(reflecting: step), dumped] {
            #expect(!shown.contains("id-token-part"))
            #expect(shown.contains("plan-7f3a9c-s1"))
        }
    }
}
