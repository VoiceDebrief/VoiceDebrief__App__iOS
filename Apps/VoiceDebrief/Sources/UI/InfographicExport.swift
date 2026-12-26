import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The shared picture and PDF: the same drawing at a fixed size, light, without chips. Nothing about the
/// person is written into either; the PDF carries the system's own producer and date.
@MainActor
enum InfographicExport {
    static let size = CGSize(width: 540, height: 690)

    private static func drawing(_ info: Infographic, _ layout: InfoKind, _ seconds: Double?, _ labels: InfographicLabels) -> some View {
        InfographicView(info: info, layout: layout, seconds: seconds, export: true, labels: labels)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
    }

    /// A drawing taller than the page is laid out wider and then scaled down, so that nothing is cut off.
    private static func page(_ info: Infographic, _ layout: InfoKind, _ seconds: Double?,
                             _ labels: InfographicLabels = .english) -> some View {
        let probe = ImageRenderer(content: drawing(info, layout, seconds, labels)
            .frame(width: size.width)
            .fixedSize(horizontal: false, vertical: true))
        let natural = probe.uiImage?.size.height ?? size.height
        let width = size.width * max(1, natural / size.height)
        return drawing(info, layout, seconds, labels)
            .frame(width: width, height: width * size.height / size.width, alignment: .topLeading)
            .scaleEffect(size.width / width, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
    }

    static func png(_ info: Infographic, layout: InfoKind, seconds: Double?) -> Data? {
        let renderer = ImageRenderer(content: page(info, layout, seconds))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }

    /// Drawn into a PDF context, so that the words and shapes stay sharp at any size.
    static func pdf(_ info: Infographic, layout: InfoKind, seconds: Double?,
                    labels: InfographicLabels = .english) -> Data? {
        let renderer = ImageRenderer(content: page(info, layout, seconds, labels))
        let data = NSMutableData()
        var written = false
        renderer.render { size, draw in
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

struct InfographicPNG: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName("Infographic.png")
    }
}

struct InfographicPDF: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .suggestedFileName("Infographic.pdf")
    }
}
