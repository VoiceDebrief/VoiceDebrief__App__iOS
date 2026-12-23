import SwiftUI

/// The free quick summary on a note that has no debrief because this device cannot write one. It sits
/// where the debrief would be, says what it is, and leaves the transcript below it as it was.
struct QuickSummarySection: View {
    let summary: QuickSummary
    /// The person's chosen text style, applied to the sentences as it is to the transcript.
    let style: TextStyle

    var body: some View {
        Section {
            ForEach(Array(summary.sentences.enumerated()), id: \.offset) { _, sentence in
                Label(style.apply(sentence), systemImage: "quote.opening")
                    .labelStyle(.titleOnly)
                    .textSelection(.enabled)
            }
            detail("Names", summary.names, symbol: "person.2")
            detail("Dates", summary.dates, symbol: "calendar")
            detail("Numbers", summary.numbers, symbol: "number")
        } header: {
            Text("Quick summary")
        } footer: {
            Text("Picked from your own words by simple rules on this device. It is not a debrief and can miss the point; the transcript below is unchanged.")
        }
    }

    @ViewBuilder private func detail(_ title: String, _ items: [String], symbol: String) -> some View {
        if !items.isEmpty {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.footnote).foregroundStyle(.secondary)
                    Text(items.joined(separator: ", ")).textSelection(.enabled)
                }
            } icon: {
                Image(systemName: symbol)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
