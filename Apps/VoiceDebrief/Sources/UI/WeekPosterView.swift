import SwiftUI

/// The drawing of a week: on screen with its moments, ticks and links, and for the shared picture without
/// them (`export`). It draws a `WeekPage` and works nothing out.
struct WeekPosterView: View {
    let page: WeekPage
    var export = false
    /// Two columns, on a wide screen.
    var wide = false
    /// On a phone only the first tasks, until "See all".
    var fewTasks = false
    var now = Date()
    /// For the PDF: told where each item ends.
    var cut: ((CGFloat) -> Void)? = nil
    /// The note and time being played, as `WeekPosterView.moment`.
    var playing: String? = nil
    /// Notes whose recording is here.
    var recordings: Set<String> = []
    var playOff = false
    var play: (String, Int) -> Void = { _, _ in }
    var tick: (WeekTask) -> Void = { _ in }
    @State private var allTasks = false
    @State private var allDecisions = false
    @State private var person: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    static let firstTasks = 3
    static let firstDecisions = 6

    static func moment(_ noteId: String, _ atMs: Int) -> String { "\(noteId) \(atMs)" }

    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? .white : DS.Palette.navy }
    private var soft: Color { ink.opacity(0.72) }
    private var ground: Color { dark ? DS.Palette.navy2 : .white }
    private var accent: Color { dark ? DS.Palette.mint : Color(dsHex: 0x08664A) }
    private var chipGround: Color { dark ? DS.Palette.navy3 : Color(dsHex: 0xDDEFE8) }
    private var rule: Color { dark ? Color(dsHex: 0x2A4761) : Color(dsHex: 0xDCE4E1) }
    private var late: Color { Color(dsHex: dark ? 0xFF9C9C : 0xB3262B) }
    private var twoColumns: Bool { wide && !typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            header.background(mark)
            if twoColumns {
                HStack(alignment: .top, spacing: 28) {
                    decided.frame(maxWidth: .infinity, alignment: .topLeading)
                    toDo.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                decided
                toDo
            }
            days.background(mark)
            figures.background(mark)
            if twoColumns {
                HStack(alignment: .top, spacing: 28) {
                    people.frame(maxWidth: .infinity, alignment: .topLeading)
                    openQuestions.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                people
                openQuestions
            }
            wrapping(page.madeLine(shared: export))
                .font(.footnote)
                .foregroundStyle(soft)
        }
        .padding(export || wide ? 34 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(ink)
        .background(ground)
        .coordinateSpace(name: Self.space)
    }

    private static let space = "week.poster"

    /// Marks the bottom of an item as a place a PDF page may end.
    @ViewBuilder private var mark: some View {
        if let cut {
            GeometryReader { proxy in
                let _ = cut(proxy.frame(in: .named(Self.space)).maxY)
                Color.clear
            }
        }
    }

    private func wrapping(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.bold)).accessibilityAddTraits(.isHeader)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            if page.sample {
                Text("Invented sample")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(DS.Palette.amber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .overlay(Capsule().strokeBorder(DS.Palette.amber, lineWidth: 1.5))
            }
            wrapping("Week of \(page.range) · \(page.counts)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(soft)
            wrapping(headline)
                .font(.system(.largeTitle).weight(.bold))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var headline: String {
        if !page.headline.isEmpty { return page.headline }
        return page.noteCount == 1 ? "A quiet week: one note" : "Your week on one page"
    }

    // MARK: An item

    private func source(_ noteId: String) -> String {
        guard let found = page.sources[noteId] else { return "" }
        return "\(found.day) · \(found.title)"
    }

    /// Words that open their note.
    @ViewBuilder private func opening<Words: View>(_ noteId: String, @ViewBuilder words: () -> Words) -> some View {
        if export {
            words()
        } else {
            NavigationLink(value: noteId) { words() }.buttonStyle(.plain)
        }
    }

    private func pill(_ text: String, image: String?, ground: Color, ink: Color) -> some View {
        HStack(spacing: 5) {
            if let image { Image(systemName: image).imageScale(.small) }
            Text(text).monospacedDigit()
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(ink)
        .background(ground, in: Capsule())
        .fixedSize()
    }

    /// Plays the moment where it is known and the recording is here; else opens the note.
    @ViewBuilder private func chip(_ noteId: String, _ atMs: Int?, ground: Color, ink: Color) -> some View {
        if export {
            EmptyView()
        } else if let atMs, recordings.contains(noteId) {
            let on = playing == Self.moment(noteId, atMs)
            Button { play(noteId, atMs) } label: {
                pill(Timecode.format(ms: atMs), image: on ? "waveform" : "play.fill", ground: ground, ink: ink)
            }
            .buttonStyle(.borderless)
            .disabled(playOff)
            .opacity(playOff ? 0.5 : 1)
            .accessibilityLabel((on ? "Playing from " : "Play from ") + Timecode.format(ms: atMs))
        } else {
            NavigationLink(value: noteId) { pill("Open ›", image: nil, ground: ground, ink: ink) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open the note")
        }
    }

    @ViewBuilder private func beside<Words: View, Side: View>(@ViewBuilder _ words: () -> Words,
                                                              @ViewBuilder side: () -> Side) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                words()
                side()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 12) {
                words().frame(maxWidth: .infinity, alignment: .leading)
                side()
            }
        }
    }

    private func pointRow(_ point: WeekPoint, soft: Color, chipGround: Color, chipInk: Color) -> some View {
        beside {
            opening(point.noteId) {
                VStack(alignment: .leading, spacing: 3) {
                    wrapping(point.text).font(.title3.weight(.semibold))
                    wrapping(source(point.noteId)).font(.subheadline).foregroundStyle(soft)
                }
            }
        } side: {
            chip(point.noteId, point.atMs, ground: chipGround, ink: chipInk)
        }
        .background(mark)
    }

    // MARK: Decided

    @ViewBuilder private var decided: some View {
        if !page.decisions.isEmpty {
            let shown = export || allDecisions ? page.decisions : Array(page.decisions.prefix(Self.firstDecisions))
            VStack(alignment: .leading, spacing: 12) {
                heading("Decided")
                ForEach(shown) { point in
                    pointRow(point, soft: .white.opacity(0.92), chipGround: Color(dsHex: 0xE4F3ED), chipInk: Color(dsHex: 0x08664A))
                }
                if shown.count < page.decisions.count {
                    Button("See all \(page.decisions.count)") { allDecisions = true }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .foregroundStyle(.white)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(Color(dsHex: 0x4F5BD5), in: RoundedRectangle(cornerRadius: 20))
        }
    }

    // MARK: Still to do

    @ViewBuilder private var toDo: some View {
        if !page.tasks.isEmpty {
            let few = !export && fewTasks && !allTasks
            let shown = few ? Array(page.tasks.prefix(Self.firstTasks)) : page.tasks
            VStack(alignment: .leading, spacing: 12) {
                heading("Still to do").foregroundStyle(soft)
                ForEach(shown) { task in
                    taskRow(task).background(mark)
                    if task.id != shown.last?.id { Rectangle().fill(rule).frame(height: 1) }
                }
                if shown.count < page.tasks.count {
                    Button("See all \(page.tasks.count)") { allTasks = true }
                        .font(.body.weight(.semibold))
                        .buttonStyle(.borderless)
                        .foregroundStyle(accent)
                }
            }
        }
    }

    private func taskRow(_ task: WeekTask) -> some View {
        HStack(alignment: .top, spacing: 12) {
            tickCircle(task)
            beside {
                opening(task.noteId) {
                    VStack(alignment: .leading, spacing: 3) {
                        wrapping(task.text)
                            .font(.title3.weight(.semibold))
                            .strikethrough(task.done)
                            .foregroundStyle(task.done ? soft : ink)
                        whoAndWhen(task)
                        wrapping(source(task.noteId)).font(.subheadline).foregroundStyle(soft)
                    }
                }
            } side: {
                chip(task.noteId, task.atMs, ground: chipGround, ink: accent)
            }
        }
    }

    @ViewBuilder private func tickCircle(_ task: WeekTask) -> some View {
        let image = Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(task.done ? Color(dsHex: 0x0E9E72) : soft)
        if export {
            image
        } else {
            Button { tick(task) } label: { image }
                .buttonStyle(.borderless)
                .accessibilityLabel(task.done ? "Done: \(task.text)" : "Not done: \(task.text)")
                .accessibilityHint(task.done ? "Takes the tick off" : "Ticks this task off")
        }
    }

    @ViewBuilder private func whoAndWhen(_ task: WeekTask) -> some View {
        let due = task.done ? nil : task.due.map { WeekDates.due($0, now: now, calendar: .current) }
        let when = task.done ? "done" : (due?.words ?? "")
        if !task.owner.isEmpty || !when.isEmpty {
            HStack(spacing: 5) {
                if !task.owner.isEmpty { Text(task.owner).fontWeight(.semibold) }
                if !task.owner.isEmpty, !when.isEmpty { Text("·") }
                if !when.isEmpty {
                    Text(when)
                        .fontWeight(due?.urgent == true ? .bold : .regular)
                        .foregroundStyle(due?.urgent == true ? late : soft)
                }
            }
            .font(.subheadline)
        }
    }

    // MARK: Your days

    private var days: some View {
        let most = max(1, page.days.map(\.seconds).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            heading("Your days").foregroundStyle(soft)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(page.days) { day in dayColumn(day, most: most) }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            wrapping("Bar: minutes recorded. Each dot: one note.")
                .font(.footnote)
                .foregroundStyle(soft)
        }
    }

    private func dayColumn(_ day: WeekDay, most: Double) -> some View {
        VStack(spacing: 6) {
            Text(day.minutes > 0 ? "\(day.minutes) min" : " ")
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            RoundedRectangle(cornerRadius: 7)
                .fill(day.seconds > 0 ? Color(dsHex: 0x0E9E72) : rule)
                .frame(width: wide ? 40 : 24, height: day.seconds > 0 ? max(8, 64 * day.seconds / most) : 4)
                .frame(height: 64, alignment: .bottom)
            HStack(spacing: 2) {
                ForEach(0..<min(day.count, 4), id: \.self) { _ in Circle().fill(ink).frame(width: 6, height: 6) }
                if day.count > 4 { Text("+").font(.caption2.weight(.bold)) }
            }
            .frame(height: 10)
            Text(day.name).font(.subheadline.weight(.semibold)).foregroundStyle(soft)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(day.name): \(day.count) \(day.count == 1 ? "note" : "notes"), \(day.minutes) minutes")
    }

    // MARK: Figures

    @ViewBuilder private var figures: some View {
        if !page.figures.isEmpty {
            Group {
                if twoColumns {
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(page.figures) { figure in
                            VStack(alignment: .leading, spacing: 8) {
                                figureWords(figure)
                                chip(figure.noteId, figure.atMs, ground: DS.Palette.navy3, ink: DS.Palette.mint)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(page.figures) { figure in
                            beside {
                                figureWords(figure)
                            } side: {
                                chip(figure.noteId, figure.atMs, ground: DS.Palette.navy3, ink: DS.Palette.mint)
                            }
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(DS.Palette.navy, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private func figureWords(_ figure: WeekFigure) -> some View {
        opening(figure.noteId) {
            VStack(alignment: .leading, spacing: 2) {
                Text(figure.value)
                    .font(.system(.largeTitle).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                wrapping(figure.label).font(.subheadline)
                wrapping(source(figure.noteId)).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    // MARK: People

    @ViewBuilder private var people: some View {
        if !page.people.isEmpty {
            let across = typeSize.isAccessibilitySize ? 1 : 2
            let rows = stride(from: 0, to: page.people.count, by: across).map {
                Array(page.people[$0..<min($0 + across, page.people.count)])
            }
            VStack(alignment: .leading, spacing: 12) {
                heading("People who came up").foregroundStyle(soft)
                ForEach(rows.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(rows[index]) { one in personCell(one) }
                        if rows[index].count < across { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                    .background(mark)
                    ForEach(rows[index].filter { $0.name == person }) { one in personNotes(one) }
                }
            }
        }
    }

    @ViewBuilder private func personCell(_ one: WeekPerson) -> some View {
        let count = one.noteIds.count == 1 ? "1 note" : "\(one.noteIds.count) notes"
        let cell = HStack(spacing: 10) {
            Circle()
                .fill(Color(dsHex: 0x1B5A7A))
                .frame(width: 42, height: 42)
                .overlay(Text(one.name.prefix(1).uppercased()).font(.system(size: 17, weight: .bold)).foregroundStyle(.white))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                wrapping(one.name).font(.headline)
                Text(export ? count : "\(count) ›").font(.subheadline).foregroundStyle(soft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if export {
            cell
        } else if one.noteIds.count == 1, let only = one.noteIds.first {
            NavigationLink(value: only) { cell }.buttonStyle(.plain)
        } else {
            Button { person = person == one.name ? nil : one.name } label: { cell }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the notes")
        }
    }

    private func personNotes(_ one: WeekPerson) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(one.noteIds, id: \.self) { id in
                NavigationLink(value: id) {
                    wrapping("\(source(id)) ›").font(.subheadline).foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Still open

    @ViewBuilder private var openQuestions: some View {
        if !page.open.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                heading("Still open").foregroundStyle(Color(dsHex: dark ? 0xF0B429 : 0x7A5700))
                ForEach(page.open) { point in
                    pointRow(point, soft: soft, chipGround: chipGround, chipInk: accent)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 20)
                .strokeBorder(Color(dsHex: 0xB98500), style: StrokeStyle(lineWidth: 2.5, dash: [8, 5])))
        }
    }
}
