import SwiftUI

/// The shared picture and PDF of a week: the same drawing, light, one page as tall as it needs to be, without
/// chips or links, and without saying how many notes were meant for somebody.
@MainActor
enum WeekExport {
    static let width: CGFloat = 540
    /// The tallest picture, in pixels.
    static let mostPixels: CGFloat = 8192
    /// A PDF page stays under the 14,400 points that readers take.
    static let pageHeight: CGFloat = 14_000

    /// `cut` hears where each item ends, from the top, as the page is laid out.
    private static func renderer(_ page: WeekPage, now: Date, cut: ((CGFloat) -> Void)? = nil) -> ImageRenderer<some View> {
        ImageRenderer(content: WeekPosterView(page: page, export: true, now: now, cut: cut)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large))
    }

    /// The scale for a picture this tall, or nil when it would be too small to read.
    static func scale(height: CGFloat) -> CGFloat? {
        let scale = min(2, mostPixels / max(height, 1))
        return scale < 0.75 ? nil : scale
    }

    /// The top and bottom of each PDF page: broken after the last item that fits, so that none is cut.
    static func pages(height: CGFloat, cuts: [CGFloat], limit: CGFloat = pageHeight) -> [ClosedRange<CGFloat>] {
        var out: [ClosedRange<CGFloat>] = []
        var top: CGFloat = 0
        while height - top > limit {
            let bottom = cuts.filter { $0 > top && $0 <= top + limit }.max() ?? top + limit
            out.append(top...bottom)
            top = bottom
        }
        out.append(top...max(height, top))
        return out
    }

    static func png(_ page: WeekPage, now: Date) -> Data? {
        let made = renderer(page, now: now)
        var height: CGFloat = 0
        made.render { size, _ in height = size.height }
        guard height > 0, let scale = scale(height: height) else { return nil }
        made.scale = scale
        return made.uiImage?.pngData()
    }

    static func pdf(_ page: WeekPage, now: Date) -> Data? {
        let data = NSMutableData()
        var written = false
        var cuts: [CGFloat] = []
        renderer(page, now: now, cut: { cuts.append($0) }).render { size, draw in
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return }
            for part in pages(height: size.height, cuts: cuts) {
                var box = CGRect(x: 0, y: 0, width: size.width, height: part.upperBound - part.lowerBound)
                let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
                context.beginPDFPage(info as CFDictionary)
                // PDF counts from the bottom: the drawing is moved so that this part is on the page.
                context.translateBy(x: 0, y: part.upperBound - size.height)
                draw(context)
                context.endPDFPage()
            }
            context.closePDF()
            written = true
        }
        return written ? data as Data : nil
    }
}
