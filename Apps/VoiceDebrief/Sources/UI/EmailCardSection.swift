import SwiftUI
import UIKit

/// "Ready for you" at the top of a note: a card for each email the person said they want to send. Showing a card
/// asks no model and sends nothing. The button writes the email, and the email opens to be read, changed and
/// handed to Mail, where the person presses Send.
struct EmailCardSection: View {
    let noteId: String
    let session: DebriefSession
    /// The sample launch's stand-in for what the device can do.
    var sampleReach: DebriefReach? = nil
    @State private var open: EmailAsk?
    // Read so that agreeing to the online debrief redraws.
    @AppStorage(OnlineDebriefConsent.enabledKey) private var onlineOn = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var onlineVersion = 0

    private var writer: EmailWriter { .shared }

    var body: some View {
        if let note = session.store.note(noteId) {
            let asks = EmailAskFinder.find(in: note, lines: ShownWordsCache.of(note).shown.lines)
            if !asks.isEmpty {
                let cards = note.emails ?? EmailCards()
                let waiting = asks.contains { cards[$0.id].skipped != true && cards[$0.id].outcome == nil }
                Section {
                    ForEach(asks) { ask in row(ask, card: cards[ask.id], note: note) }
                } header: {
                    // One view of the section, so that there is one sheet and not one for each card.
                    Text(waiting ? "Ready for you" : "From this note")
                        .sheet(item: $open) { ask in
                            EmailDraftSheet(noteId: noteId, ask: ask, session: session, sampleReach: sampleReach)
                        }
                } footer: {
                    if waiting { Text("No email goes until you press Send in your mail app.") }
                }
            }
        }
    }

    @ViewBuilder private func row(_ ask: EmailAsk, card: EmailCard, note: Note) -> some View {
        if card.skipped == true {
            HStack {
                Text("Not needed: \(EmailCardWords.title(ask))").foregroundStyle(DS.Palette.soft)
                Spacer()
                Button("Bring it back") { session.store.setEmailCard(noteId, ask) { $0.skipped = nil } }
                    .buttonStyle(.borderless)
            }
            .font(.footnote)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "envelope")
                        .foregroundStyle(DS.Palette.strongGreen)
                        .frame(width: 36, height: 36)
                        .background(DS.Palette.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(EmailCardWords.title(ask)).font(.headline)
                        if let done = card.doneLine {
                            Label(done, systemImage: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(DS.Palette.strongGreen)
                        } else if card.isWritten {
                            Text("Written. Read it before it goes.").font(.subheadline).foregroundStyle(DS.Palette.soft)
                        }
                    }
                }
                if !ask.quote.isEmpty {
                    Text("“\(ask.quote)”")
                        .font(.footnote)
                        .foregroundStyle(DS.Palette.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                controls(ask, card: card, note: note)
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder private func controls(_ ask: EmailAsk, card: EmailCard, note: Note) -> some View {
        let offer = offerNow(note)
        // The note's debrief is being written: one thing at a time.
        let busy = session.workingText(for: noteId) != nil
        if writer.working.contains(EmailWriter.key(noteId, ask.id)) {
            HStack(spacing: 12) {
                ProgressView()
                Text("Writing the email")
            }
        } else if card.outcome != nil {
            Button("Open it again") { open = ask }.buttonStyle(.borderless)
        } else if card.isWritten {
            buttons(ask, label: Text("Read the email")) { open = ask }
        } else {
            switch offer {
            case .write(let online):
                buttons(ask, label: Text("Write the email"), off: busy) { write(ask, offer) }
                EmailCardWords.sends(online: online)
            case .askOnline:
                buttons(ask, label: Text("Write the email"), off: busy) { write(ask, offer) }
                OnlineLine(about: .email)
                OnlineUsesLine()
            case .cannot(let why):
                buttons(ask, label: Text("Write it myself")) { open = ask }
                Text(why).font(.footnote).foregroundStyle(DS.Palette.soft)
            }
            if let problem = writer.problems[EmailWriter.key(noteId, ask.id)] {
                Label(problem, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
                Button("Write it myself") { open = ask }.buttonStyle(.borderless).font(.footnote)
            }
        }
    }

    private func buttons(_ ask: EmailAsk, label: Text, off: Bool = false, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: action) {
                label
                    .font(.headline)
                    .foregroundStyle(DS.Palette.onStrongGreen)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(DS.Palette.strongGreen)
            .disabled(off)
            Button("Not this") { session.store.setEmailCard(noteId, ask) { $0.skipped = true } }
                .buttonStyle(.borderless)
                .foregroundStyle(DS.Palette.soft)
                .frame(minHeight: 44)
        }
    }

    private func offerNow(_ note: Note) -> EmailOffer {
        _ = onlineOn
        _ = onlineVersion
        return EmailOffer.of(note, reach: sampleReach ?? DebriefReach.current, consentSince: OnlineDebriefConsent.since())
    }

    /// Only what the screen said beside the button goes. Where online is not switched on yet, the press is the
    /// yes, to what `OnlineLine` says under it. The email opens at once and fills in.
    private func write(_ ask: EmailAsk, _ offer: EmailOffer) {
        guard let allowOnline = offer.pressed() else { return }
        Task { await writer.write(noteId, ask, session: session, allowOnline: allowOnline) }
        open = ask
    }
}

extension EmailOffer {
    /// What a press allows; nil when nothing can be written. The press is the yes where the person was asked.
    @MainActor func pressed() -> Bool? {
        switch self {
        case .write(let online): return online
        case .askOnline:
            OnlineDebriefConsent.accept()
            return true
        case .cannot: return nil
        }
    }
}

enum EmailCardWords {
    static func title(_ ask: EmailAsk) -> String {
        guard let name = ask.name else { return String(localized: "Write an email") }
        return String(localized: "Email \(name)")
    }

    /// Under a button that writes, where online needs no question.
    @MainActor @ViewBuilder static func sends(online: Bool) -> some View {
        if online {
            Text("Online: the words, not the recording, go to \(OnlineDebriefFacts.modelMaker)'s Claude to write it. It counts as one use.")
                .font(.footnote)
                .foregroundStyle(DS.Palette.soft)
            OnlineUsesLine()
        } else {
            Text("Written on this \(device). Nothing is sent.")
                .font(.footnote)
                .foregroundStyle(DS.Palette.soft)
        }
    }

    /// Under the ways to change an email: what goes then is the email as it stands, with what the person typed.
    @MainActor @ViewBuilder static func sendsChange(online: Bool) -> some View {
        if online {
            Text("Online: this email's text, with anything you typed in it, goes to \(OnlineDebriefFacts.modelMaker)'s Claude. Each change counts as one use.")
                .font(.footnote)
                .foregroundStyle(DS.Palette.soft)
            OnlineUsesLine()
        } else {
            Text("Changed on this \(device). Nothing is sent.")
                .font(.footnote)
                .foregroundStyle(DS.Palette.soft)
        }
    }

    @MainActor private static var device: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }
}
