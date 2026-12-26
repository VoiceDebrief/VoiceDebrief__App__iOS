import Foundation

/// The length of an Ogg Opus file from its first and last pages alone, so that the share extension, which
/// has little memory, never loads a long file whole.
enum OggDuration {
    static let headLength = 4_096
    /// Longer than the largest Ogg page (65,307 bytes), so the last page starts inside it.
    static let tailLength = 70_000

    static func seconds(of url: URL) -> Double? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let first = try? handle.read(upToCount: headLength), let end = try? handle.seekToEnd() else { return nil }
        let start = end > UInt64(tailLength) ? end - UInt64(tailLength) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let last = try? handle.readToEnd() else { return nil }
        return seconds(head: [UInt8](first), tail: [UInt8](last))
    }

    static func seconds(head: [UInt8], tail: [UInt8]) -> Double? {
        let opus = Array("OpusHead".utf8)
        guard head.count >= 27, Array(head[0 ..< 4]) == OggOpus.capture,
              let at = (0 ... max(0, head.count - 12)).first(where: { $0 + 12 <= head.count && Array(head[$0 ..< $0 + 8]) == opus })
        else { return nil }
        let preSkip = Int(head[at + 10]) | Int(head[at + 11]) << 8
        let serial = Array(head[14 ..< 18])
        guard tail.count >= 27 else { return nil }
        for offset in stride(from: tail.count - 27, through: 0, by: -1) {
            guard tail[offset] == OggOpus.capture[0], Array(tail[offset ..< offset + 4]) == OggOpus.capture,
                  tail[offset + 4] == 0, Array(tail[offset + 14 ..< offset + 18]) == serial else { continue }
            var granule: UInt64 = 0
            for i in 0 ..< 8 { granule |= UInt64(tail[offset + 6 + i]) << (8 * UInt64(i)) }
            // -1: no packet ends on this page.
            let position = Int64(bitPattern: granule)
            guard position >= 0 else { continue }
            let samples = position - Int64(preSkip)
            return samples > 0 ? Double(samples) / Double(OggOpusStream.sampleRate) : nil
        }
        return nil
    }
}
