import SwiftUI

/// The share sheet: the files' names and lengths, whose voice they are, who they are from, their language, where the debrief is
/// written, "Debrief in VoiceDebrief" and Cancel.
struct ShareSheetView: View {
    @Bindable var form: ShareForm
    var keep: @MainActor () -> Void = {}
    var cancel: @MainActor () -> Void = {}
    var done: @MainActor () -> Void = {}

    var body: some View {
        NavigationStack {
            Group {
                switch form.state {
                case .loading:
                    ProgressView(form.items.isEmpty ? "Reading what was shared" : "Reading: \(form.items.count) so far")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    ScrollView { ready.padding(24) }
                case .kept(let count, let notKept):
                    ScrollView { kept(count, notKept: notKept).padding(24) }
                case .failed(let why):
                    ScrollView {
                        VStack(spacing: 20) {
                            Label(why, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Close", action: cancel)
                                .buttonStyle(.bordered)
                        }
                        .padding(24)
                    }
                }
            }
            .navigationTitle("VoiceDebrief")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isKept {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: cancel)
                    }
                }
            }
        }
    }

    private var isKept: Bool {
        if case .kept = form.state { return true }
        return false
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(form.items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Label(item.name, systemImage: item.problem == nil ? "waveform" : "exclamationmark.triangle")
                        .font(.headline)
                        .lineLimit(2)
                    Text(item.problem ?? item.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Whose voice is it?")
                Picker("Whose voice is it?", selection: $form.mine) {
                    Text("Someone else").tag(false)
                    Text("Mine").tag(true)
                }
                .pickerStyle(.segmented)
                if !form.mine {
                    TextField("Who is it from? (optional)", text: $form.from)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.name)
                        .submitLabel(.done)
                        .onChange(of: form.from) { _, _ in form.nameChanged() }
                    if !form.record.senders.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(form.record.senders, id: \.name) { sender in
                                    Button(sender.name) { form.from = sender.name }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
                if !form.record.languages.isEmpty {
                    // The language under its label: a long name beside it ran over the line below on an iPhone.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Language spoken")
                        Picker("Language spoken", selection: $form.localeId) {
                            Text("As VoiceDebrief has it").tag("")
                            ForEach(form.languages, id: \.self) { Text(ShareForm.name($0)).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                }
                if let projects = form.record.projects, !projects.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Project")
                        Picker("Project", selection: $form.projectId) {
                            Text("None").tag("")
                            ForEach(projects) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.menu)
                    }
                }
                if form.usable.count > 1 {
                    Text(form.mine ? "The language is for all \(form.usable.count)." : "The name and language are for all \(form.usable.count).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Text(form.told.words(receivers: form.record.receivers, mine: form.mine))
                .font(.footnote)
                .foregroundStyle(form.told == .online ? Color.primary : Color.secondary)

            if form.told.mayGoOnline {
                Toggle(form.usable.count > 1 ? "Transcript only for these" : "Transcript only for this one", isOn: $form.transcriptOnly)
                if form.transcriptOnly {
                    Text("No debrief is written and the text is not sent to write one.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Button(action: keep) {
                Text(form.usable.count > 1 ? "Debrief \(form.usable.count) in VoiceDebrief" : "Debrief in VoiceDebrief")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private func kept(_ count: Int, notKept: [String]) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text(count > 1 ? "Kept \(count)" : "Kept")
                .font(.headline)
            Text(form.told.keptLine(transcriptOnly: form.transcriptOnly))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if !notKept.isEmpty {
                Label("Not kept: \(notKept.joined(separator: ", ")). It is still in the other app.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }
            Button("Done", action: done)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
    }
}

extension ShareTold {
    /// What the sheet says once the file is kept: nothing has been done with it yet, and opening the app does
    /// it. A debrief is promised only where the app last said it writes them and one was not switched off.
    func keptLine(transcriptOnly: Bool) -> String {
        let debriefs = (self == .onDevice || self == .online) && !(mayGoOnline && transcriptOnly)
        return debriefs
            ? "Not summed up yet. Opening VoiceDebrief does that."
            : "Not summed up yet. Opening VoiceDebrief types out the words."
    }
}
