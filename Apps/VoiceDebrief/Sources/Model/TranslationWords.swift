import Foundation

/// The fixed words of a translated debrief and infographic, written by hand for each language, so that the
/// headings and labels do not depend on a translator. A language not listed here has its headings translated
/// with the rest, and the infographic's labels stay in English.
struct TranslationWords: Equatable, Sendable {
    /// By the debrief's own heading, in lower case.
    var headings: [String: String]
    var me: String
    var decision: String
    var noneMentioned: String
    var nothingAsked: String
    /// "Check this line against the original".
    var check: String
    /// "%@" is the language translated from.
    var translatedFrom: String
    /// The heading over the original; "%@" is its language.
    var original: String
    var labels: InfographicLabels

    static let english = TranslationWords(
        headings: table("Key points", "Actions", "In one sentence", "What they say", "What they want from you", "Dates and numbers", "Suggested reply"),
        me: "me", decision: "Decision:", noneMentioned: "none mentioned", nothingAsked: "nothing asked",
        check: "Check this line against the original", translatedFrom: "Translated on this device from %@",
        original: "Original (%@)", labels: .english)

    private static func table(_ keyPoints: String, _ actions: String, _ oneSentence: String, _ say: String,
                              _ want: String, _ dates: String, _ reply: String) -> [String: String] {
        ["key points": keyPoints, "actions": actions, "in one sentence": oneSentence, "what they say": say,
         "what they want from you": want, "dates and numbers": dates, "suggested reply": reply]
    }

    /// Nil for a language with no table.
    static func of(_ id: String) -> TranslationWords? {
        switch id {
        case "en": return english
        case "pt":
            return TranslationWords(
                headings: table("Pontos principais", "Ações", "Numa frase", "O que dizem", "O que querem de si", "Datas e números", "Sugestão de resposta"),
                me: "eu", decision: "Decisão:", noneMentioned: "nada mencionado", nothingAsked: "nada pedido",
                check: "Confira esta linha com o original", translatedFrom: "Traduzido neste dispositivo a partir de: %@",
                original: "Original (%@)",
                labels: InfographicLabels(numbers: "Números", plan: "Plano", meeting: "Reunião", ideas: "Ideias",
                                          seconds: "nota de %d s", minutes: "nota de %d min", decided: "Decidido",
                                          open: "Em aberto", who: "Quem faz o quê", said: "dito %d vezes",
                                          made: "Feito com VoiceDebrief.", partial: "Abrange apenas parte da nota.",
                                          sample: "Exemplo inventado."))
        case "es":
            return TranslationWords(
                headings: table("Puntos clave", "Acciones", "En una frase", "Lo que dicen", "Lo que quieren de ti", "Fechas y números", "Respuesta sugerida"),
                me: "yo", decision: "Decisión:", noneMentioned: "nada mencionado", nothingAsked: "no piden nada",
                check: "Comprueba esta línea con el original", translatedFrom: "Traducido en este dispositivo del: %@",
                original: "Original (%@)",
                labels: InfographicLabels(numbers: "Cifras", plan: "Plan", meeting: "Reunión", ideas: "Ideas",
                                          seconds: "nota de %d s", minutes: "nota de %d min", decided: "Decidido",
                                          open: "Pendiente", who: "Quién hace qué", said: "dicho %d veces",
                                          made: "Hecho con VoiceDebrief.", partial: "Cubre solo parte de la nota.",
                                          sample: "Ejemplo inventado."))
        case "fr":
            return TranslationWords(
                headings: table("Points clés", "Actions", "En une phrase", "Ce qui est dit", "Ce qu’on attend de vous", "Dates et chiffres", "Réponse proposée"),
                me: "moi", decision: "Décision :", noneMentioned: "rien de mentionné", nothingAsked: "rien de demandé",
                check: "Vérifiez cette ligne avec l’original", translatedFrom: "Traduit sur cet appareil, langue d’origine : %@",
                original: "Original (%@)",
                labels: InfographicLabels(numbers: "Chiffres", plan: "Planning", meeting: "Réunion", ideas: "Idées",
                                          seconds: "note de %d s", minutes: "note de %d min", decided: "Décidé",
                                          open: "En suspens", who: "Qui fait quoi", said: "dit %d fois",
                                          made: "Réalisé avec VoiceDebrief.", partial: "Ne couvre qu’une partie de la note.",
                                          sample: "Exemple inventé."))
        case "de":
            return TranslationWords(
                headings: table("Wichtige Punkte", "Aufgaben", "In einem Satz", "Was gesagt wird", "Was von dir erwartet wird", "Termine und Zahlen", "Antwortvorschlag"),
                me: "ich", decision: "Entscheidung:", noneMentioned: "nichts erwähnt", nothingAsked: "nichts erbeten",
                check: "Diese Zeile mit dem Original vergleichen", translatedFrom: "Auf diesem Gerät übersetzt, Ausgangssprache: %@",
                original: "Original (%@)",
                labels: InfographicLabels(numbers: "Zahlen", plan: "Plan", meeting: "Besprechung", ideas: "Ideen",
                                          seconds: "Notiz, %d Sek.", minutes: "Notiz, %d Min.", decided: "Beschlossen",
                                          open: "Noch offen", who: "Wer macht was", said: "%d-mal gesagt",
                                          made: "Erstellt mit VoiceDebrief.", partial: "Umfasst nur einen Teil der Notiz.",
                                          sample: "Erfundenes Beispiel."))
        case "it":
            return TranslationWords(
                headings: table("Punti chiave", "Azioni", "In una frase", "Cosa dicono", "Cosa vogliono da te", "Date e numeri", "Risposta suggerita"),
                me: "io", decision: "Decisione:", noneMentioned: "niente di menzionato", nothingAsked: "niente di richiesto",
                check: "Controlla questa riga con l’originale", translatedFrom: "Tradotto su questo dispositivo, lingua originale: %@",
                original: "Originale (%@)",
                labels: InfographicLabels(numbers: "Numeri", plan: "Piano", meeting: "Riunione", ideas: "Idee",
                                          seconds: "nota di %d s", minutes: "nota di %d min", decided: "Deciso",
                                          open: "Da decidere", who: "Chi fa cosa", said: "detto %d volte",
                                          made: "Creato con VoiceDebrief.", partial: "Copre solo parte della nota.",
                                          sample: "Esempio inventato."))
        case "nl":
            return TranslationWords(
                headings: table("Belangrijkste punten", "Acties", "In één zin", "Wat ze zeggen", "Wat ze van je willen", "Data en getallen", "Voorgesteld antwoord"),
                me: "ik", decision: "Besluit:", noneMentioned: "niets genoemd", nothingAsked: "niets gevraagd",
                check: "Controleer deze regel met het origineel", translatedFrom: "Op dit apparaat vertaald, brontaal: %@",
                original: "Origineel (%@)",
                labels: InfographicLabels(numbers: "Cijfers", plan: "Planning", meeting: "Overleg", ideas: "Ideeën",
                                          seconds: "notitie van %d s", minutes: "notitie van %d min", decided: "Besloten",
                                          open: "Nog open", who: "Wie doet wat", said: "%d keer gezegd",
                                          made: "Gemaakt met VoiceDebrief.", partial: "Beslaat maar een deel van de notitie.",
                                          sample: "Verzonnen voorbeeld."))
        default: return nil
        }
    }

    /// The name of a language, written in another: "português" in English is "Portuguese".
    static func name(of id: String, in language: String) -> String {
        Locale(identifier: language).localizedString(forIdentifier: id) ?? id
    }

    /// "Translated on this device from …", in the language it is written for.
    static func attribution(from source: String, to target: String) -> String {
        let words = of(target)
        let line = (words ?? english).translatedFrom
        return line.replacingOccurrences(of: "%@", with: name(of: source, in: words == nil ? "en" : target))
    }
}

/// The fixed words drawn on an infographic. "%d" is a number.
struct InfographicLabels: Equatable, Sendable {
    var numbers: String
    var plan: String
    var meeting: String
    var ideas: String
    var seconds: String
    var minutes: String
    var decided: String
    var open: String
    var who: String
    var said: String
    var made: String
    var partial: String
    var sample: String
    /// Added at the foot of a translated picture.
    var footnote = ""

    static let english = InfographicLabels(
        numbers: "Numbers", plan: "Plan", meeting: "Meeting", ideas: "Ideas",
        seconds: "%d sec note", minutes: "%d min note", decided: "Decided", open: "Still open",
        who: "Who does what", said: "said %d times", made: "Made with VoiceDebrief.",
        partial: "This covers only part of the note: some of it could not be read.", sample: "Invented sample.")

    static func filled(_ text: String, _ number: Int) -> String {
        text.replacingOccurrences(of: "%d", with: String(number))
    }

    func name(_ kind: InfoKind) -> String {
        switch kind {
        case .numbers: return numbers
        case .plan: return plan
        case .meeting: return meeting
        case .ideas: return ideas
        }
    }
}
