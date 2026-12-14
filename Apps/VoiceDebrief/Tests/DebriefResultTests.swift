import Foundation
import Testing
@testable import VoiceDebrief

/// The debrief prompt's decision marker and worked example, and the pieces the result screen reads.
struct DebriefResultTests {
    @Test func theDecisionWordFollowsTheLanguage() {
        #expect(DebriefPrompt.decisionWord(for: DebriefPrompt.voice(forLocale: "pt-PT")) == "Decisão:")
        #expect(DebriefPrompt.decisionWord(for: DebriefPrompt.voice(forLocale: "en-GB")) == "Decision:")
    }

    @Test func eachPromptAsksForDecisionsNamesAndAnExampleInTheNotesLanguage() {
        let pt = DebriefPrompt.voice(forLocale: "pt-PT")
        let en = DebriefPrompt.voice(forLocale: "en-GB")
        let portuguese = DebriefPrompt.debrief(transcript: "[00:00] Olá.", voice: pt)
        #expect(portuguese.contains("Decisão:"))
        #expect(portuguese.contains("[Maria]"))
        #expect(portuguese.contains("Ligar ao canalizador"))
        let english = DebriefPrompt.debrief(transcript: "[00:00] Hello.", voice: en)
        #expect(english.contains("Decision:"))
        #expect(english.contains("Call the plumber"))
        #expect(!english.contains("Ligar ao canalizador"))
        let merged = DebriefPrompt.merge(notes: "", voice: pt)
        #expect(merged.contains("Decisão:") && merged.contains("In one sentence"))
        #expect(DebriefPrompt.notes(section: 1, of: 2, transcript: "", voice: pt).contains("Decisão:"))
    }

    @Test func theExampleItselfKeepsTheThreeHeadingsInOrder() {
        // The worked example is a debrief in the same shape, so it must pass the same check.
        for id in ["pt-PT", "en-GB"] {
            let prompt = DebriefPrompt.debrief(transcript: "", voice: DebriefPrompt.voice(forLocale: id))
            guard let start = prompt.range(of: "Example of the shape only") else { Issue.record("no example"); continue }
            #expect(DebriefPrompt.hasAllSections(String(prompt[start.upperBound...])))
        }
    }

    @Test func tasksAreTheBulletsUnderActionsWithoutTheNoneLine() {
        let debrief = "## Key points\n- Decision: move it.\n\n## Actions\n- [me] Call the plumber\n- [Maria] Send the quote by Thursday\n\n## In one sentence\nIt moves."
        #expect(DebriefMarkdown.tasks(in: debrief) == ["[me] Call the plumber", "[Maria] Send the quote by Thursday"])
        #expect(DebriefMarkdown.tasks(in: "## Actions\n- none mentioned\n").isEmpty)
        #expect(DebriefMarkdown.tasks(in: "## Ações\n- [me] Ligar\n- nenhuma\n") == ["[me] Ligar"])
    }

    @Test func aDecisionIsSplitFromItsWord() {
        let split = DebriefMarkdown.splitDecision("Decisão: adiar para sexta")
        #expect(split?.label == "Decisão:")
        #expect(split?.rest == "adiar para sexta")
        #expect(DebriefMarkdown.splitDecision("The boiler is old") == nil)
    }

    @Test func theWaitingWordsAreCalmAndOtherStepsAreUntouched() {
        #expect(WaitText.working("Writing the debrief") == "Writing your debrief...")
        #expect(WaitText.workingDetail("Writing the debrief") != nil)
        #expect(WaitText.working("Transcribing") == "Transcribing")
        #expect(WaitText.workingDetail("Transcribing") == nil)
    }
}
