import Foundation
import Testing
@testable import VoiceDebrief

/// Ask your notes. Every note, name and question below is invented and typed by hand: none of it was said,
/// transcribed or written by a model.
struct NotesAskTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        calendar.firstWeekday = 2
        return calendar
    }()

    static func date(_ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    /// Wednesday 23 December 2026.
    static let today = date(23, 0)

    static func note(_ id: String, _ day: Int, _ hour: Int, _ said: [String], locale: String = "en-GB",
                     from: String? = nil, to: String? = nil, actions: [String] = [], heading: String = "Actions") -> Note {
        var run = DebriefRun(source: from == nil ? "Recorded here" : "Shared: voice.opus", localeId: locale)
        if !said.isEmpty {
            run.transcript = Transcript(localeId: locale, lines: said.enumerated().map {
                TranscriptLine(startMs: $0.offset * 1000, endMs: $0.offset * 1000 + 900, text: $0.element)
            })
        }
        if !actions.isEmpty { run.debrief = "## \(heading)\n" + actions.map { "- \($0)" }.joined(separator: "\n") }
        var note = Note(id: id, createdAt: date(day, hour), run: run, audioName: nil, processing: false)
        if let from { note.received = ReceivedNote(sharedAt: date(day, hour), from: from, onlineByItself: false) }
        if let to { note.sends = [NoteSend(to: to, at: date(day, hour))] }
        return note
    }

    static let english: [Note] = [
        note("van", 22, 10, ["Hi, it is about Saturday.", "The van can only come at half past nine, not at eight.",
                             "Could you open the gate?"],
             from: "Maria", actions: ["Say by Thursday whether someone can open the gate."], heading: "What they want from you"),
        note("committee", 21, 18, ["The shed roof leaks in two places.", "We will not replace the felt before the frost.",
                                   "Priya knows a roofer, so I will ask her for a quote by Monday."],
             actions: ["[me] Ask Priya for a quote", "[Tom] Buy the felt"]),
        note("garage", 18, 9, ["The garage says the car needs new brake pads.", "It will cost ninety pounds."]),
        note("keys", 23, 8, ["Maria, please bring the van keys and the red ladder."], to: "Maria"),
    ]

    static let portuguese: [Note] = [
        note("telhado", 22, 9, ["Olá, é sobre o telhado.", "A carrinha não pode vir às oito, só às nove e meia.",
                                "Podes abrir o portão até quinta?"],
             locale: "pt-PT", from: "João", actions: ["Dizer se podes abrir o portão."], heading: "Ações"),
        note("reuniao", 21, 18, ["Na reunião decidimos que o orçamento do telhado é de duzentos euros.",
                                 "Tenho de ligar ao pedreiro na sexta.", "A Rita vai mandar o orçamento amanhã."],
             locale: "pt-PT", actions: ["[eu] Ligar ao pedreiro"], heading: "Ações"),
        note("horta", 16, 11, ["Regar os tomates e comprar sementes de cenoura."], locale: "pt-PT"),
        note("escada", 23, 8, ["João, traz a escada vermelha."], locale: "pt-PT", to: "João"),
    ]

    static func request(_ question: String, _ notes: [Note], project: String? = nil, projects: [Project] = []) -> AskRequest {
        AskRequest(question: question, notes: notes, projects: projects, project: project, day: today, calendar: calendar)
    }

    static func ask(_ question: String, _ notes: [Note] = english, ticked: [String: Set<String>] = [:]) async -> NotesAnswer {
        await NotesAsker().answer(request(question, notes), root: nil, ticked: ticked)!
    }

    enum Kind: Sendable { case todo, day, person, own, words }

    struct Case: Sendable, CustomTestStringConvertible {
        let question: String
        let kind: Kind
        /// The first task, the first note's id, or the first line.
        let first: String?
        var testDescription: String { question }
        init(_ question: String, _ kind: Kind, _ first: String?) {
            self.question = question
            self.kind = kind
            self.first = first
        }
    }

    private static func check(_ item: Case, _ notes: [Note]) async {
        let names = notes.compactMap(\.fromName) + notes.flatMap { ($0.sends ?? []).map(\.to) }
        let kind: Kind = switch AskParser.parse(item.question, names: names).intent {
        case .todo: .todo
        case .day: .day
        case .person: .person
        case .own: .own
        case .words: .words
        }
        #expect(kind == item.kind)
        let answer = await ask(item.question, notes)
        #expect((answer.tasks.first?.what ?? answer.notes.first?.noteId ?? answer.lines.first?.text) == item.first)
    }

    private static let van = "The van can only come at half past nine, not at eight."
    private static let priya = "Priya knows a roofer, so I will ask her for a quote by Monday."
    private static let gate = "Say by Thursday whether someone can open the gate."
    private static let ladder = "Maria, please bring the van keys and the red ladder."

    @Test(arguments: [
        Case("What is still to do?", .todo, NotesAskTests.gate), Case("What did I promise?", .todo, "Ask Priya for a quote"),
        Case("What is still to do about the felt?", .todo, "Buy the felt"),
        Case("Notes from yesterday", .day, "van"), Case("Notes from today", .day, "keys"),
        Case("Show me my notes from last Monday", .day, "committee"), Case("What did I record last week?", .day, "garage"),
        Case("Notes from this week", .day, "keys"),
        Case("What did Maria say about the van?", .person, NotesAskTests.van), Case("What did Maria say?", .person, "Hi, it is about Saturday."),
        Case("What has Maria said about the gate?", .person, "Could you open the gate?"),
        Case("Anything from Maria about Saturday?", .person, "Hi, it is about Saturday."),
        Case("What does Maria want?", .person, "Hi, it is about Saturday."),
        Case("What did Priya say about the roof?", .person, NotesAskTests.priya),
        Case("How much will the brake pads cost?", .words, "The garage says the car needs new brake pads."),
        Case("When is the roof quote?", .words, NotesAskTests.priya),
        Case("Are we replacing the felt?", .words, "We will not replace the felt before the frost."),
        Case("What did I say about the roof?", .own, "The shed roof leaks in two places."),
        Case("ladder", .words, NotesAskTests.ladder), Case("Where are the van keys?", .words, NotesAskTests.ladder),
        Case("Where is the ferry?", .words, nil), Case("What did anyone say about ferry tickets?", .words, nil),
    ])
    func englishQuestions(item: Case) async {
        await Self.check(item, Self.english)
    }

    private static let carrinha = "A carrinha não pode vir às oito, só às nove e meia."
    private static let orcamento = "Na reunião decidimos que o orçamento do telhado é de duzentos euros."
    private static let horta = "Regar os tomates e comprar sementes de cenoura."
    private static let ola = "Olá, é sobre o telhado."
    private static let portao = "Dizer se podes abrir o portão."

    @Test(arguments: [
        Case("O que falta fazer?", .todo, NotesAskTests.portao), Case("O que é que eu prometi?", .todo, "Ligar ao pedreiro"),
        Case("O que falta fazer com o pedreiro?", .todo, "Ligar ao pedreiro"), Case("Que tarefas tenho?", .todo, NotesAskTests.portao),
        Case("Notas de ontem", .day, "telhado"), Case("O que gravei hoje?", .day, "escada"),
        Case("Notas desta semana", .day, "escada"), Case("Notas da semana passada", .day, "horta"),
        Case("Notas de segunda-feira", .day, "reuniao"),
        Case("O que disse o João sobre a carrinha?", .person, NotesAskTests.carrinha), Case("O que é que o João disse?", .person, NotesAskTests.ola),
        Case("O que o João disse sobre o portão?", .person, "Podes abrir o portão até quinta?"),
        Case("Mensagens do João", .person, NotesAskTests.ola),
        Case("O que disse a Rita sobre o orçamento?", .person, "A Rita vai mandar o orçamento amanhã."),
        Case("Qual é o orçamento do telhado?", .words, NotesAskTests.orcamento), Case("Quando vem a carrinha?", .words, NotesAskTests.carrinha),
        Case("tomates", .words, NotesAskTests.horta), Case("O que eu disse sobre o telhado?", .own, NotesAskTests.orcamento),
        Case("reuniao", .words, NotesAskTests.orcamento), Case("sementes de cenouras", .words, NotesAskTests.horta),
        Case("Há alguma coisa sobre o pedreiro?", .words, "Tenho de ligar ao pedreiro na sexta."),
        Case("bilhetes do barco", .words, nil),
    ])
    func portugueseQuestions(item: Case) async {
        await Self.check(item, Self.portuguese)
    }

    @Test func theAnswerSaysHowItReadTheQuestion() async {
        let answer = await Self.ask("What did Maria say about the van?")
        #expect(answer.understood == "Notes from Maria about: van")
        #expect(answer.lines.allSatisfy { $0.noteId == "van" && $0.who == "Maria" })
        #expect(await Self.ask("Notes from yesterday").understood == "Notes from yesterday")
    }

    @Test func nothingFoundSaysSoWithTheWords() async {
        let answer = await Self.ask("Where is the ferry?")
        #expect(answer.lines.isEmpty)
        #expect(answer.understood == "Lines with: ferry")
        #expect(answer.remarks.contains("No note has these words."))
    }

    @Test func aNegationIsKeptWholeAcrossLines() async {
        let split = [Self.note("n", 22, 9, ["We will not", "replace the felt."])]
        let line = await Self.ask("replacing the felt", split).lines.first
        #expect(line?.text == "We will not replace the felt.")
        #expect(line?.atMs == 0)
    }

    @Test func whatSomebodySaidNeverComesFromNotesSentToThem() async {
        let answer = await Self.ask("What did Maria say about the ladder?")
        #expect(answer.lines.isEmpty)
        #expect(answer.remarks.contains("No note from Maria has these words."))
    }

    @Test func aPersonWithNoNoteIsSaidSo() async {
        let answer = await Self.ask("What did Nigel say about the roof?")
        #expect(answer.lines.isEmpty)
        #expect(answer.remarks.contains("No note from Nigel is here."))
        #expect(answer.remarks.contains("No line names Nigel."))
        let named = await Self.ask("What did Priya say about the roof?")
        #expect(named.remarks.contains("No note from Priya is here."))
        #expect(named.remarks.contains("These lines name Priya."))
    }

    @Test func theTicksAreTheNotesOwn() async throws {
        let answer = await Self.ask("What is still to do?")
        let task = try #require(answer.tasks.first { $0.noteId == "committee" })
        // The words the note's page keeps a tick under.
        let debrief = try #require(Self.english[1].run.debrief)
        #expect(DebriefMarkdown.tasks(in: debrief).contains(task.raw))
        #expect(task.who == "You")
        let after = await Self.ask("What is still to do?", ticked: ["committee": [task.raw]])
        #expect(!after.tasks.contains { $0.raw == task.raw })
        #expect(after.tasks.count == answer.tasks.count - 1)
    }

    @Test func wordsAreShownWithTheirCorrections() async {
        var fixed = Self.note("n", 22, 9, ["Put it in the volt."])
        fixed.fixes = ["volt": "vault"]
        #expect(await Self.ask("Where is the vault?", [fixed]).lines.first?.text == "Put it in the vault.")
        // Found by the word as heard, shown as corrected.
        #expect(await Self.ask("volt", [fixed]).lines.first?.text == "Put it in the vault.")
    }

    @Test func aChosenProjectLimitsTheAsking() async {
        var notes = Self.english
        notes[1].projectIds = ["p"]
        let answer = await NotesAsker().answer(Self.request("van roof", notes, project: "p",
                                                            projects: [Project(id: "p", name: "Allotment")]), root: nil)
        #expect(answer?.lines.isEmpty == false)
        #expect(answer?.lines.allSatisfy { $0.noteId == "committee" } == true)
        #expect(answer?.remarks.contains("Only notes in the project Allotment.") == true)
    }

    @Test func notesNotLookedAtAreSaid() async {
        var writing = Self.note("w", 23, 9, [])
        writing.processing = true
        let answer = await Self.ask("ferry", [writing, Self.note("s", 22, 9, [])])
        #expect(answer.remarks.contains("1 note is still being written up, so what was said in it was not looked at."))
        #expect(answer.remarks.contains("1 note has no transcript, so what was said in it was not looked at."))
    }

    @Test func theSummaryIsLookedAtOnlyWhenNothingSaidMatches() async {
        let noted = [Self.note("n", 22, 9, ["Something else."], actions: ["Book the plumber"])]
        let line = await Self.ask("plumber", noted).lines.first
        #expect(line?.text == "Book the plumber")
        #expect(line?.source == .summary)
        #expect(line?.atMs == nil)
    }

    @Test func aDayThatHoldsNothingLooksFurther() async {
        let answer = await Self.ask("brake pads yesterday")
        #expect(answer.lines.first?.noteId == "garage")
        #expect(answer.remarks.contains("Nothing from yesterday has these words. These are from other days."))
    }

    @Test func nothingIsWrittenToDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "vd-ask-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = await NotesAsker().answer(Self.request("What did Maria say about the van?", Self.english), root: root)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func aCancelledQuestionGivesNothing() async {
        let asker = NotesAsker()
        let request = Self.request("van", Self.english)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await asker.answer(request, root: nil)
        }
        #expect(await task.value == nil)
        #expect(await asker.answer(request, root: nil) != nil)
    }

    /// The work is bounded by counting it, not by a clock: each note's words are made ready once.
    @Test func manyNotesAreMadeReadyOnce() async {
        let said = (0..<60).map { "Invented line \($0) about the allotment, the shed and the water butts." }
        let many = (0..<300).map { Self.note("n\($0)", 1 + $0 % 22, $0 % 24, said) }
        let asker = NotesAsker()
        let first = await asker.answer(Self.request("shed water", many), root: nil)
        #expect(first?.lines.count == NotesAsker.mostLines)
        _ = await asker.answer(Self.request("allotment", many), root: nil)
        #expect(await asker.made == 300)
    }

    @Test func theCopyHoldsTheQuestionAndTheLines() async {
        let answer = await Self.ask("What did Maria say about the van?")
        let text = answer.text { _ in "22 Dec" }
        #expect(text.hasPrefix("What did Maria say about the van?\nNotes from Maria about: van"))
        #expect(text.contains("- " + Self.van))
    }

    @Test func aPersonAndADayWithNothingSaysTheDayAndShowsOtherDays() async {
        let english = await Self.ask("What did Maria say about the van today?")
        #expect(english.remarks.contains("No note from Maria from today. These are from other days."))
        #expect(!english.remarks.contains("No note from Maria is here."))
        #expect(english.lines.first?.text == Self.van)
        let portuguese = await Self.ask("O que disse o João hoje?", Self.portuguese)
        #expect(portuguese.remarks.contains("No note from João from today. These are from other days."))
        #expect(portuguese.lines.first?.text == Self.ola)
    }

    @Test func aPersonOutsideTheProjectIsSaidSo() async {
        var notes = Self.english
        notes[1].projectIds = ["p"]
        let answer = await NotesAsker().answer(Self.request("What did Maria say about the van?", notes, project: "p",
                                                            projects: [Project(id: "p", name: "Allotment")]), root: nil)
        #expect(answer?.remarks.contains("No note from Maria in this project.") == true)
        #expect(answer?.remarks.contains("No note from Maria is here.") == false)
    }

    @Test func aNoteSentBackToThemIsStillTheirs() async {
        var notes = Self.english
        notes[0].sends = [NoteSend(to: "Maria", at: Self.date(23))]
        #expect(await Self.ask("What did Maria say about the van?", notes).lines.first?.text == Self.van)
    }

    @Test func theCopyNeverGivesMyAddedLineAsTheirs() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "vd-ask-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = root.appending(path: "van", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("Take the blue tarpaulin".utf8).write(to: folder.appending(path: "line.txt"))
        let found = await NotesAsker().answer(Self.request("What did Maria say about the tarpaulin?", Self.english), root: root)
        let answer = try #require(found)
        #expect(answer.lines.first?.shownWho == "Your added line")
        let text = answer.text { _ in "22 Dec" }
        #expect(text.contains("22 Dec, Your added line)"))
        #expect(!text.contains("22 Dec, Maria)"))
    }

    @MainActor @Test func askingAgainAfterATickIsWorkedOutAnew() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "vd-ask-\(UUID().uuidString)", directoryHint: .isDirectory)
        let session = NotesAskSession()
        let request = Self.request("What is still to do?", Self.english)
        session.ask(request.question, project: nil, otherFilters: false)
        await session.run(request, root: root, ticked: [:])
        let before = try #require(session.answer)
        session.ask(request.question, project: nil, otherFilters: false)
        // The old answer stays until the new one is made.
        #expect(session.answer == before)
        await session.run(request, root: root, ticked: ["committee": ["[me] Ask Priya for a quote"]])
        #expect(session.answer?.tasks.count == before.tasks.count - 1)
    }

    @Test func aLongSentenceIsNotCutBeforeItsNot() {
        func lines(_ texts: [String], pauseBefore: Int) -> [TranscriptLine] {
            var at = 0
            return texts.enumerated().map { index, text in
                at += index == pauseBefore ? 3000 : 100
                let line = TranscriptLine(startMs: at, endMs: at + 900, text: text)
                at += 900
                return line
            }
        }
        let filler = "and then we talked about the shed"
        // Sixty-odd words: whole.
        let short = lines(Array(repeating: filler, count: 8) + ["but we will not", "replace the felt."], pauseBefore: 9)
        #expect(NotesAsker.sentences(short).count == 1)
        // Past the limit, with the longest pause straight after "not": cut somewhere else, and marked.
        let long = lines(Array(repeating: filler, count: 14) + ["but we will not", "replace the felt."], pauseBefore: 15)
        let cut = NotesAsker.sentences(long)
        #expect(cut.count > 1)
        #expect(cut.last?.text.contains("will not replace the felt.") == true)
        #expect(cut.first?.text.hasSuffix(" …") == true)
        #expect(cut.last?.text.hasPrefix("… ") == true)
    }

    @Test(arguments: ["What is still to do on Friday?", "What do I still have to do on Friday?"])
    func aWeekdayInAStillToDoQuestionNamesTheTask(question: String) async {
        let notes = [Self.note("a", 22, 9, ["One."], actions: ["[me] Water the beans", "[me] Ring the bank on Friday"])]
        let answer = await Self.ask(question, notes)
        #expect(answer.tasks.map(\.what) == ["Ring the bank on Friday", "Water the beans"])
    }

    @Test(arguments: ["What do I need to do today?", "What is still to do this week?", "What do I have to do today"])
    func stillToDoTodayIsNotOnlyFromTodaysNotes(question: String) async {
        let answer = await Self.ask(question)
        #expect(answer.tasks.map(\.what) == [Self.gate, "Ask Priya for a quote", "Buy the felt"])
        #expect(answer.remarks.contains("These are from notes of any day."))
    }

    @Test func oQueFaltaFazerHoje() async {
        let answer = await Self.ask("O que falta fazer hoje?", Self.portuguese)
        #expect(answer.tasks.map(\.what) == [Self.portao, "Ligar ao pedreiro"])
    }

    @Test func tasksFromADaysNotesAreOnlyTheirs() async {
        #expect(await Self.ask("What is still to do from yesterday?").tasks.map(\.what) == [Self.gate])
        #expect(await Self.ask("Tasks from today").tasks.isEmpty)
    }

    @Test func oMesmoEmPortugues() async {
        let notes = [Self.note("a", 22, 9, ["Um."], locale: "pt-PT", actions: ["[eu] Regar", "[eu] Ligar ao banco na sexta"],
                               heading: "Ações")]
        let answer = await Self.ask("O que falta fazer na sexta?", notes)
        #expect(answer.tasks.map(\.what) == ["Ligar ao banco na sexta", "Regar"])
    }

    @Test(arguments: ["What does the roof need?", "What did the plumber say?", "O que disse o pedreiro?",
                      "O que precisa o telhado?"])
    func aThingIsNotAPerson(question: String) {
        #expect(AskParser.parse(question, names: ["Maria"]).intent == .words)
    }

    @Test func wordsThatAreAProjectsNameSayNoLine() async {
        for (question, name) in [("greenhouse", "Greenhouse"), ("estufa", "Estufa")] {
            let answer = await NotesAsker().answer(Self.request(question, Self.english,
                                                                projects: [Project(id: "g", name: name)]), root: nil)
            #expect(answer?.remarks.contains("No line in a note has these words.") == true)
        }
    }

    @Test func aPromiseIsOnlyTheirOwnTask() async {
        #expect(await Self.ask("What did I promise?").tasks.map(\.what) == ["Ask Priya for a quote"])
        #expect(await Self.ask("O que é que eu prometi?", Self.portuguese).tasks.map(\.what) == ["Ligar ao pedreiro"])
    }

    @Test func aPromiseWithOtherWordsSaysOnlyTheirOwnAreShown() async {
        let answer = await Self.ask("What did I promise about the zebra?")
        #expect(answer.tasks.map(\.what) == ["Ask Priya for a quote"])
        #expect(answer.remarks.contains("No open task of yours has these words. All your open tasks are shown."))
        let none = await Self.ask("What did I promise?", [Self.note("a", 21, 9, ["Felt."], actions: ["Buy the felt"])])
        #expect(none.remarks.contains("No open task is marked as yours."))
        #expect(!none.remarks.contains("No open task found."))
    }

    @Test func linesThatNameSomebodySayTheyAreFromAnyDay() async {
        let answer = await Self.ask("What did Priya say today?")
        #expect(answer.lines.first?.noteId == "committee")
        #expect(answer.remarks.contains("They are from any day."))
        let undated = await Self.ask("What did Priya say?")
        #expect(!undated.remarks.contains("They are from any day."))
    }

    @Test(arguments: [("shed roof", "roof shed"), ("telhado carrinha", "carrinha telhado")])
    func aNewerLineIsNotPutUnderAnOlderOneForNearness(older: String, question: String) async {
        let words = older.split(separator: " ")
        let notes = [Self.note("old", 15, 9, ["\(older)."]),
                     Self.note("new", 22, 9, ["\(words[0]) is one thing and much later comes the \(words[1])."])]
        #expect(await Self.ask(question, notes).lines.map(\.noteId) == ["new", "old"])
    }

    @Test(arguments: ["beans", "feijão"])
    func aListCutShortSaysHowManyThereWere(word: String) async {
        let notes = (0..<12).map { Self.note("n\($0)", 1 + $0, 9, ["About the \(word)."]) }
        let answer = await Self.ask(word, notes)
        #expect(answer.lines.count == 5)
        #expect(answer.remarks.contains("5 of 12 lines are shown."))
        #expect(Set(answer.more) == Set(notes.map(\.id)))
        let filter = NoteFilter(only: Set(answer.more.prefix(2)))
        #expect(filter.apply(notes, index: NoteIndex()).count == 2)
    }

    @Test func theRaiseAboveTheBoxGoesWithTheKeyboard() {
        #expect(TalkButtonPlace.lifts(idleHidden: true, keyboardUp: false))
        #expect(!TalkButtonPlace.lifts(idleHidden: true, keyboardUp: true))
        #expect(!TalkButtonPlace.lifts(idleHidden: false, keyboardUp: false))
    }

    @Test func theIdleTalkButtonIsLeftOffAndARecordingKeepsIt() {
        #expect(!TalkButtonPlace.showsButton(idleHidden: true, talking: false, recording: false))
        #expect(TalkButtonPlace.showsButton(idleHidden: true, talking: true, recording: false))
        #expect(TalkButtonPlace.showsButton(idleHidden: true, talking: false, recording: true))
        #expect(TalkButtonPlace.showsButton(idleHidden: false, talking: false, recording: false))
    }
}
