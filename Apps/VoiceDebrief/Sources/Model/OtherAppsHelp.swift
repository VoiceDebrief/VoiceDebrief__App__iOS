/// The help page "Voice notes from other apps". Its answers are `HelpBook`'s, so the page and the spoken
/// help cannot say different things.
enum OtherAppsHelp {
    static let title = "Voice notes from other apps"
    static let ids = ["otherapps", "fromwhatsapp", "fromsignal", "frommessages"]
    static var answers: [HelpAnswer] { answers(in: .en) }
    static func answers(in language: HelpLanguage) -> [HelpAnswer] {
        let book = HelpBook.answers(language)
        return ids.compactMap { id in book.first { $0.id == id } }
    }
}
