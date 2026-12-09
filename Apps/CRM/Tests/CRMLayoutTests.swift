import Foundation
import Testing
@testable import CRM

/// Which sections a person sees (cl-1.crm.design's rules, crm.mjs sectionsFor), on made-up vaults.
struct CRMLayoutTests {
    static let fp = "sha256:31457c5ac145651e"

    static func files(person: String? = nil, ux: String? = nil, manifest: String = #"{"schema":"crm.vault/1","synthetic":true}"#) -> [String: Data] {
        var f = WebCRMTests.madeUpDone
        f["manifest.json"] = Data(manifest.utf8)
        if let person { f["people/person-owner01/person.json"] = Data(person.utf8) }
        if let ux { f["ux/person-owner01.json"] = Data(ux.utf8) }
        return f
    }

    static let owner = #"{"schema":"crm.person/1","id":"person-owner01","name":"Owner A (made up)","type":"team","role":"Instructs","keys":[{"fp":"sha256:31457c5ac145651e","kind":"ios","label":"Owner A's iPad","added_at":"2026-12-01T15:00:00Z"}]}"#

    @Test func sectionsForIsCrmMjs() {
        #expect(CRMLayout.sectionsFor(nil).map(\.id) == CRMLayout.defaultSections)
        let m = try! OrderedJSON.parse(#"{"sections":[{"id":"board","title":"  Our deals  "},{"id":"moon"},{"id":"board"},{"id":"today"}]}"#)
        #expect(CRMLayout.sectionsFor(m).map(\.id) == ["board", "today"])
        #expect(CRMLayout.sectionsFor(m).map(\.title) == ["Our deals", "Today"])
    }

    @Test func anUnknownDeviceGetsTheMemberLayout() {
        let l = CRMLayout.make(crm: WebCRM(files: Self.files()), fingerprint: Self.fp)
        #expect(l.person == nil)
        #expect(l.profile == "member")
        #expect(!l.main.map(\.id).contains("import"))
        #expect(l.more.map(\.id) == ["hot", "import", "threads"])
        #expect(l.main.last?.id == "decisions")
        #expect(l.feature("ask"))
    }

    @Test func theOwnerSeesDecisionsFirst() {
        let l = CRMLayout.make(crm: WebCRM(files: Self.files(person: Self.owner)), fingerprint: Self.fp)
        #expect(l.person == "person-owner01")
        #expect(l.profile == "owner")
        #expect(l.home == "decisions")
        #expect(l.main.first?.id == "decisions")
        #expect(l.more.isEmpty)
        #expect(!l.fromFile)
    }

    @Test func aLayoutFileNarrowsTheSections() {
        let ux = #"{"schema":"crm.ux/1","person":"person-owner01","profile":"owner","home":"decisions","sections":["decisions","today","board","people","moon"],"features":{"ask":false}}"#
        let l = CRMLayout.make(crm: WebCRM(files: Self.files(person: Self.owner, ux: ux)), fingerprint: Self.fp)
        #expect(l.fromFile)
        #expect(l.main.map(\.id) == ["decisions", "today", "board", "people"])
        #expect(l.more.map(\.id) == ["hot", "follow-ups", "contacts", "outbox", "import", "threads"])
        #expect(!l.feature("ask"))
        #expect(l.main.first { $0.id == "board" }?.webURL.absoluteString == "https://crm.tool.sovereignweb.site/app/#/board")
        #expect(l.main.first?.native == true)
    }

    @Test func aFileForOtherKeysIsIgnored() {
        let ux = #"{"schema":"crm.ux/1","person":"person-owner01","applies_to_keys":["sha256:0000000000000000"],"sections":["today"]}"#
        let l = CRMLayout.make(crm: WebCRM(files: Self.files(person: Self.owner, ux: ux)), fingerprint: Self.fp)
        #expect(!l.fromFile)
        #expect(l.profile == "owner")
    }
}
