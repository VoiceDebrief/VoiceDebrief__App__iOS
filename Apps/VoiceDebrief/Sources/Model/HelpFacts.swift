import AVFAudio
import Foundation

/// What Help can say about this device, under an answer it concerns. Only what the app already knows: each
/// value is read from the thing itself, and nothing is inferred from another.
enum HelpFact: Sendable {
    case debriefs, microphone, network, storage, language

    static func of(_ answerId: String) -> HelpFact? {
        switch answerId {
        case "nodebrief", "ipad": .debriefs
        case "micoff", "silent": .microphone
        case "nothingonline": .network
        case "storage": .storage
        case "language", "wronglanguage", "notranscript": .language
        default: nil
        }
    }
}

struct HelpDevice: Equatable, Sendable {
    enum Microphone: Sendable { case allowed, refused, notAsked }

    /// "iPhone", "iPad" or "device".
    var word: String
    var reach: DebriefReach
    var microphone: Microphone
    var online: Bool
    var free: Int64?
    /// The language chosen on Record; empty when none is.
    var language: String

    @MainActor
    static func now(word: String) -> HelpDevice {
        let microphone: Microphone
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = .allowed
        case .denied: microphone = .refused
        case .undetermined: microphone = .notAsked
        @unknown default: microphone = .notAsked
        }
        let localeId = UserDefaults.standard.string(forKey: "vd.localeId") ?? ""
        return HelpDevice(word: word, reach: DebriefReach.current, microphone: microphone, online: NetworkWatch.shared.online,
                          free: StorageRoom.free(), language: localeId.isEmpty ? "" : LocaleNames.name(localeId))
    }

    /// The line for a fact; nil when there is nothing known to say.
    func line(_ fact: HelpFact, _ language: HelpLanguage) -> String? {
        switch language {
        case .en: english(fact)
        case .pt: portuguese(fact).map { HelpNames.onScreen($0) }
        }
    }

    private func english(_ fact: HelpFact) -> String? {
        switch fact {
        case .debriefs:
            switch reach {
            case .ready: return "This \(word) has Apple's model, so it writes debriefs on the device."
            case .online: return "This \(word) writes debriefs online: your yes is on. Only the transcript text is sent."
            case .localModel: return "This \(word) writes debriefs with the local model you downloaded."
            case .notOnThisDevice: return "This \(word) has no Apple Intelligence, and online debriefs are off."
            case .switchedOff: return "Apple Intelligence is switched off on this \(word), and online debriefs are off."
            case .downloading: return "Apple's model is still downloading on this \(word), and online debriefs are off."
            case .unavailable: return "Apple's model is not available on this \(word) now, and online debriefs are off."
            }
        case .microphone:
            switch microphone {
            case .allowed: return "The microphone is allowed for VoiceDebrief on this \(word)."
            case .refused: return "The microphone is not allowed for VoiceDebrief on this \(word)."
            case .notAsked: return "This \(word) has not yet asked you about the microphone."
            }
        case .network:
            return online ? "This \(word) has a network connection now." : "This \(word) has no network connection now."
        case .storage:
            guard let free else { return nil }
            let size = ByteSize.text(free)
            switch StorageRoom.verdict(free: free) {
            case .enough: return "This \(word) has \(size) free."
            case .little: return "This \(word) has \(size) free, which is little."
            case .none: return "This \(word) has \(size) free: too little to record."
            }
        case .language:
            return language.isEmpty ? nil : "The language chosen on Record is \(language)."
        }
    }

    private func portuguese(_ fact: HelpFact) -> String? {
        switch fact {
        case .debriefs:
            switch reach {
            case .ready: return "Este \(word) tem o modelo da Apple e escreve os debriefs no próprio aparelho."
            case .online: return "Este \(word) escreve os debriefs online: o seu sim está ligado. Só vai o texto da transcrição."
            case .localModel: return "Este \(word) escreve os debriefs com o modelo local que descarregou."
            case .notOnThisDevice: return "Este \(word) não tem Apple Intelligence e o debrief online está desligado."
            case .switchedOff: return "A Apple Intelligence está desligada neste \(word) e o debrief online também."
            case .downloading: return "O modelo da Apple ainda está a descarregar neste \(word) e o debrief online está desligado."
            case .unavailable: return "O modelo da Apple não está disponível neste \(word) agora e o debrief online está desligado."
            }
        case .microphone:
            switch microphone {
            case .allowed: return "O microfone está autorizado para o VoiceDebrief neste \(word)."
            case .refused: return "O microfone não está autorizado para o VoiceDebrief neste \(word)."
            case .notAsked: return "Este \(word) ainda não lhe perguntou sobre o microfone."
            }
        case .network:
            return online ? "Este \(word) tem ligação à rede agora." : "Este \(word) não tem ligação à rede agora."
        case .storage:
            guard let free else { return nil }
            let size = ByteSize.text(free)
            switch StorageRoom.verdict(free: free) {
            case .enough: return "Este \(word) tem \(size) livres."
            case .little: return "Este \(word) tem \(size) livres, o que é pouco."
            case .none: return "Este \(word) tem \(size) livres: não chega para gravar."
            }
        case .language:
            return language.isEmpty ? nil : "O idioma escolhido em Record é \(language)."
        }
    }
}
