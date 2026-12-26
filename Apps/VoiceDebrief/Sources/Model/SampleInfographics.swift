#if DEBUG
import Foundation

/// An invented note with an infographic of each kind, for the screenshots. The words and the model's part
/// were typed by hand; the infographic is what `InfographicCheck` makes of them.
extension SampleData {
    static func infographicSample(_ kind: InfoKind) -> Sample {
        let made = invented(kind)
        let spoken = made.lines.enumerated().map { index, item in
            TranscriptLine(startMs: item.0 * 1000,
                           endMs: (index + 1 < made.lines.count ? made.lines[index + 1].0 : made.seconds) * 1000, text: item.1)
        }
        var run = DebriefRun(source: source, localeId: localeId)
        run.audioSeconds = Double(made.seconds)
        run.transcript = Transcript(localeId: localeId, lines: spoken)
        run.steps = [StepRecord(name: "Transcript", outcome: .done, seconds: 1.2, note: "\(spoken.count) lines")]
        var infographic = InfographicCheck(lines: spoken, localeId: localeId).make(made.draft, title: "Invented sample")
        infographic?.sample = true
        let sampleKind: Kind
        switch kind {
        case .numbers: sampleKind = .infographicNumbers
        case .plan: sampleKind = .infographicPlan
        case .meeting: sampleKind = .infographicMeeting
        case .ideas: sampleKind = .infographicIdeas
        }
        return Sample(kind: sampleKind, secondsAgo: 10 * 60, run: run, processing: false, infographic: infographic)
    }

    private static func invented(_ kind: InfoKind) -> (lines: [(Int, String)], seconds: Int, draft: InfoDraft) {
        switch kind {
        case .numbers:
            var draft = InfoDraft(kind: "numbers", headline: "The spring fair can go ahead, with £360 still to find")
            draft.numbers = [.init(value: "£840", label: "raised so far", line: 2), .init(value: "£1,200", label: "needed", line: 3)]
            draft.ring = InfoDraft.Ring(part: "£840", whole: "£1,200", label: "raised")
            draft.facts = [.init(text: "Marquee hire is the biggest cost", line: 4),
                           .init(text: "The bakery will sponsor the tea tent", line: 5),
                           .init(text: "A raffle could cover the rest", line: 6)]
            return ([(0, "This is an invented sample note about the spring fair budget."),
                     (9, "We have raised £840 so far."),
                     (18, "We need £1,200 for the fair to go ahead."),
                     (31, "Marquee hire is the biggest cost."),
                     (54, "The bakery will sponsor the tea tent."),
                     (82, "A raffle could cover the rest.")], 120, draft)
        case .plan:
            var draft = InfoDraft(kind: "plan", headline: "Four steps to opening day")
            draft.steps = [.init(when: "Monday", what: "Book the marquee", who: "Priya", line: 2),
                           .init(when: "By 12 March", what: "Posters printed and up", who: "Tom", line: 3),
                           .init(when: "2 April", what: "Volunteers meet at the hall", who: "Everyone", line: 4),
                           .init(when: "18 April", what: "Gates open at 10", who: "Everyone", line: 5)]
            return ([(0, "Invented sample, four steps to opening day."),
                     (12, "On Monday Priya books the marquee."),
                     (47, "By 12 March Tom has the posters printed and up."),
                     (95, "On 2 April everyone who volunteers will meet at the hall."),
                     (140, "On 18 April the gates open at 10, everyone there.")], 180, draft)
        case .meeting:
            var draft = InfoDraft(kind: "meeting", headline: "Two things decided, one still open")
            draft.decisions = [.init(text: "Move the fair to Saturday", line: 2),
                               .init(text: "Keep entry free for children", line: 3)]
            draft.questions = [.init(text: "Do we need a second car park?", line: 4)]
            draft.tasks = [.init(what: "Ask the school about parking", who: "Priya", line: 5),
                           .init(what: "Tell the band the new date", who: "Tom", line: 6)]
            return ([(0, "Invented sample from the fair meeting, where we decided two things."),
                     (40, "We will move the fair to Saturday."),
                     (95, "And we keep entry free for children."),
                     (170, "One thing is still open: do we need a second car park?"),
                     (242, "Priya will ask the school about parking."),
                     (311, "Tom will tell the band the new date.")], 360, draft)
        case .ideas:
            var draft = InfoDraft(kind: "ideas", headline: "What would make people stay longer?")
            draft.centre = "A full afternoon"
            draft.ideas = [.init(text: "Live music", line: 2), .init(text: "Shade and seating", line: 3),
                           .init(text: "Plant swap", line: 4), .init(text: "Children's trail", line: 5)]
            return ([(0, "Invented sample: what would make people stay longer, for a full afternoon?"),
                     (20, "Live music is the first thing."),
                     (64, "Then shade and seating."),
                     (118, "A plant swap."),
                     (170, "A children's trail."),
                     (205, "I keep coming back to live music, live music in the tea tent.")], 240, draft)
        }
    }
}
#endif
