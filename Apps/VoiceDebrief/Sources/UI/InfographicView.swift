import SwiftUI

/// The drawing of an infographic: four layouts, for the note's page and for the shared picture. On screen an
/// item with a time has a chip that plays it; the shared picture (`export`) has none.
struct InfographicView: View {
    let info: Infographic
    let layout: InfoKind
    var seconds: Double? = nil
    /// The dark forms of the two light layouts. The shared picture uses the light ones.
    var dark = false
    var export = false
    /// The time of the item being played, if one is.
    var playingMs: Int? = nil
    /// Nil when there is no recording to play.
    var play: ((Int) -> Void)? = nil
    /// Something is being recorded, so nothing may be played.
    var playOff = false
    /// The fixed words, in the language of the picture.
    var labels = InfographicLabels.english
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(kicker)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(colours.soft)
                .padding(.bottom, 8)
            wrapping(info.headline)
                .font(.system(.largeTitle).weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 24)
            content
            Spacer(minLength: 24)
            wrapping(footer)
                .font(.footnote)
                .foregroundStyle(colours.soft)
        }
        .padding(export ? 34 : 20)
        .frame(maxWidth: .infinity, maxHeight: export ? .infinity : nil, alignment: .topLeading)
        .foregroundStyle(colours.ink)
        .background(colours.ground)
    }

    private var footer: String {
        var text = labels.made
        if info.partial { text += " " + labels.partial }
        if info.sample { text += " " + labels.sample }
        if !labels.footnote.isEmpty { text += " " + labels.footnote }
        return text
    }

    private var kicker: String {
        guard let seconds, seconds > 0 else { return labels.name(layout) }
        let length = seconds < 60 ? InfographicLabels.filled(labels.seconds, Int(seconds.rounded()))
            : InfographicLabels.filled(labels.minutes, Int((seconds / 60).rounded()))
        return "\(labels.name(layout)) · \(length)"
    }

    private struct Colours {
        var ground: Color
        var ink: Color
        var accent: Color
        var chip: Color
        var chipInk: Color
        var rule: Color
        var soft: Color { ink.opacity(0.7) }
    }

    private var colours: Colours {
        let green = Color(dsHex: 0x0E9E72)
        switch layout {
        case .numbers:
            return Colours(ground: DS.Palette.navy, ink: .white, accent: DS.Palette.mint,
                           chip: DS.Palette.navy3, chipInk: DS.Palette.mint, rule: DS.Palette.navy3)
        case .ideas:
            return Colours(ground: Color(dsHex: 0x0E5C47), ink: .white, accent: DS.Palette.mint,
                           chip: DS.Palette.navy2, chipInk: DS.Palette.mint, rule: DS.Palette.mint)
        case .plan, .meeting:
            let ground = layout == .plan ? (dark ? DS.Palette.navy2 : Color(dsHex: 0xF6F8F7))
                                         : Color(dsHex: dark ? 0x1A1F3D : 0xEEF0FB)
            return Colours(ground: ground, ink: dark ? .white : DS.Palette.navy,
                           accent: dark ? DS.Palette.mint : Color(dsHex: 0x0B7A58),
                           chip: dark ? DS.Palette.navy3 : Color(dsHex: 0xDDEFE8),
                           chipInk: dark ? DS.Palette.mint : Color(dsHex: 0x0B7A58),
                           rule: dark ? green.opacity(0.4) : Color(dsHex: 0xBFE0D3))
        }
    }

    @ViewBuilder private var content: some View {
        switch layout {
        case .numbers: numbers
        case .plan: plan
        case .meeting: meeting
        case .ideas: ideas
        }
    }

    private func wrapping(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The chip

    @ViewBuilder private func chip(_ atMs: Int?) -> some View {
        if !export, let atMs, let play {
            let playing = playingMs == atMs
            Button { play(atMs) } label: {
                HStack(spacing: 5) {
                    Image(systemName: playing ? "waveform" : "play.fill").imageScale(.small)
                    Text(Timecode.format(ms: atMs)).monospacedDigit()
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(playing ? colours.ground : colours.chipInk)
                .background(playing ? colours.chipInk : colours.chip, in: Capsule())
                .fixedSize()
            }
            .buttonStyle(.borderless)
            .disabled(playOff)
            .opacity(playOff ? 0.5 : 1)
            .accessibilityLabel((playing ? "Playing from " : "Play from ") + Timecode.format(ms: atMs))
        }
    }

    /// Words with their chip at the far end, or under them at the largest text sizes.
    @ViewBuilder private func row(_ text: String, atMs: Int?) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                wrapping(text)
                chip(atMs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 10) {
                wrapping(text)
                Spacer(minLength: 0)
                chip(atMs)
            }
        }
    }

    // MARK: Numbers

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let ring = info.ring {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 18) { donut(ring); numberList }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 26) { donut(ring); numberList.frame(minWidth: 140, idealWidth: 160) }
                        VStack(alignment: .leading, spacing: 18) { donut(ring); numberList }
                    }
                }
            } else {
                numberList
            }
            if !info.facts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(info.facts.enumerated()), id: \.offset) { _, fact in
                        Rectangle().fill(colours.rule).frame(height: 1)
                        row(fact.text, atMs: fact.atMs).padding(.vertical, 12)
                    }
                }
            }
        }
    }

    private func donut(_ ring: InfoRing) -> some View {
        ZStack {
            Circle().stroke(DS.Palette.navy3, lineWidth: 26)
            Circle().trim(from: 0, to: CGFloat(min(100, max(0, ring.percent))) / 100)
                .stroke(Color(dsHex: 0x12C08A), style: StrokeStyle(lineWidth: 26))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(verbatim: "\(ring.percent)%").font(.system(.largeTitle).weight(.bold))
                if !ring.label.isEmpty {
                    Text(ring.label).font(.subheadline).foregroundStyle(colours.accent)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: 120)
        }
        .padding(13)
        .frame(width: 196, height: 196)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ring.percent) per cent\(ring.label.isEmpty ? "" : " \(ring.label)"): \(ring.part) of \(ring.whole)")
    }

    private var numberList: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(info.numbers.enumerated()), id: \.offset) { _, number in
                VStack(alignment: .leading, spacing: 2) {
                    Text(number.value)
                        .font(.system(.largeTitle).weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    wrapping(number.label)
                    chip(number.atMs)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(info.steps.enumerated()), id: \.offset) { index, step in
                let last = index == info.steps.count - 1
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 0) {
                        Circle()
                            .strokeBorder(Color(dsHex: 0x0E9E72), lineWidth: index == 0 ? 11 : 5)
                            .frame(width: 22, height: 22)
                        if !last { Rectangle().fill(colours.rule).frame(width: 4).frame(maxHeight: .infinity) }
                    }
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        if !step.when.isEmpty {
                            wrapping(step.when).font(.subheadline.weight(.bold)).foregroundStyle(colours.accent)
                        }
                        wrapping(step.what).font(.title3.weight(.semibold))
                        HStack(spacing: 10) {
                            if !step.who.isEmpty { Text(step.who).font(.subheadline).foregroundStyle(colours.soft) }
                            chip(step.atMs)
                        }
                    }
                    .padding(.bottom, last ? 0 : 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .contain)
            }
        }
    }

    // MARK: Meeting

    private var meeting: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !info.decisions.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(labels.decided).font(.subheadline.weight(.semibold)).opacity(0.85).accessibilityAddTraits(.isHeader)
                    ForEach(Array(info.decisions.enumerated()), id: \.offset) { _, decision in
                        row(decision.text, atMs: decision.atMs).font(.title3.weight(.semibold))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white)
                .background(Color(dsHex: 0x4F5BD5), in: RoundedRectangle(cornerRadius: 20))
            }
            if !info.questions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(labels.open).font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(dsHex: dark ? 0xF0B429 : 0x8A6300))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(info.questions.enumerated()), id: \.offset) { _, question in
                        row(question.text, atMs: question.atMs).font(.title3.weight(.semibold))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color(dsHex: 0xB98500), style: StrokeStyle(lineWidth: 2.5, dash: [8, 5])))
            }
            if !info.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text(labels.who).font(.subheadline.weight(.semibold)).foregroundStyle(colours.soft)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(info.tasks.enumerated()), id: \.offset) { index, task in
                        taskRow(task, index: index)
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    private func taskRow(_ task: InfoTask, index: Int) -> some View {
        let fills: [UInt32] = [0x0E9E72, 0xD93A3F, 0x4F5BD5, 0x1B3A55]
        return HStack(alignment: .top, spacing: 14) {
            Circle()
                .fill(Color(dsHex: fills[index % fills.count]))
                .frame(width: 38, height: 38)
                .overlay(Text(task.who.first.map { String($0).uppercased() } ?? "·")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                row(task.what, atMs: task.atMs)
                if !task.who.isEmpty { Text(task.who).font(.subheadline).foregroundStyle(colours.soft) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Ideas

    private var centreWords: String { info.centre.isEmpty ? "Ideas" : info.centre }

    /// The one said most often first: it gets the amber circle.
    private var orderedIdeas: [InfoIdea] {
        info.ideas.enumerated()
            .sorted { $0.element.times == $1.element.times ? $0.offset < $1.offset : $0.element.times > $1.element.times }
            .map(\.element)
    }

    @ViewBuilder private var ideas: some View {
        if typeSize.isAccessibilitySize {
            // Circles cannot hold the largest text: a list instead.
            VStack(alignment: .leading, spacing: 14) {
                wrapping(centreWords).font(.title2.weight(.bold))
                ForEach(Array(orderedIdeas.enumerated()), id: \.offset) { _, idea in
                    VStack(alignment: .leading, spacing: 4) {
                        wrapping(idea.text).font(.headline)
                        if idea.times > 1 { Text(InfographicLabels.filled(labels.said, idea.times)).font(.subheadline) }
                        chip(idea.atMs)
                    }
                }
            }
        } else {
            bubbles
                .aspectRatio(472.0 / 500.0, contentMode: .fit)
                .frame(maxWidth: 472)
                .frame(maxWidth: .infinity)
        }
    }

    /// Where each circle goes and how large it is, on a canvas 472 by 500 with the centre at (236, 250).
    static func places(_ count: Int) -> [(x: CGFloat, y: CGFloat, r: CGFloat)] {
        switch count {
        case 1: return [(236, 90, 80)]
        case 2: return [(112, 100, 80), (366, 396, 70)]
        case 3: return [(112, 100, 80), (372, 118, 66), (236, 422, 70)]
        case 4: return [(112, 100, 80), (372, 118, 62), (94, 378, 64), (366, 396, 70)]
        case 5: return [(108, 92, 76), (364, 92, 66), (76, 300, 66), (396, 300, 66), (236, 426, 66)]
        default: return [(108, 92, 66), (364, 92, 62), (70, 262, 62), (402, 262, 62), (108, 424, 62), (364, 424, 62)]
        }
    }

    private var bubbles: some View {
        let shown = Array(orderedIdeas.prefix(Infographic.most))
        let places = Self.places(shown.count)
        return GeometryReader { space in
            let k = space.size.width / 472
            ZStack {
                Path { path in
                    for index in shown.indices {
                        path.move(to: CGPoint(x: 236 * k, y: 250 * k))
                        path.addLine(to: CGPoint(x: places[index].x * k, y: places[index].y * k))
                    }
                }
                .stroke(colours.rule, lineWidth: 3)
                .accessibilityHidden(true)
                circle(Color.white, diameter: 148 * k) {
                    Text(centreWords).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.navy)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("At the centre: \(centreWords)")
                .position(x: 236 * k, y: 250 * k)
                ForEach(shown.indices, id: \.self) { index in
                    bubble(shown[index], index: index, diameter: places[index].r * 2 * k)
                        .position(x: places[index].x * k, y: places[index].y * k)
                }
            }
        }
    }

    private func circle<Words: View>(_ fill: Color, diameter: CGFloat, @ViewBuilder words: () -> Words) -> some View {
        Circle()
            .fill(fill)
            .frame(width: diameter, height: diameter)
            .overlay {
                words()
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.4)
                    .frame(width: diameter * 0.82, height: diameter * 0.82)
            }
    }

    @ViewBuilder private func bubble(_ idea: InfoIdea, index: Int, diameter: CGFloat) -> some View {
        let fill = index == 0 ? Color(dsHex: 0xF0B429) : (index % 3 == 0 ? DS.Palette.mint : DS.Palette.navy2)
        let ink: Color = index == 0 || index % 3 == 0 ? DS.Palette.navy : .white
        let playing = idea.atMs != nil && playingMs == idea.atMs
        let drawn = circle(fill, diameter: diameter) {
            VStack(spacing: 4) {
                Text(idea.text).font(.headline)
                if idea.times > 1 { Text(InfographicLabels.filled(labels.said, idea.times)).font(.subheadline) }
                if !export, play != nil, idea.atMs != nil {
                    Image(systemName: playing ? "waveform" : "play.fill").font(.caption)
                }
            }
            .foregroundStyle(ink)
        }
        let spoken = idea.times > 1 ? "\(idea.text), \(InfographicLabels.filled(labels.said, idea.times))" : idea.text
        if !export, let play, let atMs = idea.atMs {
            Button { play(atMs) } label: { drawn }
                .buttonStyle(.borderless)
                .disabled(playOff)
                .accessibilityLabel(spoken)
                .accessibilityHint((playing ? "Playing from " : "Plays from ") + Timecode.format(ms: atMs))
        } else {
            drawn
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
    }
}
