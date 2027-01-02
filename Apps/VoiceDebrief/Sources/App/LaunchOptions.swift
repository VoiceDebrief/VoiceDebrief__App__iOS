import Foundation

/// Launch arguments for the screenshots (issue 016), read by the UI tests in `UITests/`:
///
///     -VDSampleData full        invented notes and one invented vault, in a temporary folder and in memory
///     -VDSampleData empty       the same, with nothing in them: the empty states
///     -VDScreen note.finished   open that screen directly (see `LaunchScreen` for the ids)
///
/// Debug builds only: in a release build every option reads as absent, and the sample code
/// (`SampleData.swift`, `LaunchSample.swift`) is not compiled at all. The stores that keep one file
/// each (recipients, glossary, credit ledger) ask `sampleFile` where to keep it. `-VDScreen` does nothing
/// without `-VDSampleData`: a screen is only ever opened directly over invented data.
enum LaunchOptions {
    static var arguments: [String] {
        #if DEBUG
        ProcessInfo.processInfo.arguments
        #else
        []
        #endif
    }

    /// The word after `name`, if both are there.
    static func value(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Which sample set was asked for. Anything other than the two known words is no sample data.
    static func sampleSet(in arguments: [String] = LaunchOptions.arguments) -> SampleSet? {
        value("-VDSampleData", in: arguments).flatMap(SampleSet.init(rawValue:))
    }

    /// The screen to open, honoured only together with sample data. An unknown id opens Record.
    static func screen(in arguments: [String] = LaunchOptions.arguments) -> LaunchScreen? {
        guard sampleSet(in: arguments) != nil else { return nil }
        return value("-VDScreen", in: arguments).flatMap(LaunchScreen.init(rawValue:)) ?? .record
    }
}

extension LaunchOptions {
    /// The temporary folder a sample launch keeps everything in. A new one for every launch.
    static let sampleRoot: URL = FileManager.default.temporaryDirectory
        .appending(path: "vd-sample-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// Where a store that normally keeps one file in Application Support keeps it in a sample
    /// launch; nil in a normal launch, and always nil in a release build.
    static func sampleFile(_ name: String) -> URL? {
        guard sampleSet() != nil else { return nil }
        return sampleRoot.appending(path: name)
    }
}

enum SampleSet: String, Sendable {
    case full
    case empty
}

/// Every part of the app. Three are main places; the rest are pages in Settings (UI/AppPlaces.swift).
enum RootTab: String, Hashable, Sendable {
    case record, library, vaults, settings
    case contacts, identity, credit, lab, words, activity, about, guide, agents, play, inbox, help
}

/// Every screen a UI test can open directly. The raw value is the id used in `-VDScreen` and in
/// the screenshot's file name. `UITests/ScreensTests.swift` has one test per shot.
enum LaunchScreen: String, CaseIterable, Sendable {
    case record
    /// The first launch's one page, over Record.
    case welcome
    case recordRecording = "record.recording"
    case recordWorking = "record.working"
    case recordSending = "record.sending"
    case library
    /// Talking from the floating button, over Notes: the card with who it goes to.
    case libraryTalking = "library.talking"
    case noteFinished = "note.finished"
    case noteTranscript = "note.transcript"
    case noteInterrupted = "note.interrupted"
    case noteWorking = "note.working"
    case noteQueued = "note.queued"
    case noteEmail = "note.email"
    /// A note that asks for an email: its card, and the email open to be read.
    case noteEmailCard = "note.email-card"
    case noteEmailWritten = "note.email-written"
    /// A finished note with nobody added to send to: "Email this".
    case noteAlone = "note.alone"
    /// A note with words and no summary on a device without Apple Intelligence: its card, and
    /// Details open over it.
    case noteNoSummary = "note.no-summary"
    case noteOnlineDetails = "note.online-details"
    /// The two other places words can go online from: Make an infographic, and the switch in Settings.
    case noteInfographicOnline = "note.infographic-online"
    case settingsOnline = "settings.online"
    /// A debrief read in another language, and the Email sheet with a language chosen. Invented translations.
    case noteTranslated = "note.translated"
    /// A note being listened to (nothing is said in a sample launch), and Settings' voice and speed.
    case noteListen = "note.listen"
    case settingsVoice = "settings.voice"
    case noteSendIn = "note.send-in"
    /// A voice note from another app, and Notes showing only those.
    case noteReceived = "note.received"
    case libraryReceived = "library.received"
    /// Notes narrowed to one invented project, and a project's page.
    case libraryProjects = "library.projects"
    /// The box at the bottom of Notes with words in it, and answers: lines, still to do, nothing found.
    case libraryTyping = "library.typing"
    case askAnswer = "ask.answer"
    case askTodo = "ask.todo"
    case askNothing = "ask.nothing"
    case projectPage = "project.page"
    /// Your week on one page, the page before a week is sent, and a week with one note.
    case week
    case weekBefore = "week.before"
    case weekQuiet = "week.quiet"
    /// The share sheet's view, shown in the app for its picture.
    case shareSheet = "share.sheet"
    /// The page that sends a picture, opened with nobody chosen on Record.
    case pictureSend = "picture.send"
    case noteInfographicNumbers = "note.infographic-numbers"
    case noteInfographicPlan = "note.infographic-plan"
    case noteInfographicMeeting = "note.infographic-meeting"
    case noteInfographicIdeas = "note.infographic-ideas"
    case vaults
    case vaultDetail = "vault.detail"
    case settings
    case recipients
    case words
    case credit
    case identity
    case lab
    case labPrompt = "lab.prompt"
    case diagnostics
    case traffic
    case about
    case guide
    case guideFeature = "guide.feature"
    case guideCard = "guide.card"
    case play
    case playGame = "play.game"
    /// The Help page, one how-to, and "Tell us what went wrong" with invented text.
    case help
    case helpHowTo = "help.howto"
    case helpReport = "help.report"

    var tab: RootTab {
        switch self {
        // A note that is still being made is where stopping a recording leaves it: on Record.
        case .record, .welcome, .recordRecording, .recordWorking, .recordSending, .noteWorking, .noteQueued, .shareSheet, .pictureSend: return .record
        case .library, .libraryTalking, .libraryReceived, .libraryProjects, .libraryTyping, .askAnswer, .askTodo, .askNothing, .projectPage, .week, .weekBefore, .weekQuiet, .noteFinished, .noteTranscript, .noteInterrupted, .noteEmail, .noteEmailCard, .noteEmailWritten, .noteAlone, .noteNoSummary, .noteOnlineDetails, .noteInfographicOnline, .noteReceived, .noteTranslated, .noteSendIn, .noteListen: return .library
        case .noteInfographicNumbers, .noteInfographicPlan, .noteInfographicMeeting, .noteInfographicIdeas: return .library
        case .vaults, .vaultDetail: return .vaults
        case .guide, .guideFeature, .guideCard: return .guide
        case .play, .playGame: return .play
        case .help, .helpHowTo, .helpReport: return .help
        case .settings, .settingsVoice, .settingsOnline, .recipients, .words, .credit, .identity, .lab, .labPrompt, .diagnostics, .traffic, .about: return .settings
        }
    }

    /// True for a screen that is reached by a tap from its tab's first screen. It is shown pushed
    /// on a stand-in for that first screen, so the tab bar and the back button are the real ones.
    var isPushed: Bool {
        switch self {
        case .record, .welcome, .recordRecording, .recordWorking, .recordSending, .library, .libraryTalking, .libraryReceived, .libraryProjects, .libraryTyping, .askAnswer, .askTodo, .askNothing, .vaults, .settings: return false
        // The Guide and Play are their own tabs, shown as they are: the Guide opens its own item.
        case .guide, .guideFeature, .guideCard, .play, .playGame: return false
        default: return true
        }
    }

    /// What the box in Notes holds as this picture is taken.
    var boxText: String {
        switch self {
        case .libraryTyping: "van"
        case .askAnswer: AppWords.language == .pt ? "O que disse a Maria?" : "What did Maria say about the van?"
        case .askTodo: AppWords.language == .pt ? "O que falta fazer?" : "What is still to do?"
        case .askNothing: "What did anyone say about ferry tickets?"
        default: ""
        }
    }

    /// The box's question is asked as the app opens.
    var opensAnswer: Bool { self == .askAnswer || self == .askTodo || self == .askNothing }

    /// The accessibility identifier the shell carries when this screen was opened by a launch
    /// argument, so a UI test can tell that the argument was read.
    var marker: String { "vd.screen.\(rawValue)" }

    /// A note with words, no summary and nobody it is for.
    var isWithoutSummary: Bool { self == .noteNoSummary || self == .noteOnlineDetails || self == .noteInfographicOnline }
}
