import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Spoken help")
struct HelpBookTests {
    @Test func thereAreAboutFortyAnswersWithUniqueIds() {
        #expect(HelpBook.all.count >= 40)
        #expect(Set(HelpBook.all.map(\.id)).count == HelpBook.all.count)
    }

    @Test func eachAnswerIsShortEnoughToBeReadAloud() {
        for item in HelpBook.all {
            let words = item.answer.split(separator: " ").count
            #expect(words >= 8 && words <= 50, "\(item.id) has \(words) words")
            #expect(!item.answer.contains("—"), "\(item.id) has an em-dash")
        }
    }

    @Test func eachQuestionFindsItselfFirst() {
        for item in HelpBook.all {
            #expect(HelpBook.best(for: item.question).first?.id == item.id, "\(item.id)")
        }
    }

    @Test func wordEndingsDoNotMatter() {
        #expect(HelpBook.best(for: "pausing a recording").first?.id == "pause")
        #expect(HelpBook.best(for: "delete a note").first?.id == "delete")
    }

    @Test func aFewPlainQuestionsReachTheRightAnswer() {
        #expect(HelpBook.best(for: "how do I send a picture").first?.id == "picture")
        #expect(HelpBook.best(for: "what is a vault").first?.id == "vault")
        #expect(HelpBook.best(for: "can I use it offline").first?.id == "online")
        #expect(HelpBook.best(for: "fix a wrong word").first?.id == "fixword")
    }

    @Test func nothingIsInventedForNonsense() {
        #expect(HelpBook.best(for: "xyzzy").isEmpty)
        #expect(HelpBook.best(for: "   ").isEmpty)
        #expect(HelpBook.best(for: "how do I").isEmpty)
    }

    @Test func atMostThreeAreOffered() {
        #expect(HelpBook.best(for: "note").count <= 3)
    }

    @Test func theDestinationsAreNamedTogether() {
        for item in HelpBook.all { #expect((item.opens == nil) == (item.opensLabel == nil), "\(item.id)") }
    }
}

@Suite("Help in two languages, its how-tos and what went wrong")
struct HelpPageTests {
    private let ids = HelpBook.all.map(\.id)

    @Test func everyLanguageHasTheSameAnswers() {
        #expect(Set(HelpPortuguese.byId.keys) == Set(ids))
        for language in HelpLanguage.allCases {
            #expect(HelpBook.answers(language).map(\.id) == ids, "\(language.rawValue)")
        }
        for (english, portuguese) in zip(HelpBook.all, HelpBook.answers(.pt)) {
            #expect((english.plain == nil) == (portuguese.plain == nil), "\(english.id)")
            #expect(english.question != portuguese.question, "\(english.id)")
            #expect(english.opens == portuguese.opens && english.part == portuguese.part, "\(english.id)")
        }
    }

    @Test func theOtherLanguagesAnswersAreShortToo() {
        for item in HelpBook.answers(.pt) {
            for text in [item.answer, item.plain].compactMap({ $0 }) {
                let words = text.split(separator: " ").count
                #expect(words >= 8 && words <= 55, "\(item.id) has \(words) words")
                #expect(!text.contains("—"), "\(item.id) has an em-dash")
            }
        }
    }

    @Test func everyAnswerIsInOneSubject() {
        let listed = HelpSubject.allCases.flatMap(\.answerIds)
        #expect(Set(listed).count == listed.count)
        #expect(Set(listed) == Set(ids))
        #expect(HelpContext.allCases.flatMap(\.likely).allSatisfy { ids.contains($0) })
    }

    @Test func everyOpenButtonLeadsSomewhere() {
        let places = RootTab.mainPlaces + SettingsLayout.all(Features(advanced: true))
        for language in HelpLanguage.allCases {
            for item in HelpBook.answers(language) {
                #expect((item.opens == nil) == (item.opensLabel == nil), "\(item.id)")
                if let tab = item.opens { #expect(places.contains(tab), "\(item.id)") }
            }
        }
        for howTo in HelpHowTo.all {
            if let tab = howTo.opens { #expect(places.contains(tab), "\(howTo.id)") }
        }
    }

    @Test func theHowTosAreShortAndInBothLanguages() {
        #expect(HelpHowTo.all.count == 7)
        #expect(Set(HelpHowTo.all.map(\.id)).count == HelpHowTo.all.count)
        for howTo in HelpHowTo.all {
            #expect((3...6).contains(howTo.steps.count), "\(howTo.id)")
            #expect((howTo.noteEn == nil) == (howTo.notePt == nil), "\(howTo.id)")
            for language in HelpLanguage.allCases {
                #expect(!howTo.title(language).isEmpty)
                for step in howTo.steps {
                    #expect(!step.text(language).isEmpty && !step.text(language).contains("—"), "\(howTo.id)")
                }
            }
        }
    }

    @Test(arguments: [
        ("how do I record", "record"), ("why is there no debrief", "nodebrief"), ("there is no transcript", "notranscript"),
        ("wrong language", "wronglanguage"), ("it gets names wrong", "wrongnames"), ("VoiceDebrief is not in the share list", "notinshare"),
        ("nothing goes online", "nothingonline"), ("the microphone is off", "micoff"), ("my storage is full", "storage"),
        ("how do I email a debrief", "email"), ("how do I add a whatsapp voice note", "fromwhatsapp"), ("make a project", "project"),
        ("something went wrong", "tellus"), ("debreif", "debrief"), ("recrod a note", "record"), ("wathsapp voice note", "fromwhatsapp"),
        ("what is a vualt", "vault"), ("transcipt", "transcript")
    ])
    func englishQuestionsFindTheirAnswer(question: String, id: String) {
        #expect(HelpBook.best(for: question).first?.id == id)
    }

    @Test(arguments: [
        ("como gravo", "record"), ("como apago uma nota", "delete"), ("não tenho debrief", "nodebrief"),
        ("não há transcrição", "notranscript"), ("idioma errado", "wronglanguage"), ("nomes mal escritos", "wrongnames"),
        ("o microfone está desligado", "micoff"), ("aparelho cheio", "storage"), ("como envio um email", "email"),
        ("whatsapp", "fromwhatsapp"), ("o que é um cofre", "vault"), ("projetos", "project"), ("como envio uma imagem", "picture"),
        ("funciona sem internet", "online"), ("transcriçaõ", "transcript"), ("como faco pausa", "pause"),
        ("a minha voz sai do aparelho", "privacy"), ("nao aparece na lista de partilha", "notinshare")
    ])
    func portugueseQuestionsFindTheirAnswer(question: String, id: String) {
        #expect(HelpBook.best(for: question, in: HelpBook.answers(.pt), language: .pt).first?.id == id)
    }

    /// Questions the review of Help asked for, and ordinary ones besides.
    @Test(arguments: [
        ("the app is not working", "tellus"), ("why is it not sending", "nothingonline"),
        ("who can see my notes", "privacy"), ("do you keep my audio", "privacy"),
        ("how do I back up my notes", "savevault"), ("how do I rename a note", "rename"), ("where are my notes", "find"),
        ("how much does it cost", "cost"), ("my recording has no sound", "silent"), ("how do I add a contact", "addperson"),
        ("is it private", "privacy"), ("how do I create a vault", "createvault"),
        ("how do I translate a note", "translate"), ("where do I see answers from Claude", "reply"),
        ("which iPads can write a debrief", "ipad"), ("how do I stop a recording without touching it", "headphones"),
        ("I cannot record", "micoff")
    ])
    func moreEnglishQuestionsFindTheirAnswer(question: String, id: String) {
        #expect(HelpBook.best(for: question).first?.id == id)
    }

    @Test(arguments: [
        ("a app não funciona", "tellus"), ("porque não envia", "nothingonline"),
        ("quem pode ver as minhas notas", "privacy"), ("guardam o meu áudio", "privacy"),
        ("como faço uma cópia de segurança das notas", "savevault"), ("não consigo gravar", "micoff"),
        ("como mudo o nome de uma nota", "rename"), ("onde estão as minhas notas", "find"), ("quanto custa", "cost"),
        ("a gravação não tem som", "silent"), ("como adiciono um contacto", "addperson"), ("é privado", "privacy"),
        ("como crio um cofre", "createvault"), ("como traduzo uma nota", "translate"),
        ("onde vejo as respostas do Claude", "reply"), ("como mudo o idioma", "language"),
        ("como partilho um debrief", "share")
    ])
    func morePortugueseQuestionsFindTheirAnswer(question: String, id: String) {
        #expect(HelpBook.best(for: question, in: HelpBook.answers(.pt), language: .pt).first?.id == id)
    }

    @Test func theWordNoteAloneSaysNothing() {
        #expect(HelpBook.best(for: "note").isEmpty)
        #expect(HelpBook.best(for: "nota", in: HelpBook.answers(.pt), language: .pt).isEmpty)
    }

    @Test func everyPortugueseQuestionFindsItselfFirst() {
        let book = HelpBook.answers(.pt)
        for item in book {
            #expect(HelpBook.best(for: item.question, in: book, language: .pt).first?.id == item.id, "\(item.id)")
        }
    }

    @Test func aQuestionInTheOtherLanguageIsStillAnsweredInTheOneShown() {
        let found = HelpBook.find("como apago uma nota", language: .en)
        #expect(found.first?.id == "delete")
        #expect(found.first?.question == HelpBook.all.first { $0.id == "delete" }?.question)
        #expect(HelpBook.find("xyzzy", language: .pt).isEmpty)
    }

    @Test func theLanguageFollowsTheDeviceUntilOneIsChosen() {
        #expect(HelpLanguage.resolve(choice: "", preferred: ["pt-PT", "en-GB"]) == .pt)
        #expect(HelpLanguage.resolve(choice: "", preferred: ["en-GB", "pt-PT"]) == .en)
        #expect(HelpLanguage.resolve(choice: "", preferred: ["fr-FR"]) == .en)
        #expect(HelpLanguage.resolve(choice: "en", preferred: ["pt-PT"]) == .en)
        #expect(HelpLanguage.resolve(choice: "pt", preferred: ["en-GB"]) == .pt)
    }

    @Test func theDeviceLineSaysOnlyWhatIsKnown() throws {
        var device = HelpDevice(word: "iPad", reach: .online, microphone: .refused, online: false, free: nil, language: "")
        #expect(device.line(.debriefs, .en)?.contains("it is switched on") == true)
        #expect(device.line(.microphone, .en)?.contains("not allowed") == true)
        #expect(device.line(.network, .en)?.contains("no network") == true)
        #expect(device.line(.storage, .en) == nil)
        #expect(device.line(.language, .en) == nil)
        device.reach = .notOnThisDevice
        #expect(device.line(.debriefs, .en)?.contains("online debriefs are off") == true)
        #expect(device.line(.debriefs, .pt)?.contains("desligado") == true)
    }

    @Test func theReportNeverHoldsANotesWords() {
        var run = DebriefRun(source: "Secretfile.opus", localeId: "en-GB")
        run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 1000, text: "Secretword about Secretname")])
        // As the app writes a try that gave nothing: degraded, not failed.
        run.steps = [StepRecord(name: "Debrief", outcome: .degraded, seconds: 1, note: "Secretreason")]
        var note = Note(id: "secretid", createdAt: Date(), run: run, audioName: nil, processing: false)
        note.customTitle = "Secrettitle"
        note.sendProblem = "Secretname did not receive it"
        note.saveProblem = "Secretvault is missing"
        let events = [UsageLog.Event(at: Date(), kind: "action", name: "record.start-failed", seconds: nil, detail: "Secretdetail"),
                      UsageLog.Event(at: Date(), kind: "action", name: "Secretaction", seconds: nil)]
        let errors = HelpReport.errorKinds(notes: [note], events: events)
        #expect(errors == ["Debrief not written after a try: 1", "Send failed: 1", "Save to vault failed: 1", "record.start-failed: 1"])
        let facts = HelpReportFacts(app: "0.0.0 (0)", device: "iPad0,0", system: "Version 0", debriefs: HelpReport.debriefWay(.online), errors: errors)
        let text = HelpReport.text(words: "It stopped.", facts: facts)
        #expect(text.contains("It stopped.") && text.contains("Send failed: 1"))
        #expect(!text.lowercased().contains("secret"))
    }

    @Test(arguments: [
        ("No answer.", 1),
        ("Not written online again by itself: the app was closed or put to sleep before an answer came, so the request may have been counted.", 1),
        ("Too short to summarise (4 words): the transcript is the whole note.", 0),
        ("Not written: the note was for Ana, who reads the transcript.", 0),
        ("Not written: you chose the transcript only for this voice note.", 0),
        ("This device does not support Apple Intelligence.", 0)
    ])
    func onlyATryThatGaveNothingIsAFailure(note stepNote: String, count: Int) {
        var run = DebriefRun(source: "a.m4a", localeId: "en-GB")
        run.steps = [StepRecord(name: "Debrief", outcome: .degraded, seconds: 0, note: stepNote)]
        let note = Note(id: "a", createdAt: Date(), run: run, audioName: nil, processing: false)
        #expect(HelpReport.errorKinds(notes: [note], events: []).count == count)
    }

    @Test func theReportPageOffersShareAndCopyAndSendsNothingItself() {
        for language in [HelpLanguage.en, .pt] {
            let words = HelpReportWords.of(language)
            let page = [words.placeholder, words.kept, words.clear, words.facts, words.factsNote,
                        words.exact, words.share, words.copy, words.copied].joined(separator: " ").lowercased()
            for gone in ["developer", "inbox", "quem desenvolve", "caixa de entrada"] {
                #expect(!page.contains(gone), "\(gone)")
            }
        }
        #expect(HelpReportWords.of(.en).share == "Share this text" && HelpReportWords.of(.en).copy == "Copy")
        #expect(HelpReportWords.of(.en).kept.contains("until you press Clear"))
        let answer = HelpBook.all.first { $0.id == "tellus" }?.answer ?? ""
        #expect(answer.contains("share it or copy it") && !answer.contains("developer"))
    }

    @Test func withoutFactsOnlyThePersonsWordsGo() {
        #expect(HelpReport.text(words: "  It stopped.\n", facts: nil) == "VoiceDebrief: what went wrong\n\nIt stopped.\n")
    }
}
