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
    let scope: UUID
    private var visibility = HomeBarVisibility.shared

    init(scope: UUID, goHome: @escaping () -> Void) {
        self.scope = scope
        self.goHome = goHome
    }

    var body: some View {
        if !visibility.hidden(in: scope) { bar }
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

/// Whether a Home bar is shown. A note page hides it: its own back button already goes up one step, and the
/// Home bar above it made two "Home" buttons on one page. Kept for each bar (one per tab), so a note left open in
/// one tab neither hides another tab's bar nor depends on the order in which a change of tab is reported. Keyed
/// by note, so a page going away cannot bring the bar back while another is still open.
@MainActor
@Observable
final class HomeBarVisibility {
    static let shared = HomeBarVisibility()
    private var hiders: [UUID: Set<String>] = [:]
    func hidden(in scope: UUID) -> Bool { !(hiders[scope] ?? []).isEmpty }
    func hide(for id: String, in scope: UUID?) {
        guard let scope else { return }
        hiders[scope, default: []].insert(id)
    }
    func show(for id: String, in scope: UUID?) {
        guard let scope else { return }
        hiders[scope]?.remove(id)
    }
}

extension EnvironmentValues {
    /// Which Home bar is above this page; nil where there is none.
    @Entry var homeBarScope: UUID?
}

/// The bar stacked above a part of the app, and the name its pages hide it by.
private struct HomeBack: ViewModifier {
    let goHome: () -> Void
    @State private var scope = UUID()

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            HomeBackBar(scope: scope, goHome: goHome)
            content.environment(\.homeBarScope, scope)
        }
    }
}

extension View {
    /// A back arrow to Home above this part of the app, at the top left, below the tab bar if there is one.
    /// Stacked above the page, not a safe-area inset: the system navigation bar inside ignored the inset, so
    /// the large titles of Library, Vaults, Settings and About started under the bar (measured by
    /// `ScreensTests.testTitlesStartBelowTheHomeBar`, 18 December 2026).
    func homeBack(_ goHome: @escaping () -> Void) -> some View {
        modifier(HomeBack(goHome: goHome))
    }
}
