import Foundation
import Testing
@testable import VoiceDebrief

/// Answers as the service gives them (`services/online-debrief/src/handler.mjs`), with a status.
private struct Answer: OnlineTransport {
    let status: Int
    let json: String
    func post(_ body: Data) async throws -> (status: Int, data: Data) { (status, Data(json.utf8)) }
}

@Suite("How many online uses are left")
struct OnlineAllowanceTests {
    private static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text) ?? Date(timeIntervalSince1970: 0) }

    private static func defaults(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        OnlineDebriefConsent.accept(defaults)
        return defaults
    }

    private static func held(_ defaults: UserDefaults) -> Data { defaults.data(forKey: OnlineAllowance.key) ?? Data() }

    @Test func nothingIsSaidBeforeTheServiceHasAnswered() {
        let defaults = Self.defaults("vd.test.allowanceNone")
        #expect(OnlineAllowance.line(Self.held(defaults)) == nil)
        OnlineAllowance.record(used: nil, of: nil, at: Date(), in: defaults)
        #expect(OnlineAllowance.line(Self.held(defaults)) == nil)
    }

    @Test func theCountIsForTheUTCMonthItWasGivenIn() {
        let defaults = Self.defaults("vd.test.allowanceMonth")
        let asked = Self.date("2026-12-31T23:30:00Z")
        OnlineAllowance.record(used: 18, of: 30, at: asked, in: defaults)
        let data = Self.held(defaults)
        #expect(OnlineAllowance.line(data, now: asked)?.hasPrefix("12 of 30 left this month") == true)
        // A new month, before its first answer: only the number a month.
        let later = OnlineAllowance.line(data, now: Self.date("2027-01-01T00:10:00Z")) ?? ""
        #expect(later.hasPrefix("30 online uses a month") && !later.contains("left this month"))
        // A late answer from the old month does not take the new one's place.
        OnlineAllowance.record(used: 1, of: 30, at: Self.date("2027-01-02T10:00:00Z"), in: defaults)
        OnlineAllowance.record(used: 19, of: 30, at: asked, in: defaults)
        #expect(OnlineAllowance.read(Self.held(defaults))?.used == 1)
    }

    @Test func noneLeftSaysWhenTheyComeBackAndIsNeverNegative() {
        let defaults = Self.defaults("vd.test.allowanceOver")
        let asked = Self.date("2026-12-27T12:00:00Z")
        OnlineAllowance.record(used: 31, of: 30, at: asked, in: defaults)
        let data = Self.held(defaults)
        #expect(OnlineAllowance.read(data)?.left == 0)
        let line = OnlineAllowance.noneLeft(data, now: asked) ?? ""
        #expect(line.contains("on 1 January") && line.contains("Recording and transcripts go on as before."))
        #expect(OnlineAllowance.line(data, now: asked) == line)
        #expect(OnlineAllowance.noneLeft(data, now: Self.date("2027-01-01T00:00:01Z")) == nil)
    }

    @Test func anAnswersNumbersAreKept() async throws {
        let defaults = Self.defaults("vd.test.allowanceAnswer")
        _ = try await OnlineDebrief.respond(to: "invented transcript text",
                                            transport: Answer(status: 200, json: #"{"text":"- a","used":1,"of":30}"#),
                                            defaults: defaults)
        #expect(OnlineAllowance.read(Self.held(defaults))?.left == 29)
    }

    @Test func aRefusalForTheAllowanceLeavesNoneAndAStaleCountBlocksNothing() async throws {
        let defaults = Self.defaults("vd.test.allowanceRefused")
        let refused = Answer(status: 429, json: #"{"reason":"allowance","limit":30}"#)
        await #expect(throws: OnlineDebriefError.allowanceUsed(30)) {
            _ = try await OnlineDebrief.respond(to: "invented transcript text", transport: refused, defaults: defaults)
        }
        #expect(OnlineAllowance.read(Self.held(defaults))?.left == 0)
        // Another try still goes, and its answer is believed.
        _ = try await OnlineDebrief.respond(to: "invented transcript text",
                                            transport: Answer(status: 200, json: #"{"text":"- a","used":3,"of":30}"#),
                                            defaults: defaults)
        #expect(OnlineAllowance.read(Self.held(defaults))?.left == 27)
    }

    @Test func aBusyDayLeavesTheCountAsItWas() async {
        let defaults = Self.defaults("vd.test.allowanceBusy")
        await #expect(throws: OnlineDebriefError.busy) {
            _ = try await OnlineDebrief.respond(to: "invented transcript text",
                                                transport: Answer(status: 429, json: #"{"reason":"busy"}"#),
                                                defaults: defaults)
        }
        #expect(Self.held(defaults).isEmpty)
    }

    /// A long note is read in parts: each part is a request, and the service's count goes up by each.
    @Test func partsUseOneEach() async throws {
        let defaults = Self.defaults("vd.test.allowanceParts")
        for used in 1...3 {
            _ = try await OnlineDebrief.respond(to: "invented part of a long note",
                                                transport: Answer(status: 200, json: #"{"text":"- a","used":\#(used),"of":30}"#),
                                                defaults: defaults)
        }
        #expect(OnlineAllowance.read(Self.held(defaults))?.left == 27)
        #expect(OnlineAllowance.line(Self.held(defaults))?.contains("a long note uses more than one") == true)
    }
}
