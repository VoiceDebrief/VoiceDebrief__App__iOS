import Foundation

/// One curated how-to answer. Written by hand, in plain words, about what the app does today. Nothing here is
/// generated, so nothing here can be wrong in a way nobody read.
struct HelpAnswer: Identifiable, Hashable, Sendable {
    let id: String
    /// The question as a person would ask it.
    let question: String
    /// What is said aloud and shown: two or three short sentences.
    let answer: String
    /// Extra words a person might use that the question does not contain.
    let words: [String]
    /// The part of the app that answers it, for an Open button.
    let opens: RootTab?
    let opensLabel: String?
    /// The part the answer talks about that can be hidden (issue 061), and what is said while it is.
    let part: AppPart?
    let plain: String?

    init(_ id: String, _ question: String, _ answer: String, words: [String] = [], opens: RootTab? = nil, label: String? = nil,
         part: AppPart? = nil, plain: String? = nil) {
        self.id = id
        self.question = question
        self.answer = answer
        self.words = words
        self.opens = opens
        self.opensLabel = label
        self.part = part
        self.plain = plain
    }

    /// The answer for what is on screen now.
    func text(_ features: Features) -> String {
        guard let part, let plain, !features.shows(part) else { return answer }
        return plain
    }
}

/// The help: about sixty answers written by hand. It is not a chatbot: no model, no network, nothing stored.
/// A question, typed or dictated, is matched against the questions by the words they share (`HelpSearch.swift`),
/// and the best few are offered. When nothing matches, the page says so and its subjects stay below. Other
/// languages are the same answers by id (`HelpLanguage.swift`, `HelpPortuguese.swift`).
enum HelpBook {
    /// Every answer, in English: the first ones, then those in `HelpMore.swift`.
    static let all: [HelpAnswer] = first + more

    static let first: [HelpAnswer] = [
        // Recording
        HelpAnswer("record", "How do I record a voice note?",
                   "On Record, press Start recording and talk. The note is saved while you speak. When you are done, press Stop and debrief, or Stop and transcribe where no debrief can be written.",
                   words: ["start", "talk", "speak", "voice", "begin"], opens: .record, label: "Go to Record"),
        HelpAnswer("pause", "How do I pause a recording?",
                   "While you are recording, press Pause. The clock stops while you are paused. Press Carry on to continue in the same note.",
                   words: ["resume", "continue", "stop", "break", "clock"]),
        HelpAnswer("discard", "How do I throw away a recording?",
                   "Press Pause, then Discard. The app asks first and tells you how long the recording is. Once you confirm, it is gone from this device.",
                   words: ["delete", "cancel", "remove", "bin", "abandon", "mistake"]),
        HelpAnswer("lost", "What if the app closes while I am recording?",
                   "The recording is written to this device as you speak. The next time the app opens, it is meant to repair it and put it in Notes. This is tested in code, not yet tried on a device.",
                   words: ["crash", "closed", "lost", "quit", "phone call", "interrupted", "safe"], opens: .library, label: "Open Notes"),
        HelpAnswer("call", "What happens if a phone call comes in?",
                   "The recording stops and what you said is kept. A note for Claude is sent by itself. A note for a person waits for you to send it. A real call has not been tried on a device.",
                   words: ["interrupt", "siri", "call", "ring"],
                   part: .claude,
                   plain: "The recording stops and what you said is kept. A note for a person waits for you to send it from the note page. A real call has not been tried on a device."),
        HelpAnswer("live", "What is the text that appears while I talk?",
                   "They are a preview from the speech model on this device, grey while unsure and solid when settled. The note's real transcript is made from the saved recording after you stop.",
                   words: ["live", "preview", "grey", "black", "screen", "words"]),
        HelpAnswer("language", "How do I change the language I speak?",
                   "On Record, use the language menu under the record button and pick the language you will speak. By default the app follows your device's preferred languages. The debrief is written in the same language.",
                   words: ["portuguese", "english", "spanish", "locale", "speak", "transcribe"], opens: .record, label: "Go to Record"),
        HelpAnswer("import", "Can I transcribe a recording I already have?",
                   "On Record, press Import, then Choose an audio file. It is built to read WhatsApp voice notes, mp3, m4a, wav, flac and aiff, and the sound of a video. These have not all been tried on a device.",
                   words: ["file", "upload", "audio", "whatsapp", "existing", "import"], opens: .record, label: "Go to Record"),
        HelpAnswer("silent", "Why is my recording silent?",
                   "Something else may have held the microphone. The app keeps a backup of what it heard and uses it if the main file is silent, though that rescue is unproven on a device. Run the note again from its three dots.",
                   words: ["silence", "nothing", "empty", "blank", "zero", "words", "quiet", "no sound"]),
        // Voice notes from other apps (OtherAppsHelp shows these four as one page)
        HelpAnswer("otherapps", "How do I use voice notes from other apps?",
                   "Share the voice note and choose VoiceDebrief, looking under More if needed. Say whose voice it is, its language and who it is from, press Debrief in VoiceDebrief, then open the app. Sharing in has not been tried on a device.",
                   words: ["received", "somebody", "forward", "import", "share sheet", "friend"]),
        HelpAnswer("fromwhatsapp", "How do I bring in a WhatsApp voice note?",
                   "In WhatsApp, press and hold the voice note, choose Forward, then press the share icon and choose VoiceDebrief. If a name differs, look for Share. Then open VoiceDebrief. These steps have not been tried on a device.",
                   words: ["whatsapp", "forward", "received"]),
        HelpAnswer("fromsignal", "How do I bring in a Signal voice note?",
                   "In Signal, press and hold the voice message, then press the share icon and choose VoiceDebrief. If a name differs, look for Share or Forward. Then open VoiceDebrief. These steps have not been tried on a device.",
                   words: ["signal", "received"]),
        HelpAnswer("frommessages", "How do I bring in a voice message from Messages?",
                   "In Messages, press and hold the audio message and choose Save to Voice Memos. In Voice Memos, choose the recording, then Share, then VoiceDebrief. Names may differ on your device. These steps have not been tried on a device.",
                   words: ["imessage", "messages", "voice memos", "received"]),
        // Notes and transcripts
        HelpAnswer("find", "Where do I find my saved notes?",
                   "Every note is in Notes, newest first, grouped by day. Type in Search or ask your notes, at the bottom, to find one by any word in it. The latest five also show on Record, under the record button.",
                   words: ["library", "list", "old", "past", "history", "saved", "find", "search"], opens: .library, label: "Open Notes"),
        HelpAnswer("asknotes", "Can I ask my notes a question?",
                   "In the box at the bottom of Notes, type or say a question and tap Ask. Code finds lines, tasks or notes for it. It is not AI: it writes no answer and can miss other wording. It all stays on this device.",
                   words: ["ask", "question", "search", "promise", "todo"], opens: .library, label: "Open Notes"),
        HelpAnswer("transcript", "How do I read the transcript?",
                   "Open the note. The debrief is at the top where there is one, and the transcript is below it in paragraphs. Tap a phrase to hear it.",
                   words: ["words", "text", "read", "said", "open"], opens: .library, label: "Open Notes"),
        HelpAnswer("debrief", "What is a debrief?",
                   "A short write-up of your note: a summary, key points and actions. Apple's model writes it on this device. Where that model is not available, you can switch on an online debrief, which sends the transcript text only, or download a local model.",
                   words: ["summary", "key points", "actions", "tasks", "ai", "write", "short"],
                   part: .diagnostics,
                   plain: "A short write-up of your note: a summary, key points and actions. Apple's model writes it on this device. Where that model is not available, you can switch on an online debrief, which sends the transcript text only."),
        HelpAnswer("nodebrief", "Why does my note have no debrief?",
                   "Usually Apple's model is missing, switched off or still downloading, and no online debrief is switched on. Open the note: it says why, and offers Get a summary or Write the debrief where it can. Notes sent to someone, or under 25 words, get none by themselves.",
                   words: ["missing", "none", "transcript only", "intelligence", "apple", "ipad", "why", "blank"]),
        HelpAnswer("again", "How do I run a note again?",
                   "Open the note, press the three dots, and choose Transcribe and debrief again, or Transcribe again. Your earlier transcript is kept until the new one has words. Write the debrief again leaves the transcript as it is.",
                   words: ["redo", "retry", "repeat", "again", "reprocess", "wrong", "language"], opens: .library, label: "Open Notes"),
        HelpAnswer("fixword", "How do I fix a word that was heard wrongly?",
                   "Press and hold the paragraph in the transcript and choose Fix a word. Tap the word, type the right one and press Fix it. Switch on Remember this for every note to put it right everywhere.",
                   words: ["correct", "wrong", "mistake", "spelling", "name", "edit", "change"]),
        HelpAnswer("yourwords", "What is the Your words list for?",
                   "Names and terms you use. Ways they are misheard, once you choose, are put right in transcripts, search, new debriefs and notes you send in the app, old notes included. What was heard is kept. It does not change what the speech model hears.",
                   words: ["dictionary", "vocabulary", "glossary", "names", "terms", "add"], opens: .words, label: "Open Your words"),
        HelpAnswer("styles", "What are Work, Friends and Quick?",
                   "Three ways to show a transcript: Work keeps capitals and punctuation, Friends is more relaxed, and Quick drops both. It changes how the text is shown and shared, never the saved transcript.",
                   words: ["style", "formal", "casual", "tone", "punctuation", "capitals"]),
        HelpAnswer("translate", "Can I translate a note?",
                   "Yes. On the note page, press the three dots, choose Translate and pick a language. Apple's translation on this device does it, and the translation is not saved. It has not yet been tried on a device.",
                   words: ["translation", "language", "portuguese", "spanish", "english"]),
        HelpAnswer("sendin", "Can I send a debrief in another language?",
                   "Yes. On the note, press Share, then Email or Share in another language, and choose under Send in. Read the translation before it goes, and check any marked line. This has not yet been tried on a device.",
                   words: ["translate", "french", "german", "email", "their"]),
        HelpAnswer("readin", "How do I read debriefs in my own language?",
                   "In Settings, choose a language under Read debriefs in. A note spoken in another language then shows its debrief translated on this device, with Show the original under it. This has not yet been tried on a device.",
                   words: ["translation", "mine", "received", "understand"]),
        HelpAnswer("delete", "How do I delete a note?",
                   "Open the note and press Delete note at the bottom, or swipe a note in Notes. The app asks first. A copy you saved to a vault stays in the vault.",
                   words: ["remove", "erase", "bin", "trash", "get rid"], opens: .library, label: "Open Notes"),
        HelpAnswer("hiddenempty", "Why did a note disappear from Record?",
                   "Recordings with no words are left out of Recent on Record. They are not deleted: the audio is still in Notes. One that could not be transcribed stays, marked Not transcribed: open it and press Transcribe now.",
                   words: ["missing", "vanished", "gone", "empty", "recent"], opens: .library, label: "Open Notes"),
        // Sending and sharing
        HelpAnswer("sendto", "How do I choose who a note is for?",
                   "On Record, under the record button, tap For. Choose Just me to keep it here, Claude to send it to the developer, or a person you added. Just me means it is not sent to a person.",
                   words: ["recipient", "send", "person", "who", "contact", "choose"], opens: .record, label: "Go to Record",
                   part: .claude,
                   plain: "On Record, under the record button, tap For. Choose Just me to keep it here, or a person you added. Just me means it is not sent to a person."),
        HelpAnswer("share", "How do I share a debrief or transcript?",
                   "On the note page, press Share. The device's share sheet opens, so you can pass it on by Messages, WhatsApp, Mail or anything else you have.",
                   words: ["send", "whatsapp", "imessage", "telegram", "mail", "text", "message", "export"]),
        HelpAnswer("sent", "How do I know a note was sent?",
                   "The note says Sent to the name, with the time. If the connection fails, a send is tried up to five times, and again when the network returns. It says so while it waits.",
                   words: ["delivered", "arrived", "status", "network", "retry", "failed", "offline"]),
        HelpAnswer("picture", "How do I send a picture?",
                   "On Record, press Import, then Paste screenshot or Choose picture. Add a line if you like, choose who it is for, and press Send. It is encrypted to that person's key. This has not been tried on a device.",
                   words: ["screenshot", "photo", "image", "paste", "send"], opens: .record, label: "Go to Record"),
        HelpAnswer("claude", "What is Claude (developer)?",
                   "A test recipient built into this build. Notes sent to it go to the developers of the app, encrypted, so they can read what you said and answer you. Nothing is sent unless you choose it.",
                   words: ["talk", "developer", "lane", "feedback", "report", "tester"], opens: .inbox, label: "Open the Inbox",
                   part: .claude,
                   plain: "Claude (developer) is hidden while advanced features are off. Turn on Show advanced features in Settings to use it."),
        HelpAnswer("reply", "Where do I see answers from Claude?",
                   "In the Inbox, in Settings. It lists every note you sent, with the answers under it, and any decisions waiting for you. It needs a vault given to Claude on the Agents screen.",
                   words: ["answer", "response", "reply", "waiting", "messages"], opens: .inbox, label: "Open the Inbox",
                   part: .agents,
                   plain: "Answers from Claude are part of the advanced features. Turn on Show advanced features in Settings to see them."),
        HelpAnswer("addperson", "How do I add a person to send to?",
                   "On Record, tap For and then Add a person, or open Contacts in Settings and add one there. Scan their QR code, choose a QR picture, or paste their invite link. They need to use sgit for it to work, and the app does not read your address book.",
                   words: ["contact", "friend", "invite", "qr", "scan", "link", "new"], opens: .contacts, label: "Open Contacts"),
        HelpAnswer("invite", "How do other people add me?",
                   "In Settings, Contacts, My invite shows a QR code and link for your identity. It works for people who use sgit. The app cannot receive notes through sgit yet.",
                   words: ["my", "qr", "share", "receive", "identity"], opens: .contacts, label: "Open Contacts"),
        // Vaults and privacy
        HelpAnswer("vault", "What is a vault?",
                   "A folder of your own, kept encrypted, where notes can be saved. It lives on this device first, and a server, if you add one, only stores the scrambled copy.",
                   words: ["sgit", "folder", "encrypted", "storage", "backup", "save"], opens: .vaults, label: "Open Vaults"),
        HelpAnswer("savevault", "How do I save a note to a vault?",
                   "On the note page, press the three dots, then Save to vault, and choose a vault. An encrypted copy is stored there, shared with nobody. A recording too large is left out. The device's own backup, if on, also includes your notes.",
                   words: ["store", "keep", "backup", "back", "up", "copy", "archive"], opens: .vaults, label: "Open Vaults"),
        HelpAnswer("createvault", "How do I create a vault?",
                   "Open Settings, then Vaults, and press Create a vault. A vault on this device needs no account or token. A token is only needed to push it to a server.",
                   words: ["new", "make", "start", "create", "token", "server"], opens: .vaults, label: "Open Vaults"),
        HelpAnswer("privacy", "Does my voice leave this device?",
                   "Transcripts are made here. Audio leaves if you send, share or email it, a vault holding it reaches a server, or through device backup. Notes save into your vault unless switched off in Settings. Online debriefs, infographics and emails send transcript text; online weeks send debriefs, infographic facts or transcripts.",
                   words: ["private", "cloud", "upload", "online", "safe", "secret", "data", "server", "internet", "see", "notes", "keep", "audio"]),
        HelpAnswer("online", "Does it work offline, without internet?",
                   "Recording, the transcript and Notes work offline, as do debriefs from Apple's model or a local model. The online debrief, sending, server vaults and first downloads of a language or model need a connection.",
                   words: ["offline", "wifi", "network", "airplane", "connection", "internet"]),
        HelpAnswer("passkey", "What is my identity?",
                   "A key pair you make under Identity, in Settings, that says who you are. It is kept in iCloud Keychain, though reaching a second device has not been tried. The app cannot receive notes through sgit yet.",
                   words: ["key", "passkey", "account", "login", "sign in", "who", "profile"], opens: .identity, label: "Open Identity"),
        // Devices and settings
        HelpAnswer("ipad", "Why can't I get a debrief on this device?",
                   "Apple's debriefs need Apple Intelligence, which only some iPads and iPhones have. You still get the recording and transcript. You can switch on the online debrief with Get a summary on a note, or in Settings. A local model in Diagnostics has never been run on a device.",
                   words: ["support", "older", "device", "intelligence", "eligible", "compatible", "missing", "ipad", "iphone", "write"],
                   part: .diagnostics,
                   plain: "Apple's debriefs need Apple Intelligence, which only some iPads and iPhones have. You still get the recording and transcript. You can switch on the online debrief with Get a summary on a note, or in Settings. A local model is among the advanced features, never run on a device."),
        HelpAnswer("model", "What is the model download?",
                   "A one gigabyte local model meant to write debriefs without Apple Intelligence. It is an experiment, it downloads only when you press its Download button in Diagnostics, and it has never been run on a device.",
                   words: ["local", "download", "mlx", "qwen", "diagnostics", "experiment"], opens: .settings, label: "Open Settings",
                   part: .diagnostics,
                   plain: "A one gigabyte local model meant to write debriefs without Apple Intelligence. It has never been run on a device. To download it, turn on Show advanced features in Settings, then open Diagnostics."),
        HelpAnswer("lab", "What is the Lab?",
                   "A set of experiments with voice: try a prompt, voice control, a voice game, labels while you speak, and asking about your notes. Some need Apple Intelligence, and most have not been tried on a device.",
                   words: ["experiments", "game", "play", "try", "test"], opens: .lab, label: "Open the Lab",
                   part: .lab,
                   plain: "The Lab is a set of experiments, hidden while advanced features are off. Turn on Show advanced features in Settings to open it."),
        HelpAnswer("diagnostics", "How do I send a log if something is wrong?",
                   "Open Help and choose Tell us what went wrong: you see the exact text before it goes. For the device report, open Settings, then Diagnostics, and press Share this report. It holds no words from your notes.",
                   words: ["bug", "problem", "error", "crash", "report", "support", "log", "wrong"], opens: .settings, label: "Open Settings",
                   part: .diagnostics,
                   plain: "Open Help and choose Tell us what went wrong: you see the exact text before it goes. You can also open Settings, then Activity log and Share logs, and press Share logs. It holds no words from your notes."),
        HelpAnswer("version", "How do I see what is new?",
                   "Open the Guide, in Settings. It opens on the latest release and has the older versions behind a link. The version number is also shown in Settings and at the top of Notes.",
                   words: ["update", "changes", "release", "version", "latest", "new"], opens: .guide, label: "Open the Guide"),
        HelpAnswer("cost", "Does it cost anything?",
                   "No real money changes hands. Credit shows a simulated balance that goes down as you use the app and never blocks you. Top-ups are simulated too. Debriefs, infographics, emails and your week written online share a monthly limit.",
                   words: ["price", "pay", "free", "credit", "money", "subscription"], opens: .credit, label: "Open Credit",
                   part: .credit,
                   plain: "No real money changes hands in this test build, and nothing is blocked. Debriefs, infographics, emails and your week written online share a monthly limit."),
        HelpAnswer("home", "How do I get back to Record?",
                   "Record is always the first place in the bar at the bottom on an iPhone, and in the sidebar on an iPad or Mac. Inside Settings, the back button at the top left goes up one page.",
                   words: ["back", "return", "leave", "main", "start", "lost", "stuck"], opens: .record, label: "Go to Record"),
        HelpAnswer("project", "What is a project?",
                   "A name you give to sort notes, such as Friends or a client. In Notes, press the folder button and choose New project, then press and hold a note to put it in. A note can be in several. Removing a project deletes no note.",
                   words: ["projects", "folder", "group", "sort", "organise", "label", "category"], opens: .library, label: "Open Notes"),
        HelpAnswer("findperson", "How do I find a note from Maria?",
                   "In Notes, type her name in the box at the bottom, or ask what did Maria say. For notes from her, sent to her, or whose infographic gives her a task, choose her under Person, in the filters or the folder menu.",
                   words: ["person", "someone", "contact", "filter", "narrow", "date", "received", "sent"], opens: .library, label: "Open Notes"),
        HelpAnswer("headphones", "Can I finish a recording without touching the device?",
                   "Yes. Say send this now, or stop recording, at the end of what you say, then pause. Only words at the very end count. A note for Just me is kept, not sent, whichever you say. A headphone button is meant to work too, but it is untried.",
                   words: ["voice", "hands", "free", "driving", "command", "airpods", "stop", "ipad", "iphone"]),
    ]
}
