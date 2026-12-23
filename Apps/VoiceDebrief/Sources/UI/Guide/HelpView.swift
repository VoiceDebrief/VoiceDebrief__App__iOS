import SwiftUI

/// Spoken help: about forty curated answers. Type or say a question and the closest answers are offered; each
/// can be read aloud with the system voice. It is a list of answers written by hand, not a chatbot: no model,
/// no network, nothing sent or stored.
struct HelpView: View {
    var go: (RootTab) -> Void = { _ in }

    @State private var question = ""
    @State private var speaker = LabSpeaker()
    @State private var speakingId: String?
    @State private var problem: String?
    @State private var openId: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.features) private var features

    private var matches: [HelpAnswer] { HelpBook.best(for: question) }
    private var asking: Bool { !question.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Text("Ask a question about the app, in a few words. You can type it or press the microphone and say it. The answers were written by hand and are read aloud with your device's voice.")
                    .font(.callout).foregroundStyle(.secondary)

                TextField("For example: how do I send a picture?", text: $question, axis: .vertical)
                    .lineLimit(1...3)
                    .voiceInput($question)
                    .submitLabel(.search)
                    .padding(DS.Space.s)
                    .dsSurface()

                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(DS.Palette.amber)
                }

                if asking {
                    if matches.isEmpty {
                        Text("No answer fits that. Try other words, or choose from all the questions below.")
                            .font(.callout)
                    } else {
                        DSSectionHeader(title: matches.count == 1 ? "Best answer" : "Best answers", symbol: "text.bubble")
                        ForEach(matches) { card($0, expanded: true) }
                    }
                }

                DSSectionHeader(title: "All questions (\(HelpBook.all.count))", symbol: "questionmark.circle")
                ForEach(HelpBook.all) { item in
                    if matches.contains(item) { EmptyView() } else { card(item, expanded: openId == item.id) }
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Palette.ground)
        .navigationTitle("Help")
        .onDisappear { stopSpeaking() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stopSpeaking() }
        }
    }

    private func card(_ item: HelpAnswer, expanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                openId = openId == item.id ? nil : item.id
            } label: {
                HStack {
                    Text(item.question).font(DS.TypeScale.heading).multilineTextAlignment(.leading)
                    Spacer()
                    if !asking || !matches.contains(item) {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Hides the answer" : "Shows the answer")

            if expanded || (asking && matches.contains(item)) {
                Text(item.text(features)).font(.body)
                HStack(spacing: DS.Space.s) {
                    Button {
                        speakingId == item.id ? stopSpeaking() : read(item)
                    } label: {
                        Label(speakingId == item.id ? "Stop reading" : "Read aloud",
                              systemImage: speakingId == item.id ? "stop.fill" : "speaker.wave.2.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    if let tab = item.opens, let label = item.opensLabel, features.showsTab(tab) {
                        Button(label) { stopSpeaking(); go(tab) }.buttonStyle(.bordered)
                    }
                }
                .controlSize(.regular)
                if let tab = item.opens, !features.showsTab(tab) {
                    Text(Features.turnOn(to: "open \(tab.title)")).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface()
        .accessibilityElement(children: .contain)
    }

    private func read(_ item: HelpAnswer) {
        stopSpeaking()
        problem = nil
        speakingId = item.id
        Task { @MainActor in
            _ = await speaker.speak("\(item.question) \(item.text(features))", localeId: "en-GB")
            if let why = speaker.problem { problem = why }
            if speakingId == item.id { speakingId = nil }
        }
    }

    private func stopSpeaking() {
        speaker.stop()
        speakingId = nil
    }
}
