#if DEBUG
import Foundation

/// The invented week the screenshots show: a village fair that nobody held. Every word was typed by hand, no
/// model wrote any of it, and the page says so. Fixed dates, so that the pictures do not change with the day.
enum SampleWeek {
    static var calendar: Calendar { .current }

    private static func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)) ?? Date(timeIntervalSince1970: 1_772_000_000)
    }

    /// Thursday 12 March 2026: "today" in the sample.
    static var day: Date { date(12, 18) }

    struct Item {
        let day: Int
        let hour: Int
        let title: String
        let seconds: Double
        /// Phrases of the transcript, each with the second it starts at.
        let said: [(Int, String)]
        var decisions: [String] = []
        var tasks: [String] = []
        var sentTo: String? = nil

        var debrief: String {
            let points = ["- Invented sample."] + decisions.map { "- Decision: \($0)" }
            let actions = tasks.isEmpty ? ["- none mentioned"] : tasks.map { "- \($0)" }
            return "## Key points\n" + points.joined(separator: "\n") + "\n\n## Actions\n" + actions.joined(separator: "\n")
                + "\n\n## In one sentence\nInvented sample: \(title)."
        }
    }

    static let items: [Item] = [
        Item(day: 4, hour: 17, title: "Quick note from the car", seconds: 180,
             said: [(14, "Book the village hall for April"), (82, "I will pay the hall deposit by 20 March")],
             decisions: ["Book the village hall for April"], tasks: ["[me] Pay the hall deposit by 20 March"]),
        Item(day: 9, hour: 9, title: "Treasurer catch-up", seconds: 250,
             said: [(9, "We have raised £840 so far"), (18, "We need £1,200 in all, Priya says")]),
        Item(day: 9, hour: 12, title: "Ideas for the stalls", seconds: 170, said: [(5, "Priya and Sam had ideas for the stalls")]),
        Item(day: 10, hour: 9, title: "Fair committee", seconds: 365,
             said: [(40, "Move the fair to Saturday 18 April"), (95, "Keep entry free for children"),
                    (170, "Do we need a second car park?"), (242, "Priya will ask the school about parking"),
                    (311, "Tom will tell the band the new date"), (340, "I will send round the minutes")],
             decisions: ["Move the fair to Saturday 18 April", "Keep entry free for children"],
             tasks: ["[Tom] Tell the band the new date by Wednesday", "[Priya] Ask the school about parking by Monday",
                     "[me] Send round the minutes"]),
        Item(day: 10, hour: 14, title: "Posters and printing", seconds: 200, said: [(8, "Sam knows a printer for the posters")]),
        Item(day: 10, hour: 20, title: "After the meeting", seconds: 155, said: [(3, "Mrs Okafor will lend the urn")]),
        Item(day: 12, hour: 10, title: "Call with the hire firm", seconds: 240,
             said: [(130, "Book the smaller marquee"), (168, "I will confirm the marquee order today")],
             decisions: ["Book the smaller marquee"], tasks: ["[me] Confirm the marquee order today"]),
        Item(day: 12, hour: 15, title: "Hall visit", seconds: 300, said: [(66, "We can borrow 120 chairs, Tom says")]),
        Item(day: 13, hour: 9, title: "Walk home", seconds: 225,
             said: [(20, "Sam will print the posters by 27 March"), (52, "Who locks up on the night?")],
             tasks: ["[Sam] Print the posters by 27 March"]),
        Item(day: 13, hour: 16, title: "Volunteers list", seconds: 135, said: [(4, "Mrs Okafor has the volunteers list")]),
        Item(day: 11, hour: 11, title: "For Priya about the raffle", seconds: 60, said: [(1, "The raffle prizes are yours")],
             sentTo: "Priya (invented)"),
        Item(day: 11, hour: 12, title: "For Tom about the van", seconds: 45, said: [(1, "The van is booked for you")],
             sentTo: "Tom (invented)"),
    ]
}

extension SampleWorld {
    /// The invented week, only for the screens that picture it: its notes, and for the main one what a model
    /// might have added, typed by hand.
    func addSampleWeek() {
        guard set == .full, [.week, .weekBefore, .weekQuiet].contains(screen) else { return }
        var ids: [String: String] = [:]
        for item in SampleWeek.items {
            let at = SampleWeek.calendar.date(from: DateComponents(year: 2026, month: 3, day: item.day, hour: item.hour))
            guard let made = store.begin(source: SampleData.source, localeId: SampleData.localeId, now: at ?? SampleWeek.day)
            else { continue }
            try? SampleData.silence(seconds: 0.5).write(to: made.audio)
            var run = DebriefRun(source: SampleData.source, localeId: SampleData.localeId)
            run.audioSeconds = item.seconds
            run.transcript = Transcript(localeId: SampleData.localeId, lines: item.said.map {
                TranscriptLine(startMs: $0.0 * 1000, endMs: ($0.0 + 5) * 1000, text: $0.1)
            })
            run.debrief = item.debrief
            store.update(made.note.id, run: run, processing: false)
            store.setTitle(made.note.id, item.title)
            if let person = item.sentTo { store.recordSend(made.note.id, to: person, at: at ?? SampleWeek.day) }
            ids[item.title] = made.note.id
        }
        if let committee = ids["Fair committee"] {
            UserDefaults.standard.set(["[me] Send round the minutes"], forKey: TaskTicks.key(committee))
        }
        if screen == .week { keepSampleMade(ids) }
    }

    private func keepSampleMade(_ ids: [String: String]) {
        let span = WeekRules.span(.this, now: SampleWeek.day, calendar: .current)
        var made = MadeWeek(key: WeekRules.key(span: span, scope: WeekScope(), calendar: .current),
                            at: SampleWeek.day, online: true)
        made.sample = true
        made.headline = "The fair moves to Saturday, and money is still short"
        func id(_ title: String) -> String { ids[title] ?? "" }
        made.figures = [
            WeekFigure(value: "£840", label: "raised so far", noteId: id("Treasurer catch-up"), atMs: 9000),
            WeekFigure(value: "£1,200", label: "needed in all", noteId: id("Treasurer catch-up"), atMs: 18_000),
            WeekFigure(value: "120", label: "chairs to borrow", noteId: id("Hall visit"), atMs: 66_000),
        ]
        made.open = [
            WeekPoint(text: "Do we need a second car park?", noteId: id("Fair committee"), atMs: 170_000),
            WeekPoint(text: "Who locks up on the night?", noteId: id("Walk home"), atMs: 52_000),
        ]
        for note in WeekRules.notes(store.notes, span: span, scope: WeekScope()) where WeekRules.leftOut(note) == nil {
            made.sources[note.id] = WeekMaterial.of(note, lines: InfographicWords.lines(of: note), calendar: .current)?.fingerprint
        }
        WeekStore.shared.keep(made)
    }
}
#endif
