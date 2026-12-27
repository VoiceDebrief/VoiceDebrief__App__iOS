import Foundation
import Testing
@testable import VoiceDebrief

/// Projects, the filters in Notes and the suggestion. Every name and word below is invented.
struct ProjectTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        calendar.firstWeekday = 2
        return calendar
    }

    private func note(_ id: String, daysAgo: Double = 0, said: String = "Something short.", projects: [String]? = nil,
                      from: String? = nil, sentTo: [String] = [], debrief: String? = nil) -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: said)])
        run.debrief = debrief
        var made = Note(id: id, createdAt: Self.now.addingTimeInterval(-daysAgo * 86_400), run: run,
                        audioName: nil, processing: false)
        made.projectIds = projects
        if let from { made.received = ReceivedNote(sharedAt: made.createdAt, from: from, onlineByItself: false) }
        if !sentTo.isEmpty { made.sends = sentTo.map { NoteSend(to: $0, at: made.createdAt) } }
        return made
    }

    private let work = Project(id: "w", name: "Work")
    private let friends = Project(id: "f", name: "Friends")

    private func suggestion(_ new: Note, _ earlier: [Note], contacts: [String] = []) -> Project? {
        ProjectSuggestion.suggest(for: new, among: earlier + [new], projects: [work, friends], contacts: contacts, now: Self.now)
    }

    @Test func namesAreTrimmedAndNeverDoubledByCaseOrAccents() {
        #expect(ProjectRules.tidy("  The   café  ") == "The café")
        #expect(ProjectRules.tidy("   ") == nil)
        let cafe = Project(id: "c", name: "Café")
        #expect(ProjectRules.clash("CAFE ", in: [cafe])?.id == "c")
        #expect(ProjectRules.clash("cafe", in: [cafe], except: "c") == nil)
    }

    @Test @MainActor func theStoreKeepsOrderAndNeverMakesASecondOfAName() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "projects-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = ProjectStore(file: file)
        let one = try #require(store.add(name: "Work"))
        let two = try #require(store.add(name: "Friends", colour: .green, symbol: .people))
        #expect(store.add(name: " work ")?.id == one.id)
        #expect(store.add(name: "  ") == nil)
        #expect(!store.change(two.id, name: "WORK", colour: .red, symbol: .star))
        store.move(from: IndexSet(integer: 1), to: 0)
        #expect(ProjectStore(file: file).all.map(\.name) == ["Friends", "Work"])
        store.remove(two.id)
        #expect(ProjectStore(file: file).all.map(\.id) == [one.id])
    }

    @Test func aColourThisBuildDoesNotKnowStillReads() throws {
        let data = Data(#"[{"id":"a","name":"Work","colour":"ultraviolet","symbol":"rocket"}]"#.utf8)
        let read = try JSONDecoder().decode([Project].self, from: data)
        #expect(read == [Project(id: "a", name: "Work")])
    }

    @Test func aRemovedProjectsIdCountsForNothing() {
        let made = note("n", projects: ["gone", "w"])
        #expect(ProjectRules.projects(of: made, in: [work, friends]) == [work])
    }

    @Test @MainActor func puttingNotesInChangesOnlyTheirProjectsAndOlderNotesStillRead() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteStore(root: root)
        let made = try #require(store.begin(source: "Recorded here", localeId: "en-GB")).note
        #expect(made.projectIds == nil)
        store.addToProject([made.id], "w")
        store.addToProject([made.id], "f")
        store.addToProject([made.id], "w")
        #expect(NoteStore(root: root).note(made.id)?.projectIds == ["w", "f"])
        store.toggleProject(made.id, "w")
        #expect(store.note(made.id)?.projectIds == ["f"])
        #expect(store.note(made.id)?.projectAsked == true)
    }

    @Test @MainActor func theChoiceOnRecordIsForOneKeptNote() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "next-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteStore(root: root.appending(path: "notes", directoryHint: .isDirectory))
        let projects = ProjectStore(file: root.appending(path: "projects.json"))
        let made = try #require(projects.add(name: "Work"))
        let next = NextProject()
        next.projectId = made.id
        // Thrown away: the choice stays for the next try.
        let first = try #require(store.begin(source: "Recorded here", localeId: "en-GB")).note
        next.recordingChanged(first.id, store: store, projects: projects)
        store.delete(first.id)
        next.recordingChanged(nil, store: store, projects: projects)
        #expect(next.projectId == made.id)
        // Made with the talk button, which does not show the choice: not in the project, and the choice stays.
        let talked = try #require(store.begin(source: "Recorded here", localeId: "en-GB")).note
        next.recordingChanged(talked.id, talking: true, store: store, projects: projects)
        next.recordingChanged(nil, talking: true, store: store, projects: projects)
        #expect(store.note(talked.id)?.projectIds == nil)
        #expect(next.projectId == made.id)
        // Kept: back to none.
        let second = try #require(store.begin(source: "Recorded here", localeId: "en-GB")).note
        next.recordingChanged(second.id, store: store, projects: projects)
        next.recordingChanged(nil, store: store, projects: projects)
        #expect(next.projectId == nil)
        #expect(store.note(second.id)?.projectIds == [made.id])
    }

    @Test func filtersCombine() {
        let notes = [note("a", projects: ["w"], from: "Maria"), note("b", daysAgo: 40, projects: ["w"], sentTo: ["MARIA"]),
                     note("c", projects: ["f"], sentTo: ["Sam"])]
        let index = NoteIndex.make(notes, contacts: [])
        #expect(index.people.map(\.id) == ["maria", "sam"])
        var filter = NoteFilter(project: "w", person: "maria")
        #expect(filter.apply(notes, index: index, now: Self.now, calendar: Self.calendar).map(\.id) == ["a", "b"])
        filter.date = .month
        #expect(filter.apply(notes, index: index, now: Self.now, calendar: Self.calendar).map(\.id) == ["a"])
        filter.date = nil
        filter.received = true
        #expect(filter.apply(notes, index: index, now: Self.now, calendar: Self.calendar).map(\.id) == ["a"])
        #expect(filter.narrowedBy(projectName: "Work", personName: "Maria", words: ["paint"])
                == "Narrowed by received notes only, the project Work, the person Maria, the words \"paint\".")
    }

    @Test func aRangeHoldsBothItsDaysInEitherOrder() {
        let one = Self.now.addingTimeInterval(-3 * 86_400)
        let forward = DateFilter.range(one, Self.now).interval(now: Self.now, calendar: Self.calendar)
        let back = DateFilter.range(Self.now, one).interval(now: Self.now, calendar: Self.calendar)
        #expect(forward.start == back.start && forward.end == back.end)
        #expect(forward.end.timeIntervalSince(forward.start) == 4 * 86_400)
    }

    @Test func aTaskOwnerCountsOnlyWhenItIsAKnownName() {
        var made = note("a")
        var graphic = Infographic()
        graphic.tasks = [InfoTask(what: "Ring", who: "Maria"), InfoTask(what: "Pay", who: "the team")]
        made.infographic = graphic
        #expect(NoteIndex.make([made], contacts: ["Maria"]).byNote["a"] == ["maria"])
        #expect(NoteIndex.make([made], contacts: []).byNote["a"] == nil)
    }

    @Test func aPersonOnOneProjectsNotesIsSuggested() {
        let earlier = [note("a", daysAgo: 3, projects: ["w"], from: "Priya"), note("b", daysAgo: 2, projects: ["w"], sentTo: ["Priya"])]
        #expect(suggestion(note("n", said: "I spoke to Priya."), earlier) == work)
        // The same person on another project's note: quiet.
        let both = earlier + [note("c", daysAgo: 1, projects: ["f"], from: "Priya")]
        #expect(suggestion(note("n", said: "I spoke to Priya."), both) == nil)
    }

    @Test func sharedWordsAreSuggestedAndTooFewAreNot() {
        let earlier = [note("a", daysAgo: 3, said: "The scaffold and the plaster for the gable.", projects: ["w"]),
                       note("b", daysAgo: 2, said: "Gable plaster waits for the scaffold.", projects: ["w"])]
        #expect(suggestion(note("n", said: "Scaffold, plaster, gable."), earlier) == work)
        #expect(suggestion(note("n", said: "Scaffold and plaster."), earlier) == nil)
    }

    @Test func theQuestionIsNotAskedAgainNorOfAnOldNote() {
        let earlier = [note("a", daysAgo: 30, projects: ["w"], from: "Priya"), note("b", daysAgo: 20, projects: ["w"], from: "Priya")]
        var answered = note("n", said: "Priya again.")
        #expect(suggestion(answered, earlier) == work)
        answered.projectAsked = true
        #expect(suggestion(answered, earlier) == nil)
        #expect(suggestion(note("o", daysAgo: 8, said: "Priya again."), earlier) == nil)
        #expect(suggestion(note("p", said: "Priya again.", projects: ["f"]), earlier) == nil)
    }

    @Test func openTasksLeaveOutThoseTicked() {
        let made = note("a", debrief: "## Actions\n- Ring Sam\n- Order paint\n- Order paint")
        #expect(OpenTask.of([made]) { _ in ["Ring Sam"] }.map(\.text) == ["Order paint"])
    }

    @Test func searchFindsAProjectsName() async {
        let root = FileManager.default.temporaryDirectory
        let found = await NoteSearcher().search(["friends"], in: [note("a", projects: ["f"]), note("b")], root: root,
                                                projects: [friends])
        #expect(found?.keys.sorted() == ["a"])
        #expect(found?["a"]?.snippet == "Project: Friends")
    }

    @Test @MainActor func projectNamesAreNotInAVaultCopy() {
        var made = note("a", projects: ["w"])
        made.run.debrief = "## Actions\n- Ring Sam"
        let files = VaultBook.files(for: made.run, audio: nil, audioName: nil, id: "x", date: Self.now)
        for data in files.values {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("projectIds") && !text.contains("Work"))
        }
    }

    @Test func theShareSheetPassesOnOnlyTheId() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "parcel-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "voice.m4a")
        try Data([0]).write(to: source)
        let inbox = ShareInbox(root: root.appending(path: "inbox", directoryHint: .isDirectory))
        let parcel = try inbox.keep(fileAt: source, originalName: "voice.m4a", typeIdentifier: "public.mpeg-4-audio",
                                    seconds: 1, details: ShareDetails(projectId: "w"))
        #expect(inbox.waiting().first?.parcel.projectId == "w")
        #expect(parcel.projectId == "w")
        // A record written before projects were kept still reads.
        let old = Data(#"{"format":"voicedebrief.ai/share-app/v1","languages":[],"recentLanguages":[],"senders":[]}"#.utf8)
        #expect(try JSONDecoder().decode(ShareAppRecord.self, from: old).projects == nil)
    }
}

/// What a task looks like on a note's page and a project's page. The words are invented.
struct TaskWordsTests {
    @Test func theScreenSaysWhoInWordsAndNeverInBrackets() {
        let mine = TaskWords.shown("[me] Ring the hall")
        #expect(mine.who == "You" && mine.what == "Ring the hall")
        let theirs = TaskWords.shown("[Maria] Send the quote")
        #expect(theirs.who == "Maria" && theirs.what == "Send the quote")
        let nobody = TaskWords.shown("Order paint")
        #expect(nobody.who.isEmpty && nobody.what == "Order paint")
        #expect(TaskWords.shown("Open the gate", received: true).who == "You")
        let portuguese = TaskWords.shown("[eu] Ligar à sala", language: "pt")
        #expect(portuguese.who == "Eu" && portuguese.what == "Ligar à sala")
        #expect(TaskWords.shown("[me] Ring the hall", language: "en").who == "You")
        #expect(TaskWords.oneLine("[me] Ring the hall") == "You: Ring the hall")
    }

    @Test func theTaskAndItsTickKeepTheWordsAsWritten() {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.debrief = "## Actions\n- [me] Ring the hall\n- [Maria] Send the quote\n"
        let note = Note(id: "a", createdAt: Date(timeIntervalSince1970: 1_800_000_000), run: run,
                        audioName: nil, processing: false)
        #expect(OpenTask.of([note]) { _ in [] }.map(\.text) == ["[me] Ring the hall", "[Maria] Send the quote"])
        #expect(OpenTask.of([note]) { _ in ["[me] Ring the hall"] }.map(\.text) == ["[Maria] Send the quote"])
        #expect(TaskTicks.key("a") == "vd.tasksDone.a")
    }
}
