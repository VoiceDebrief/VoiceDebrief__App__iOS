import Observation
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

/// A bar above a part of the app opened from Home: a large Home button at the top left and a Record button
/// at the top right. Both return to the Home screen, where the record button is. The tab bar stays where it is.
struct HomeBackBar: View {
    let goHome: () -> Void
    private var visibility = HomeBarVisibility.shared

    init(goHome: @escaping () -> Void) { self.goHome = goHome }

    var body: some View {
        if !visibility.hidden { bar }
    }

    private var bar: some View {
        HStack {
            Button(action: goHome) {
                Label("Home", systemImage: "chevron.backward")
                    .font(.headline)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityLabel("Back to Home")
            Spacer()
            Button(action: goHome) {
                Label("Record", systemImage: "mic.fill")
                    .font(.headline)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityLabel("Record a voice note")
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(.bar)
    }
}

/// Whether the Home bar is shown. A note page hides it: its own back button already goes up one step, and the
/// Home bar above it made two "Home" buttons on one page. Keyed by note, so a page going away cannot
/// bring the bar back while another is still open.
@MainActor
@Observable
final class HomeBarVisibility {
    static let shared = HomeBarVisibility()
    private var hiders: Set<String> = []
    var hidden: Bool { !hiders.isEmpty }
    func hide(for id: String) { hiders.insert(id) }
    func show(for id: String) { hiders.remove(id) }
    func reset() { hiders.removeAll() }
}

extension View {
    /// A back arrow to Home above this part of the app, at the top left, below the tab bar if there is one.
    /// Stacked above the page, not a safe-area inset: the system navigation bar inside ignored the inset, so
    /// the large titles of Library, Vaults, Settings and About started under the bar (measured by
    /// `ScreensTests.testTitlesStartBelowTheHomeBar`, 18 December 2026).
    func homeBack(_ goHome: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HomeBackBar(goHome: goHome)
            self
        }
    }
}
