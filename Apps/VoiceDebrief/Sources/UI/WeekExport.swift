import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The shared picture and PDF of a week: the same drawing, light, one page as tall as it needs to be, without
/// chips or links, and without saying how many notes were meant for somebody.
@MainActor
enum WeekExport {
    static let width: CGFloat = 540

    private static func renderer(_ page: WeekPage, now: Date) -> ImageRenderer<some View> {
        ImageRenderer(content: WeekPosterView(page: page, export: true, now: now)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large))
    }

    static func png(_ page: WeekPage, now: Date) -> Data? {
        let made = renderer(page, now: now)
        made.scale = 2
        return made.uiImage?.pngData()
    }

    static func pdf(_ page: WeekPage, now: Date) -> Data? {
        let data = NSMutableData()
        var written = false
        renderer(page, now: now).render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
            written = true
        }
        return written ? data as Data : nil
    }
}

struct WeekPNG: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName("Your week.png")
    }
}

struct WeekPDF: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .suggestedFileName("Your week.pdf")
    }
}
