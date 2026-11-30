import Foundation
import Testing
@testable import SGit

// The request and the app's own floor, with the platform's catalogue and behaviours as data (AWSPlatformFixture).
// No STS reply is parsed here: that waits for a recording (decision 004).

@Suite("AWS step sessions: catalogue, behaviours and the app's floor")
struct AWSWebIdentityTests {
    /// Not a real account: the shape the checks need.
    static let account = "123456789012"
    static let region = "eu-west-2"

    static func catalogue() throws -> AWSCatalogue {
        try JSONDecoder().decode(AWSCatalogue.self, from: Data(AWSPlatformFixture.catalogue.utf8))
    }

    static func behaviours() throws -> AWSBehaviours {
        try JSONDecoder().decode(AWSBehaviours.self, from: Data(AWSPlatformFixture.behaviours.utf8))
    }

    static func role(_ id: String) throws -> AWSCatalogue.Role {
        try #require(try catalogue().role(id))
    }

    static func step(_ behaviour: String, _ n: Int) throws -> AWSBehaviours.Step {
        try #require(try behaviours().behaviour(behaviour)?.steps.first { $0.n == n })
    }

    static func role(_ id: String, risk: AWSRisk, duration: Int? = 3600, stored: String? = "sealed store, for the hour",
                     roleName: String? = nil) -> AWSCatalogue.Role {
        AWSCatalogue.Role(id: id, name: id, risk: risk, roleName: roleName ?? "platform-\(id)",
                          durationSeconds: duration, stored: stored)
    }

    @Test func theCatalogueAndBehavioursAreReadAsData() throws {
        let catalogue = try Self.catalogue()
        #expect(catalogue.roles.count > 10)
        #expect(try Self.role("read-activity").risk == .lookSensitive)
        #expect(try Self.behaviours().behaviours.map(\.id).contains("read-dns"))
        #expect(try Self.step("read-dns", 2).demands.first?.resource.contains("<zone>") == true)
    }

    @Test func aRiskTheAppDoesNotKnowIsReadAsAdminAndRefused() throws {
        let json = #"{"roles":[{"id":"x","name":"x","risk":"look-ish","role_name":"x"}]}"#
        let role = try #require(try JSONDecoder().decode(AWSCatalogue.self, from: Data(json.utf8)).roles.first)
        #expect(role.risk == .admin)
        #expect(AWSWebIdentity.isForbidden(role))
    }

    @Test func adminRolesAreNeverAskedForWhateverTheCatalogueSays() throws {
        #expect(AWSWebIdentity.isForbidden(try Self.role("roles-admin")))
        #expect(AWSWebIdentity.isForbidden(try Self.role("cfn-roles")))
        // Relabelled as look roles in the data, or renamed: still refused.
        #expect(AWSWebIdentity.isForbidden(Self.role("roles-admin", risk: .look)))
        #expect(AWSWebIdentity.isForbidden(Self.role("other", risk: .look, roleName: "x-cfn-roles")))
        #expect(AWSWebIdentity.isForbidden(Self.role("ROLES-ADMIN", risk: .look)))
        #expect(throws: AWSWebIdentity.Refusal.notOnThisDevice("roles-admin")) {
            try AWSWebIdentity.session(for: try Self.step("change-role", 2), catalogue: try Self.catalogue(),
                                       account: Self.account, region: Self.region,
                                       inputs: ["role": "read-dns", "changeset": "c1"], planID: "7f3a9c",
                                       webIdentityToken: "id-token-part")
        }
    }

    @Test func onlyLookRolesMayLastPast900SecondsOrBeKept() throws {
        let catalogue = try Self.catalogue()
        for role in catalogue.roles where role.risk != .look {
            #expect(AWSWebIdentity.allowedDurations(role) == 900...900, "\(role.id)")
            #expect(!AWSWebIdentity.mayKeep(role), "\(role.id)")
        }
        #expect(AWSWebIdentity.allowedDurations(try Self.role("read-billing")) == 900...3600)
        #expect(AWSWebIdentity.mayKeep(try Self.role("read-billing")))
        #expect(!AWSWebIdentity.mayKeep(try Self.role("read-activity")))
    }

    @Test func onlyTheKeepListIntersectedWithTheCatalogueIsKept() throws {
        #expect(AWSWebIdentity.keepList == ["read-billing", "read-dns", "read-stacks"])
        let catalogue = try Self.catalogue()
        let kept = Set(catalogue.roles.filter(AWSWebIdentity.mayKeep).map(\.id))
        #expect(kept == ["read-billing", "read-dns", "read-stacks"])
        // Look roles the catalogue would store, but which are not on the list.
        for id in ["read-s3-list", "read-iam"] {
            let role = try Self.role(id)
            #expect(role.risk == .look)
            #expect(role.stored?.hasPrefix("never") == false)
            #expect(!AWSWebIdentity.mayKeep(role), "\(id)")
        }
        // On the list but the data says never, or not a look role: not kept.
        #expect(!AWSWebIdentity.mayKeep(Self.role("read-dns", risk: .look, stored: "never")))
        #expect(!AWSWebIdentity.mayKeep(Self.role("read-dns", risk: .lookSensitive)))
        // Renamed in a revised catalogue: fails closed.
        #expect(!AWSWebIdentity.mayKeep(Self.role("see-costs", risk: .look)))
    }

    @Test func theFloorHoldsWhateverTheDataSays() {
        // A non-look role that the data says to keep for a day: 900 s, never kept.
        let change = Self.role("x", risk: .change, duration: 86_400, stored: "sealed store, for the hour")
        #expect(AWSWebIdentity.allowedDurations(change) == 900...900)
        #expect(!AWSWebIdentity.mayKeep(change))
        // A look role is bounded by the hour and by its own duration; "never" in the data means never kept.
        #expect(AWSWebIdentity.allowedDurations(Self.role("y", risk: .look, duration: 43_200)) == 900...3600)
        #expect(AWSWebIdentity.allowedDurations(Self.role("y", risk: .look, duration: 1200)) == 900...1200)
        #expect(AWSWebIdentity.allowedDurations(Self.role("y", risk: .look, duration: nil)) == 900...900)
        #expect(!AWSWebIdentity.mayKeep(Self.role("read-billing", risk: .look, stored: "never")))
        #expect(!AWSWebIdentity.mayKeep(Self.role("read-billing", risk: .look, stored: nil)))
    }

    @Test func aStepBecomesASessionWithItsDemandsAsThePolicy() throws {
        let session = try AWSWebIdentity.session(for: try Self.step("read-dns", 2), catalogue: try Self.catalogue(),
                                                 account: Self.account, region: Self.region,
                                                 inputs: ["zone": "Z0123456789ABC"], planID: "7f3a9c",
                                                 webIdentityToken: "id-token-part")
        #expect(session.roleARN == "arn:aws:iam::\(Self.account):role/\(try Self.role("read-dns").roleName)")
        #expect(session.sessionName == "plan-7f3a9c-s2")
        #expect(session.durationSeconds == 900)
        let policy = try #require(try JSONSerialization.jsonObject(with: Data(session.policy.utf8)) as? [String: Any])
        #expect(policy["Version"] as? String == "2012-10-17")
        let statements = try #require(policy["Statement"] as? [[String: Any]])
        let step = try Self.step("read-dns", 2)
        #expect(statements.count == step.demands.count)
        #expect(statements.first?["Resource"] as? String == "arn:aws:route53:::hostedzone/Z0123456789ABC")
        #expect(statements.first?["Action"] as? [String] == step.demands.first?.actions)
        #expect(!session.policy.contains("<"))
    }

    @Test func conditionsAreCarriedThroughWithTheirPlaceholdersFilled() throws {
        let step = try Self.step("edit-record", 2)
        let policy = try AWSWebIdentity.policy(for: step, account: Self.account, region: Self.region,
                                               inputs: ["zone": "Z1", "name": "app.example.com", "type": "A", "action": "UPSERT"])
        #expect(policy.contains("Condition"))
        #expect(!policy.contains("<"))
        #expect(policy.contains("app.example.com"))
    }

    @Test func aPlaceholderValueCanNeverWidenADemand() throws {
        let step = try Self.step("read-dns", 2)
        for value in ["*", "Z1*", "Z1/../*", "arn:aws:route53:::hostedzone/*", "Z1?", "", "a b"] {
            #expect(throws: AWSWebIdentity.Refusal.badInput("zone")) {
                try AWSWebIdentity.policy(for: step, account: Self.account, region: Self.region, inputs: ["zone": value])
            }
        }
        #expect(throws: AWSWebIdentity.Refusal.missingInput("zone")) {
            try AWSWebIdentity.policy(for: step, account: Self.account, region: Self.region, inputs: [:])
        }
        // An input cannot replace the account or region either.
        let billing = try Self.step("read-bill", 1)
        let policy = try AWSWebIdentity.policy(for: billing, account: Self.account, region: Self.region,
                                               inputs: ["account": "999999999999"])
        #expect(policy.contains(Self.account))
        #expect(!policy.contains("999999999999"))
    }

    @Test func everySessionIsNamedForItsPlanAndStep() throws {
        #expect(AWSWebIdentity.isSessionName("plan-7f3a9c-s2"))
        #expect(AWSWebIdentity.isSessionName("plan-A1-s10"))
        for name in ["", "plan--s1", "plan-7f3a9c", "plan-7f3a9c-s", "plan-7f_3a-s1", "dinis", "plan-7f3a9c-s1 ",
                     "plan-" + String(repeating: "a", count: 60) + "-s1"] {
            #expect(!AWSWebIdentity.isSessionName(name), "\(name)")
        }
        for plan in ["", "7f-3a", "7f3a9c ", String(repeating: "a", count: 41)] {
            #expect(throws: AWSWebIdentity.Refusal.badPlanID(plan)) {
                try AWSWebIdentity.session(for: try Self.step("read-bill", 1), catalogue: try Self.catalogue(),
                                           account: Self.account, region: Self.region, inputs: [:], planID: plan,
                                           webIdentityToken: "t")
            }
        }
    }

    @Test func badSettingsAndUnknownRolesAreRefused() throws {
        let step = try Self.step("read-bill", 1)
        let catalogue = try Self.catalogue()
        #expect(throws: AWSWebIdentity.Refusal.badAccount) {
            try AWSWebIdentity.session(for: step, catalogue: catalogue, account: "1234", region: Self.region,
                                       inputs: [:], planID: "p1", webIdentityToken: "t")
        }
        #expect(throws: AWSWebIdentity.Refusal.badRegion) {
            try AWSWebIdentity.policy(for: step, account: Self.account, region: "eu-west-2; x", inputs: [:])
        }
        #expect(throws: AWSWebIdentity.Refusal.unknownRole("read-billing")) {
            try AWSWebIdentity.session(for: step, catalogue: AWSCatalogue(roles: []), account: Self.account,
                                       region: Self.region, inputs: [:], planID: "p1", webIdentityToken: "t")
        }
        #expect(throws: AWSWebIdentity.Refusal.noToken) {
            try AWSWebIdentity.session(for: step, catalogue: catalogue, account: Self.account, region: Self.region,
                                       inputs: [:], planID: "p1", webIdentityToken: "")
        }
        #expect(throws: AWSWebIdentity.Refusal.badRoleName("bad name")) {
            try AWSWebIdentity.roleARN(account: Self.account, role: Self.role("x", risk: .look, roleName: "bad name"))
        }
    }

    @Test func aDurationOutsideTheFloorIsRefused() throws {
        var session = try AWSWebIdentity.session(for: try Self.step("edit-record", 3), catalogue: try Self.catalogue(),
                                                 account: Self.account, region: Self.region,
                                                 inputs: ["zone": "Z1", "name": "a", "type": "A", "action": "UPSERT"],
                                                 planID: "p1", webIdentityToken: "t")
        #expect(session.role.id == "read-activity")
        session.durationSeconds = 3600
        #expect(throws: AWSWebIdentity.Refusal.badDuration(3600, allowed: 900...900)) { try AWSWebIdentity.check(session) }
    }

    @Test func theRequestIsAnUnsignedFormPostToRegionalSTS() throws {
        let session = try AWSWebIdentity.session(for: try Self.step("read-bill", 1), catalogue: try Self.catalogue(),
                                                 account: Self.account, region: Self.region, inputs: [:],
                                                 planID: "7f3a9c", webIdentityToken: "id-token-part")
        let request = try AWSWebIdentity.request(session, region: Self.region)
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
            "RoleArn": session.roleARN,
            "RoleSessionName": "plan-7f3a9c-s1",
            "DurationSeconds": "900",
            "Policy": session.policy,
            "WebIdentityToken": "id-token-part",
        ]
        #expect(fields == expected)
    }

    @Test func aStepNeverShowsItsToken() throws {
        let session = try AWSWebIdentity.session(for: try Self.step("read-bill", 1), catalogue: try Self.catalogue(),
                                                 account: Self.account, region: Self.region, inputs: [:],
                                                 planID: "7f3a9c", webIdentityToken: "id-token-part")
        var dumped = ""
        dump(session, to: &dumped)
        for shown in ["\(session)", String(reflecting: session), dumped] {
            #expect(!shown.contains("id-token-part"))
            #expect(shown.contains("plan-7f3a9c-s1"))
        }
    }
}
