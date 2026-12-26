import AVFoundation
import CoreMedia
import Foundation
import UniformTypeIdentifiers

/// What the share sheet does: finding the audio among what was shared, showing each file's name and length,
/// and, on "Debrief in VoiceDebrief", moving them into the share inbox for the app.
@MainActor
final class ShareModel {
    /// The types looked for, in order. WhatsApp's voice notes are Ogg Opus; the rest is any audio.
    static let audioTypes = ["org.xiph.opus", "org.xiph.ogg-audio", "org.xiph.oga", "org.xiph.ogg", UTType.audio.identifier,
                             UTType.movie.identifier, UTType.audiovisualContent.identifier]

    let form = ShareForm()
    /// The extension's own temporary copy of each file that can be taken, and the type it came as.
    private var files: [Int: (url: URL, type: String)] = [:]
    private let context: NSExtensionContext?

    init(context: NSExtensionContext?) {
        self.context = context
    }

    /// One file at a time, each copied file to file, so that memory stays small however many there are.
    func load() async {
        form.apply(ShareShelf.shared()?.read())
        let found = Self.audioProviders(in: context)
        guard !found.isEmpty else {
            form.state = .failed("No audio was shared. VoiceDebrief takes voice notes and audio files.")
            return
        }
        for (index, entry) in found.enumerated() {
            let (provider, type) = entry
            var item = ShareForm.Item(id: index, name: provider.suggestedName ?? "File \(index + 1)")
            do {
                let copy = try await Self.copyToTemporary(provider, type: type)
                item.name = provider.suggestedName.map { Self.withExtension($0, from: copy) } ?? copy.lastPathComponent
                item.bytes = (try? FileManager.default.attributesOfItem(atPath: copy.path)[.size] as? Int) ?? 0
                // What it is, from its bytes: some formats are known not to work yet, so say so before keeping it.
                switch AudioSniffer.sniff(fileAt: copy) {
                case .oggVorbis, .oggOther:
                    item.problem = "This Ogg file is not Opus, and VoiceDebrief cannot read it yet."
                case .ebml:
                    item.problem = "WebM and Matroska files are not supported yet."
                default:
                    item.seconds = await Self.seconds(of: copy)
                    files[index] = (copy, type)
                }
            } catch {
                item.problem = "It could not be read: \(error.localizedDescription)"
            }
            form.items.append(item)
        }
        if form.usable.isEmpty {
            form.state = .failed(form.items.map { "\($0.name): \($0.problem ?? "")" }.joined(separator: "\n\n"))
        } else {
            form.state = .ready
        }
    }

    /// Moves the files into the share inbox and tells the app. One that fails does not stop the others.
    func keep() {
        guard form.state == .ready else { return }
        guard let inbox = ShareInbox.shared() else {
            form.state = .failed("This build of VoiceDebrief cannot receive shared files yet: its App Group is not set up. Nothing was kept.")
            return
        }
        let now = Date()
        var kept = 0
        var notKept: [String] = []
        for item in form.items {
            guard let file = files[item.id] else {
                notKept.append(item.name)
                continue
            }
            do {
                // Moved, not copied again: a long video is not written twice within the extension's limits.
                try inbox.keep(fileAt: file.url, originalName: item.name, typeIdentifier: file.type, seconds: item.seconds,
                               move: true, now: now, details: form.details(order: item.id))
                kept += 1
            } catch {
                notKept.append(item.name)
            }
        }
        guard kept > 0 else {
            form.state = .failed("Nothing could be kept. Share it again from the other app.")
            return
        }
        ShareInbox.announce()
        form.state = .kept(kept, notKept: notKept)
    }

    func cancel() {
        for file in files.values { try? FileManager.default.removeItem(at: file.url) }
        context?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }

    func done() {
        context?.completeRequest(returningItems: nil)
    }

    // MARK: Finding and copying

    /// Every attachment that is audio or film, in the order shared, and the type to load it as. A file URL is
    /// the last resort, for apps that share a voice note only as a file.
    static func audioProviders(in context: NSExtensionContext?) -> [(NSItemProvider, String)] {
        let items = (context?.inputItems as? [NSExtensionItem]) ?? []
        return items.flatMap { $0.attachments ?? [] }.compactMap { provider -> (NSItemProvider, String)? in
            for type in audioTypes where provider.hasItemConformingToTypeIdentifier(type) {
                // Load it as the most specific type it offers that conforms.
                let offered = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: UTType(type) ?? .audio) == true }
                return (provider, offered ?? type)
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                return (provider, UTType.fileURL.identifier)
            }
            return nil
        }
    }

    /// Copies the shared file into the extension's temporary folder: the URL handed over is valid only for a moment.
    nonisolated static func copyToTemporary(_ provider: NSItemProvider, type: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "share-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func copy(_ source: URL) throws -> URL {
            let target = folder.appending(path: ShareInbox.safeName(source.lastPathComponent))
            try FileManager.default.copyItem(at: source, to: target)
            return target
        }
        if type == UTType.fileURL.identifier {
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadObject(ofClass: URL.self) { url, error in
                    guard let url else {
                        continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                        return
                    }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    continuation.resume(with: Result { try copy(url) })
                }
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                continuation.resume(with: Result { try copy(url) })
            }
        }
    }

    /// The suggested name with the copy's extension if it has none of its own ("Voice note" + ".opus").
    static func withExtension(_ name: String, from file: URL) -> String {
        guard (name as NSString).pathExtension.isEmpty, !file.pathExtension.isEmpty else { return name }
        return name + "." + file.pathExtension
    }

    /// The length in seconds: from the Ogg pages for an Opus voice note, otherwise from AVFoundation (audio or video).
    static func seconds(of file: URL) async -> Double? {
        // From the first and last pages only: the extension never loads a file whole.
        if OggOpus.looksLikeOgg(fileAt: file) { return OggDuration.seconds(of: file) }
        guard let duration = try? await AVURLAsset(url: file).load(.duration) else { return nil }
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }
}
