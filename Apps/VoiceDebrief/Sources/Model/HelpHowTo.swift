import Foundation

/// A short how-to: a few steps, each with one of the system's symbols, drawn by the app. No pictures of
/// screens, so nothing here shows an old one. Buttons are named as they are on the screen.
struct HelpHowTo: Identifiable, Sendable {
    struct Step: Sendable {
        let symbol: String
        let en: String
        let pt: String

        init(_ symbol: String, _ en: String, _ pt: String) {
            self.symbol = symbol
            self.en = en
            self.pt = pt
        }

        func text(_ language: HelpLanguage) -> String {
            switch language {
            case .en: en
            case .pt: HelpNames.onScreen(pt)
            }
        }
    }

    let id: String
    let symbol: String
    let en: String
    let pt: String
    let steps: [Step]
    /// Where the how-to starts.
    let opens: RootTab?
    /// What has not been tried on a device, where that matters.
    let noteEn: String?
    let notePt: String?

    func title(_ language: HelpLanguage) -> String {
        switch language {
        case .en: en
        case .pt: pt
        }
    }

    func note(_ language: HelpLanguage) -> String? {
        switch language {
        case .en: noteEn
        case .pt: notePt
        }
    }

    static let all: [HelpHowTo] = [record, otherApps, email, language, names, projects, ask]

    static let ask = HelpHowTo(
        id: "ask", symbol: "text.magnifyingglass", en: "Ask your notes", pt: "Fazer uma pergunta às suas notas",
        steps: [
            Step("magnifyingglass", "In Notes, type in Search or ask your notes, at the bottom, or press the microphone and say it.",
                 "Em Notes, escreva em Search or ask your notes, em baixo, ou toque no microfone e diga."),
            Step("text.magnifyingglass", "Tap the first row, Ask, or the send key. Typing alone only filters the list.",
                 "Toque na primeira linha, Ask, ou na tecla de envio. Escrever apenas filtra a lista."),
            Step("checklist", "Ask what is still to do, for notes from yesterday or last Monday, or what a person said.",
                 "Pergunte o que falta fazer, peça as notas de ontem ou de segunda-feira passada, ou o que disse uma pessoa."),
            Step("play.fill", "Read the lines found. Tap one to open its note there, or Play from here where the recording is.",
                 "Leia as frases encontradas. Toque numa para abrir a nota nesse sítio, ou em Play from here se houver gravação."),
            Step("info.circle", "It is not AI. It writes no answer: it shows your own words, tasks and notes, and can miss other wording.",
                 "Não é inteligência artificial. Não escreve respostas: mostra as suas palavras, tarefas e notas, e pode falhar outras formas de dizer."),
        ],
        opens: .library, noteEn: "Asking has not yet been tried on a device.",
        notePt: "As perguntas ainda não foram experimentadas num aparelho.")

    static let record = HelpHowTo(
        id: "record", symbol: "mic.fill", en: "Record and get a debrief", pt: "Gravar e receber um debrief",
        steps: [
            Step("globe", "On Record, choose the language you will speak in the menu under the record button.",
                 "Em Record, escolha no menu por baixo do botão de gravar o idioma em que vai falar."),
            Step("person", "Tap For to choose who it is for. Just me keeps it on this device.",
                 "Toque em For para escolher para quem é. Just me guarda a nota neste aparelho."),
            Step("mic.fill", "Press Start recording and talk. The note is saved as you speak.",
                 "Toque em Start recording e fale. A nota é guardada enquanto fala."),
            Step("checkmark", "Press Stop and debrief. Where no debrief can be written it says Stop and transcribe, and with a person chosen it says Stop and send to their name.",
                 "Toque em Stop and debrief. Onde não se pode escrever um debrief diz Stop and transcribe e, com uma pessoa escolhida, Stop and send to seguido do nome."),
            Step("list.bullet.rectangle", "The note opens, and the transcript and debrief fill in. You can find it later in Notes.",
                 "A nota abre-se, e a transcrição e o debrief vão aparecendo. Depois encontra-a em Notes."),
        ],
        opens: .record, noteEn: nil, notePt: nil)

    static let otherApps = HelpHowTo(
        id: "otherapps", symbol: "square.and.arrow.down", en: "Debrief a WhatsApp, Signal or Messages voice note",
        pt: "Fazer o debrief de uma mensagem de voz do WhatsApp, Signal ou Mensagens",
        steps: [
            Step("message", "WhatsApp: press and hold the voice note, choose Forward, then the share icon. Signal: press and hold the voice message, then the share icon.",
                 "WhatsApp: carregue sem soltar na mensagem de voz, escolha Reencaminhar (Forward) e o ícone de partilha. Signal: carregue sem soltar na mensagem e toque no ícone de partilha."),
            Step("waveform", "Messages: press and hold the audio message, choose Save to Voice Memos, then share it from Voice Memos.",
                 "Mensagens: carregue sem soltar no áudio, guarde-o no Dictafone (Voice Memos) e partilhe-o a partir daí."),
            Step("square.and.arrow.up", "Choose VoiceDebrief. If it is not there, look under More.",
                 "Escolha VoiceDebrief. Se não aparecer, procure em More."),
            Step("person.crop.circle", "Answer Whose voice is it? and, if you like, Who is it from? and Language spoken.",
                 "Responda a Whose voice is it? e, se quiser, a Who is it from? e Language spoken."),
            Step("checkmark.circle", "Press Debrief in VoiceDebrief, then Done.",
                 "Toque em Debrief in VoiceDebrief e depois em Done."),
            Step("arrow.up.forward.app", "Open VoiceDebrief. From Record's first page it opens on the new note, or on Notes when there are several. The note is written up while the app is open.",
                 "Abra o VoiceDebrief. A partir da primeira página de Record, abre na nota nova, ou em Notes se forem várias. A nota é processada com a app aberta."),
        ],
        opens: nil,
        noteEn: "Sharing from other apps has not been tried on a device. Their button names may differ on yours.",
        notePt: "A partilha a partir de outras apps não foi experimentada num aparelho. Os nomes dos botões delas podem ser outros no seu.")

    static let email = HelpHowTo(
        id: "email", symbol: "envelope", en: "Email a debrief", pt: "Enviar um debrief por email",
        steps: [
            Step("list.bullet", "In Notes, open the note.", "Em Notes, abra a nota."),
            Step("square.and.arrow.up", "Press Share, then Email.", "Toque em Share e depois em Email."),
            Step("checklist", "Under What goes in it, keep Debrief, as text, and switch on anything else you want to send.",
                 "Em What goes in it, deixe Debrief, as text e ligue o que mais quiser enviar."),
            Step("person.crop.circle", "Under To, press Choose from Contacts or Type an address.",
                 "Em To, toque em Choose from Contacts ou Type an address."),
            Step("envelope", "Press Open the draft, then send it in Mail. Without a Mail account the button is Open the share sheet.",
                 "Toque em Open the draft e envie no Mail. Sem conta no Mail, o botão é Open the share sheet."),
        ],
        opens: .library, noteEn: "Email has not yet been tried on a device.", notePt: "O email ainda não foi experimentado num aparelho.")

    static let language = HelpHowTo(
        id: "language", symbol: "globe", en: "Send a debrief in another language", pt: "Enviar um debrief noutro idioma",
        steps: [
            Step("list.bullet", "In Notes, open a note that has a debrief.", "Em Notes, abra uma nota com debrief."),
            Step("square.and.arrow.up", "Press Share, then Share in another language.",
                 "Toque em Share e depois em Share in another language."),
            Step("globe", "Under Send in, choose the language. Your device may ask to download it.",
                 "Em Send in, escolha o idioma. O aparelho pode pedir para o descarregar."),
            Step("eye", "Read it before it goes, and compare any marked line with the original. Original and translation sends both.",
                 "Leia antes de enviar e compare as linhas marcadas com o original. Original and translation envia os dois."),
            Step("paperplane", "Press Open the share sheet and choose where it goes.",
                 "Toque em Open the share sheet e escolha para onde vai."),
        ],
        opens: .library, noteEn: "Translation has not yet been tried on a device.",
        notePt: "A tradução ainda não foi experimentada num aparelho.")

    static let names = HelpHowTo(
        id: "names", symbol: "character.book.closed", en: "Teach it a name", pt: "Ensinar-lhe um nome",
        steps: [
            Step("gearshape", "Open Settings, then Your words.", "Abra Settings e depois Your words."),
            Step("textformat", "Type the name in A word or name you use.", "Escreva o nome em A word or name you use."),
            Step("ear", "Type how it gets written in Heard as (optional, separated by commas).",
                 "Escreva como costuma aparecer mal escrito em Heard as (optional, separated by commas)."),
            Step("plus.circle", "Press Add. It is put right in transcripts shown here, old notes too.",
                 "Toque em Add. Passa a ser corrigido nas transcrições aqui mostradas, incluindo as antigas."),
            Step("pencil", "Or in a note, press and hold a paragraph, choose Fix a word, switch on Remember this for every note and press Fix it.",
                 "Ou numa nota, carregue sem soltar num parágrafo, escolha Fix a word, ligue Remember this for every note e toque em Fix it."),
        ],
        opens: .words, noteEn: "This does not change what the speech model hears.",
        notePt: "Isto não muda o que o modelo de fala ouve.")

    static let projects = HelpHowTo(
        id: "projects", symbol: "folder", en: "Put notes in a project", pt: "Pôr notas num projeto",
        steps: [
            Step("folder.badge.plus", "In Notes, press the folder button and choose New project.",
                 "Em Notes, toque no botão da pasta e escolha New project."),
            Step("pencil", "Give it a name, a colour and a symbol, then press Save.",
                 "Dê-lhe um nome, uma cor e um símbolo e toque em Save."),
            Step("hand.tap", "Press and hold a note and choose the project. Or open the note and press Add to project.",
                 "Carregue sem soltar numa nota e escolha o projeto. Ou abra a nota e toque em Add to project."),
            Step("checkmark.circle", "For several, press the folder button, Select notes, tick them and press Add to project.",
                 "Para várias, toque no botão da pasta, Select notes, marque-as e toque em Add to project."),
            Step("mic", "Once there is a project, Project: none on Record puts the next recording in one.",
                 "Havendo um projeto, Project: none em Record põe a próxima gravação num."),
        ],
        opens: .library, noteEn: nil, notePt: nil)
}
