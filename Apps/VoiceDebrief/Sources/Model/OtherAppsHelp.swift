/// The help page "Voice notes from other apps". Its answers are `HelpBook`'s, so the page and the spoken
/// help cannot say different things.
enum OtherAppsHelp {
    static let title = "Voice notes from other apps"
    static let ids = ["otherapps", "fromwhatsapp", "fromsignal", "frommessages"]
    static var answers: [HelpAnswer] { ids.compactMap { id in HelpBook.all.first { $0.id == id } } }
}
