import Foundation
import Testing
@testable import VoiceDebrief

/// Translating a debrief part by part, and the check afterwards. Every translation here is a made-up
/// example typed by hand: none came from a device.
@Suite("Translation")
struct TranslationTests {
    private func sure(_ original: String, _ translated: String, _ from: String = "en", _ to: String = "pt",
                      names: [String] = []) -> Bool {
        TranslationCheck.isSure(original, translated, from: from, to: to, names: names)
    }

    @Test func numbersAndMoneyThatAreKeptPass() {
        #expect(sure("The budget is £240 for plot 9.", "O orçamento é de 240 £ para o talhão 9."))
        #expect(sure("It went up 2.5% to 1,000.", "Subiu 2,5% para 1.000."))
        #expect(sure("Two places leak.", "Há dois sítios com fugas."))
    }

    @Test func aChangedMissingOrDoubtfulNumberIsMarked() {
        #expect(!sure("The budget is £240.", "O orçamento é de 250 £."))
        #expect(!sure("The budget is £240.", "O orçamento é de 240 €."))
        #expect(!sure("The budget is 240 pounds.", "O orçamento é de 240 euros."))
        #expect(!sure("Plot 9 and plot 12.", "O talhão 9."))
        // One in English, a thousand in Portuguese.
        #expect(!sure("It weighs 1.000 kilos.", "Pesa 1.000 quilos."))
        #expect(!sure("It went up 2.5 points.", "Subiu 2.5 pontos."))
        #expect(!sure("Come at 9.30.", "Vem às 9h30."))
        #expect(!sure("Call at 7 tonight.", "Ligar às 19h."))
        #expect(!sure("We need three chairs.", "Precisamos de 3 cadeiras."))
        #expect(!sure("We need three chairs.", "Precisamos de quatro cadeiras."))
    }

    @Test func datesAreCompared() {
        #expect(sure("See you on Monday, 4 December.", "Até segunda-feira, 4 de dezembro."))
        #expect(!sure("See you on Monday.", "Até terça-feira."))
        #expect(!sure("4 December.", "4 de novembro."))
        #expect(sure("You may come.", "Pode vir."))
    }

    @Test func knownNamesMustStayAsWritten() {
        #expect(sure("Ask Priya on Sunday.", "Pedir à Priya no domingo.", names: ["Priya"]))
        #expect(!sure("Ask Priya.", "Pedir à Pria.", names: ["Priya"]))
        #expect(!sure("Send it to Sines.", "Enviar para sines.", names: ["Sines"]))
    }

    @Test func nothingReturnedIsNeverSure() {
        #expect(!sure("Something.", " "))
    }

    @Test func aLanguageWithoutNumberWordsStillComparesDigits() {
        #expect(sure("Plot 9.", "Parcelle 9.", "en", "fr"))
        #expect(!sure("Plot 9.", "Parcelle 6.", "en", "fr"))
        #expect(!TranslationCheck.readsNumberWords("en-GB", "fr"))
        #expect(TranslationCheck.readsNumberWords("pt-PT", "en"))
    }

    private let debrief = """
        ## Key points
        - Decision: move the launch to Friday.

        ## Actions
        - [me] Call the plumber
        - [Maria] Send the quote for £90

        ## In one sentence
        The launch moves to Friday.
        """

    @Test func headingsOwnersAndTheDecisionWordComeFromTheTable() {
        let parts = DebriefTranslation.parts(debrief, to: "pt")
        #expect(parts.compactMap(\.ask) == ["move the launch to Friday.", "Call the plumber", "Send the quote for £90",
                                            "The launch moves to Friday."])
        let answers = [
            "move the launch to Friday.": "passar o lançamento para sexta-feira.",
            "Call the plumber": "Ligar ao canalizador",
            "Send the quote for £90": "Enviar o orçamento de 95 £",
            "The launch moves to Friday.": "O lançamento passa para sexta-feira.",
        ]
        let lines = DebriefTranslation.lines(parts, answers: answers, from: "en", to: "pt", names: ["Maria"])
        #expect(lines.map(\.text) == ["Pontos principais", "Decisão: passar o lançamento para sexta-feira.", "Ações",
                                      "[eu] Ligar ao canalizador", "[Maria] Enviar o orçamento de 95 £", "Numa frase",
                                      "O lançamento passa para sexta-feira."])
        #expect(lines.map(\.check) == [false, false, false, false, true, false, false])
        let markdown = DebriefTranslation.markdown(lines, to: "pt")
        #expect(markdown.contains("## Ações\n- [eu] Ligar ao canalizador"))
        #expect(markdown.contains("95 £ (Confira esta linha com o original)"))
        // Both tasks are still bullets with their owner in front.
        let owned = DebriefMarkdown.blocks(markdown).filter { block in
            if case .bullet(let text) = block { return text.hasPrefix("[") }
            return false
        }
        #expect(owned.count == DebriefMarkdown.tasks(in: debrief).count)
    }

    @Test func aLineWithNoAnswerKeepsTheOriginalAndIsMarked() {
        let lines = DebriefTranslation.lines(DebriefTranslation.parts("- Water the beans.", to: "pt"), answers: [:],
                                             from: "en", to: "pt", names: [])
        #expect(lines.map(\.text) == ["Water the beans."])
        #expect(lines.map(\.check) == [true])
    }

    @Test func whatGoesSaysItWasTranslatedAndCanCarryTheOriginal() {
        var plan = OutgoingPlan(sourceLocale: "en-GB", target: "pt", debrief: "## Key points\n- Water the beans.")
        let answers = ["Water the beans.": "Regar o feijão."]
        let only = plan.made(answers).debrief ?? ""
        #expect(only.hasPrefix("Traduzido neste dispositivo a partir de: "))
        #expect(only.contains("- Regar o feijão."))
        #expect(!only.contains("Water the beans."))
        plan.both = true
        #expect((plan.made(answers).debrief ?? "").contains("- Water the beans."))
        // Only what was switched on is asked for, and only that is made.
        #expect(plan.job.texts == ["Water the beans."])
        #expect(plan.made(answers).transcript == nil)
    }

    @Test func theSuggestedReplyDoesNotGoAndItsMeaningIsAskedOnlyForTheScreen() {
        var note = Note(id: "n", createdAt: Date(), run: DebriefRun(source: "Shared: x", localeId: "en-GB"), processing: false)
        note.run.debrief = "## What they say\n- The van is late.\n\n## Suggested reply\nThanks, see you then."
        let plan = OutgoingPlan(sourceLocale: "en-GB", target: "pt", debrief: EmailRules.debrief(of: note))
        #expect(!plan.job.texts.contains("Thanks, see you then."))
        let reading = DebriefReading.job(debrief: note.run.debrief ?? "", localeId: "en-GB", target: "pt")
        #expect(reading.texts.contains("Thanks, see you then."))
    }

    @Test func anInfographicKeepsItsFiguresNamesAndTimes() {
        var info = Infographic()
        info.headline = "The shed"
        info.numbers = [InfoNumber(value: "£240", label: "for the roof", atMs: 19000)]
        info.tasks = [InfoTask(what: "Ask for a quote", who: "Priya", atMs: 28000), InfoTask(what: "Pay", who: "me")]
        let made = InfographicTranslation.made(info, answers: ["The shed": "O barracão", "for the roof": "para o telhado",
                                                               "Ask for a quote": "Pedir orçamento"],
                                               from: "en", to: "pt", names: ["Priya"])
        #expect(made.info.headline == "O barracão")
        #expect(made.info.numbers == [InfoNumber(value: "£240", label: "para o telhado", atMs: 19000)])
        #expect(made.info.tasks.map(\.who) == ["Priya", "eu"])
        #expect(made.info.tasks.map(\.atMs) == [28000, nil])
        // No answer for "Pay": kept as it was and marked.
        #expect(made.info.tasks[1].what == "Pay *")
        #expect(made.checks == 1)
        let labels = InfographicTranslation.labels(from: "en", to: "pt", checks: made.checks)
        #expect(labels.decided == "Decidido")
        #expect(labels.footnote.contains("Traduzido neste dispositivo"))
        #expect(labels.footnote.contains("* Confira"))
    }

    @Test @MainActor func aPersonsLanguageIsKeptInItsOwnFile() {
        let file = FileManager.default.temporaryDirectory.appending(path: "languages-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        LanguageBook(file: file).set("pt", for: "address:maria@example.com")
        let again = LanguageBook(file: file)
        #expect(again.language(for: "address:maria@example.com") == "pt")
        again.set("", for: "address:maria@example.com")
        #expect(LanguageBook(file: file).language(for: "address:maria@example.com") == nil)
    }

    @Test func aLanguageIsNotPartOfAContactsLink() {
        let recipient = Recipient(name: "Maria", link: "sgi1.abcd.0000.key")
        #expect(RecipientLink.write(recipient) == "sgi1.abcd.0000.key#Maria")
    }

    @Test func theMadeUpSampleTranslationMatchesTheSampleNotes() {
        let answers = SampleData.portuguese
        for sample in [SampleData.finished, SampleData.received] {
            let job = DebriefReading.job(debrief: sample.run.debrief ?? "", localeId: "en-GB", target: "pt")
            #expect(job.texts.filter { answers[$0] == nil } == [])
        }
    }
}
