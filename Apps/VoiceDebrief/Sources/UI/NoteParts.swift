import SwiftUI

/// The debrief as one card: the one sentence first, then the key points and tasks set close together, and
/// who wrote it underneath. One row of the list, so that the list adds no gaps between the points.
struct DebriefSection: View {
    let run: DebriefRun
    /// "iPad", "iPhone" or "device".
    let device: String
    /// Names the note, so the tasks ticked off are kept for it.
    let checklistKey: String
    /// What is being done while the debrief is written again; nil when nothing is.
    var working: String? = nil
    /// Why this is an earlier debrief, if it is.
    var problem: String? = nil
    @State private var ticked: Set<String> = []

    private var tickKey: String { TaskTicks.key(checklistKey) }

    private func toggle(_ task: String) {
        if ticked.contains(task) { ticked.remove(task) } else { ticked.insert(task) }
        UserDefaults.standard.set(Array(ticked), forKey: tickKey)
    }

    /// The debrief's blocks without the one sentence (the card opens with it), each with whether it is a task.
    private var rest: [(block: DebriefBlock, inActions: Bool)] {
        let shownFirst = run.debrief.flatMap { Note.oneSentence(in: $0) } != nil
        var inActions = false
        var skipping = false
        var out: [(block: DebriefBlock, inActions: Bool)] = []
        // The suggested reply has its own place below, marked as a suggestion.
        for block in DebriefMarkdown.blocks(DebriefPrompt.withoutSuggestedReply(run.debrief ?? "")) {
            if case .heading(let text) = block {
                inActions = DebriefMarkdown.isActionsHeading(text)
                skipping = shownFirst && text.lowercased().hasSuffix("in one sentence")
            }
            if !skipping { out.append((block, inActions)) }
        }
        return out
    }

    var body: some View {
        if let debrief = run.debrief {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if let sentence = Note.oneSentence(in: debrief) {
                        eyebrow(AppWords.heading("In one sentence"))
                        Text(sentence).font(.title3.weight(.semibold))
                    }
                    ForEach(Array(rest.enumerated()), id: \.offset) { _, item in
                        row(item.block, inActions: item.inActions)
                    }
                    if let reply = DebriefPrompt.suggestedReply(in: debrief) { suggestion(reply) }
                    footer
                }
                .padding(.vertical, 6)
                .textSelection(.enabled)
                .onAppear { ticked = Set(UserDefaults.standard.stringArray(forKey: tickKey) ?? []) }
            }
        }
    }

    /// A reply the model suggests for a voice note from somebody else. It is only ever copied or shared by the
    /// person; nothing is sent by itself.
    private func suggestion(_ reply: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            eyebrow(AppWords.heading("Suggested reply"))
            Text(reply)
            Text("A suggestion from a model. Nothing is sent by itself.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { UIPasteboard.general.string = reply } label: { Label("Copy", systemImage: "doc.on.doc") }
                ShareLink(item: reply) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 6)
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text).font(DS.TypeScale.eyebrow).foregroundStyle(.secondary)
    }

    @ViewBuilder private func row(_ block: DebriefBlock, inActions: Bool) -> some View {
        switch block {
        case .heading(let text):
            eyebrow(AppWords.heading(text)).padding(.top, 6)
        case .bullet(let text):
            if inActions && !DebriefMarkdown.isNoActions(text) {
                task(text)
            } else if let decision = DebriefMarkdown.splitDecision(text) {
                bullet(Text(decision.label).bold() + Text(" " + decision.rest))
            } else {
                bullet(Text(text))
            }
        case .paragraph(let text):
            Text(text)
        }
    }

    private func bullet(_ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            text
        }
    }

    private func task(_ text: String) -> some View {
        let done = ticked.contains(text)
        return Button { toggle(text) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? DS.Palette.green : Color.secondary)
                // Shown as who and what; the tick stays under the task's own words.
                TaskLineText(task: TaskWords.shown(text), done: done)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(done ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Ticks this task off")
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let working {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(WaitText.working(working)).font(.footnote)
                }
            }
            if let problem {
                Label(problem, systemImage: Icon.warning)
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.amber)
            }
            if let author = DebriefAuthor.line(modelTier: run.modelTier, device: device,
                                               shortened: run.onlineShortening != nil) {
                Text(author)
            }
            Text(DebriefAuthor.warning)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 8)
    }
}

/// A task as a screen shows it: who it is for in words, never in the debrief's brackets. Only what is
/// drawn: the debrief, the ticks and what leaves the app keep the task as it was written.
enum TaskWords {
    /// Split as Your week splits it. `language` is the one the task is shown in.
    static func shown(_ raw: String, received: Bool = false, language: String = "en") -> (who: String, what: String) {
        let parts = WeekBuilder.owned(raw, received: received)
        if language != "en", let me = TranslationWords.of(language)?.me, parts.owner == "You" || parts.owner == me {
            return (me.capitalized, parts.what)
        }
        return (parts.owner, parts.what)
    }

    static func oneLine(_ raw: String) -> String {
        let parts = shown(raw)
        return parts.who.isEmpty ? parts.what : "\(parts.who): \(parts.what)"
    }
}

/// The task, and under it who it is for, when that is known.
struct TaskLineText: View {
    let task: (who: String, what: String)
    var done = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(task.what)
                .strikethrough(done)
                .foregroundStyle(done ? Color.secondary : Color.primary)
            if !task.who.isEmpty {
                Text(AppWords.who(task.who))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.secondary)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// The words of the card on a note with no summary, on a device without Apple Intelligence (`DebriefOffer.choose`).
enum NoSummaryCard {
    static let title = String(localized: "No summary yet")
    static let get = String(localized: "Get a summary")
    static let asked = String(localized: "You are asked before anything is sent.")
    static let keep = String(localized: "Keep transcript only")

    static func message(device: String) -> String {
        String(localized: "This \(device) does not have Apple Intelligence. Your words are all here.")
    }

    /// Where Apple Intelligence cannot write one now and the yes to online summaries was to earlier words.
    static let stopped = String(localized: "Your words are all here. Summaries sent online have stopped until you agree to the new words.")
}

/// The card on a note that has words and no debrief (`DebriefOffer`).
struct NoDebriefSection: View {
    let card: DebriefOffer
    let device: String
    /// What is being done for this note's debrief right now; nil when nothing is.
    var working: String? = nil
    /// The words are with the online service while it is being written.
    var online = false
    let write: () -> Void
    let writeOnline: () -> Void
    let keepOnly: (Bool) -> Void

    var body: some View {
        if working != nil || card != .hidden {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    if let working {
                        waiting(working)
                    } else {
                        content
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder private func waiting(_ working: String) -> some View {
        if online {
            HStack(alignment: .top, spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 4) {
                    title(WaitText.writingSummary(working))
                    Text(WaitText.summaryDetail).foregroundStyle(DS.Palette.soft)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 12) {
                ProgressView()
                Text(WaitText.working(working))
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch card {
        case .hidden:
            EmptyView()
        case .tooShort(let words):
            small(String(localized: "Too short to summarise (\(words) words). The transcript is the whole note."))
        case .forAPerson(let line):
            small(line)
        case .keptOnly:
            small(String(localized: "Transcript only, as you chose."))
            Button("Offer a debrief again") { keepOnly(false) }
                .font(.footnote)
                .buttonStyle(.borderless)
        case .write(let online, let failure, let triedAgain):
            title(String(localized: "No debrief yet"))
            if let failure { problem(failure) }
            if triedAgain { small(String(localized: "It is tried again by itself: when the connection returns, or when you next open the app.")) }
            wide(String(localized: "Write the debrief"), action: write)
            if online {
                small(String(localized: "A debrief is the summary. Written online by \(OnlineDebriefFacts.modelName). The transcript text is sent, not the recording."))
                OnlineUsesLine(onlyWhenNone: true)
            }
        case .choose(let failure):
            title(NoSummaryCard.title)
            Text(NoSummaryCard.message(device: device))
            if let failure { problem(failure) }
            getSummary
            asked
            keepTranscript
        case .lapsed(let reach):
            title(reach.headline(device: device))
            Text(NoSummaryCard.stopped)
            small(Self.nextStep(reach))
            getSummary
            asked
        case .unavailable(let reach):
            title(reach.headline(device: device))
            Text("Your words are all here.")
            small(Self.nextStep(reach))
        }
    }

    private var asked: some View {
        Text(NoSummaryCard.asked)
            .font(.footnote)
            .foregroundStyle(DS.Palette.soft)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var getSummary: some View {
        Button(action: writeOnline) {
            Text(NoSummaryCard.get)
                .font(.headline)
                .foregroundStyle(DS.Palette.onStrongGreen)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(DS.Palette.strongGreen)
    }

    private var keepTranscript: some View {
        Button { keepOnly(true) } label: {
            Text(NoSummaryCard.keep)
                .foregroundStyle(DS.Palette.strongGreen)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    static func nextStep(_ reach: DebriefReach) -> String {
        switch reach {
        case .switchedOff: return String(localized: "Switch it on in Settings, then come back here to write the debrief.")
        case .downloading: return String(localized: "Come back when the download has finished to write the debrief.")
        default: return String(localized: "Come back later to write the debrief.")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.headline)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
    }

    private func wide(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
    }
}

/// One paragraph of a transcript, so that a page can scroll to it.
struct TranscriptAnchor: Hashable {
    let paragraph: Int

    /// The paragraph with the line that starts at this time, or the last to start before it.
    static func holding(_ ms: Int, in lines: [TranscriptLine]) -> TranscriptAnchor? {
        let starts = Paragraphs.group(lines).map { $0.first?.startMs ?? 0 }
        guard !starts.isEmpty else { return nil }
        return TranscriptAnchor(paragraph: starts.lastIndex { $0 <= ms } ?? 0)
    }
}

/// The transcript in paragraphs. Each phrase in a paragraph can still be tapped to hear it from there, and
/// a paragraph pressed and held offers to fix a word in it.
struct TranscriptSection: View {
    let transcript: Transcript
    /// The same lines as they are shown, with the person's words in place (`ShownWords`).
    let shown: ShownWords
    /// Called with a phrase's start when it is tapped. Nil when there is no recording to play.
    var onPhrase: ((Int) -> Void)? = nil
    /// Called with a paragraph's words when "Fix a word" is chosen. Nil where words cannot be fixed.
    var onFix: ((String) -> Void)? = nil
    /// The paragraph an answer in Notes led to, marked.
    var found: TranscriptAnchor? = nil
    @AppStorage("vd.textStyle") private var styleRaw = TextStyle.work.rawValue
    private var style: TextStyle { TextStyle(rawValue: styleRaw) ?? .work }

    var body: some View {
        let paragraphs = Paragraphs.group(transcript.lines)
        // Where each paragraph starts, to take the same lines from those shown.
        let starts = paragraphs.reduce(into: [0]) { $0.append(($0.last ?? 0) + $1.count) }
        Section {
            ForEach(paragraphs.indices.map { TranscriptAnchor(paragraph: $0) }, id: \.self) { anchor in
                row(paragraphs[anchor.paragraph], from: starts[anchor.paragraph])
                    .listRowBackground(anchor == found ? Color.accentColor.opacity(0.15) : Color.clear)
            }
        } header: {
            header
        } footer: {
            Text(footer)
        }
    }

    private func row(_ paragraph: [TranscriptLine], from start: Int) -> some View {
        let range = start..<min(shown.lines.count, start + paragraph.count)
        return Text(Self.text(Array(shown.lines[range]), style: style, marks: Array(shown.marks[range]),
                              playable: onPhrase != nil))
            .font(.system(.body, design: .serif))
            .lineSpacing(3)
            // The phrases are links so that each can be tapped; they read as ordinary words.
            .tint(Color.primary)
            .environment(\.openURL, OpenURLAction { url in
                guard let ms = Self.startMs(of: url) else { return .discarded }
                onPhrase?(ms)
                return .handled
            })
            .contextMenu {
                if let onFix {
                    Button { onFix(paragraph.map(\.text).joined(separator: " ")) } label: { Label("Fix a word", systemImage: "pencil") }
                }
            }
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
    }

    private var header: some View {
        HStack {
            Text("Transcript")
            Spacer()
            Menu {
                Picker("Text style", selection: $styleRaw) {
                    ForEach(TextStyle.allCases) { Text("\($0.title): \($0.blurb.lowercased())").tag($0.rawValue) }
                }
            } label: {
                Label("Text style: \(style.title)", systemImage: "textformat")
            }
            .textCase(nil)
            .accessibilityHint(style.blurb)
        }
    }

    private var footer: String {
        var parts: [String] = []
        if onPhrase != nil { parts.append(String(localized: "Tap a phrase to hear it.")) }
        if onFix != nil { parts.append(String(localized: "Press and hold a paragraph to fix a word.")) }
        parts.append(String(localized: "The text style changes what is shown and shared, not the recording's own words."))
        if !shown.changes.isEmpty { parts.append(String(localized: "A dotted line marks a word changed by you or Your words.")) }
        return parts.joined(separator: " ")
    }

    private static let scheme = "vdplay:"

    static func startMs(of url: URL) -> Int? {
        let text = url.absoluteString
        return text.hasPrefix(scheme) ? Int(text.dropFirst(scheme.count)) : nil
    }

    /// One paragraph as shown, each phrase carrying where it starts, and the words put in underlined.
    static func text(_ paragraph: [TranscriptLine], style: TextStyle, fixes: [String: String] = [:],
                     marks: [[String]] = [], playable: Bool) -> AttributedString {
        let pieces = Note.shownPieces(paragraph, style: style, fixes: fixes)
        var out = AttributedString()
        var first = true
        for (index, (line, piece)) in zip(paragraph, pieces).enumerated() where !piece.isEmpty {
            var part = marked(piece, words: index < marks.count ? marks[index] : [])
            if playable { part.link = URL(string: scheme + String(line.startMs)) }
            if !first { out.append(AttributedString(" ")) }
            out.append(part)
            first = false
        }
        return out
    }

    /// A phrase with a dotted line under each of these, as whole words.
    static func marked(_ piece: String, words: [String]) -> AttributedString {
        let found = Set(words).flatMap { WordRules.ranges(of: $0, in: piece) }.sorted { $0.lowerBound < $1.lowerBound }
        var out = AttributedString()
        var done = piece.startIndex
        for range in found where range.lowerBound >= done {
            out.append(AttributedString(String(piece[done..<range.lowerBound])))
            var word = AttributedString(String(piece[range]))
            word.swiftUI.underlineStyle = Text.LineStyle(pattern: .dot)
            out.append(word)
            done = range.upperBound
        }
        out.append(AttributedString(String(piece[done...])))
        return out
    }
}

/// Source, audio and how each step went: one small grey line that opens in place.
struct RunDetailsSection: View {
    let run: DebriefRun
    /// The vaults the note was saved to, said in a row of their own.
    var saves: [NoteSave] = []
    @State private var open = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation { open.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text("Details")
                        Image(systemName: open ? "chevron.down" : "chevron.right").imageScale(.small)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? "Hides the details" : "Shows the details")
                if open { content }
            }
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            detail(String(localized: "Source"), run.source)
            detail(String(localized: "Language"), LocaleNames.name(run.localeId))
            if let seconds = run.audioSeconds {
                detail(String(localized: "Audio"), Timecode.format(ms: Int((seconds * 1000).rounded())))
            }
            ForEach(saves.indices, id: \.self) { index in
                detail("Saved to", saves[index].vaultName + " vault (an encrypted copy, not shared with anyone else)"
                       + (saves[index].audioLeftOut == true ? ". \(NoteSave.withoutRecordingWords)" : ""))
            }
            ForEach(run.steps) { step in
                VStack(alignment: .leading, spacing: 2) {
                    detail(step.name, step.outcome == .running ? "Working" : Timecode.duration(seconds: step.seconds))
                    if !step.note.isEmpty {
                        Text(step.note)
                            .foregroundStyle(step.outcome == .done ? Color.secondary : DS.Palette.amber)
                    }
                }
            }
        }
        .font(.caption)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
        }
        .foregroundStyle(.secondary)
    }
}

enum LocaleNames {
    /// "English (United Kingdom)" for "en-GB", in the device's own language.
    static func name(_ id: String) -> String {
        Locale.current.localizedString(forIdentifier: id) ?? id
    }

    /// "English" for "en-GB": short enough for a toolbar.
    static func language(_ id: String) -> String {
        let code = Locale(identifier: id).language.languageCode?.identifier ?? id
        return Locale.current.localizedString(forLanguageCode: code) ?? id
    }
}

extension View {
    /// Holds a list to a readable width on a wide screen and centres it, so that an iPad in landscape
    /// is not a stretched phone (review round 1, issue 035). No effect on an iPhone.
    func readableWidth(_ width: CGFloat = 720) -> some View {
        frame(maxWidth: width)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// The microphone's recent loudness as moving bars: the sign that the recording is being heard.
struct LevelBars: View {
    let levels: [Double]
    var height: CGFloat = 30
    var barWidth: CGFloat = 3

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(padded.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Color.accentColor.opacity(0.3 + 0.7 * level))
                    .frame(width: barWidth, height: 4 + (height - 6) * level)
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.08), value: levels)
    }

    /// Always the same number of bars, so the row does not grow as the recording starts.
    private var padded: [Double] {
        let count = DebriefSession.levelCount
        let recent = Array(levels.suffix(count))
        return Array(repeating: 0, count: count - recent.count) + recent
    }
}


/// A note's recording: play and pause, where it is, its length and size. Shown on every note that
/// has audio, including one that was interrupted, so that "kept" can be heard (issue 029).
struct PlayerSection: View {
    let url: URL
    let player: NotePlayer
    /// On a note's page: just the player. The recording's Share lives in the note's ⋯ menu.
    var compact = false

    private var size: String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 40))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .disabled(player.duration == 0)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play the recording")
                VStack(alignment: .leading, spacing: 4) {
                    Slider(value: Binding(get: { player.position }, set: { player.seek(to: $0) }),
                           in: 0...max(player.duration, 0.1))
                        .disabled(player.duration == 0)
                    Text("\(Timecode.format(ms: Int(player.position * 1000))) of \(Timecode.format(ms: Int(player.duration * 1000))) · \(size)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if !compact {
                ShareLink(item: url, preview: SharePreview("Voice note recording")) {
                    Label("Share or save the recording", systemImage: "square.and.arrow.up")
                }
            }
            if let problem = player.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(DS.Palette.amber)
            }
        } header: {
            if !compact { Text("Recording") }
        } footer: {
            if !compact { Text("Tap a line of the transcript to hear it. Sharing lets you save the audio to Files or send it anywhere; it leaves this device unencrypted.") }
        }
        .onAppear { player.load(url) }
        .onChange(of: url) { _, new in player.load(new) }
    }
}

/// The version, at the top beside the balance, opening what changed in it (owner's request, 14 November 2026).
struct VersionBadge: View {
    var body: some View {
        Link(destination: AppInfo.notes()) {
            Text(AppInfo.shortVersion())
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize()
        }
        .accessibilityLabel("Version \(AppInfo.versionLine()). Opens what is new in it.")
    }
}

/// The picture and line added while a note was recorded, on the note's page.
struct NoteAttachmentSection: View {
    let noteId: String
    let store: NoteStore
    @State private var previewing = false
    @State private var confirmingRemove = false

    var body: some View {
        let image = store.pictureURL(for: noteId).flatMap { UIImage(contentsOfFile: $0.path) }
        let line = store.line(for: noteId)
        if image != nil || line != nil {
            Section {
                if let image {
                    Button { previewing = true } label: {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxHeight: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show the picture full size")
                    .fullScreenCover(isPresented: $previewing) { PicturePreview(image: image) }
                }
                if let line { Text(line).textSelection(.enabled) }
                Button("Remove from this note", role: .destructive) { confirmingRemove = true }
                    .font(.footnote)
                    .alert("Remove from this note?", isPresented: $confirmingRemove) {
                        Button("Remove", role: .destructive) { store.removeAttachment(noteId) }
                        Button("Keep", role: .cancel) {}
                    } message: {
                        Text("The picture and typed line are deleted from this note. They cannot be brought back.")
                    }
            } header: {
                Text("Added while recording")
            } footer: {
                Text("Sent with this note if you send the note. Sharing and saving to a vault do not include it.")
            }
        }
    }
}

/// Where the work is happening now: a model on this device, or the network (issue 027). The owner
/// could not tell which was in use; this says it in two plain lines, green while each is busy.
struct WhereWorkHappens: View {
    let session: DebriefSession
    var book: VaultBook? = nil

    static func onDevice(_ session: DebriefSession) -> String? { WhereWorkHappens(session: session).onDevice }
    static func network(_ session: DebriefSession, book: VaultBook?) -> String? { WhereWorkHappens(session: session, book: book).network }

    private var working: String? { session.currentNoteId.flatMap { session.workingText(for: $0) } }
    private var tier: DebriefTier? { session.currentNoteId.flatMap { session.debriefTier(for: $0) } }

    fileprivate var onDevice: String? {
        WorkPlaceText.onDevice(recording: session.recordingNote != nil, working: working, tier: tier)
    }

    fileprivate var network: String? {
        var part: (Int, Int)?
        if case .sending(let done, let total) = session.sharing, total > 0 { part = (done, total) }
        return WorkPlaceText.network(sendingTo: session.sendingTo, part: part, working: working, tier: tier, vault: book?.busy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("iphone", "On this device", onDevice ?? "Nothing running", busy: onDevice != nil)
            row("network", "Network", network ?? WorkPlaceText.networkIdle, busy: network != nil)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ icon: String, _ title: String, _ detail: String, busy: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(busy ? DS.Palette.green : Color.secondary)
                .symbolEffect(.pulse, isActive: busy)
                .frame(width: 22)
            Text(title).font(.footnote.weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(busy ? Color.primary : Color.secondary)
            Spacer(minLength: 0)
        }
    }
}

/// What happened where, while the app is open: each time the device's models or the network started
/// on something. Behind the two small icons in the bar.
@MainActor
@Observable
final class WorkLog {
    static let shared = WorkLog()
    struct Entry: Identifiable { let id = UUID(); let at: Date; let place: String; let what: String }
    private(set) var entries: [Entry] = []
    func note(_ place: String, _ what: String) {
        if entries.first?.what == what && entries.first?.place == place { return }
        entries.insert(Entry(at: Date(), place: place, what: what), at: 0)
        if entries.count > 50 { entries.removeLast(entries.count - 50) }
    }
}

/// Two small icons in the bar: this device and the network, green while each is in use, steady and in
/// the same place whatever the screen does (the owner: the panel "moves down as I speak" and "goes on and
/// off"). Tap for what each is, and what has happened.
struct WorkStatusIcons: View {
    let session: DebriefSession
    var book: VaultBook? = nil
    @State private var showing = false

    var body: some View {
        let device = WhereWorkHappens.onDevice(session)
        let net = WhereWorkHappens.network(session, book: book)
        Button { showing = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "iphone").foregroundStyle(device != nil ? DS.Palette.green : Color.secondary)
                    .symbolEffect(.pulse, isActive: device != nil)
                Image(systemName: "network").foregroundStyle(net != nil ? DS.Palette.green : Color.secondary)
                    .symbolEffect(.pulse, isActive: net != nil)
            }
            .font(.footnote)
        }
        .accessibilityLabel("Where the work happens: this device \(device ?? "idle"), network \(net ?? "not in use")")
        .onChange(of: device) { _, value in if let value { WorkLog.shared.note("This device", value) } }
        .onChange(of: net) { _, value in if let value { WorkLog.shared.note("Network", value) } }
        .sheet(isPresented: $showing) {
            NavigationStack {
                List {
                    Section {
                        Label { Text("This device: \(device ?? "nothing running")") } icon: { Image(systemName: "iphone") }
                        Label { Text("Network: \(net ?? WorkPlaceText.networkIdle)") } icon: { Image(systemName: "network") }
                    } footer: {
                        Text(WorkPlaceText.explanation)
                    }
                    Section("What has happened") {
                        if WorkLog.shared.entries.isEmpty { Text("Nothing yet since the app opened.").foregroundStyle(.secondary) }
                        ForEach(WorkLog.shared.entries) { e in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.what)
                                Text("\(e.place) · \(e.at.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .navigationTitle("Where the work happens")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
            }
        }
    }
}
