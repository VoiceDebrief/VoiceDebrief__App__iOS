import Foundation
import SGitVault
import Testing
@testable import CRM

/// The web CRM's model (crm/model/crm.mjs), ported for decisions. The first test is crm/tests/crm.test.mjs's own
/// decision test, on its own made-up fixtures; the rest use the made-up decision o03 from the web CRM's demo
/// bundle. Expected files follow crm.mjs's rules: the answer goes last in the decision, and the lead moves to Done
/// with "Decided: <label> (<then>)" and no due date.
struct WebCRMTests {
    static let at = "2026-12-01T03:00:00Z"

    /// What newVaultFiles, companyFiles and personFile write in crm.test.mjs's decision test, and its decision.
    static var testFiles: [String: Data] {
        let files: [String: String] = [
            "manifest.json": #"{"schema":"crm.vault/1","synthetic":false,"name":"T","owner":"Owner A","created_at":"2026-12-01T03:00:00Z","created_by":"CRM tool site (crm.tool.sovereignweb.site)","twin":null}"#,
            "crm/stages.json": #"{"schema":"crm.stages/1","stages":[{"id":"new","name":"New"},{"id":"contacted","name":"Contacted"},{"id":"talking","name":"Talking"},{"id":"proposal","name":"Proposal"},{"id":"won","name":"Won"},{"id":"parked","name":"Parked"}]}"#,
            "orgs/org-dec00001/org.json": #"{"schema":"crm.org/1","id":"org-dec00001","name":"Decision: rotate the key","kind":"other","added_by":"Owner A","added_at":"2026-12-01T03:00:00Z"}"#,
            "crm/leads/org-dec00001.json": #"{"schema":"crm.lead/1","org":"org-dec00001","stage":"proposal","owner":"Owner A","updated_at":"2026-12-01T03:00:00Z"}"#,
            "people/person-a1/person.json": #"{"schema":"crm.person/1","id":"person-a1","name":"agent.one","first":"agent.one","emails":["agent.one@twin.example.org"],"org":"org-dec00001","type":"agent","added_by":"Owner A","added_at":"2026-12-01T03:00:00Z"}"#,
            "crm/decisions/org-dec00001.json": #"{"schema":"crm.decision/1","org":"org-dec00001","question":"Rotate the key?","options":[{"id":"yes","label":"Yes, rotate","then":"a new lane"},{"id":"no","label":"No"}],"recommendation":"yes","why":"exposure","context":["a line"],"blocks":["person-a1"],"due":"2026-12-02"}"#,
        ]
        return files.mapValues { Data($0.utf8) }
    }

    /// The stages with "won" marked done and named Done, as crm.test.mjs does and as m330f3fd has them (patch B2).
    static let stagesDone = #"{"schema":"crm.stages/1","stages":[{"id":"new","name":"New"},{"id":"contacted","name":"Contacted"},{"id":"talking","name":"Talking"},{"id":"proposal","name":"Proposal"},{"id":"won","name":"Done","done":true},{"id":"parked","name":"Parked"}]}"#

    /// The made-up decision in a vault whose Done stage is marked.
    static var madeUpDone: [String: Data] {
        var f = MadeUpDecision.data
        f["crm/stages.json"] = Data(stagesDone.utf8)
        return f
    }

    @Test func theWebCRMsOwnDecisionTest() throws {
        var files = Self.testFiles
        var v = WebCRM(files: files)
        let d = try #require(v.decision(for: "org-dec00001"))
        #expect(v.checkDecision(d) == [])
        #expect(d["question"]?.string == "Rotate the key?")
        #expect(v.decisionGraph(org: "org-dec00001")?.blocks.map(\.name) == ["agent.one"])

        // With no stage marked done, the answer is recorded and the lead stays.
        let kept = try v.answerFiles(org: "org-dec00001", option: "yes", by: "Owner A", at: Self.at)
        #expect(kept.map(\.path) == ["crm/decisions/org-dec00001.json"])
        // A vault whose Done stage is marked moves the item there.
        files["crm/stages.json"] = Data(Self.stagesDone.utf8)
        v = WebCRM(files: files)

        let out = try v.answerFiles(org: "org-dec00001", option: "yes", note: "go", by: "Owner A", at: Self.at)
        #expect(out.map(\.path) == ["crm/decisions/org-dec00001.json", "crm/leads/org-dec00001.json"])
        #expect(out[0].record["answer"] == .object([("option", .string("yes")), ("note", .string("go")), ("by", .string("Owner A")), ("at", .string(Self.at))]))
        #expect(out[1].record["stage"]?.string == "won")
        #expect(out[1].record["next_step"]?.string?.hasPrefix("Decided: Yes, rotate") == true)
        #expect(out[1].text == """
        {
          "schema": "crm.lead/1",
          "org": "org-dec00001",
          "stage": "won",
          "owner": "Owner A",
          "updated_at": "2026-12-01T03:00:00Z",
          "next_step": "Decided: Yes, rotate (a new lane)"
        }

        """)
        for f in out { files[f.path] = f.data }
        v = WebCRM(files: files)
        #expect(v.checkDecision(try #require(v.decision(for: "org-dec00001"))) == [])
        #expect(v.decisionGraph(org: "org-dec00001")?.answered == true)

        #expect(throws: WebCRM.Problem.refused("unknown option maybe")) {
            try v.answerFiles(org: "org-dec00001", option: "maybe", by: "Owner A", at: Self.at)
        }
        files["crm/decisions/org-dec00001.json"] = Data(#"{"schema":"crm.decision/1","org":"org-dec00001","question":"Rotate the key?","recommendation":"later","options":[{"id":"yes","label":"Y"}]}"#.utf8)
        v = WebCRM(files: files)
        let bad = v.checkDecision(try #require(v.decision(for: "org-dec00001")))
        #expect(bad.contains { $0.contains("2 to 6 options") })
        #expect(bad.contains { $0.contains("the recommendation is not an option") })
    }

    @Test func theMadeUpDecisionReadsAndChecks() throws {
        let v = WebCRM(files: MadeUpDecision.data)
        #expect(v.synthetic)
        let d = try #require(v.decision(for: "o03"))
        #expect(v.checkDecision(d) == [])
        #expect(d["options"]?.array?.compactMap { $0["id"]?.string } == ["yes", "no", "later"])
        let graph = try #require(v.decisionGraph(org: "o03"))
        #expect(graph.name == "Example Security (demo)")
        #expect(graph.owner == "Owner B")
        #expect(graph.blocks.map(\.name) == ["Hugo Brandt", "Inês Costa"])
        #expect(!graph.answered)
    }

    @Test func answeringKeepsTheFileAsTheWebCRMWritesIt() throws {
        let v = WebCRM(files: Self.madeUpDone)
        let original = try #require(MadeUpDecision.files["crm/decisions/o03.json"])
        // Read and written back unchanged, byte for byte (the file came from JSON.stringify(d, null, 2)).
        #expect(try OrderedJSON.parse(original).stringified() == original.trimmingCharacters(in: .newlines))

        let out = try v.answerFiles(org: "o03", option: "yes", note: "go", by: "Owner A", at: Self.at)
        let answered = out[0].text
        // Recorded by cl-1.conductor.crm from crm.mjs answerFiles on twin.json, 1 December 2026: 1074 and 236 characters.
        // (Then the demo's won stage moved the lead; since patch B2 that needs "done": true, as here and in m330f3fd.)
        #expect(answered.utf16.count == 1074)
        #expect(out[1].text.utf16.count == 236)
        #expect(answered.hasPrefix(String(original.dropLast(original.hasSuffix("\n}") ? 2 : 1))))
        #expect(answered.hasSuffix("""
          "due": "2026-11-25",
          "answer": {
            "option": "yes",
            "note": "go",
            "by": "Owner A",
            "at": "2026-12-01T03:00:00Z"
          }
        }

        """))
        #expect(out[1].text == """
        {
          "schema": "crm.lead/1",
          "synthetic": true,
          "org": "o03",
          "stage": "won",
          "owner": "Owner B",
          "next_step": "Decided: Yes, offer the pilot (Owner B sends the pilot terms this week)",
          "updated_at": "2026-12-01T03:00:00Z"
        }

        """)
    }

    @Test func theDemoAsItIsWritesOnlyTheDecision() throws {
        // twin.json's stages mark none done, so answering there leaves the lead alone (patch B2).
        let v = WebCRM(files: MadeUpDecision.data)
        let out = try v.answerFiles(org: "o03", option: "yes", note: "go", by: "Owner A", at: Self.at)
        #expect(out.map(\.path) == ["crm/decisions/o03.json"])
        #expect(out[0].text.utf16.count == 1074)
    }

    @Test func twoDoneStagesAreAProblem() {
        var f = MadeUpDecision.data
        f["crm/stages.json"] = Data(#"{"stages":[{"id":"won","name":"Won","done":true},{"id":"parked","name":"Parked","done":true}]}"#.utf8)
        #expect(WebCRM(files: f).stageProblems == ["stages: more than one stage marked done"])
        #expect(WebCRM(files: Self.madeUpDone).stageProblems == [])
    }

    @Test func aTaskDecisionIsShownButNotAnsweredHere() throws {
        var f = Self.madeUpDone
        f["crm/tasks/org-task0006.json"] = Data(#"{"schema":"crm.task/1","id":"org-task0006","title":"Line the iOS app up","stage":"working","owner":"Owner A"}"#.utf8)
        f["crm/decisions/org-task0006.json"] = Data(#"{"schema":"crm.decision/1","task":"org-task0006","question":"Ship it?","options":[{"id":"yes","label":"Yes"},{"id":"no","label":"No"}]}"#.utf8)
        let v = WebCRM(files: f)
        let d = try #require(v.decision(for: "org-task0006"))
        #expect(WebCRM.isTaskDecision(d))
        #expect(v.checkDecision(d) == [])
        #expect(v.decisionGraph(org: "org-task0006")?.name == "Line the iOS app up")
        #expect(throws: WebCRM.Problem.refused("a decision about a task: answer it on the web CRM for now")) {
            try v.answerFiles(org: "org-task0006", option: "yes", by: "A", at: Self.at)
        }
        let both = try OrderedJSON.parse(#"{"schema":"crm.decision/1","org":"o03","task":"org-task0006","question":"Q","options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]}"#)
        #expect(v.checkDecision(both).contains("decision org-task0006: about a company or a task, not both"))
    }

    @Test func fractionalTimesAreWrittenToTheSecond() throws {
        let v = WebCRM(files: Self.madeUpDone)
        let out = try v.answerFiles(org: "o03", option: "no", by: "A", at: "2026-12-01T13:05:00.123Z")
        #expect(out[0].record["answer"]?["at"]?.string == "2026-12-01T13:05:00Z")
        #expect(out[1].record["updated_at"]?.string == "2026-12-01T13:05:00Z")
    }

    @Test func anAnswerWithNoNoteHasNoNote() throws {
        let v = WebCRM(files: Self.madeUpDone)
        let out = try v.answerFiles(org: "o03", option: "later", note: "   ", by: "Dinis Cruz", at: "2026-12-01T13:05:00Z")
        #expect(out[0].record["answer"] == .object([("option", .string("later")), ("by", .string("Dinis Cruz")), ("at", .string("2026-12-01T13:05:00Z"))]))
        #expect(out[1].record["next_step"]?.string == "Decided: Ask again in January (the lead waits)")
        #expect(throws: WebCRM.Problem.refused("an answer needs who gave it")) { try v.answerFiles(org: "o03", option: "yes", by: "", at: Self.at) }
        #expect(throws: WebCRM.Problem.refused("needs the time, as an ISO time")) { try v.answerFiles(org: "o03", option: "yes", by: "A", at: "today") }
        #expect(throws: WebCRM.Problem.refused("no decision for o01")) { try v.answerFiles(org: "o01", option: "yes", by: "A", at: Self.at) }
    }

    @Test func theFolderWinsOverTheFlatFile() {
        let files = [
            "people/p1.json": Data(#"{"id":"p1","name":"Flat"}"#.utf8),
            "people/p1/person.json": Data(#"{"id":"p1","name":"Folder"}"#.utf8),
            "people/p1/notes/a.json": Data(#"{"id":"x","name":"Not a record"}"#.utf8),
            "people/p2/person.json": Data(#"{"id":"p2","name":"Two"}"#.utf8),
        ]
        let v = WebCRM(files: files)
        #expect(v.people.compactMap { $0["name"]?.string } == ["Folder", "Two"])
    }

    @Test func orderedJSONWritesAsJavaScriptDoes() throws {
        let text = #"{"b":1,"a":[],"c":{},"d":[1,2.5,"x\"y\\z\n\u0001é"],"e":null,"f":true}"#
        let v = try OrderedJSON.parse(text)
        #expect(v.stringified() == """
        {
          "b": 1,
          "a": [],
          "c": {},
          "d": [
            1,
            2.5,
            "x\\"y\\\\z\\n\\u0001é"
          ],
          "e": null,
          "f": true
        }
        """)
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse("{\"a\":}") }
        #expect(WebCRM.slice("ab😀c", 3) == "ab")
    }
}

/// Answering through the engine, against a vault in a folder (the server's layout), as on a device.
@MainActor
struct TeamVaultTests {
    func temporary(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "crm-team-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aDecisionIsAnsweredInTheVault() async throws {
        let server = try temporary("server")
        let transport = FolderVaultTransport(root: server)
        let signer = SoftwareCommitSigner()
        let created = try await VaultCreate.create(signer: signer, accessToken: nil, writer: transport)
        let seed = SGitVault(address: VaultAddress(vaultId: created.key.vaultId), readKey: created.key.readKey,
                             cache: try temporary("seed"), log: VaultTrafficLog(), transport: transport)
        _ = try await seed.commit(WebCRMTests.madeUpDone.mapValues { Optional($0) }, message: "Made-up decision", branch: "current",
                                  signer: signer, writeKey: try #require(created.key.writeKey), accessToken: nil, writer: transport)

        let store = MemoryStore()
        let team = TeamVault(store: store, remote: transport, cacheRoot: try temporary("cache"))
        try await team.open(keyText: created.keyText)
        #expect(team.vaultID == created.key.vaultId)
        #expect(team.canWrite)
        #expect(team.decisions.map(\.decisionKey) == ["o03"])

        let commit = try await team.answer(org: "o03", option: "no", note: "", by: "Owner A",
                                           at: ISO8601DateFormatter().date(from: "2026-12-01T13:00:00Z")!)
        #expect(!commit.isEmpty)
        #expect(team.decisions.first?.answerLabel == "No")

        // Another device reads the same answer back, and the lead moved to Done.
        let other = TeamVault(store: MemoryStore(), remote: transport, cacheRoot: try temporary("cache2"))
        try await other.open(keyText: created.keyText)
        #expect(other.crm.decision(for: "o03")?["answer"]?["by"]?.string == "Owner A")
        #expect(other.crm.lead("o03")?["stage"]?.string == "won")
        #expect(other.crm.lead("o03")?["next_step"]?.string == "Decided: No (park the lead and say why)")

        // The key was kept on the first device only; forgetting removes it.
        #expect(team.hasSavedKey)
        team.forget()
        #expect(!team.hasSavedKey)
    }

    @Test func theMadeUpDecisionWritesNothing() async throws {
        let team = TeamVault(store: MemoryStore(), remote: FolderVaultTransport(root: try temporary("none")), cacheRoot: try temporary("c"))
        team.openMadeUp()
        #expect(team.madeUp && team.canWrite)
        #expect(try await team.answer(org: "o03", option: "yes", note: "", by: "Me") == "made-up")
        #expect(team.decisions.first?.answerLabel == "Yes, offer the pilot")
        #expect(!team.hasSavedKey)
    }

    @Test func aReadKeyCannotAnswer() async throws {
        let server = try temporary("server")
        let transport = FolderVaultTransport(root: server)
        let signer = SoftwareCommitSigner()
        let created = try await VaultCreate.create(signer: signer, accessToken: nil, writer: transport)
        let seed = SGitVault(address: VaultAddress(vaultId: created.key.vaultId), readKey: created.key.readKey,
                             cache: try temporary("seed"), log: VaultTrafficLog(), transport: transport)
        _ = try await seed.commit(MadeUpDecision.data.mapValues { Optional($0) }, message: "Made-up decision", branch: "current",
                                  signer: signer, writeKey: try #require(created.key.writeKey), accessToken: nil, writer: transport)
        let team = TeamVault(store: MemoryStore(), remote: transport, cacheRoot: try temporary("cache"))
        try await team.open(keyText: created.key.exportReadKey())
        #expect(!team.canWrite)
        await #expect(throws: TeamVault.Problem.readOnly) { try await team.answer(org: "o03", option: "yes", note: "", by: "Me") }
    }
}

/// The device key's fingerprint, as the web CRM computes it (pki.sgit.ai keys.js fingerprint), on cl-1.crm.design's
/// public signing key (SovereignWebsite/Site__Agent__Design site/keys/cl-1.crm.design.json).
struct DeviceFingerprintTests {
    @Test func matchesTheWebForAPublicKey() {
        let pem = """
        -----BEGIN PUBLIC KEY-----
        MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEzPpmglosXMiGdBL6ZP8VJ5gxp9OT
        VGUYYcLb+Ab1qke833fIvlM3elVmYjQWQHMn09I5qXkozJDybSuMCCt6RA==
        -----END PUBLIC KEY-----
        """
        #expect(TeamVault.signingFingerprint(pem: pem) == "sha256:31457c5ac145651e")
        #expect(TeamVault.signingFingerprint(pem: "not a key") == nil)
    }

    @MainActor @Test func aDeviceHasOneStableFingerprint() throws {
        let team = TeamVault(store: MemoryStore())
        let fp = try #require(team.deviceFingerprint)
        #expect(fp.range(of: #"^sha256:[0-9a-f]{16}$"#, options: .regularExpression) != nil)
        #expect(team.deviceFingerprint == fp)
    }
}

extension DeviceFingerprintTests {
    @Test func theQRCarriesThePublicKeyInTheAgreedShape() throws {
        let pem = """
        -----BEGIN PUBLIC KEY-----
        MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEzPpmglosXMiGdBL6ZP8VJ5gxp9OT
        VGUYYcLb+Ab1qke833fIvlM3elVmYjQWQHMn09I5qXkozJDybSuMCCt6RA==
        -----END PUBLIC KEY-----
        """
        let text = try #require(TeamVault.deviceQRText(pem: pem, label: "Owner A's iPad"))
        #expect(text == #"{"v":1,"kind":"crm/device-key/v1","fp":"sha256:31457c5ac145651e","label":"Owner A's iPad","sign":"MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEzPpmglosXMiGdBL6ZP8VJ5gxp9OTVGUYYcLb-Ab1qke833fIvlM3elVmYjQWQHMn09I5qXkozJDybSuMCCt6RA"}"#)
    }
}
