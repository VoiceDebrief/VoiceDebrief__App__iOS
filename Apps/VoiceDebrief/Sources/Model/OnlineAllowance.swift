import Foundation

/// This device's monthly number of online uses, as the service last answered. Debriefs, infographics and Your
/// week share it, and a long note takes more than one. The service counts by the month in UTC. It is only ever
/// shown: nothing is held back because of it, as it may be out of date.
struct OnlineAllowance: Codable, Equatable, Sendable {
    /// "2026-12", in UTC.
    var month: String
    var used: Int
    var of: Int
    /// When the answer that said so arrived.
    var at: Date

    static let key = "vd.onlineDebrief.allowance"
    /// Uses a month on a device until the service has said otherwise: `LIMIT_PER_INSTALL_MONTH`'s default in
    /// `services/online-debrief/src/limits.mjs`. Change the two together.
    static let serviceLimit = 30

    /// The limit to tell the person: the one the service last gave, else its default.
    static func limit(_ data: Data) -> Int { read(data)?.of ?? serviceLimit }

    var left: Int { max(0, of - used) }

    private static var serviceCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    static func month(_ date: Date) -> String {
        let parts = serviceCalendar.dateComponents([.year, .month], from: date)
        let month = parts.month ?? 0
        return "\(parts.year ?? 0)-\(month < 10 ? "0" : "")\(month)"
    }

    /// "1 January": the day the count starts again after `date`.
    static func comesBack(after date: Date) -> String {
        let calendar = serviceCalendar
        let next = calendar.dateInterval(of: .month, for: date)?.end ?? date
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: next)
    }

    static func read(_ data: Data) -> OnlineAllowance? {
        try? JSONDecoder().decode(OnlineAllowance.self, from: data)
    }

    /// Keeps what an answer said. An answer without both numbers changes nothing. The latest answer is
    /// believed, lower or not, as the service gives uses back when a request fails. Only between two requests
    /// that were under way at once, which may be answered out of order, is the higher count kept. Another
    /// month's answer always takes the place of what is held, so a device clock set wrong for a while cannot
    /// freeze the count.
    static func record(used: Int?, of: Int?, asked: Date, arrived: Date = Date(), in defaults: UserDefaults) {
        guard let used, let of, used >= 0, of >= 0 else { return }
        let made = OnlineAllowance(month: month(asked), used: used, of: of, at: arrived)
        if let held = defaults.data(forKey: key).flatMap(read), held.month == made.month, used < held.used {
            // Under way at once: this one was asked before the held answer arrived, and not long before.
            let gap = held.at.timeIntervalSince(asked)
            if gap > 0, gap < overlap { return }
        }
        if let data = try? JSONEncoder().encode(made) { defaults.set(data, forKey: key) }
    }

    /// No request is waited for longer than this.
    private static let overlap: TimeInterval = 120

    /// What the screens say. Nil until the service has answered once. In a month it has not answered in yet,
    /// only the number a month it last gave.
    static func line(_ data: Data, now: Date = Date()) -> String? {
        guard let held = read(data) else { return nil }
        let shared = "Debriefs, infographics, emails and your week share them, and a long note uses more than one."
        if held.month != month(now) { return "\(held.of) online uses a month on this device. \(shared)" }
        if held.left > 0 { return "\(held.left) of \(held.of) left this month for online uses. \(shared)" }
        return noneLeft(data, now: now)
    }

    /// Only when this month's are all used, as far as the last answer goes.
    static func noneLeft(_ data: Data, now: Date = Date()) -> String? {
        guard let held = read(data), held.month == month(now), held.left == 0 else { return nil }
        return "None of this month's \(held.of) online uses are left. They come back on \(comesBack(after: now)), "
            + "by the service's clock (UTC). Recording and transcripts go on as before."
    }
}
