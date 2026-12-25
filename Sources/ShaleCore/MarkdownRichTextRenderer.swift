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
        let text = NSMutableAttributedString()
        append(document.blocks, to: text, indent: 0)
        return text
    }

    private static func append(
        _ blocks: [MarkdownExportDocument.Block],
        to text: NSMutableAttributedString,
        indent: Int,
        marker: String? = nil
    ) {
        if blocks.isEmpty, let marker {
            appendParagraph(NSAttributedString(string: marker), to: text, indent: indent)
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
                let size = CGFloat(max(13, 25 - 2 * min(6, level)))
                append(content, to: paragraph, attributes: [.font: ExportFont.boldSystemFont(ofSize: size)])
                spacing = 10
            case let .paragraph(content):
                append(content, to: paragraph, attributes: [.font: ExportFont.systemFont(ofSize: 12)])
            case let .codeBlock(_, code):
                paragraph.append(NSAttributedString(string: droppingFinalLineBreak(code), attributes: codeAttributes))
                lineBreakMode = .byCharWrapping
            case let .blockQuote(children):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: text, indent: indent) }
                append(children, to: text, indent: contentIndent + 1)
                continue
            case let .unorderedList(items):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: text, indent: indent) }
                for item in items {
                    append(item.blocks, to: text, indent: contentIndent, marker: listMarker(item, bullet: "•"))
                }
                continue
            case let .orderedList(start, items):
                if let prefix { appendParagraph(NSAttributedString(string: prefix), to: text, indent: indent) }
                for (itemIndex, item) in items.enumerated() {
                    let (number, overflow) = start.addingReportingOverflow(UInt(itemIndex))
                    append(item.blocks, to: text, indent: contentIndent, marker: listMarker(item, bullet: "\(overflow ? UInt.max : number)."))
                }
                continue
            case .thematicBreak:
                paragraph.append(NSAttributedString(string: "—"))
            case let .rawHTML(html):
                paragraph.append(NSAttributedString(string: droppingFinalLineBreak(html)))
            case let .table(_, header, rows):
                // One line per row, one tab between cells.
                for (rowIndex, row) in ([header] + rows).enumerated() {
                    if rowIndex > 0 { paragraph.append(NSAttributedString(string: "\n")) }
                    let font = rowIndex == 0 ? ExportFont.boldSystemFont(ofSize: 12) : ExportFont.systemFont(ofSize: 12)
                    for (cellIndex, cell) in row.enumerated() {
                        if cellIndex > 0 { paragraph.append(NSAttributedString(string: "\t")) }
                        append(cell, to: paragraph, attributes: [.font: font])
                    }
                }
            }

            if let prefix {
                paragraph.insert(NSAttributedString(string: prefix + "\t"), at: 0)
            }
            appendParagraph(
                paragraph, to: text, indent: contentIndent, hasMarker: prefix != nil,
                lineBreakMode: lineBreakMode, spacing: spacing
            )
        }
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
        indent: Int,
        hasMarker: Bool = false,
        lineBreakMode: NSLineBreakMode = .byWordWrapping,
        spacing: CGFloat = 8
    ) {
        let style = NSMutableParagraphStyle()
        let indentPerLevel: CGFloat = 22
        let maximumIndentLevel = 8
        style.headIndent = CGFloat(min(indent, maximumIndentLevel)) * indentPerLevel
        style.firstLineHeadIndent = hasMarker ? style.headIndent - indentPerLevel : style.headIndent
        if hasMarker {
            style.tabStops = [NSTextTab(textAlignment: .left, location: style.headIndent)]
        }
        style.lineBreakMode = lineBreakMode
        style.paragraphSpacing = spacing

        let result = NSMutableAttributedString(
            string: paragraph.string + "\n",
            attributes: [
                .font: ExportFont.systemFont(ofSize: 12),
                .foregroundColor: ExportColor.black,
                .paragraphStyle: style
            ]
        )
        paragraph.enumerateAttributes(in: NSRange(location: 0, length: paragraph.length)) { attributes, range, _ in
            result.addAttributes(attributes, range: range)
        }
        // A multi-line block is one text paragraph per line: only its first line carries the marker,
        // and only its last line is followed by block spacing.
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
        text.append(result)
    }

    private static var codeAttributes: [NSAttributedString.Key: Any] {
        [
            .font: ExportFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .backgroundColor: ExportColor(white: 0.93, alpha: 1)
        ]
    }

    private static func append(
        _ content: [MarkdownExportDocument.Inline],
        to text: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any]
    ) {
        func appendText(_ string: String) {
            text.append(NSAttributedString(string: string, attributes: attributes))
        }

        for inline in content {
            var nested = attributes
            let font = attributes[.font] as? ExportFont ?? ExportFont.systemFont(ofSize: 12)

            switch inline {
            case let .text(string), let .rawHTML(string), let .image(string):
                appendText(string)
            case .softBreak:
                appendText(" ")
            case .lineBreak:
                appendText("\u{2028}")
            case let .code(code):
                text.append(NSAttributedString(string: code, attributes: attributes.merging(codeAttributes) { _, code in code }))
            case let .emphasis(children):
                nested[.font] = adding(exportItalic, to: font)
                append(children, to: text, attributes: nested)
            case let .strong(children):
                nested[.font] = adding(exportBold, to: font)
                append(children, to: text, attributes: nested)
            case let .strikethrough(children):
                nested[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                append(children, to: text, attributes: nested)
            case let .link(destination, children):
                if let url = safeLink(destination) {
                    nested[.link] = url
                    nested[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                append(children, to: text, attributes: nested)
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
        guard let destination, !destination.isEmpty,
              destination == destination.trimmingCharacters(in: .whitespacesAndNewlines),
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
