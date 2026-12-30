import CoreGraphics
import CoreText
import Foundation

/// Lays the export document out as PDF pages, block by block, with selectable Core Text.
public enum MarkdownPDFRenderer {
    /// Configurable PDF layout and metadata options.
    public struct Options: Equatable, Sendable {
        public var pageSize: CGSize?
        public var margins: CGFloat
        public var includeTableOfContents: Bool
        public var showPageNumbers: Bool
        public var author: String?

        public init(
            pageSize: CGSize? = nil,
            margins: CGFloat = 48,
            includeTableOfContents: Bool = false,
            showPageNumbers: Bool = false,
            author: String? = nil
        ) {
            self.pageSize = pageSize
            self.margins = max(12, margins)
            self.includeTableOfContents = includeTableOfContents
            self.showPageNumbers = showPageNumbers
            self.author = author
        }
    }

    public enum ConversionError: LocalizedError {
        case invalidContext
        case paginationStalled

        public var errorDescription: String? {
            switch self {
            case .invalidContext: "Shale could not create the PDF."
            case .paginationStalled: "Shale could not fit the remaining text on a PDF page."
            }
        }
    }

    /// US Letter where the region measures in US units, A4 everywhere else.
    public static func pageSize(for locale: Locale = .current) -> CGSize {
        locale.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// - Parameter figures: single-page PDFs keyed by the diagram source they draw. A diagram
    ///   without one appears as its source.
    public static func render(
        _ document: MarkdownExportDocument,
        pageSize: CGSize? = nil,
        figures: [String: Data] = [:]
    ) throws -> Data {
        try render(document, options: Options(pageSize: pageSize), figures: figures)
    }

    /// Renders `document` to PDF using explicit layout, TOC, footer, and metadata options.
    public static func render(
        _ document: MarkdownExportDocument,
        options: Options,
        figures: [String: Data] = [:]
    ) throws -> Data {
        let data = NSMutableData()
        var page = CGRect(origin: .zero, size: options.pageSize ?? Self.pageSize())
        var metadataDict: [String: Any] = [kCGPDFContextTitle as String: document.title]
        if let author = options.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            metadataDict[kCGPDFContextAuthor as String] = author
        }
        let metadata = metadataDict as CFDictionary
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &page, metadata)
        else { throw ConversionError.invalidContext }

        let writer = PDFPageWriter(
            context: context,
            content: page.insetBy(dx: options.margins, dy: options.margins),
            showPageNumbers: options.showPageNumbers
        )
        context.beginPDFPage(nil)
        for segment in MarkdownRichTextRenderer.segments(
            document,
            figures: figures,
            includeTableOfContents: options.includeTableOfContents
        ) {
            switch segment {
            case let .text(text):
                try writer.write(text)
            case let .table(table, indent):
                try writer.write(table, indent: indent)
            case let .figure(figure, indent):
                withExtendedLifetime(figure.document) {
                    writer.write(figure: figure.page, indent: indent)
                }
            }
        }
        writer.finishCurrentPage()
        context.closePDF()
        return data as Data
    }
}

/// Fills pages from the top down, starting new ones as needed.
final class PDFPageWriter {
    static let blockSpacing: CGFloat = 8

    let context: CGContext
    let content: CGRect
    let showPageNumbers: Bool
    /// Top of the free space on the current page.
    var y: CGFloat
    private var pageNumber = 1

    init(context: CGContext, content: CGRect, showPageNumbers: Bool = false) {
        self.context = context
        self.content = content
        self.showPageNumbers = showPageNumbers
        y = content.maxY
    }

    var remaining: CGFloat { y - content.minY }
    var isEmpty: Bool { y >= content.maxY }

    func newPage() {
        finishCurrentPage()
        pageNumber += 1
        context.beginPDFPage(nil)
        y = content.maxY
    }

    func finishCurrentPage() {
        if showPageNumbers {
            drawPageFooter()
        }
        context.endPDFPage()
    }

    private func drawPageFooter() {
        let font = CTFontCreateWithName("Helvetica" as CFString, 9, nil)
        let color = CGColor(gray: 0.45, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let label = NSAttributedString(string: "Page \(pageNumber)", attributes: attributes)
        let line = CTLineCreateWithAttributedString(label)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let x = content.midX - width / 2
        let footerY = max(8, content.minY - 22)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: footerY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    func write(_ text: NSAttributedString) throws {
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        var offset = 0
        while offset < text.length {
            if remaining < 1, !isEmpty { newPage() }
            let rect = CGRect(x: content.minX, y: content.minY, width: content.width, height: remaining)
            let frame = CTFramesetterCreateFrame(
                framesetter, CFRange(location: offset, length: 0), CGPath(rect: rect, transform: nil), nil
            )
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.location == offset, visible.length > 0, visible.length <= text.length - offset else {
                if isEmpty { throw MarkdownPDFRenderer.ConversionError.paginationStalled }
                newPage()
                continue
            }
            let used = draw(frame, in: rect)
            offset += visible.length
            if offset < text.length {
                newPage()
            } else {
                y -= used + Self.blockSpacing
            }
        }
    }

    /// Draws a diagram whole, scaled down to fit the page if it must be.
    func write(figure: CGPDFPage, indent: CGFloat) {
        let box = figure.getBoxRect(.mediaBox)
        let scale = min(1, (content.width - indent) / box.width, content.height / box.height)
        let height = box.height * scale
        if height > remaining, !isEmpty { newPage() }
        context.saveGState()
        context.translateBy(x: content.minX + indent, y: y - height)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(figure)
        context.restoreGState()
        y -= height + Self.blockSpacing
    }

    /// Draws a frame with the decorations Core Text leaves out, and returns the height it used.
    @discardableResult
    func draw(_ frame: CTFrame, in rect: CGRect) -> CGFloat {
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        let bgKey = Unmanaged.passUnretained(NSAttributedString.Key.backgroundColor.rawValue as CFString).toOpaque()
        let strikeKey = Unmanaged.passUnretained(NSAttributedString.Key.strikethroughStyle.rawValue as CFString).toOpaque()
        let linkKey = Unmanaged.passUnretained(NSAttributedString.Key.link.rawValue as CFString).toOpaque()

        var shading: [CGRect] = []
        var strikes: [CGRect] = []
        var links: [(URL, CGRect)] = []
        var bottom = rect.height
        for (line, origin) in zip(lines, origins) {
            var lineDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &lineDescent, nil)
            bottom = origin.y - lineDescent
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run)
                let hasBackground = CFDictionaryGetValue(attributes, bgKey) != nil
                let hasStrike = CFDictionaryGetValue(attributes, strikeKey) != nil
                let linkURL: URL?
                if let rawLink = CFDictionaryGetValue(attributes, linkKey),
                   let url = Unmanaged<AnyObject>.fromOpaque(rawLink).takeUnretainedValue() as? URL,
                   url.scheme != nil {
                    linkURL = url
                } else {
                    linkURL = nil
                }
                guard hasBackground || hasStrike || linkURL != nil else { continue }

                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, nil))
                var position = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
                let bounds = CGRect(
                    x: rect.minX + origin.x + position.x, y: rect.minY + origin.y - descent,
                    width: width, height: ascent + descent
                )
                if hasBackground {
                    shading.append(bounds)
                }
                if hasStrike {
                    strikes.append(CGRect(x: bounds.minX, y: rect.minY + origin.y + ascent * 0.3, width: width, height: 0.8))
                }
                if let linkURL {
                    links.append((linkURL, bounds))
                }
            }
        }

        if !shading.isEmpty {
            context.saveGState()
            context.setFillColor(gray: 0.93, alpha: 1)
            context.fill(shading)
            context.restoreGState()
        }
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        if !strikes.isEmpty {
            context.saveGState()
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(strikes)
            context.restoreGState()
        }
        for (url, bounds) in links {
            context.setURL(url as CFURL, for: bounds)
        }
        return rect.height - max(0, bottom)
    }
}
