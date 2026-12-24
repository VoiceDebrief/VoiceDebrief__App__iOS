import SwiftUI

/// The top of the recording screen, read at arm's length: who the note is for, "Recording" or "Paused" in words
/// and colour, the time recorded in large figures, the level of the microphone and the count of words heard.
struct RecordingHeader: View {
    let session: DebriefSession
    /// The language being listened for, as a name.
    let language: String
    let device: String
    /// True when the online debrief will be sent the transcript.
    let sendsTranscript: Bool
    let wide: Bool
    let compactHeight: Bool
    let barHeight: CGFloat
    let sensitivity: Double
    /// Opens the tune panel; nil when it is not offered.
    var tune: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 100 at the standard text size.
    @ScaledMetric(relativeTo: .largeTitle) private var textScale: CGFloat = 100

    private var timerSize: CGFloat {
        let base: CGFloat = compactHeight ? 44 : (wide ? 120 : 76)
        return min(base * textScale / 100, base * 1.3)
    }

    private var barsHeight: CGFloat {
        compactHeight ? barHeight : barHeight * (wide ? 2.4 : 1.5)
    }

    var body: some View {
        if case .recording(let since) = session.phase {
            VStack(spacing: compactHeight ? 4 : 8) {
                destination
                status
                timer(since: since)
                LevelBars(levels: session.levels.map { pow($0, 1 / max(sensitivity, 0.2)) }, height: barsHeight,
                          barWidth: wide ? 9 : 4)
                    // With Reduce Motion the bars still show the level, without gliding between readings.
                    .transaction { if reduceMotion { $0.disablesAnimations = true } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Microphone level")
                counter
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Who this recording is for, said once: just me, or a recipient (with the copy kept here).
    private var destination: some View {
        VStack(spacing: 2) {
            Text("For: \(session.recordingRecipient?.name ?? "Just me")" + (session.canTranscribe() ? " · \(language)" : ""))
                .font(.subheadline.weight(.semibold))
            if let to = session.recordingRecipient {
                Text("Sent to \(to.name) when you finish. A copy stays on this \(device).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(OnlineDebriefConsent.sentLine(device: device, sendsTranscript: sendsTranscript))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var status: some View {
        let words = RecordingText.status(paused: session.paused, silent: session.microphoneSilent)
        if session.paused {
            VStack(spacing: 2) {
                Label(words, systemImage: "pause.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.orange)
                Text("Nothing is being recorded until you press Carry on.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        } else {
            Label(words, systemImage: session.microphoneSilent ? "mic.slash.fill" : "circle.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    /// Ticks on the recording's own seconds. Paused, it shows the time recorded and stands still.
    private func timer(since: Date) -> some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = session.paused ? session.recordedSeconds : context.date.timeIntervalSince(since) + 0.05
            let spoken = RecordingText.spokenSeconds(seconds, paused: session.paused)
            Text(RecordingText.timer(seconds))
                .font(.system(size: timerSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(session.paused ? Color.secondary : Color.primary)
                .accessibilityLabel("Time recorded")
                .accessibilityValue(RecordView.spoken(spoken))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var counter: some View {
        HStack(spacing: 10) {
            if session.canTranscribe() {
                Text("\(session.wordsHeard) words")
                    .monospacedDigit()
            }
            if let tune {
                Button(action: tune) { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Tune this screen")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// The state and the time on one line, pinned where the whole header has to scroll with the page. VoiceOver is
/// not given it: the header in the page says both.
struct RecordingLine: View {
    let session: DebriefSession

    var body: some View {
        if case .recording(let since) = session.phase {
            TimelineView(.periodic(from: since, by: 1)) { context in
                let seconds = session.paused ? session.recordedSeconds : context.date.timeIntervalSince(since) + 0.05
                let words = RecordingText.status(paused: session.paused, silent: session.microphoneSilent)
                Label("\(words) · \(RecordingText.timer(seconds))",
                      systemImage: session.paused ? "pause.fill" : "circle.fill")
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(session.paused ? Color.orange : Color.red)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityHidden(true)
        }
    }
}

/// Nothing at all is reaching the microphone. A filled red bar that stays on screen while the page scrolls.
struct SilentMicrophoneBanner: View {
    static let reason = "Another app (a call, FaceTime, Siri, the car) may be using it, or the microphone is covered."
    /// False where there is no room for the reason: it is then said in the page.
    let showsReason: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("No sound is reaching the microphone", systemImage: "mic.slash.fill")
                .font(.headline)
            if showsReason {
                Text(Self.reason).font(.subheadline)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: 620, alignment: .leading)
        .background(DS.Palette.red, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .combine)
    }
}
