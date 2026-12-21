import Foundation
import Testing
@testable import VoiceDebrief

/// A transport that counts what is sent and answers with a fixed reply.
private final class CountingTransport: OnlineTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []
    let status: Int
    let reply: Data
    init(status: Int = 200, reply: String = #"{"text":"## Key points\n- x"}"#) {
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
        let defaults = freshDefaults("vd.test.onlineCaption")
        #expect(OnlineDebriefConsent.sentLine(device: "iPad", defaults: defaults) == "Kept on this iPad. Nothing is sent.")
        OnlineDebriefConsent.accept(defaults)
        #expect(OnlineDebriefConsent.sentLine(device: "iPad", defaults: defaults).contains("Only the transcript text is sent"))
    }

    @Test func theSheetNamesTheReceiversFromTheBuildFacts() {
        let message = OnlineDebriefConsent.sheetMessage
        #expect(message.contains(OnlineDebriefFacts.modelName))
        #expect(message.contains(OnlineDebriefFacts.providerName))
        #expect(message.contains("recording never leaves"))
    }
}
