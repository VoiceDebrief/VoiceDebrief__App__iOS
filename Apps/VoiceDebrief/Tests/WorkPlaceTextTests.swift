import Testing
@testable import VoiceDebrief

@Suite("Where the work happens, in words")
struct WorkPlaceTextTests {
    @Test func aDebriefWrittenOnTheDeviceSaysSo() {
        #expect(WorkPlaceText.onDevice(recording: false, working: "Writing the debrief", tier: .apple) == "Apple's model is writing the debrief")
        #expect(WorkPlaceText.onDevice(recording: false, working: "Writing the debrief", tier: .local) == "The local model is writing the debrief")
        #expect(WorkPlaceText.network(sendingTo: nil, part: nil, working: "Writing the debrief", tier: .apple, vault: nil) == nil)
        #expect(WaitText.workingDetail("Writing the debrief", tier: .apple)?.contains("written on this device") == true)
    }

    @Test func anOnlineDebriefSaysTheTranscriptWasSentAndToWhom() throws {
        #expect(WorkPlaceText.onDevice(recording: false, working: "Writing the debrief", tier: .online) == nil)
        let network = try #require(WorkPlaceText.network(sendingTo: nil, part: nil, working: "Reading part 1 of 2", tier: .online, vault: nil))
        let detail = try #require(WaitText.workingDetail("Writing the debrief", tier: .online))
        for line in [network, detail] {
            #expect(line.contains("The transcript text, not the recording, is sent"))
            #expect(line.contains(OnlineDebriefFacts.serviceName))
            #expect(line.contains(OnlineDebriefFacts.modelName))
            #expect(line.contains(OnlineDebriefFacts.providerName))
            #expect(!line.contains("stays on this device"))
        }
        #expect(WorkPlaceText.afterStop(.online).contains("online"))
        #expect(!WorkPlaceText.afterStop(.online).contains("debriefed on this device"))
    }

    @Test func aVaultPushShowsOnTheNetworkLineAndMakingAVaultDoesNot() {
        #expect(WorkPlaceText.network(sendingTo: nil, part: nil, working: nil, tier: nil, vault: "Pushing to Home") == "Pushing to Home")
        #expect(WorkPlaceText.network(sendingTo: nil, part: nil, working: nil, tier: nil, vault: "Creating the vault") == nil)
        #expect(WorkPlaceText.network(sendingTo: "Maria", part: (2, 3), working: nil, tier: nil, vault: nil) == "Sending to Maria, part 2 of 3, encrypted")
        #expect(!WorkPlaceText.networkIdle.contains("nothing is leaving"))
    }

    @Test func aModelDownloadIsNetworkUse() {
        let text = "Downloading Apple's speech model for en-GB"
        #expect(WorkPlaceText.onDevice(recording: false, working: text, tier: nil) == nil)
        #expect(WorkPlaceText.network(sendingTo: nil, part: nil, working: text, tier: nil, vault: nil) == text)
    }

    @Test func aNoteWithNoDebriefDoesNotSayItWasSummarised() {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.modelTier = DebriefTier.online.rawValue
        #expect(!run.markdown.contains("summarised"))
        #expect(!run.markdown.contains("written online"))
    }
}
