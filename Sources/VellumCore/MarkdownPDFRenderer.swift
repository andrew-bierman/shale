import CoreGraphics
import CoreText
import Foundation

public enum MarkdownPDFRenderer {
    public enum ConversionError: LocalizedError {
        case invalidContext
        case paginationStalled

        public var errorDescription: String? {
            switch self {
            case .invalidContext: "Vellum could not create the PDF."
            case .paginationStalled: "Vellum could not fit the remaining text on a PDF page."
            }
        }
    }

    public static func render(_ document: MarkdownExportDocument) throws -> Data {
        try render(document, pageSize: CGSize(width: 612, height: 792))
    }

    static func render(_ document: MarkdownExportDocument, pageSize: CGSize) throws -> Data {
        let text = MarkdownRichTextRenderer.attributedText(document)
        let data = NSMutableData()
        var page = CGRect(origin: .zero, size: pageSize)
        let metadata = [kCGPDFContextTitle as String: document.title] as CFDictionary
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &page, metadata)
        else { throw ConversionError.invalidContext }

        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let pagePath = CGPath(rect: page.insetBy(dx: 48, dy: 48), transform: nil)
        var offset = 0
        repeat {
            context.beginPDFPage(nil)
            if offset < text.length {
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), pagePath, nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                guard visible.location == offset, visible.length > 0, visible.length <= text.length - offset else {
                    context.endPDFPage()
                    context.closePDF()
                    throw ConversionError.paginationStalled
                }
                CTFrameDraw(frame, context)
                offset += visible.length
            }
            context.endPDFPage()
        } while offset < text.length
        context.closePDF()
        return data as Data
    }
}
