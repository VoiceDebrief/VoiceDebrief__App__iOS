import Foundation
import Testing
@testable import VoiceDebrief

/// Search in Notes. All the words below are invented.
struct NoteSearchTests {
    private func note(said: [String] = [], debrief: String? = nil, sentTo: [String] = [], fixes: [String: String]? = nil,
                      id: String = "n1") -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        if !said.isEmpty {
            run.transcript = Transcript(localeId: "en-GB", lines: said.enumerated().map {
                TranscriptLine(startMs: $0.offset * 1000, endMs: $0.offset * 1000 + 900, text: $0.element)
            })
        }
        run.debrief = debrief
        var note = Note(id: id, createdAt: Date(timeIntervalSince1970: 0), run: run, audioName: nil, processing: false)
        note.fixes = fixes
        if !sentTo.isEmpty { note.sends = sentTo.map { NoteSend(to: $0, at: Date(timeIntervalSince1970: 0)) } }
        return note
    }

    private func match(_ note: Note, _ query: String, line: String? = nil) -> NoteSearch.Match? {
        NoteSearch.match(NoteSearch.fields(of: note, line: line), words: NoteSearch.words(in: query))
    }

    @Test func caseAndAccentsDoNotMatter() {
        let spoken = note(said: ["A reunião é amanhã às três."])
        #expect(match(spoken, "REUNIAO amanha") != nil)
        #expect(match(spoken, "Amanhã") != nil)
        #expect(match(note(said: ["The cafe opens late."]), "Café") != nil)
    }

    @Test func everyWordMustBeThereInAnyPart() {
        let both = note(said: ["Order the paint on Monday."], debrief: "## Actions\n- Ring the plumber", sentTo: ["Sam (invented)"])
        #expect(match(both, "paint plumber sam") != nil)
        #expect(match(both, "paint electrician") == nil)
    }

    @Test func theAddedLineTheCleanTextAndTheRecipientAreSearched() {
        var made = note(said: ["Something else."])
        made.clean = CleanText(passages: [CleanPassage(startMs: 0, endMs: 1, heard: "x", clean: "The ladder is in the shed.",
                                                       questions: [], seconds: 0, problem: nil)],
                               madeAt: Date(timeIntervalSince1970: 0), glossaryWords: [], contextSize: nil, finished: true)
        #expect(match(made, "ladder") != nil)
        #expect(match(made, "receipt", line: "Keep the receipt") != nil)
        #expect(match(note(sentTo: ["Maria (invented)"]), "maria")?.snippet == "Sent to Maria (invented)")
    }

    @Test func theDebriefsHeadingsAreNotSearched() {
        let written = note(said: ["Paint."], debrief: "## In one sentence\nBuy paint.\n## Actions\n- Buy a brush")
        #expect(match(written, "actions") == nil)
        #expect(match(written, "brush") != nil)
    }

    @Test func aTitleMatchHasNoExtraLine() {
        let written = note(said: ["Paint the fence on Saturday."])
        #expect(match(written, "fence") == NoteSearch.Match(snippet: nil))
    }

    @Test func aMatchFurtherOnShowsTheWordsAroundIt() throws {
        let filler = Array(repeating: "and then we talked about other things", count: 20).joined(separator: " ")
        let long = note(said: ["Notes from the morning walk with the dog by the river and back.", filler,
                               "Remember the blue umbrella by the door.", filler])
        let snippet = try #require(match(long, "umbrella")?.snippet)
        #expect(snippet.contains("blue umbrella by the door"))
        #expect(snippet.hasPrefix("…"))
        #expect(snippet.hasSuffix("…"))
        #expect(snippet.count < 120)
    }

    @Test func aShortTextIsShownWhole() {
        let text = "Call the garage"
        let range = text.range(of: "garage")!
        #expect(NoteSearch.snippet(of: text, around: range) == "Call the garage")
    }

    @Test func aFixedWordIsFoundByEitherForm() {
        // The second line: the title is the first line, and is searched as the list shows it.
        let fixed = note(said: ["Before we leave.", "Put it in the volt."], fixes: ["volt": "vault"])
        #expect(match(fixed, "vault") != nil)
        #expect(match(fixed, "volt")?.snippet?.hasPrefix("Heard: ") == true)
    }

    @Test func eitherApostropheAndStrayPunctuationAreAccepted() {
        let spoken = note(said: ["It is in Ana’s bag."])
        #expect(match(spoken, "ana's") != nil)
        #expect(match(spoken, "bag,") != nil)
        #expect(NoteSearch.words(in: "  Bag bag  BAG ") == ["bag"])
        #expect(NoteSearch.words(in: "   ").isEmpty)
    }

    @Test func noMatchIsSaidOnlyOfTheWordsSearched() {
        #expect(NoteSearch.saysNoMatch(words: ["paint"], searched: ["paint"], found: 0))
        #expect(!NoteSearch.saysNoMatch(words: ["paints"], searched: ["paint"], found: 0))
        #expect(!NoteSearch.saysNoMatch(words: ["paint"], searched: nil, found: 0))
        #expect(!NoteSearch.saysNoMatch(words: ["paint"], searched: ["paint"], found: 2))
        #expect(!NoteSearch.saysNoMatch(words: [], searched: [], found: 0))
    }

    @Test func aDeletedNotesTextIsNotKept() async {
        let searcher = NoteSearcher()
        let root = FileManager.default.temporaryDirectory
        let both = [note(said: ["One."], id: "a"), note(said: ["Two."], id: "b")]
        _ = await searcher.search(["one"], in: both, root: root)
        #expect(await searcher.cachedIds == ["a", "b"])
        _ = await searcher.search(["one"], in: [both[0]], root: root)
        #expect(await searcher.cachedIds == ["a"])
    }

    /// A note written by an early build has none of the later fields.
    @Test func anOldNoteIsStillFound() throws {
        let json = """
        {"id":"old","createdAt":"2026-11-13T10:00:00Z","processing":false,
         "run":{"source":"Recorded here","localeId":"en-GB","sections":1,"debriefHasAllSections":false,"steps":[],
                "transcript":{"localeId":"en-GB","lines":[{"startMs":0,"endMs":900,"text":"Water the tomatoes."}]}}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(Note.self, from: Data(json.utf8))
        #expect(match(old, "tomatoes") != nil)
    }

    @Test func manyLongNotesAreSearchedAndTheAddedLineIsReadFromItsFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "search-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let long = Array(repeating: "A sentence about nothing in particular.", count: 200)
        let notes = (0..<300).map { note(said: long, id: "n\($0)") }
        let folder = root.appending(path: "n7", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Bring the ladder".utf8).write(to: folder.appending(path: "line.txt"))

        let searcher = NoteSearcher()
        let all = await searcher.search(["particular"], in: notes, root: root)
        #expect(all?.count == 300)
        let one = await searcher.search(["ladder"], in: notes, root: root)
        #expect(one?.keys.sorted() == ["n7"])
        // Removed from the note, it no longer matches.
        try FileManager.default.removeItem(at: folder.appending(path: "line.txt"))
        let none = await searcher.search(["ladder"], in: notes, root: root)
        #expect(none?.isEmpty == true)
    }
}
