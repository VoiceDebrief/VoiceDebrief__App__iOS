import SwiftUI

/// Before the text of a week goes online, every time: what will be read, what is left out, to whom it goes
/// and what it costs. Nothing is sent until the button.
struct WeekBeforeView: View {
    let before: WeekBefore
    let device: String
    /// There is no current yes to online debriefs: this press gives one, so its words are shown too.
    let needsYes: Bool
    let send: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                head
                if !before.read.isEmpty { readSection }
                if before.leftOutCount > 0 { leftOut }
                onlineSection
                button
            }
            .readableWidth()
            .navigationTitle("Your week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
        }
    }

    private var head: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Week of \(before.range)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text("Your week on one page").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 28) {
                    big(before.read.count, before.read.count == 1 ? "note" : "notes")
                    big(before.minutes, before.minutes == 1 ? "minute" : "minutes")
                }
            }
        }
    }

    private func big(_ number: Int, _ word: String) -> some View {
        VStack(alignment: .leading) {
            Text("\(number)").font(.system(.largeTitle).weight(.bold))
            Text(word).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var readSection: some View {
        Section("What will be read") {
            ForEach(before.read) { row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.day).fontWeight(.bold).foregroundStyle(DS.Palette.green)
                    Text(row.title)
                    Spacer(minLength: 0)
                    Text(row.length).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var leftOut: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(before.leftOutCount == 1 ? "1 note is left out" : "\(before.leftOutCount) notes are left out").font(.headline)
                Text(before.leftOutWords).font(.subheadline)
            }
        }
    }

    @ViewBuilder private var onlineSection: some View {
        if !before.read.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("This \(device) would read your week online").font(.headline).foregroundStyle(DS.Palette.amber)
                    Text(before.sends).font(.subheadline)
                    if needsYes {
                        Text("Saying yes also switches on online debriefs, as follows.").font(.subheadline.weight(.semibold))
                        Text(OnlineDebriefConsent.sheetMessage).font(.footnote)
                    }
                }
            }
        }
    }

    private var button: some View {
        Section {
            if before.read.isEmpty {
                Text("There is nothing here that can be sent. The page without a model stays as it is.")
            } else {
                Button {
                    send()
                    dismiss()
                } label: {
                    Text("Send the text and make it").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
            }
        } footer: {
            Text("Nothing is sent until you press. Notes for a person are never included.")
        }
    }
}
