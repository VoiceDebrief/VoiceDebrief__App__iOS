import Foundation
import Testing
@testable import CRM

/// The tools Apple's model may call, checked without a model on the made-up decision o03 (the web CRM's demo).
struct CRMAskTests {
    static let now = ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z")!
    var box: CRMAskToolbox { CRMAskToolbox(crm: WebCRM(files: WebCRMTests.madeUpDone), now: Self.now) }

    @Test func theSummarySaysWhatWaits() {
        let s = box.summary()
        #expect(s.ok)
        #expect(s.text.contains("made-up data only"))
        #expect(s.text.contains("1 company and 2 people."))
        #expect(s.text.contains("Leads by stage: 1 New."))
        #expect(s.text.contains("1 decision waits for an answer."))
        #expect(s.text.contains("Today is 2026-12-01."))
        #expect(!s.text.contains("overdue"))
    }

    @Test func theBoardByStage() {
        #expect(box.board(stage: "").text == "Example Security (demo): New; owner Owner B; next step: Find the right person; due 2026-12-03")
        #expect(box.board(stage: "new").text.hasPrefix("Example Security (demo)"))
        #expect(box.board(stage: "Proposal").text == "No company is at that stage.")
        #expect(!box.board(stage: "Moon").ok)
    }

    @Test func overdueAndDue() {
        let later = CRMAskToolbox(crm: WebCRM(files: WebCRMTests.madeUpDone), now: ISO8601DateFormatter().date(from: "2026-12-05T09:00:00Z")!)
        #expect(later.summary().text.contains("1 next step is overdue."))
        #expect(later.board(stage: "").text.hasSuffix("due 2026-12-03 (overdue)"))
        #expect(box.due(days: 1).text == "Nothing is due in the next 1 day.")
        #expect(box.due(days: 2).text.hasPrefix("Example Security (demo)"))
    }

    @Test func aCompanyAndItsPeople() {
        let c = box.company("example security")
        #expect(c.ok)
        #expect(c.text.contains("kind: prospect"))
        #expect(c.text.contains("person: Hugo Brandt, CTO"))
        #expect(c.text.contains("person: Inês Costa, CISO"))
        #expect(c.text.contains("decision: Offer Example Security (demo) a four-week pilot? (waiting for an answer)"))
        #expect(!box.company("nobody").ok)
    }

    @Test func decisionsAndOneDecision() {
        #expect(box.decisions(openOnly: true).text.hasPrefix("o03: Offer Example Security (demo) a four-week pilot? [Yes, offer the pilot / No / Ask again in January] recommended: Yes, offer the pilot"))
        let d = box.decision("o03")
        #expect(d.text.contains("why: They asked twice"))
        #expect(d.text.contains("waiting on it: Hugo Brandt, Inês Costa"))
        #expect(d.text.hasSuffix("Not answered yet."))
        #expect(box.decision("pilot").ok)
        #expect(!box.decision("zzz").ok)
    }

    @Test func aPersonByName() {
        #expect(box.findPerson("inês").text == "Inês Costa, CISO at Example Security (demo); met at Web Summit 2026")
        #expect(box.findPerson("zoe").text == "Nobody called zoe.")
        #expect(box.findPerson("ines").text == box.findPerson("inês").text)
    }

    @Test func answeredDecisionsAreNotWaiting() throws {
        var files = WebCRMTests.madeUpDone
        for f in try WebCRM(files: files).answerFiles(org: "o03", option: "no", by: "Owner A", at: "2026-12-01T10:00:00Z") { files[f.path] = f.data }
        let b = CRMAskToolbox(crm: WebCRM(files: files), now: Self.now)
        #expect(b.summary().text.contains("No decision waits for an answer."))
        #expect(b.decisions(openOnly: true).text == "No decision waits for an answer.")
        #expect(b.decisions(openOnly: false).text.hasSuffix("answered No by Owner A"))
    }

    @Test func anAnsweredDecisionSaysWhenAndWhy() throws {
        var files = WebCRMTests.madeUpDone
        for f in try WebCRM(files: files).answerFiles(org: "o03", option: "later", note: "after the holidays", by: "Owner A", at: "2026-12-01T10:00:00Z") { files[f.path] = f.data }
        let b = CRMAskToolbox(crm: WebCRM(files: files), now: Self.now)
        #expect(b.decision("o03").text.hasSuffix("Answered Ask again in January by Owner A on 2026-12-01: after the holidays."))
    }

    @Test func secretsAreHidden() {
        let pem = String(repeating: "-", count: 5)
        #expect(CRMAskToolbox.unsecret("key \(pem)BEGIN PRIVATE KEY\(pem)\nabc\n\(pem)END PRIVATE KEY\(pem) end") == "key [hidden] end")
        #expect(CRMAskToolbox.unsecret("vault sgit_private_vault_" + "abcdefgh12:xyz here") == "vault [hidden] here")
        #expect(CRMAskToolbox.unsecret("token gh" + "p_" + String(repeating: "a", count: 36)) == "token [hidden]")
        #expect(CRMAskToolbox.unsecret("nothing secret, Inês") == "nothing secret, Inês")
    }

    @Test func longListsAreCappedAtFortyRows() {
        var files: [String: Data] = ["crm/stages.json": Data(WebCRMTests.stagesDone.utf8)]
        for i in 1...45 {
            let id = String(format: "c%02d", i)
            files["orgs/\(id).json"] = Data(#"{"schema":"crm.org/1","id":"\#(id)","name":"Company \#(id) (made up)"}"#.utf8)
            files["crm/leads/\(id).json"] = Data(#"{"schema":"crm.lead/1","org":"\#(id)","stage":"new","owner":"Owner A"}"#.utf8)
        }
        let text = CRMAskToolbox(crm: WebCRM(files: files), now: Self.now).board(stage: "").text
        let rows = text.split(separator: "\n")
        #expect(rows.count == 41)
        #expect(rows.last == "and 5 more.")
        #expect(text.utf16.count <= CRMAskToolbox.maxCharacters)
        #expect(CRMAskToolbox(crm: WebCRM(files: [:]), now: Self.now).board(stage: "").text == "No company is on the board.")
    }

    @Test func theGreetingNamesThePerson() {
        #expect(CRMAsk.greeting(name: "Dinis").hasPrefix("Greet Dinis"))
        #expect(CRMAsk.greeting(name: " ").hasPrefix("Greet the person"))
    }
}

/// The shared fixture with the browser's Ask panel (cl-1.crm.llm): the same 25 calls on the same made-up vaults
/// must give the same text, word for word, in both.
struct AgentToolsFixtureTests {
    static func vault(_ text: String) throws -> WebCRM {
        let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let files = try #require(json["files"] as? [String: String])
        return WebCRM(files: files.mapValues { Data($0.utf8) })
    }

    @Test func everyCallGivesTheBrowsersText() throws {
        let expected = try #require(try JSONSerialization.jsonObject(with: Data(AgentToolsFixture.expected.utf8)) as? [String: Any])
        let nowText = try #require(expected["now"] as? String)
        let now = try #require(ISO8601DateFormatter().date(from: nowText))
        let vaults = ["vault-o03.json": try Self.vault(AgentToolsFixture.vaultO03), "vault-many.json": try Self.vault(AgentToolsFixture.vaultMany)]
        let calls = try #require(expected["calls"] as? [[String: Any]])
        #expect(calls.count == 25)
        for call in calls {
            let box = CRMAskToolbox(crm: try #require(vaults[call["vault"] as? String ?? ""]), now: now)
            let args = call["args"] as? [String: Any] ?? [:]
            let tool = call["tool"] as? String ?? ""
            let text: String
            switch tool {
            case "crm_summary": text = box.summary().text
            case "board": text = box.board(stage: args["stage"] as? String ?? "").text
            case "company": text = box.company(args["name_or_id"] as? String ?? "").text
            case "decisions": text = box.decisions(openOnly: args["open_only"] as? Bool ?? false).text
            case "decision": text = box.decision(args["id"] as? String ?? "").text
            case "find_person": text = box.findPerson(args["name"] as? String ?? "").text
            case "due": text = box.due(days: args["days"] as? Int ?? 0).text
            default: Issue.record("unknown tool \(tool)"); continue
            }
            #expect(text == call["text"] as? String, "\(call["vault"] ?? "") \(tool) \(args)")
        }
    }
}

extension CRMAskTests {
    @Test func aRecordReplaysAgainstTheCRMAsItIsNow() throws {
        let calls = [CRMAskCall(id: 1, name: "decisions", arguments: "true", result: box.decisions(openOnly: true).text, ok: true),
                     CRMAskCall(id: 2, name: "due", arguments: "2", result: box.due(days: 2).text, ok: true),
                     CRMAskCall(id: 3, name: "moon", arguments: "", result: "?", ok: true)]
        let record = CRMAskRecord(question: "What waits?", answer: "", calls: calls)
        #expect(box.replay(record).map(\.same) == [true, true, false])

        var files = WebCRMTests.madeUpDone
        for f in try WebCRM(files: files).answerFiles(org: "o03", option: "no", by: "Owner A", at: "2026-12-01T10:00:00Z") { files[f.path] = f.data }
        let later = CRMAskToolbox(crm: WebCRM(files: files), now: Self.now).replay(record)
        #expect(later.map(\.same) == [false, false, false])
        #expect(later[0].result == "No decision waits for an answer.")
        #expect(later[2].result == "There is no tool called moon.")
    }
}
