import Foundation

/// The words sent to the model. Derived from voicedebrief.ai's summary prompt
/// (VoiceDebrief__Website, website/app/prompts/summary-prompt.md, at 30ae8d9), shortened and made
/// more literal for a small on-device model.
enum DebriefPrompt {
    /// The language and tone the debrief is written in, by the locale that was transcribed.
    struct Voice: Equatable, Sendable {
        let language: String
        let tone: String
    }

    /// The word that starts a decision bullet, in the debrief's language. The screen shows it in bold.
    static func decisionWord(for voice: Voice) -> String {
        voice.language.contains("Portuguese") ? "Decisão:" : "Decision:"
    }

    /// The one bullet under Actions when there is nothing to do, in the debrief's language.
    static func noActionsWord(for voice: Voice) -> String {
        voice.language.contains("Portuguese") ? "nenhuma ação mencionada" : "none mentioned"
    }

    static func voice(forLocale id: String) -> Voice {
        let lower = id.lowercased().replacingOccurrences(of: "_", with: "-")
        if lower.hasPrefix("pt-br") {
            return Voice(language: "Brazilian Portuguese", tone: "Plain, direct Brazilian Portuguese. No marketing register.")
        }
        if lower.hasPrefix("pt") {
            return Voice(language: "European Portuguese", tone: "Plain, direct European Portuguese (Portugal, not Brazil). No marketing register.")
        }
        if lower.hasPrefix("en-us") {
            return Voice(language: "American English", tone: "Plain, direct American English. No marketing register, no exclamation marks.")
        }
        if lower.hasPrefix("en") {
            return Voice(language: "British English", tone: "Plain, direct British English. No marketing register, no exclamation marks.")
        }
        let name = Locale(identifier: "en_GB").localizedString(forIdentifier: id) ?? id
        return Voice(language: name, tone: "Plain and direct. No marketing register.")
    }

    static let sections = ["## Key points", "## Actions", "## In one sentence"]

    /// A note with fewer words than this is not sent to the model: there is nothing to summarise, and
    /// a small model asked anyway repeats the note back or invents something (first runs, 13 Nov 2026).
    static let minimumWords = 25

    static func wordCount(_ lines: [TranscriptLine]) -> Int {
        lines.reduce(0) { $0 + $1.text.split(whereSeparator: { $0.isWhitespace }).count }
    }

    /// The shape the model fills in. No quotation marks anywhere: a small model copies them into its answer.
    private static func shape(_ voice: Voice) -> String {
        """
        ## Key points
        - one bullet for each thing said that matters: facts, numbers, names. A decision that was made starts with \(decisionWord(for: voice))

        ## Actions
        - one bullet for each task or follow-up: who does it in square brackets, the task, and when if a day or time was said

        ## In one sentence
        One plain sentence of at most 25 words that says the main point or outcome, so a busy person could read it instead of listening to the note.
        """
    }

    /// A tiny worked example in the note's own language, so a small model sees the shape filled in. It is
    /// about an invented, unrelated note, and the rules say not to reuse it. No quotation marks.
    private static func example(_ voice: Voice) -> String {
        if voice.language.contains("Portuguese") {
            return """
            Example of the shape only, about a different note. Never reuse its content:
            ## Key points
            - Decisão: adiar o lançamento para sexta-feira.
            - O orçamento da obra passou dos 4000 euros.

            ## Actions
            - [me] Ligar ao canalizador amanhã de manhã
            - [Maria] Enviar o orçamento até quinta-feira

            ## In one sentence
            O lançamento foi adiado para sexta-feira e o orçamento da obra subiu.
            """
        }
        return """
        Example of the shape only, about a different note. Never reuse its content:
        ## Key points
        - Decision: move the launch to Friday.
        - The building quote went over 4000 euros.

        ## Actions
        - [me] Call the plumber tomorrow morning
        - [Maria] Send the quote by Thursday

        ## In one sentence
        The launch moves to Friday and the building quote went up.
        """
    }

    private static func neverBegin(_ voice: Voice) -> String {
        voice.language.contains("Portuguese")
            ? "never with O orador, O utilizador, Esta nota, The speaker or This note"
            : "never with The speaker, The user or This note"
    }

    private static func rules(_ voice: Voice, source: String) -> String {
        """
        Rules:
        - Keep the three heading lines exactly as they are above, in that order: ## Key points, ## Actions, ## In one sentence.
        - Use only what is in the \(source). Do not invent or embellish. Do not copy a whole line as a bullet: say what it means.
        - Write between 1 and 6 key points. A short note has few.
        - This is my own voice note: I recorded it and I am the one reading the summary. Write the points as plain statements with no subject, for example: Testing the new workflow. Never write the word Speaker.
        - Under Actions, my own tasks start with [me]. When a person is named as doing a task, put that name in the brackets exactly as spoken, for example [Maria]. Add the day or time after the task only when one was said.
        - A decision is something that was settled, not discussed. Write it as a key point that starts with \(decisionWord(for: voice)). If nothing was decided, write no such point.
        - The last line, In one sentence, is the most important: it becomes the title of the note. Start it with the outcome or the thing itself, \(neverBegin(voice)).
        - An action is something somebody has to do later. A passing remark or a hope is not an action. If there are no actions, the only bullet under Actions is: - \(noActionsWord(for: voice))
        - Do not put quotation marks around bullets. Ignore filler words such as um and uh.
        - Keep names, numbers and technical terms exactly as spoken.
        - Write everything under the headings in \(voice.language). Tone: \(voice.tone)

        \(example(voice))
        """
    }

    /// The whole debrief from a transcript that fits in one request.
    static func debrief(transcript: String, voice: Voice) -> String {
        """
        Summarise my voice note, whose transcript is at the end, in markdown, in exactly this shape:

        \(shape(voice))

        \(rules(voice, source: "transcript"))

        Transcript (each line starts with its time):
        \(transcript)
        """
    }

    /// Notes on one section of a long transcript, to be merged later.
    static func notes(section: Int, of total: Int, transcript: String, voice: Voice) -> String {
        """
        This is part \(section) of \(total) of the transcript of my own voice note. List what is said in this part, as plain statements with no subject. Never write the word Speaker. A decision that was made starts with \(decisionWord(for: voice))

        Write up to 6 bullets, each starting with a hyphen: facts, decisions, numbers and names.
        Then one bullet for each task or follow-up, each starting with a hyphen and the word ACTION, then who does it in square brackets. My own tasks are [me].

        Rules: use only what is in this part. Do not invent or embellish. A passing remark is not an action. No quotation marks. Write in \(voice.language).

        Transcript part \(section) (each line starts with its time):
        \(transcript)
        """
    }

    /// The debrief from the notes on every section.
    static func merge(notes: String, voice: Voice) -> String {
        """
        Below are notes on each part of my own voice note, in order. Write one summary of the whole note, in markdown, in exactly this shape:

        \(shape(voice))

        \(rules(voice, source: "notes"))
        - Every line marked ACTION in the notes is an action.

        Notes:
        \(notes)
        """
    }

    /// Whether a debrief has its headings (`sections`, or `receivedSections`), in order. A model that drifts is
    /// reported, not hidden.
    static func hasAllSections(_ markdown: String, of sections: [String] = DebriefPrompt.sections) -> Bool {
        var from = markdown.startIndex
        for heading in sections {
            guard let found = markdown.range(of: heading, range: from..<markdown.endIndex) else { return false }
            from = found.upperBound
        }
        return true
    }
}
