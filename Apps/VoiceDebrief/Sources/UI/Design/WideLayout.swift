import SwiftUI

/// A heading for a panel: a symbol, a title, an optional count and a trailing action.
struct WideColumnHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    var tint: Color = .accentColor
    var count: Int? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            DSIconBadge(symbol: symbol, tint: tint, size: 26)
            Text(title).font(DS.TypeScale.heading)
            if let count, count > 0 {
                Text("\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.14), in: Capsule())
                    .foregroundStyle(tint)
            }
            Spacer()
            trailing
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension WideColumnHeader where Trailing == EmptyView {
    init(title: String, symbol: String, tint: Color = .accentColor, count: Int? = nil) {
        self.init(title: title, symbol: symbol, tint: tint, count: count) { EmptyView() }
    }
}

/// Claude's replies as a conversation, newest last, for the wide record screen's right column (or
/// anywhere): each a bubble on the left beside the conductor's face. With none, it says how replies
/// arrive. `limit` keeps the column short; the full list is in Messages.
struct ClaudeRepliesPanel: View {
    let replies: [AgentsReport.Message]
    var limit = 6
    /// The agents vault has been given, so replies can arrive.
    var connected = true

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            WideColumnHeader(title: "Messages from Claude", symbol: Icon.send,
                             tint: DS.Palette.indigo, count: replies.count) {
                ChannelBadge(kind: .sharedVault, short: true)
            }
            if replies.isEmpty {
                Text(connected
                     ? "Nothing yet. Claude's replies appear here as they arrive in your agents vault."
                     : "Give Claude a vault on the Agents screen and its replies appear here, encrypted, readable only on your devices.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(replies.sorted { $0.at < $1.at }.suffix(limit))) { message in
                    ChatBubble(mine: false, from: AvatarSubject.recipient(named: RecipientStore.builtInName),
                               caption: message.at.formatted(date: .abbreviated, time: .shortened)) {
                        Text(message.text)
                    }
                }
            }
        }
        .padding(DS.Space.m)
        .dsSurface()
    }
}
