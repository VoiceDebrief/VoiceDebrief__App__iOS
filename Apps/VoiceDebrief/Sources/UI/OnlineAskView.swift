import SwiftUI
import UIKit

/// The question asked before any words go online, as a sheet so that it scrolls at large text: a few lines,
/// Details that open in place, and the two answers held at the bottom. The words are `OnlineAsk`'s.
struct OnlineAskView: View {
    let about: OnlineAsk.About
    /// Why it is asked again, on the page at launch.
    var why: String? = nil
    let yes: () -> Void
    let notNow: () -> Void
    @State private var open: Bool
    @AppStorage(OnlineAllowance.key) private var uses = Data()

    init(about: OnlineAsk.About, why: String? = nil, detailsOpen: Bool = false,
         yes: @escaping () -> Void, notNow: @escaping () -> Void) {
        self.about = about
        self.why = why
        self.yes = yes
        self.notNow = notNow
        _open = State(initialValue: detailsOpen)
    }

    private var ask: OnlineAsk {
        OnlineAsk.words(about, device: deviceWord, limit: OnlineAllowance.limit(uses))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading(ask)
                ForEach(ask.points, id: \.self) { point($0) }
                Divider()
                details(ask)
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { answers(ask) }
    }

    private func heading(_ ask: OnlineAsk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ask.title)
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if let why { Text(why).font(.subheadline.weight(.semibold)) }
            Text(ask.lead)
                .font(.subheadline)
                .foregroundStyle(DS.Palette.soft)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 8)
    }

    private func point(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11)
        }
    }

    private func details(_ ask: OnlineAsk) -> some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ask.details) { group($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(OnlineAsk.detailsLabel)
                .font(.body.weight(.semibold))
                .frame(minHeight: 44)
        }
        .tint(DS.Palette.strongGreen)
    }

    private func group(_ group: OnlineAsk.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(group.heading)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DS.Palette.soft)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(group.lines, id: \.self) { line in
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func answers(_ ask: OnlineAsk) -> some View {
        VStack(spacing: 4) {
            Button(action: yes) {
                Text(ask.yes)
                    .font(.headline)
                    .foregroundStyle(DS.Palette.onStrongGreen)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(DS.Palette.strongGreen)
            Button(action: notNow) {
                Text(OnlineAsk.notNow)
                    .foregroundStyle(DS.Palette.strongGreen)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.background)
    }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }
}
