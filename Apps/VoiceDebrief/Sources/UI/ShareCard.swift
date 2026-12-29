import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

/// The debrief drawn as a picture, to share into Messages, WhatsApp, Telegram or any other app.
/// It holds the debrief's words only: never the audio, and not the transcript.
struct DebriefCard: View {
    let blocks: [DebriefBlock]

    /// The longest card we draw; the full text goes alongside the picture.
    private static let maxBlocks = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Voice debrief")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
            Rectangle().fill(DS.Palette.mint).frame(width: 48, height: 3)
            ForEach(Array(blocks.prefix(Self.maxBlocks).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    Text(text).font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.Palette.mint).padding(.top, 6)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(DS.Palette.mint)
                        Text(text).foregroundStyle(.white)
                    }.font(.system(size: 16))
                case .paragraph(let text):
                    Text(text).font(.system(size: 16)).foregroundStyle(.white)
                }
            }
            if blocks.count > Self.maxBlocks {
                Text("…").font(.system(size: 16)).foregroundStyle(.white.opacity(0.7))
            }
            Text("Made with VoiceDebrief")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
                .padding(.top, 10)
        }
        .frame(width: 360, alignment: .leading)
        .padding(24)
        .background(DS.Palette.navy)
        .environment(\.colorScheme, .dark)
    }
}

/// A rendered card, shared as a PNG file.
struct DebriefCardImage: Transferable {
    let png: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
    }
}

/// Shares the debrief as a card picture with the debrief's text beside it, or as text alone until
/// the picture is drawn or if it cannot be.
struct DebriefShareButton: View {
    let debrief: String
    var title = String(localized: "Share the debrief as a card")
    @State private var image: DebriefCardImage?

    private var text: String { debrief.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if let image {
                ShareLink(item: image, message: Text(text), preview: SharePreview("Voice debrief")) { label }
            } else {
                ShareLink(item: text) { label }
            }
        }
        .task(id: debrief) { image = Self.render(debrief) }
    }

    private var label: some View {
        Label(title, systemImage: "photo.on.rectangle.angled")
    }

    @MainActor static func render(_ debrief: String) -> DebriefCardImage? {
        let renderer = ImageRenderer(content: DebriefCard(blocks: DebriefMarkdown.blocks(debrief)))
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { return nil }
        return DebriefCardImage(png: data)
    }
}
