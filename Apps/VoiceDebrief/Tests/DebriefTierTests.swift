import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Which model writes the debrief (issue 054)")
struct DebriefTierTests {
    private let plenty = 3_000_000_000

    @Test func applesModelWinsWhenItIsThere() {
        let choice = DebriefTierRule.choose(appleContext: 4096, appleReason: "Available", localDownloaded: true,
                                            localLoaded: false, availableMemory: plenty)
        #expect(choice.tier == .apple)
        #expect(choice.contextSize == 4096)
    }

    @Test func withoutApplesModelAndNoDownloadTheTranscriptStandsAndSaysWhatToDo() {
        let choice = DebriefTierRule.choose(appleContext: nil, appleReason: "This device does not support Apple Intelligence.",
                                            localDownloaded: false, localLoaded: false, availableMemory: plenty)
        #expect(choice.tier == .none)
        #expect(choice.contextSize == nil)
        #expect(choice.reason.contains("does not support Apple Intelligence"))
        #expect(choice.reason.contains("Settings, Diagnostics"))
    }

    @Test func theLocalModelStandsInWhenDownloaded() {
        let choice = DebriefTierRule.choose(appleContext: nil, appleReason: "No Apple Intelligence.", localDownloaded: true,
                                            localLoaded: false, availableMemory: plenty)
        #expect(choice.tier == .local)
        #expect(choice.contextSize == LocalModelFacts.contextSize)
    }

    @Test func tooLittleFreeMemoryKeepsTheModelUnloaded() {
        let choice = DebriefTierRule.choose(appleContext: nil, appleReason: "No Apple Intelligence.", localDownloaded: true,
                                            localLoaded: false, availableMemory: 900_000_000)
        #expect(choice.tier == .none)
        #expect(choice.reason.contains("Not enough free memory"))
    }

    @Test func unknownMemoryOrAModelAlreadyLoadedDoesNotBlock() {
        #expect(DebriefTierRule.choose(appleContext: nil, appleReason: "x", localDownloaded: true, localLoaded: false,
                                       availableMemory: nil).tier == .local)
        #expect(DebriefTierRule.choose(appleContext: nil, appleReason: "x", localDownloaded: true, localLoaded: true,
                                       availableMemory: 100).tier == .local)
    }

    @Test func partsOfALongNoteAddUpAndKeepThePeak() {
        let a = LocalRunStats(loadSeconds: 4, promptTokens: 1000, generatedTokens: 200, promptSeconds: 4,
                              generateSeconds: 10, peakMLXBytes: 1_200, footprintBytes: 2_000)
        let b = LocalRunStats(loadSeconds: 0, promptTokens: 500, generatedTokens: 100, promptSeconds: 2,
                              generateSeconds: 5, peakMLXBytes: 1_500, footprintBytes: nil)
        let total = LocalRunStats.combine([a, b])
        #expect(total?.promptTokens == 1500)
        #expect(total?.generatedTokens == 300)
        #expect(total?.peakMLXBytes == 1_500)
        #expect(total?.footprintBytes == 2_000)
        #expect(total?.tokensPerSecond == 20)
        #expect(total?.promptTokensPerSecond == 250)
        #expect(LocalRunStats.combine([]) == nil)
    }

    @Test func aLocalDebriefSaysWhoWroteIt() {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.debrief = "## Key points\n- x"
        #expect(run.markdown.contains("Apple's models"))
        run.modelTier = DebriefTier.local.rawValue
        #expect(run.markdown.contains(LocalModelFacts.displayName))
        #expect(!run.markdown.contains("summarised on this device by Apple's models"))
    }

    @Test func theReasonWithTheDownloadHintIsStillRecognisedAsNoAppleIntelligence() {
        let choice = DebriefTierRule.choose(appleContext: nil, appleReason: "This device does not support Apple Intelligence.",
                                            localDownloaded: false, localLoaded: false, availableMemory: nil)
        #expect(DebriefReach.recorded(choice.reason) == .notOnThisDevice)
    }

    @Test func theLocalModelCountsAsAWayToDebrief() {
        #expect(DebriefReach.localModel.canDebrief)
        #expect(DebriefReach.localModel.headline(device: "iPad").isEmpty)
        #expect(DebriefReach.localModel.noteMessage(device: "iPad").contains("local model"))
        #expect(!DebriefReach.notOnThisDevice.canDebrief)
    }

    /// A device without Apple Intelligence is not pointed at the optional local model; it is told calmly.
    @Test func withoutAppleIntelligenceTheWordsAreCalmAndDoNotPushTheLocalModel() {
        let reach = DebriefReach.notOnThisDevice
        #expect(!reach.headline(device: "iPad").contains("no debriefs"))
        #expect(!reach.message(device: "iPad").contains("local model"))
        #expect(!reach.noteMessage(device: "iPad").contains("local model"))
        #expect(!reach.noteMessage(device: "iPad").contains("Diagnostics"))
        #expect(reach.noteMessage(device: "iPad") == "No debrief: it needs Apple Intelligence, which this iPad does not have.")
    }
}
