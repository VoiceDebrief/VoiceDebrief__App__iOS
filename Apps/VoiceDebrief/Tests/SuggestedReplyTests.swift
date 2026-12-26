import Foundation
import Testing
@testable import VoiceDebrief

/// The suggested reply stays in the app: it does not go out with the debrief by any route.
@Suite("The suggested reply does not leave with the debrief")
@MainActor
struct SuggestedReplyTests {
    static let reply = "Thanks, I will check the address."

    /// Typed by hand in the shape asked for: not a model's answer.
    static let debrief = """
        ## What they say
        - Invented: the delivery moves to Friday.

        ## Suggested reply
        \(reply)

        ## In one sentence
        The delivery moves to Friday.
        """

    static var run: DebriefRun {
        var run = DebriefRun(source: "Shared: invented.opus", localeId: "en-GB")
        run.debrief = debrief
        return run
    }

    static func note() -> Note {
        Note(id: "a", createdAt: Date(timeIntervalSince1970: 0), run: run, audioName: nil, processing: false)
    }

    /// What must hold of anything that goes out: the debrief is there, the reply is not.
    static func expectNoReply(_ text: String, _ route: String) {
        #expect(text.contains("the delivery moves to Friday"), "\(route)")
        #expect(text.contains("The delivery moves to Friday."), "\(route)")
        #expect(!text.contains("check the address"), "\(route)")
        #expect(!text.contains("Suggested reply"), "\(route)")
    }

    @Test func theCutKeepsTheRestAndHasTheReplyOnItsOwn() {
        Self.expectNoReply(DebriefPrompt.withoutSuggestedReply(Self.debrief), "cut")
        #expect(DebriefPrompt.suggestedReply(in: Self.debrief) == Self.reply)
        #expect(Note.oneSentence(in: DebriefPrompt.withoutSuggestedReply(Self.debrief)) == "The delivery moves to Friday.")
        for heading in ["**Suggested reply**", "### Suggested reply:", "Suggested reply:", "## Reply"] {
            let drifted = Self.debrief.replacingOccurrences(of: "## Suggested reply", with: heading)
            #expect(!DebriefPrompt.withoutSuggestedReply(drifted).contains("check the address"), "\(heading)")
        }
        let inline = "## What they say\n- a\n**Suggested reply:** \(Self.reply)\n## In one sentence\nB."
        #expect(DebriefPrompt.withoutSuggestedReply(inline) == "## What they say\n- a\n## In one sentence\nB.")
        #expect(DebriefPrompt.suggestedReply(in: inline) == Self.reply)
        // A debrief without one is not touched.
        let own = "## Key points\n- reply to Sam\n## Actions\n- none mentioned\n## In one sentence\nA."
        #expect(DebriefPrompt.withoutSuggestedReply(own) == own)
    }

    @Test func shareEmailAndTheExportedCopyLeaveItOut() throws {
        // Share the debrief (card and text) takes this.
        Self.expectNoReply(try #require(Self.run.leaving.debrief), "share")
        // The exported copy.
        Self.expectNoReply(Self.run.markdown, "export")
        let email = try #require(EmailRules.debrief(of: Self.note()))
        Self.expectNoReply(email, "email")
        #expect(!EmailText.html(debrief: email, transcript: nil).contains("check the address"))
        #expect(!EmailText.plain(title: "Invented", debrief: email, transcript: nil).contains("check the address"))
        // The stored debrief is as it was.
        #expect(Self.run.debrief == Self.debrief)
    }

    @Test func theSendAndTheVaultCopyLeaveItOut() throws {
        let messages = try DeveloperLane.messages(audio: Data([1]), audioName: "a.m4a", run: Self.run, noteId: "n",
                                                  app: "t", at: Date(timeIntervalSince1970: 0))
        for message in messages {
            #expect(!String(decoding: message, as: UTF8.self).contains("check the address"))
        }
        let files = VaultBook.files(for: Self.run, audio: nil, audioName: nil, id: "a", date: Date(timeIntervalSince1970: 0))
        for (path, data) in files {
            #expect(!String(decoding: data, as: UTF8.self).contains("check the address"), "\(path)")
        }
        let written = try #require(files.first { $0.key.hasSuffix("/debrief.md") }?.value)
        Self.expectNoReply(String(decoding: written, as: UTF8.self), "vault")
    }

    @Test func theInfographicReadsOnlyWhatWasSaid() {
        var note = Self.note()
        note.run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 1000, text: "Invented: Friday.")])
        #expect(InfographicWords.lines(of: note).map(\.text) == ["Invented: Friday."])
    }

    @Test func theLabReadsWhatTheyWantAsTasks() {
        #expect(LabWorld.actions(in: "## What they want from you\n- [me] Confirm the address") == ["Confirm the address"])
        #expect(LabWorld.actions(in: "## What they want from you\n- nothing asked").isEmpty)
    }
}
