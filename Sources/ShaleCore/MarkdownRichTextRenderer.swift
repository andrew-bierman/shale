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
    static func segments(
        _ document: MarkdownExportDocument,
        figures: [String: Data],
        includeTableOfContents: Bool = false
    ) -> [PDFSegment] {
        let builder = Builder(figures: figures)
        if includeTableOfContents {
            appendTableOfContents(document.tableOfContents, to: builder)
        }
        append(document.blocks, to: builder, indent: 0)
        builder.flush()
        return builder.segments
    }

    private static func appendTableOfContents(
        _ entries: [MarkdownExportDocument.HeadingEntry],
        to builder: Builder
    ) {
        guard !entries.isEmpty else { return }
        let header = NSMutableAttributedString(
            string: "Contents",
            attributes: [.font: builder.headingFont(level: 2)]
        )
        appendParagraph(header, to: builder, indent: 0, spacing: 6)
        for (index, entry) in entries.enumerated() {
            let levelIndent = max(0, min(5, entry.level - 1))
            let line = NSMutableAttributedString(
                string: entry.title,
                attributes: builder.bodyAttributes
            )
            let isLast = index == entries.count - 1
            appendParagraph(line, to: builder, indent: levelIndent, spacing: isLast ? 14 : 3)
        }
    }

    private static func alertAccentColor(for kind: AlertKind) -> ExportColor {
        switch kind {
        case .note: return ExportColor(red: 0.04, green: 0.41, blue: 0.85, alpha: 1)
        case .tip: return ExportColor(red: 0.10, green: 0.50, blue: 0.22, alpha: 1)
        case .important: return ExportColor(red: 0.51, green: 0.31, blue: 0.87, alpha: 1)
        case .warning: return ExportColor(red: 0.60, green: 0.40, blue: 0.00, alpha: 1)
        case .caution: return ExportColor(red: 0.81, green: 0.13, blue: 0.18, alpha: 1)
        }
    }

    private final class Builder {
        private struct StyledFontKey: Hashable {
            let fontName: String
            let sizeBits: UInt64
            let traitsRaw: UInt32
        }

        private struct ParagraphStyleKey: Hashable {
            let indent: Int
            let hasMarker: Bool
            let lineBreakMode: NSLineBreakMode
            let spacingBits: UInt64
        }

        /// Nil for flowing text, where a table is lines of cells.
        let figures: [String: Data]?
        let bodyFont = ExportFont.systemFont(ofSize: 12)
        let boldBodyFont = ExportFont.boldSystemFont(ofSize: 12)
        let bodyAttributes: [NSAttributedString.Key: Any]
        let boldBodyAttributes: [NSAttributedString.Key: Any]
        let codeAttributes: [NSAttributedString.Key: Any] = [
            .font: ExportFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .backgroundColor: ExportColor(white: 0.93, alpha: 1)
        ]
        let plainNewline = NSAttributedString(string: "\n")
        let plainTab = NSAttributedString(string: "\t")
        let plainEmDash = NSAttributedString(string: "—")
        let leftCellStyle: NSParagraphStyle
        let centerCellStyle: NSParagraphStyle
        let rightCellStyle: NSParagraphStyle
        private var headingFontCache: [Int: ExportFont] = [:]
        private var styledFontCache: [StyledFontKey: ExportFont] = [:]
        private var paragraphStyleCache: [ParagraphStyleKey: NSParagraphStyle] = [:]
        var text = NSMutableAttributedString()
        var segments: [PDFSegment] = []

        init(figures: [String: Data]?) {
            self.figures = figures
            self.bodyAttributes = [.font: bodyFont]
            self.boldBodyAttributes = [.font: boldBodyFont]

            func makeCellStyle(_ alignment: NSTextAlignment) -> NSParagraphStyle {
                let style = NSMutableParagraphStyle()
                style.alignment = alignment
                return style
            }
            self.leftCellStyle = makeCellStyle(.left)
            self.centerCellStyle = makeCellStyle(.center)
            self.rightCellStyle = makeCellStyle(.right)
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

        func styledFont(adding trait: ExportFontDescriptor.SymbolicTraits, to font: ExportFont) -> ExportFont {
            let descriptor = font.fontDescriptor
            let combinedTraits = descriptor.symbolicTraits.union(trait)
            let key = StyledFontKey(
                fontName: font.fontName,
                sizeBits: Double(font.pointSize).bitPattern,
                traitsRaw: combinedTraits.rawValue
            )
            if let cached = styledFontCache[key] {
                return cached
            }
            let resolved: ExportFont
            #if os(macOS)
            resolved = ExportFont(descriptor: descriptor.withSymbolicTraits(combinedTraits), size: font.pointSize) ?? font
            #else
            if let styled = descriptor.withSymbolicTraits(combinedTraits) {
                resolved = ExportFont(descriptor: styled, size: font.pointSize)
            } else {
                resolved = font
            }
            #endif
            styledFontCache[key] = resolved
            return resolved
        }

        func paragraphStyle(
            indent: Int,
            hasMarker: Bool,
            lineBreakMode: NSLineBreakMode,
            spacing: CGFloat
        ) -> NSParagraphStyle {
            let key = ParagraphStyleKey(
                indent: min(indent, MarkdownRichTextRenderer.maximumIndentLevel),
                hasMarker: hasMarker,
                lineBreakMode: lineBreakMode,
                spacingBits: Double(spacing).bitPattern
            )
            if let cached = paragraphStyleCache[key] {
                return cached
            }
            let style = NSMutableParagraphStyle()
            style.headIndent = MarkdownRichTextRenderer.offset(of: indent)
            style.firstLineHeadIndent = hasMarker
                ? style.headIndent - MarkdownRichTextRenderer.indentPerLevel
                : style.headIndent
            if hasMarker {
                style.tabStops = [NSTextTab(textAlignment: .left, location: style.headIndent)]
            }
            style.lineBreakMode = lineBreakMode
            style.paragraphSpacing = spacing
            paragraphStyleCache[key] = style
            return style
        }

        func cellStyle(for alignment: MarkdownExportDocument.ColumnAlignment?) -> NSParagraphStyle {
            switch alignment {
            case .center: centerCellStyle
            case .right: rightCellStyle
            case .left, nil: leftCellStyle
            }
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
            appendParagraph(NSMutableAttributedString(string: marker), to: builder, indent: indent)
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
                append(content, to: paragraph, builder: builder, attributes: builder.bodyAttributes)
            case let .codeBlock(language, code):
                if let figure = builder.figure(language: language, code: code) {
                    if let prefix { appendParagraph(NSMutableAttributedString(string: prefix), to: builder, indent: indent) }
                    builder.flush()
                    builder.segments.append(.figure(figure, indent: offset(of: contentIndent)))
                    continue
                }
                paragraph.append(NSAttributedString(string: droppingFinalLineBreak(code), attributes: builder.codeAttributes))
                lineBreakMode = .byCharWrapping
            case let .blockQuote(children):
                if let prefix { appendParagraph(NSMutableAttributedString(string: prefix), to: builder, indent: indent) }
                append(children, to: builder, indent: contentIndent + 1)
                continue
            case let .alert(kind, children):
                if let prefix { appendParagraph(NSMutableAttributedString(string: prefix), to: builder, indent: indent) }
                let title = NSMutableAttributedString(
                    string: kind.displayTitle,
                    attributes: [
                        .font: builder.boldBodyFont,
                        .foregroundColor: alertAccentColor(for: kind)
                    ]
                )
                appendParagraph(title, to: builder, indent: contentIndent + 1, spacing: 4)
                append(children, to: builder, indent: contentIndent + 1)
                continue
            case let .unorderedList(items):
                if let prefix { appendParagraph(NSMutableAttributedString(string: prefix), to: builder, indent: indent) }
                for item in items {
                    append(item.blocks, to: builder, indent: contentIndent, marker: listMarker(item, bullet: "•"))
                }
                continue
            case let .orderedList(start, items):
                if let prefix { appendParagraph(NSMutableAttributedString(string: prefix), to: builder, indent: indent) }
                for (itemIndex, item) in items.enumerated() {
                    let (number, overflow) = start.addingReportingOverflow(UInt(itemIndex))
                    append(item.blocks, to: builder, indent: contentIndent, marker: listMarker(item, bullet: "\(overflow ? UInt.max : number)."))
                }
                continue
            case .thematicBreak:
                paragraph.append(builder.plainEmDash)
            case let .rawHTML(html):
                paragraph.append(NSAttributedString(string: droppingFinalLineBreak(html)))
            case let .table(alignments, header, rows):
                if builder.figures != nil {
                    if let prefix { appendParagraph(NSMutableAttributedString(string: prefix), to: builder, indent: indent) }
                    builder.flush()
                    builder.segments.append(.table(table(alignments, header, rows, builder: builder), indent: offset(of: contentIndent)))
                    continue
                }
                // One line per row, one tab between cells.
                for (cellIndex, cell) in header.enumerated() {
                    if cellIndex > 0 { paragraph.append(builder.plainTab) }
                    append(cell, to: paragraph, builder: builder, attributes: builder.boldBodyAttributes)
                }
                for row in rows {
                    paragraph.append(builder.plainNewline)
                    for (cellIndex, cell) in row.enumerated() {
                        if cellIndex > 0 { paragraph.append(builder.plainTab) }
                        append(cell, to: paragraph, builder: builder, attributes: builder.bodyAttributes)
                    }
                }
            }

            if let prefix {
                paragraph.insert(NSAttributedString(string: prefix + "\t"), at: 0)
            }
            appendParagraph(
                paragraph, to: builder, indent: contentIndent, hasMarker: prefix != nil,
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
        func buildRow(_ row: [[MarkdownExportDocument.Inline]], attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString] {
            var cells: [NSAttributedString] = []
            cells.reserveCapacity(row.count)
            for (column, cell) in row.enumerated() {
                let text = NSMutableAttributedString()
                append(cell, to: text, builder: builder, attributes: attributes)
                let style = builder.cellStyle(for: column < alignments.count ? alignments[column] : nil)
                text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
                cells.append(text)
            }
            return cells
        }

        var builtRows: [[NSAttributedString]] = []
        builtRows.reserveCapacity(1 + rows.count)
        builtRows.append(buildRow(header, attributes: builder.boldBodyAttributes))
        for row in rows {
            builtRows.append(buildRow(row, attributes: builder.bodyAttributes))
        }
        return PDFTable(rows: builtRows)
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

    private static func containsInternalLineBreak(_ string: String) -> Bool {
        for byte in string.utf8 {
            if byte == 0x0A || byte == 0x0D {
                return true
            }
            if byte == 0xE2 {
                return string.unicodeScalars.contains { scalar in
                    scalar == "\n" || scalar == "\r" || scalar == "\u{2028}" || scalar == "\u{2029}"
                }
            }
        }
        return false
    }

    private static func appendParagraph(
        _ paragraph: NSMutableAttributedString,
        to builder: Builder,
        indent: Int,
        hasMarker: Bool = false,
        lineBreakMode: NSLineBreakMode = .byWordWrapping,
        spacing: CGFloat = 8
    ) {
        let style = builder.paragraphStyle(
            indent: indent,
            hasMarker: hasMarker,
            lineBreakMode: lineBreakMode,
            spacing: spacing
        )
        let defaultFont = builder.bodyFont
        let origLen = paragraph.length
        let hasInternalLineBreak = origLen > 0 && containsInternalLineBreak(paragraph.string)

        paragraph.beginEditing()
        if origLen > 0 {
            let fullOrig = NSRange(location: 0, length: origLen)
            paragraph.enumerateAttribute(.foregroundColor, in: fullOrig, options: []) { value, range, _ in
                if value == nil {
                    paragraph.addAttribute(.foregroundColor, value: ExportColor.black, range: range)
                }
            }
            paragraph.addAttribute(.paragraphStyle, value: style, range: fullOrig)
            paragraph.enumerateAttribute(.font, in: fullOrig, options: []) { value, range, _ in
                if value == nil {
                    paragraph.addAttribute(.font, value: defaultFont, range: range)
                }
            }
        }
        paragraph.append(NSAttributedString(
            string: "\n",
            attributes: [
                .font: defaultFont,
                .foregroundColor: ExportColor.black,
                .paragraphStyle: style
            ]
        ))
        // Single-line blocks need no per-line paragraph style rewrite.
        if hasInternalLineBreak {
            let source = paragraph.string as NSString
            var location = 0
            while location < source.length {
                let line = source.paragraphRange(for: NSRange(location: location, length: 0))
                let isLast = NSMaxRange(line) >= source.length
                if location > 0 || !isLast {
                    let lineStyle = NSMutableParagraphStyle()
                    lineStyle.setParagraphStyle(style)
                    if location > 0 { lineStyle.firstLineHeadIndent = style.headIndent }
                    if !isLast { lineStyle.paragraphSpacing = 0 }
                    paragraph.addAttribute(.paragraphStyle, value: lineStyle, range: line)
                }
                location = NSMaxRange(line)
            }
        }
        paragraph.endEditing()
        builder.text.append(paragraph)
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
                nested[.font] = builder.styledFont(adding: exportItalic, to: font)
                append(children, to: text, builder: builder, attributes: nested)
            case let .strong(children):
                nested[.font] = builder.styledFont(adding: exportBold, to: font)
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

    private static func safeLink(_ destination: String?) -> URL? {
        guard let safe = MarkdownExportDocument.safeLinkDestination(destination) else {
            return nil
        }
        return URLComponents(string: safe)?.url
    }
}
