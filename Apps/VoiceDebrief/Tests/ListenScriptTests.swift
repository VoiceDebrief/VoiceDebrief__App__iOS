import Foundation
import Testing
@testable import VoiceDebrief

/// Invented debriefs, made fit for the ear.
@Suite("What Listen says")
struct ListenScriptTests {
    private static let english = """
        ## Key points
        - **Decision:** move the fair to Saturday 18 April.
        - The *quote* is £1,200, at 9.30

        ## Actions
        - [me] Pay the deposit by 20 March
        - [x] [Tom] Tell the `band`

        ## In one sentence
        The fair moves to Saturday.
        """

    @Test func englishHasTheSentenceFirstAndNoMarks() {
        let items = ListenScript.debrief(Self.english, localeId: "en-GB")
        #expect(items.map(\.text) == [
            "In one sentence.", "The fair moves to Saturday.",
            "Key points.", "Decision: move the fair to Saturday 18 April.", "The quote is £1,200, at 9.30.",
            "Actions.", "Still to do, for you: Pay the deposit by 20 March.", "Done, Tom: Tell the band.",
        ])
        #expect(items.map(\.kind) == [.heading, .line, .heading, .line, .line, .heading, .task, .task])
        #expect(items.allSatisfy { $0.language == "en-GB" })
    }

    @Test func aTaskTickedOnThePageIsSaidAsDone() {
        let items = ListenScript.debrief(Self.english, localeId: "en-GB", ticked: ["[me] Pay the deposit by 20 March"])
        #expect(items.contains { $0.text == "Done, for you: Pay the deposit by 20 March." })
    }

    @Test func portugueseSaysItsOwnHeadingsAndWords() {
        let debrief = "## Key points\n- O orçamento passou dos 4000 euros\n## Actions\n- [eu] Ligar ao Rui amanhã\n## In one sentence\nO lançamento foi adiado."
        let items = ListenScript.debrief(debrief, localeId: "pt-PT")
        #expect(items.map(\.text) == [
            "Numa frase.", "O lançamento foi adiado.", "Pontos principais.", "O orçamento passou dos 4000 euros.",
            "Ações.", "Por fazer, para si: Ligar ao Rui amanhã.",
        ])
        #expect(items.allSatisfy { $0.language == "pt-PT" })
    }

    @Test func spanishSaysItsOwnHeadingsAndWords() {
        let debrief = "## Key points\n- La cena es a las 20:30\n## Actions\n- [Ana] Reservar la mesa\n## In one sentence\nCena el viernes."
        let items = ListenScript.debrief(debrief, localeId: "es-ES", ticked: ["[Ana] Reservar la mesa"])
        #expect(items.map(\.text) == [
            "En una frase.", "Cena el viernes.", "Puntos clave.", "La cena es a las 20:30.",
            "Acciones.", "Hecho, Ana: Reservar la mesa.",
        ])
    }

    @Test func aHeadingIsSaidOnceAndAnEmptyOneNotAtAll() {
        let debrief = "## Key points\n- One\n## Actions\n## Key points\n- Two"
        #expect(ListenScript.debrief(debrief, localeId: "en-GB").map(\.text) == ["Key points.", "One.", "Two."])
    }

    @Test func withNoWordForDoneATickedTaskIsLeftOut() {
        let debrief = "## Actions\n- [x] First\n- Second"
        #expect(ListenScript.debrief(debrief, localeId: "ja-JP").map(\.text) == ["Actions.", "Second."])
    }

    @Test func aTranslationIsReadInItsLanguageAndSaysWhatToCheck() {
        let lines = [
            TranslatedLine(kind: .heading, section: "actions", text: "Ações", original: "Actions", check: false),
            TranslatedLine(kind: .bullet, section: "actions", text: "[eu] Pagar o sinal", original: "[me] Pay the deposit", check: true),
        ]
        let items = ListenScript.translated(lines, localeId: "pt-PT", ticked: ["[me] Pay the deposit"])
        #expect(items.map(\.text) == ["Ações.", "Feito, para si: Pagar o sinal. Confira esta linha com o original."])
    }

    @Test func theSuggestedReplyIsOnlySaidWhenAskedForAndAsASuggestion() {
        let debrief = "## What they say\n- They can do Friday.\n## Suggested reply\nFriday works for me"
        #expect(!ListenScript.debrief(debrief, localeId: "en-GB").contains { $0.text.contains("works for me") })
        let reply = ListenScript.reply(debrief, noteLocaleId: "en-GB", shownLocaleId: "pt-PT")
        #expect(reply.map(\.text) == ["Uma sugestão de resposta.", "Friday works for me."])
        #expect(reply.map(\.language) == ["pt-PT", "en-GB"])
        #expect(ListenScript.reply("## Key points\n- One", noteLocaleId: "en-GB", shownLocaleId: "en-GB").isEmpty)
    }

    @Test func theChosenVoiceIsAskedForOnlyWhileItIsThere() {
        let voices = [
            ListenVoiceInfo(id: "a", name: "A", language: "en-GB", quality: 1),
            ListenVoiceInfo(id: "b", name: "B", language: "en-US", quality: 3),
            ListenVoiceInfo(id: "mine", name: "Mine", language: "en-GB", quality: 3, personal: true),
        ]
        #expect(ListenVoices.offered(voices, for: "en-GB").map(\.id) == ["b", "a"])
        for (chosen, id, gone) in [("a", "a", false), ("gone", nil, true), ("mine", nil, true), ("", nil, false)]
            as [(String, String?, Bool)] {
            let choice = ListenVoices.choose(chosen, for: "en-GB", from: voices)
            #expect(choice.id == id && choice.gone == gone, "\(chosen)")
        }
    }
}

@Suite("The round-up of a day's notes")
struct ListenRoundUpTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func note(_ id: String, day: Int, hour: Int, task: String? = nil) -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.debrief = "## Actions\n- \(task ?? "none mentioned")\n## In one sentence\nInvented \(id) happened."
        return Note(id: id, createdAt: date(day, hour), run: run, audioName: nil, processing: false)
    }

    private func make(_ notes: [Note], includeOthers: Bool = false, budget: Int = ListenRoundUp.budget) -> ListenRoundUp? {
        ListenRoundUp.make(notes, now: date(12, 18), calendar: calendar, includeOthers: includeOthers,
                           title: { $0.title }, ticked: { _ in [] }, budget: budget)
    }

    @Test func notesForAPersonOrTranscriptOnlyAreNeverInItAndOthersOnlyWhenAsked() {
        var held = note("B", day: 11, hour: 10)
        held.heldFor = "Tom (invented)"
        var only = note("C", day: 11, hour: 11)
        only.transcriptOnly = true
        var theirs = note("D", day: 11, hour: 12)
        theirs.received = ReceivedNote(sharedAt: date(11, 12), onlineByItself: false)
        let notes = [note("A", day: 11, hour: 9, task: "[me] Call Sam"), held, only, theirs,
                     note("E", day: 12, hour: 9), note("F", day: 10, hour: 9)]

        let made = make(notes)
        #expect(made?.day == calendar.startOfDay(for: date(11, 9)))
        #expect(made?.read == 1)
        #expect(made?.leftOut == 3)
        #expect(made?.items.map(\.text) == [
            "Yesterday. 1 note.", "Invented A happened.",
            "Still to do.", "Still to do, for you: Call Sam.", "3 notes are not read out.",
        ])
        #expect(make(notes, includeOthers: true)?.read == 2)
    }

    @Test func theOpenTasksComeLast() {
        let made = make([note("B", day: 11, hour: 10, task: "Second task"), note("A", day: 11, hour: 9, task: "First task")])
        #expect(made?.items.map(\.text) == [
            "Yesterday. 2 notes.", "Invented A happened.", "Invented B happened.",
            "Still to do.", "Still to do: First task.", "Still to do: Second task.",
        ])
    }

    @Test func aLongDayIsCutShortAndSaysSo() {
        let made = make([note("A", day: 11, hour: 9), note("B", day: 11, hour: 10), note("C", day: 11, hour: 11)], budget: 1)
        #expect(made?.read == 1)
        #expect(made?.leftOut == 2)
        #expect(made?.items.last?.text == "2 notes are not read out.")
    }

    @Test func withNothingYesterdayItIsTheLastDayWithNotesAndTodayIsNot() {
        let made = make([note("A", day: 10, hour: 9), note("B", day: 12, hour: 9)])
        #expect(made?.day == calendar.startOfDay(for: date(10, 9)))
        #expect(made?.items.first?.text.contains("Tuesday") == true)
        #expect(make([note("B", day: 12, hour: 9)]) == nil)
    }
}
