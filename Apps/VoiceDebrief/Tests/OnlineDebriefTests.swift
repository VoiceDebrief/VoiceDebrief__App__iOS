import Foundation
import Testing
@testable import VoiceDebrief

/// A transport that counts what is sent and answers with a fixed reply.
private final class CountingTransport: OnlineTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []
    let status: Int
    let reply: Data
    init(status: Int = 200, reply: String = ###"{"text":"## Key points\n- x"}"###) {
        self.status = status
        self.reply = Data(reply.utf8)
    }
    var sent: [Data] { lock.lock(); defer { lock.unlock() }; return bodies }
    func post(_ body: Data) async throws -> (status: Int, data: Data) {
        lock.lock(); bodies.append(body); lock.unlock()
        return (status, reply)
    }
}

private func freshDefaults(_ name: String) -> UserDefaults {
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

struct OnlineDebriefTests {
    @Test func theTierOrderIsAppleThenOnlineThenNone() {
        let apple = DebriefTierRule.choose(appleContext: 4096, appleReason: "", localDownloaded: false, localLoaded: false,
                                           availableMemory: nil, onlineReady: true)
        #expect(apple.tier == .apple)
        let online = DebriefTierRule.choose(appleContext: nil, appleReason: "No Apple Intelligence.", localDownloaded: false,
                                            localLoaded: false, availableMemory: nil, onlineReady: true)
        #expect(online.tier == .online)
        #expect(online.contextSize == OnlineDebriefFacts.contextSize)
        let off = DebriefTierRule.choose(appleContext: nil, appleReason: "No Apple Intelligence.", localDownloaded: false,
                                         localLoaded: false, availableMemory: nil)
        #expect(off.tier == .none)
    }

    @Test func consentIsOffByDefaultAndStaleWhenTheWordsChange() {
        let defaults = freshDefaults("vd.test.onlineConsent")
        #expect(!OnlineDebriefConsent.isCurrent(defaults))
        OnlineDebriefConsent.accept(defaults)
        #expect(OnlineDebriefConsent.isCurrent(defaults))
        defaults.set(OnlineDebriefFacts.consentVersion - 1, forKey: OnlineDebriefConsent.versionKey)
        #expect(!OnlineDebriefConsent.isCurrent(defaults))
        OnlineDebriefConsent.accept(defaults)
        OnlineDebriefConsent.withdraw(defaults)
        #expect(!OnlineDebriefConsent.isCurrent(defaults))
    }

    @Test func aYesToTheOldWordingIsAskedAgainAndSendsNothingMeanwhile() async {
        let defaults = freshDefaults("vd.test.onlineLapsed")
        #expect(!OnlineDebriefConsent.needsAskingAgain(defaults))
        defaults.set(true, forKey: OnlineDebriefConsent.enabledKey)
        defaults.set(2, forKey: OnlineDebriefConsent.versionKey)
        #expect(OnlineDebriefConsent.needsAskingAgain(defaults))
        #expect(!OnlineDebriefConsent.isCurrent(defaults))
        // The transport's address is never reached: the check comes first.
        await #expect(throws: OnlineDebriefError.notConsented) {
            _ = try await OnlineDebrief.respond(to: "invented", defaults: defaults)
        }
        OnlineDebriefConsent.withdraw(defaults)
        #expect(!OnlineDebriefConsent.needsAskingAgain(defaults))
    }

    @Test func theInstallIdIsStableAndSurvivesSwitchingOff() {
        let defaults = freshDefaults("vd.test.onlineInstall")
        let first = OnlineDebriefConsent.installId(defaults)
        #expect(UUID(uuidString: first) != nil)
        OnlineDebriefConsent.accept(defaults)
        OnlineDebriefConsent.withdraw(defaults)
        #expect(OnlineDebriefConsent.installId(defaults) == first)
    }

    @Test func nothingIsSentWithoutConsent() async {
        let defaults = freshDefaults("vd.test.onlineNoConsent")
        let transport = CountingTransport()
        await #expect(throws: OnlineDebriefError.notConsented) {
            _ = try await OnlineDebrief.respond(to: "a transcript of at least some length", transport: transport, defaults: defaults)
        }
        #expect(transport.sent.isEmpty)
    }

    @Test func withConsentOnlyTheIdAndThePromptAreSent() async throws {
        let defaults = freshDefaults("vd.test.onlineConsented")
        OnlineDebriefConsent.accept(defaults)
        let transport = CountingTransport()
        let reply = try await OnlineDebrief.respond(to: "Summarise: [00:00] hello there", transport: transport, defaults: defaults)
        #expect(reply.text.contains("## Key points"))
        #expect(transport.sent.count == 1)
        let object = try JSONSerialization.jsonObject(with: transport.sent[0]) as? [String: String]
        #expect(Set(object?.keys.map { $0 } ?? []) == ["installId", "prompt"])
        #expect(object?["prompt"] == "Summarise: [00:00] hello there")
    }

    @Test func theServiceReasonsBecomePlainErrors() {
        func decode(_ status: Int, _ json: String) -> OnlineDebriefError? {
            do { _ = try OnlineDebrief.decode(status: status, data: Data(json.utf8)); return nil }
            catch { return error as? OnlineDebriefError }
        }
        #expect(decode(429, #"{"reason":"allowance","limit":30}"#) == .allowanceUsed(30))
        #expect(decode(429, #"{"reason":"busy"}"#) == .busy)
        #expect(decode(403, #"{"reason":"disabled"}"#) == .switchedOff)
        #expect(decode(503, #"{"reason":"not_configured"}"#) == .switchedOff)
        #expect(decode(413, #"{"reason":"too_long"}"#) == .tooLong)
        #expect(decode(502, #"{"reason":"upstream"}"#) == .failed("the service said 502"))
        #expect(decode(200, #"{"text":"  "}"#) == .failed("an empty answer"))
    }

    @Test func anOnlineDebriefSaysWhoWroteItAndWhatWasSent() {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.debrief = "## Key points\n- x"
        run.modelTier = DebriefTier.online.rawValue
        #expect(run.markdown.contains(OnlineDebriefFacts.modelName))
        #expect(run.markdown.contains("only the transcript text was sent"))
        #expect(!run.markdown.contains("summarised on this device"))
    }

    @Test func theOnlineReachCanDebriefAndTheCaptionNamesWhatIsSent() {
        #expect(DebriefReach.online.canDebrief)
        #expect(OnlineDebriefConsent.sentLine(device: "iPad", sendsTranscript: false) == "Kept on this iPad. Not sent to a person.")
        #expect(OnlineDebriefConsent.sentLine(device: "iPad", sendsTranscript: true).contains("the transcript text, not the recording, is sent"))
    }

    @Test func theSheetNamesTheReceiversFromTheBuildFacts() {
        let message = OnlineDebriefConsent.sheetMessage
        #expect(message.contains(OnlineDebriefFacts.modelName))
        #expect(message.contains(OnlineDebriefFacts.providerName))
        #expect(message.contains(OnlineDebriefFacts.serviceName))
        #expect(message.contains("each new note") && message.contains("only when you press its button"))
        #expect(message.contains("recording is not sent to write the debrief"))
        #expect(!message.contains("never leaves"))
    }

    /// A real answer from the deployed service, recorded on 21 December 2026 from an invented note about leaflets.
    @Test func aRecordedRealServiceAnswerDecodesAndKeepsTheThreeHeadings() throws {
        let recorded = ###"{"text":"## Key points\n- The printer can produce 2,000 leaflets for £180 if the file is sent by Wednesday.\n- Sam still has to fix the map on the back of the leaflet.\n\n## Actions\n- [me] Email the printer tomorrow morning to confirm the price\n- [Sam] Fix the map on the back of the leaflet\n\n## In one sentence\nThe printer can produce 2,000 leaflets for £180 if the file arrives by Wednesday, pending a corrected map and price confirmation.","model":"anthropic/claude-haiku-5.5","provider":"Amazon Bedrock","inTokens":874,"outTokens":165,"used":1,"of":30}"###
        let reply = try OnlineDebrief.decode(status: 200, data: Data(recorded.utf8))
        #expect(DebriefPrompt.hasAllSections(reply.text))
        #expect(reply.model == "anthropic/claude-haiku-5.5")
        #expect(reply.used == 1 && reply.of == 30)
    }
}
