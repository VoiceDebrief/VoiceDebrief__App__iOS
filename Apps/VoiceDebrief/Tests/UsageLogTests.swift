import Foundation
import Testing
@testable import VoiceDebrief

/// The activity log that "Share logs" hands out: facts with times, and a file that survives a restart.
@MainActor
struct UsageLogTests {
    private func temporaryLog() -> UsageLog {
        UsageLog(file: FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID().uuidString).json"))
    }

    @Test func textHasTheHeaderAndOneLinePerEvent() {
        let log = temporaryLog()
        log.action("record.started", detail: "locale en-GB")
        log.screen("record", seconds: 3.25)
        let text = log.text(app: "0.1.200 (200)", device: "iPad15,7", system: "Version 26.0")
        #expect(text.contains("App 0.1.200 (200)"))
        #expect(text.contains("Device iPad15,7"))
        #expect(text.contains("Events 2"))
        #expect(text.contains("action record.started | locale en-GB"))
        #expect(text.contains("screen record 3.2s") || text.contains("screen record 3.3s"))
        #expect(text.split(separator: "\n").count == 7 + 2)
    }

    @Test func anErrorIsReportedAsFactsNotItsMessage() {
        let error = NSError(domain: "Test", code: 7, userInfo: [NSLocalizedDescriptionKey: "could not open my secret file.m4a"])
        let facts = UsageLog.facts(of: error)
        #expect(facts.contains("Test 7"))
        #expect(!facts.contains("secret"))
    }

    @Test func theDetailIsKeptWhenTheLogIsWrittenAndReadBack() {
        let file = FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID().uuidString).json")
        let log = UsageLog(file: file)
        log.action("send.sent.try1", detail: "3 parts")
        log.flush()
        let again = UsageLog(file: file)
        #expect(again.events.count == 1)
        #expect(again.events.first?.detail == "3 parts")
    }

    @Test func aLogWrittenBeforeDetailExistedStillOpens() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID().uuidString).json")
        try Data(#"[{"at":"2026-11-14T10:00:00Z","kind":"action","name":"record.start"}]"#.utf8).write(to: file)
        let log = UsageLog(file: file)
        #expect(log.events.count == 1)
        #expect(log.events.first?.detail == nil)
    }
}
