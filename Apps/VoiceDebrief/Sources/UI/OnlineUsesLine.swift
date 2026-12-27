import SwiftUI

/// How many online uses are left this month, quietly; nothing until the service has answered once. Only for
/// places where something would go online.
struct OnlineUsesLine: View {
    /// Say something only when none are left.
    var onlyWhenNone = false
    @AppStorage(OnlineAllowance.key) private var held = Data()

    var body: some View {
        if let text = onlyWhenNone ? OnlineAllowance.noneLeft(held) : OnlineAllowance.line(held) {
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
