import Foundation
#if os(macOS)
import AppKit
private typealias ExportFont = NSFont
private typealias ExportFontDescriptor = NSFontDescriptor
private typealias ExportColor = NSColor
private let exportItalic = NSFontDescriptor.SymbolicTraits.italic
private let exportBold = NSFontDescriptor.SymbolicTraits.bold
#else
import UIKit
private typealias ExportFont = UIFont
private typealias ExportFontDescriptor = UIFontDescriptor
private typealias ExportColor = UIColor
private let exportItalic = UIFontDescriptor.SymbolicTraits.traitItalic
private let exportBold = UIFontDescriptor.SymbolicTraits.traitBold
#endif

/// One stretch of paged output.
enum PDFSegment {
    case text(NSAttributedString)
    case table(PDFTable, indent: CGFloat)
    case figure(PDFFigure, indent: CGFloat)
}

/// A drawn diagram. The page is only good while its document is alive.
struct PDFFigure {
    let document: CGPDFDocument
    let page: CGPDFPage
}

public struct MarkdownRichText: Sendable {
    public let rtf: Data
    public let plainText: String
}

public enum MarkdownRichTextRenderer {
    public static func render(_ document: MarkdownExportDocument) throws -> MarkdownRichText {
        let text = attributedText(document)
        let rtf = try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        return MarkdownRichText(
            rtf: rtf,
            plainText: text.string.replacingOccurrences(of: "\u{2028}", with: "\n")
        )
    }

    static func attributedText(_ document: MarkdownExportDocument) -> NSAttributedString {
        let builder = Builder(figures: nil)
        append(document.blocks, to: builder, indent: 0)
        return builder.text
    }

    /// The same text for paged output, with tables and drawn diagrams set apart for their own layout.
    static func segments(_ document: MarkdownExportDocument, figures: [String: Data]) -> [PDFSegment] {
        let builder = Builder(figures: figures)
        append(document.blocks, to: builder, indent: 0)
        builder.flush()
        return builder.segments
    }

    private final class Builder {
        /// Nil for flowing text, where a table is lines of cells.
        let figures: [String: Data]?
        let bodyFont = ExportFont.systemFont(ofSize: 12)
        let boldBodyFont = ExportFont.boldSystemFont(ofSize: 12)
        let codeAttributes: [NSAttributedString.Key: Any] = [
            .font: ExportFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .backgroundColor: ExportColor(white: 0.93, alpha: 1)
        ]
        private var headingFontCache: [Int: ExportFont] = [:]
        var text = NSMutableAttributedString()
        var segments: [PDFSegment] = []

        init(figures: [String: Data]?) {
            self.figures = figures
        }

        func headingFont(level: Int) -> ExportFont {
            let clamped = max(1, min(6, level))
            if let cached = headingFontCache[clamped] {
                return cached
            }
            let size = CGFloat(max(13, 25 - 2 * clamped))
            let font = ExportFont.boldSystemFont(ofSize: size)
            headingFontCache[clamped] = font
            return font
        }

        func flush() {
            guard text.length > 0 else { return }
            segments.append(.text(text))
            text = NSMutableAttributedString()
        }

        /// The diagram drawn for this block, when there is one that can be read.
        func figure(language: String?, code: String) -> PDFFigure? {
            guard MarkdownExportDocument.isMermaid(language),
                  let data = figures?[code],
                  let provider = CGDataProvider(data: data as CFData),
                  let document = CGPDFDocument(provider),
                  let page = document.page(at: 1),
                  !page.getBoxRect(.mediaBox).isEmpty
            else { return nil }
            return PDFFigure(document: document, page: page)
        }
    }

    private static func append(
        _ blocks: [MarkdownExportDocument.Block],
        to builder: Builder,
        indent: Int,
        marker: String? = nil
    ) {
        if blocks.isEmpty, let marker {
            appendParagraph(NSAttributedString(string: marker), to: builder.text, defaultFont: builder.bodyFont, indent: indent)
            return
        }

        for (index, block) in blocks.enumerated() {
            let prefix = index == 0 ? marker : nil
            let contentIndent = marker == nil ? indent : indent + 1
            let paragraph = NSMutableAttributedString()
            var lineBreakMode: NSLineBreakMode = .byWordWrapping
            var spacing: CGFloat = 8

            switch block {
            case let .heading(level, content):
                append(content, to: paragraph, builder: builder, attributes: [.font: builder.headingFont(level: level)])
                spacing = 10
            case let .paragraph(content):
                append(content, to: paragraph, builder: builder, attributes: [.font: builder.bodyFont])
            case let .codeBlock(language, code):
                if let figure = builder.figure(language: language, code: code) {
                    if let prefix { appendParagraph(NSAttributedString(string: prefix), to: builder.text, defaultFont: builder.bodyFont, indent: indent) }
                    builder.flush()
                    builder.segments.append(.figure(figure, indent: offset(of: contentIndent)))
                    continue
                }
                paragraph.append(NSAttributedString(string: droppingFinalLineBreak(code), attributes: builder.codeAttributes))
                lineBreakMode = .byCharWrapping
            case let .blockQuote(children):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: builder.text, defaultFont: builder.bodyFont, indent: indent) }
                append(children, to: builder, indent: contentIndent + 1)
                continue
            case let .alert(kind, children):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: builder.text, defaultFont: builder.bodyFont, indent: indent) }
                let title = NSAttributedString(
                    string: kind.displayTitle, attributes: [.font: builder.boldBodyFont]
                )
                appendParagraph(title, to: builder.text, defaultFont: builder.bodyFont, indent: contentIndent + 1, spacing: 4)
                append(children, to: builder, indent: contentIndent + 1)
                continue
            case let .unorderedList(items):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: builder.text, defaultFont: builder.bodyFont, indent: indent) }
                for item in items {
                    append(item.blocks, to: builder, indent: contentIndent, marker: listMarker(item, bullet: "•"))
                }
                continue
            case let .orderedList(start, items):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: builder.text, defaultFont: builder.bodyFont, indent: indent) }
                for (itemIndex, item) in items.enumerated() {
                    let (number, overflow) = start.addingReportingOverflow(UInt(itemIndex))
                    append(item.blocks, to: builder, indent: contentIndent, marker: listMarker(item, bullet: "\(overflow ? UInt.max : number)."))
                }
                continue
            case .thematicBreak:
                paragraph.append(NSAttributedString(string: "—"))
            case let .rawHTML(html):
                paragraph.append(NSAttributedString(string: droppingFinalLineBreak(html)))
            case let .table(alignments, header, rows):
                if builder.figures != nil {
                    if let prefix { appendParagraph(NSAttributedString(string: prefix), to: builder.text, defaultFont: builder.bodyFont, indent: indent) }
                    builder.flush()
                    builder.segments.append(.table(table(alignments, header, rows, builder: builder), indent: offset(of: contentIndent)))
                    continue
                }
                // One line per row, one tab between cells.
                for (rowIndex, row) in ([header] + rows).enumerated() {
                    if rowIndex > 0 { paragraph.append(NSAttributedString(string: "\n")) }
                    let font = rowIndex == 0 ? builder.boldBodyFont : builder.bodyFont
                    for (cellIndex, cell) in row.enumerated() {
                        if cellIndex > 0 { paragraph.append(NSAttributedString(string: "\t")) }
                        append(cell, to: paragraph, builder: builder, attributes: [.font: font])
                    }
                }
            }

            if let prefix {
                paragraph.insert(NSAttributedString(string: prefix + "\t"), at: 0)
            }
            appendParagraph(
                paragraph, to: builder.text, defaultFont: builder.bodyFont, indent: contentIndent, hasMarker: prefix != nil,
                lineBreakMode: lineBreakMode, spacing: spacing
            )
        }
    }

    private static func table(
        _ alignments: [MarkdownExportDocument.ColumnAlignment?],
        _ header: [[MarkdownExportDocument.Inline]],
        _ rows: [[[MarkdownExportDocument.Inline]]],
        builder: Builder
    ) -> PDFTable {
        PDFTable(rows: ([header] + rows).enumerated().map { rowIndex, row in
            row.enumerated().map { column, cell in
                let text = NSMutableAttributedString()
                let font = rowIndex == 0 ? builder.boldBodyFont : builder.bodyFont
                append(cell, to: text, builder: builder, attributes: [.font: font])
                let style = NSMutableParagraphStyle()
                switch column < alignments.count ? alignments[column] : nil {
                case .center: style.alignment = .center
                case .right: style.alignment = .right
                case .left, nil: style.alignment = .left
                }
                text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
                return text
            }
        })
    }

    private static let indentPerLevel: CGFloat = 22
    private static let maximumIndentLevel = 8

    private static func offset(of indent: Int) -> CGFloat {
        CGFloat(min(indent, maximumIndentLevel)) * indentPerLevel
    }

    /// Block literals end with a line break the paragraph supplies itself. CRLF is one `Character`.
    private static func droppingFinalLineBreak(_ text: String) -> String {
        text.last?.isNewline == true ? String(text.dropLast()) : text
    }

    private static func listMarker(_ item: MarkdownExportDocument.Item, bullet: String) -> String {
        guard let checked = item.isChecked else { return bullet }
        let box = checked ? "☑" : "☐"
        return bullet == "•" ? box : "\(bullet) \(box)"
    }

    private static func appendParagraph(
        _ paragraph: NSAttributedString,
        to text: NSMutableAttributedString,
        defaultFont: ExportFont,
        indent: Int,
        hasMarker: Bool = false,
        lineBreakMode: NSLineBreakMode = .byWordWrapping,
        spacing: CGFloat = 8
    ) {
        let style = NSMutableParagraphStyle()
        style.headIndent = offset(of: indent)
        style.firstLineHeadIndent = hasMarker ? style.headIndent - indentPerLevel : style.headIndent
        if hasMarker {
            style.tabStops = [NSTextTab(textAlignment: .left, location: style.headIndent)]
        }
        style.lineBreakMode = lineBreakMode
        style.paragraphSpacing = spacing

        let paragraphString = paragraph.string
        let result = NSMutableAttributedString(
            string: paragraphString + "\n",
            attributes: [
                .font: defaultFont,
                .foregroundColor: ExportColor.black,
                .paragraphStyle: style
            ]
        )
        paragraph.enumerateAttributes(in: NSRange(location: 0, length: paragraph.length)) { attributes, range, _ in
            result.addAttributes(attributes, range: range)
        }
        // Single-line blocks need no per-line paragraph style rewrite.
        let hasInternalLineBreak = paragraphString.unicodeScalars.contains { scalar in
            scalar == "\n" || scalar == "\r" || scalar == "\u{2028}" || scalar == "\u{2029}"
        }
        if hasInternalLineBreak {
            let source = result.string as NSString
            var location = 0
            while location < source.length {
                let line = source.paragraphRange(for: NSRange(location: location, length: 0))
                let isLast = NSMaxRange(line) >= source.length
                if location > 0 || !isLast {
                    let lineStyle = NSMutableParagraphStyle()
                    lineStyle.setParagraphStyle(style)
                    if location > 0 { lineStyle.firstLineHeadIndent = style.headIndent }
                    if !isLast { lineStyle.paragraphSpacing = 0 }
                    result.addAttribute(.paragraphStyle, value: lineStyle, range: line)
                }
                location = NSMaxRange(line)
            }
        }
        text.append(result)
    }

    private static func append(
        _ content: [MarkdownExportDocument.Inline],
        to text: NSMutableAttributedString,
        builder: Builder,
        attributes: [NSAttributedString.Key: Any]
    ) {
        func appendText(_ string: String) {
            text.append(NSAttributedString(string: string, attributes: attributes))
        }

        for inline in content {
            var nested = attributes
            let font = attributes[.font] as? ExportFont ?? builder.bodyFont

            switch inline {
            case let .text(string), let .rawHTML(string):
                appendText(string)
            case let .image(alt, source):
                // Exports never fetch images: keep the description, linked when the source is secure.
                // An image inside a link keeps the link's target.
                if attributes[.link] == nil, let url = safeLink(source), url.scheme?.lowercased() == "https" {
                    nested[.link] = url
                    nested[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                text.append(NSAttributedString(string: alt, attributes: nested))
            case .softBreak:
                appendText(" ")
            case .lineBreak:
                appendText("\u{2028}")
            case let .code(code):
                text.append(NSAttributedString(string: code, attributes: attributes.merging(builder.codeAttributes) { _, code in code }))
            case let .emphasis(children):
                nested[.font] = adding(exportItalic, to: font)
                append(children, to: text, builder: builder, attributes: nested)
            case let .strong(children):
                nested[.font] = adding(exportBold, to: font)
                append(children, to: text, builder: builder, attributes: nested)
            case let .strikethrough(children):
                nested[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                append(children, to: text, builder: builder, attributes: nested)
            case let .link(destination, children):
                if let url = safeLink(destination) {
                    nested[.link] = url
                    nested[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                append(children, to: text, builder: builder, attributes: nested)
            }
        }
    }

    private static func adding(_ trait: ExportFontDescriptor.SymbolicTraits, to font: ExportFont) -> ExportFont {
        let descriptor = font.fontDescriptor
        let traits = descriptor.symbolicTraits.union(trait)
        #if os(macOS)
        return ExportFont(descriptor: descriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
        #else
        guard let styled = descriptor.withSymbolicTraits(traits) else { return font }
        return ExportFont(descriptor: styled, size: font.pointSize)
        #endif
    }

    private static func safeLink(_ destination: String?) -> URL? {
        guard let destination, let first = destination.first, let last = destination.last,
              !first.isWhitespace, !first.isNewline, !last.isWhitespace, !last.isNewline,
              destination.rangeOfCharacter(from: .controlCharacters) == nil,
              !destination.contains("\\"), !destination.hasPrefix("//"),
              let components = URLComponents(string: destination)
        else { return nil }

        switch components.scheme?.lowercased() {
        case "https", "http":
            guard let host = components.host, !host.isEmpty else { return nil }
        case "mailto", nil:
            break
        default:
            return nil
        }
        return components.url
    }
}
