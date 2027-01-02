import Foundation

/// The languages Help is written in, chosen on its own page. The rest of the app follows the device, and only its
/// first screens are in Portuguese (`AppWords`): an answer names a button as it is on the screen (`HelpNames`). To add a language: a case here, its wording (as
/// `HelpPortuguese.swift`), its `HelpChrome`, its how-to steps and its stemming. No view changes.
enum HelpLanguage: String, CaseIterable, Sendable {
    case en, pt

    /// The choice made on the Help page; empty follows the device.
    static let key = "vd.help.language"

    static func resolve(choice: String, preferred: [String] = Locale.preferredLanguages) -> HelpLanguage {
        if let chosen = HelpLanguage(rawValue: choice) { return chosen }
        let first = preferred.first?.lowercased() ?? ""
        return allCases.first { first == $0.rawValue || first.hasPrefix($0.rawValue + "-") } ?? .en
    }

    /// Its own name, for the choice.
    var name: String {
        switch self {
        case .en: "English"
        case .pt: "Português"
        }
    }

    /// The system voice that reads it aloud.
    var voice: String {
        switch self {
        case .en: "en-GB"
        case .pt: "pt-PT"
        }
    }

    /// Words that carry no meaning for matching, without accents.
    var stopWords: Set<String> {
        switch self {
        case .en:
            ["a", "an", "the", "i", "me", "my", "we", "you", "your", "it", "is", "are", "am", "do", "does", "did", "can",
             "could", "how", "what", "when", "why", "which", "who", "to", "of", "in", "on", "at", "for", "with",
             "and", "or", "this", "that", "there", "here", "be", "get", "make", "want", "need", "please", "should", "would",
             "will", "if", "so", "about", "from", "app", "voicedebrief"]
        case .pt:
            ["o", "a", "os", "as", "um", "uma", "uns", "umas", "de", "do", "da", "dos", "das", "em", "no", "na", "nos", "nas",
             "e", "ou", "que", "como", "quando", "porque", "porques", "por", "para", "com", "se", "eu", "me", "meu",
             "minha", "meus", "minhas", "sim", "ha", "ser", "esta", "estou", "estao", "sao", "posso", "pode", "podem",
             "quero", "preciso", "fazer", "faco", "faz", "este", "esse", "essa", "isso", "isto", "aqui", "app",
             "voicedebrief", "ao", "aos", "mais", "ja", "qual", "quais", "sobre", "tem", "ter", "foi", "meter"]
        }
    }

    /// The app's own terms, which a small misspelling is read as.
    var terms: [String] {
        switch self {
        case .en:
            ["record", "recording", "debrief", "transcript", "transcribe", "vault", "whatsapp", "signal", "messages",
             "project", "language", "translate", "translation", "microphone", "contact", "picture", "infographic",
             "identity", "delete", "share", "email", "headphones", "offline", "portuguese"]
        case .pt:
            ["gravar", "gravação", "transcrição", "debrief", "cofre", "projeto", "idioma", "língua", "traduzir",
             "microfone", "contacto", "apagar", "partilhar", "imagem", "infografia", "whatsapp", "signal", "email",
             "auscultadores", "notificação"]
        }
    }
}

/// The subjects Help is arranged in. Every answer is in exactly one.
enum HelpSubject: String, CaseIterable, Hashable, Sendable {
    case recording, debriefs, otherApps, sending, finding, words, privacy, trouble, about

    var answerIds: [String] {
        switch self {
        case .recording: ["record", "pause", "discard", "lost", "call", "live", "headphones", "import", "language", "talk", "home"]
        case .debriefs: ["transcript", "debrief", "listen", "voices", "again", "styles", "infographic", "ipad", "model"]
        case .otherApps: ["otherapps", "fromwhatsapp", "fromsignal", "frommessages", "notify"]
        case .sending: ["sendto", "share", "email", "emailcard", "sendin", "readin", "translate", "sent", "picture", "addperson", "invite", "claude", "reply"]
        case .finding: ["find", "asknotes", "findperson", "project", "week", "delete", "rename", "hiddenempty"]
        case .words: ["yourwords", "fixword"]
        case .privacy: ["privacy", "online", "vault", "savevault", "createvault", "passkey"]
        case .trouble: ["nodebrief", "notranscript", "wronglanguage", "wrongnames", "notinshare", "nothingonline", "micoff", "storage", "silent", "diagnostics", "tellus"]
        case .about: ["version", "cost", "lab"]
        }
    }

    var symbol: String {
        switch self {
        case .recording: "mic"
        case .debriefs: "list.bullet.rectangle"
        case .otherApps: "square.and.arrow.down"
        case .sending: "paperplane"
        case .finding: "magnifyingglass"
        case .words: "character.book.closed"
        case .privacy: "lock"
        case .trouble: "exclamationmark.triangle"
        case .about: "info.circle"
        }
    }

    func title(_ language: HelpLanguage) -> String {
        switch language {
        case .en: english
        case .pt: portuguese
        }
    }

    private var english: String {
        switch self {
        case .recording: "Recording"
        case .debriefs: "Debriefs"
        case .otherApps: "Voice notes from other apps"
        case .sending: "Sending, email and languages"
        case .finding: "Finding notes and projects"
        case .words: "Your words"
        case .privacy: "Privacy: what stays and what goes online"
        case .trouble: "When something goes wrong"
        case .about: "About the app"
        }
    }

    private var portuguese: String {
        switch self {
        case .recording: "Gravar"
        case .debriefs: "Debriefs"
        case .otherApps: "Mensagens de voz de outras apps"
        case .sending: "Enviar, email e idiomas"
        case .finding: "Encontrar notas e projetos"
        case .words: "As suas palavras (Your words)"
        case .privacy: "Privacidade: o que fica e o que vai para a internet"
        case .trouble: "Quando algo corre mal"
        case .about: "Sobre a app"
        }
    }
}

/// The place Help was opened from, which decides the few answers shown first.
enum HelpContext: CaseIterable, Sendable {
    case record, notes, note

    var likely: [String] {
        switch self {
        case .record: ["record", "sendto", "language", "pause"]
        case .notes: ["find", "project", "findperson", "delete"]
        case .note: ["share", "nodebrief", "fixword", "sendin"]
        }
    }
}

/// The Help page's own words.
struct HelpChrome: Sendable {
    let title, placeholder, intro, dictation, bestOne, bestMany, nothing, here, howTo, subjects: String
    let report, reportLine, guide, guideLine, readAloud, stopReading, onThisDevice, done, help: String

    static func of(_ language: HelpLanguage) -> HelpChrome {
        switch language {
        case .en: english
        case .pt: portuguese
        }
    }

    static let english = HelpChrome(
        title: "Help",
        placeholder: "For example: how do I send a picture?",
        intro: "Type a question or press the microphone and say it. The answers were written by hand, and no model is involved.",
        dictation: "The microphone listens in the language chosen on Record.",
        bestOne: "Best answer",
        bestMany: "Best answers",
        nothing: "No answer fits that. Try other words, or choose a subject below.",
        here: "About this page",
        howTo: "How to",
        subjects: "Subjects",
        report: "Tell us what went wrong",
        reportLine: "You see the exact text before anything goes",
        guide: "Longer guide",
        guideLine: "Some of its pictures show older screens",
        readAloud: "Read aloud",
        stopReading: "Stop reading",
        onThisDevice: "Here now",
        done: "Done",
        help: "Help")

    static let portuguese = HelpChrome(
        title: "Ajuda",
        placeholder: "Por exemplo: como envio uma imagem?",
        intro: "Escreva uma pergunta ou toque no microfone e diga-a. As respostas foram escritas à mão, sem nenhum modelo.",
        dictation: HelpNames.onScreen("O microfone ouve no idioma escolhido em Record."),
        bestOne: "Melhor resposta",
        bestMany: "Melhores respostas",
        nothing: "Nenhuma resposta corresponde. Tente outras palavras ou escolha um tema em baixo.",
        here: "Sobre este ecrã",
        howTo: "Passo a passo",
        subjects: "Temas",
        report: "Diga-nos o que correu mal",
        reportLine: "Vê o texto exato antes de enviar seja o que for",
        guide: "Guia completo (em inglês)",
        guideLine: "Algumas imagens mostram ecrãs antigos",
        readAloud: "Ler em voz alta",
        stopReading: "Parar de ler",
        onThisDevice: "Aqui e agora",
        done: "OK",
        help: "Ajuda")
}

/// One answer in a language other than English, by its id.
struct HelpWording: Sendable {
    let id: String
    let question: String
    let answer: String
    let words: [String]
    let plain: String?

    init(_ id: String, _ question: String, _ answer: String, words: [String] = [], plain: String? = nil) {
        self.id = id
        self.question = question
        self.answer = answer
        self.words = words
        self.plain = plain
    }
}

extension HelpBook {
    /// The book in a language: the same answers, ids and buttons, in its words. An id with no wording would
    /// show in English; a test keeps that from happening.
    static func answers(_ language: HelpLanguage) -> [HelpAnswer] {
        switch language {
        case .en: all
        case .pt: allPortuguese
        }
    }

    private static let allPortuguese: [HelpAnswer] = worded(HelpPortuguese.byId)

    private static func worded(_ wording: [String: HelpWording]) -> [HelpAnswer] {
        all.map { item in
            guard let other = wording[item.id] else { return item }
            let label: String? = item.opens.map { $0 == .record ? "Ir para \($0.shownTitle)" : "Abrir \($0.shownTitle)" }
            return HelpAnswer(item.id, HelpNames.onScreen(other.question), HelpNames.onScreen(other.answer), words: other.words, opens: item.opens,
                              label: label, part: item.part, plain: other.plain.map { HelpNames.onScreen($0) })
        }
    }
}
