import SwiftUI

/// What a note holds: the debrief, the transcript, sharing, and how each step went.
struct RunSections: View {
    let run: DebriefRun
    /// True when the note's heading already shows "In one sentence", so it is not repeated at the end.
    var oneSentenceShown = false
    /// Called with a line's start when it is tapped, to play the recording from there.
    var onLine: ((Int) -> Void)? = nil
    /// False on a note's page, which puts its actions between the words and the details.
    var showsDetails = true
    /// The note's words fixed by hand, applied when the transcript is shown.
    var fixes: [String: String] = [:]
    /// Called with a line's text when "Fix a word" is chosen for it. Nil where words cannot be fixed.
    var onFix: ((String) -> Void)? = nil
    /// Names the note, so the tasks ticked off are kept for it. Nil: ticks last only while the screen is open.
    var checklistKey: String? = nil
    @State private var ticked: Set<String> = []
    @AppStorage("vd.textStyle") private var styleRaw = TextStyle.work.rawValue
    private var style: TextStyle { TextStyle(rawValue: styleRaw) ?? .work }

    private var tickKey: String? { checklistKey.map { "vd.tasksDone.\($0)" } }

    private func toggle(_ task: String) {
        if ticked.contains(task) { ticked.remove(task) } else { ticked.insert(task) }
        if let tickKey { UserDefaults.standard.set(Array(ticked), forKey: tickKey) }
    }

    /// The debrief's blocks, each with whether it sits under the Actions heading.
    private func marked(_ debrief: String) -> [(block: DebriefBlock, inActions: Bool)] {
        var inActions = false
        return blocks(debrief).map { block in
            if case .heading(let text) = block { inActions = DebriefMarkdown.isActionsHeading(text) }
            return (block, inActions)
        }
    }

    /// The debrief's blocks, without the one sentence when the heading shows it.
    private func blocks(_ debrief: String) -> [DebriefBlock] {
        let all = DebriefMarkdown.blocks(debrief)
        guard oneSentenceShown else { return all }
        var out: [DebriefBlock] = []
        var skipping = false
        for block in all {
            if case .heading(let text) = block { skipping = text.lowercased().hasSuffix("in one sentence") }
            if !skipping { out.append(block) }
        }
        return out
    }

    var body: some View {
        if let debrief = run.debrief {
            Section {
                ForEach(Array(marked(debrief).enumerated()), id: \.offset) { _, item in
                    switch item.block {
                    case .heading(let text):
                        Text(text).font(.headline).padding(.top, 4)
                    case .bullet(let text):
                        if item.inActions && !DebriefMarkdown.isNoActions(text) {
                            Button { toggle(text) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Image(systemName: ticked.contains(text) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(ticked.contains(text) ? DS.Palette.green : Color.secondary)
                                    Text(text)
                                        .strikethrough(ticked.contains(text))
                                        .foregroundStyle(ticked.contains(text) ? Color.secondary : Color.primary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(ticked.contains(text) ? [.isButton, .isSelected] : .isButton)
                            .accessibilityHint("Ticks this task off")
                        } else if let decision = DebriefMarkdown.splitDecision(text) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").foregroundStyle(.secondary)
                                Text(decision.label).bold() + Text(" " + decision.rest)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").foregroundStyle(.secondary)
                                Text(text)
                            }
                        }
                    case .paragraph(let text):
                        Text(text)
                    }
                }
                .listRowSeparator(.hidden)
                .textSelection(.enabled)
                .onAppear {
                    if let tickKey { ticked = Set(UserDefaults.standard.stringArray(forKey: tickKey) ?? []) }
                }
            } header: {
                Text("Debrief")
            } footer: {
                Text("Written by a model, not a stenographer. It can mishear, and it can add things nobody said. Check anything that matters against the audio.")
            }
        }

        if let transcript = run.transcript, !transcript.isEmpty {
            Section {
                ForEach(transcript.lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(Timecode.format(ms: line.startMs))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(onLine == nil ? Color.secondary : Color.accentColor)
                        Text(style.apply(Corrections.apply(Note.withoutHesitations(line.text), fixes: fixes)))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { onLine?(line.startMs) }
                    .contextMenu {
                        if let onFix { Button { onFix(line.text) } label: { Label("Fix a word", systemImage: "pencil") } }
                    }
                    .accessibilityAddTraits(onLine == nil ? [] : .isButton)
                    .accessibilityHint(onLine == nil ? "" : "Plays the recording from here")
                }
            } header: {
                HStack {
                    Text("Transcript")
                    Spacer()
                    Picker("Style", selection: $styleRaw) {
                        ForEach(TextStyle.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                    .textCase(nil)
                    .accessibilityHint(style.blurb)
                }
            } footer: {
                let hold = onFix == nil ? "" : " Press and hold a line to fix a word."
                let fixed = fixes.isEmpty ? "" : " \(fixes.count) fixed by you."
                Text("\(style.title): \(style.blurb.lowercased()). The recording's own words are kept.\(hold)\(fixed)")
            }
        }

        if showsDetails { RunDetailsSection(run: run) }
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
            detail("Source", run.source)
            if let seconds = run.audioSeconds {
                detail("Audio", Timecode.format(ms: Int((seconds * 1000).rounded())))
            }
            ForEach(saves.indices, id: \.self) { index in
                detail("Saved to", saves[index].vaultName + " vault (an encrypted copy, not shared with anyone else)")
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
