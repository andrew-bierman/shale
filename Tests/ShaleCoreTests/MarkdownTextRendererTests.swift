#if os(macOS)
import AppKit
import PDFKit
import Testing
@testable import ShaleCore

struct MarkdownTextRendererTests {
    @Test func richTextPreservesFormattingAndReadableFallback() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        # Export title

        **Bold** and *italic* with [safe](https://example.com) and [unsafe](javascript:alert%281%29).

        3. First
           - Nested

        ```swift
        let title = "Café"
        ```
        """))

        let result = try MarkdownRichTextRenderer.render(document)
        #expect(result.plainText == "Export title\nBold and italic with safe and unsafe.\n3.\tFirst\n•\tNested\nlet title = \"Café\"\n")

        let text = try NSAttributedString(
            data: result.rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        )
        let string = text.string as NSString
        let title = string.range(of: "Export title").location
        let bold = string.range(of: "Bold").location
        let italic = string.range(of: "italic").location
        let safe = string.range(of: " safe").location + 1
        let unsafe = string.range(of: "unsafe").location
        let nested = string.range(of: "Nested").location
        let code = string.range(of: "let title").location
        try #require([title, bold, italic, safe, unsafe, nested, code].allSatisfy { $0 < text.length })

        let headingFont = try #require(text.attribute(.font, at: title, effectiveRange: nil) as? NSFont)
        let boldFont = try #require(text.attribute(.font, at: bold, effectiveRange: nil) as? NSFont)
        let italicFont = try #require(text.attribute(.font, at: italic, effectiveRange: nil) as? NSFont)
        let nestedStyle = try #require(text.attribute(.paragraphStyle, at: nested, effectiveRange: nil) as? NSParagraphStyle)
        let codeFont = try #require(text.attribute(.font, at: code, effectiveRange: nil) as? NSFont)
        #expect(headingFont.pointSize > boldFont.pointSize)
        #expect(boldFont.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(italicFont.fontDescriptor.symbolicTraits.contains(.italic))
        #expect(nestedStyle.headIndent > nestedStyle.firstLineHeadIndent)
        #expect(codeFont.isFixedPitch)
        #expect(text.attribute(.link, at: safe, effectiveRange: nil) != nil)
        #expect(text.attribute(.link, at: unsafe, effectiveRange: nil) == nil)
    }

    @Test func pdfRetainsSelectableTextAcrossPagesAndWrapsLongCode() throws {
        let rows = (1...100).map { String(format: "Record %03d 🪶", $0) }
        let code = String(repeating: "abcdef0123456789", count: 30) + "CODETAIL"
        let markdown = (["# Export title"] + rows + ["```\n\(code)\n```", "Unique final paragraph"]).joined(separator: "\n\n")
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        // Letter, whatever region the machine is in.
        let letter = CGSize(width: 612, height: 792)
        let pdf = try #require(PDFDocument(data: MarkdownPDFRenderer.render(document, pageSize: letter)))
        #expect(pdf.pageCount > 1)
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Export title")

        let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0) }
        #expect(pages.allSatisfy { $0.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792) })
        let extracted = pages.compactMap(\.string).joined(separator: "\n")
        let records = extracted.components(separatedBy: .newlines).filter { $0.hasPrefix("Record ") }
        #expect(records.map { String($0.prefix(10)) } == rows.map { String($0.prefix(10)) })
        #expect(extracted.contains("Export title"))
        #expect(extracted.filter { !$0.isWhitespace }.contains(code))
        let last = try #require(pages.last)
        #expect(last.string?.contains("Unique final paragraph") == true)
        #expect(pdf.findString("Unique final paragraph").first?.string == "Unique final paragraph")
    }

    @Test func richTextAndPDFPreserveEmptyOrderedListItems() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        1. First
        2.
        3. Third
        """))
        let richText = try MarkdownRichTextRenderer.render(document)
        #expect(richText.plainText == "1.\tFirst\n2.\n3.\tThird\n")

        let pdf = try #require(PDFDocument(data: MarkdownPDFRenderer.render(document)))
        #expect(pdf.findString("2.").first?.string == "2.")
    }

    @Test func pdfRetainsSelectableTextInDeeplyNestedQuotes() throws {
        let phrase = "Final quotation text"
        let markdown = String(repeating: "> ", count: 30) + phrase
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        let pdf = try #require(PDFDocument(data: MarkdownPDFRenderer.render(document)))

        #expect(pdf.findString(phrase).first?.string == phrase)
    }

    @Test func pdfReportsWhenPaginationCannotAdvance() {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: "A line that cannot fit."))

        #expect(throws: MarkdownPDFRenderer.ConversionError.paginationStalled) {
            try MarkdownPDFRenderer.render(document, pageSize: CGSize(width: 612, height: 97))
        }
    }

    @Test func emptyMarkdownExportsWithoutPaginationLoop() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: ""))
        let pdf = try #require(PDFDocument(data: MarkdownPDFRenderer.render(document)))
        #expect(pdf.pageCount == 1)
        #expect(try MarkdownRichTextRenderer.render(document).plainText.isEmpty)
    }

    @Test func richTextPreservesBoldItalicNestedStylesAlignedTablesAndSafeLinks() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        ***BoldItalic*** and **Bold** and *Italic* with [backslash](https://example.com/a\\b) and [proto](//example.com) and [ok](https://example.com/ok).

        Line one\\
        Line two

        | Left | Center | Right |
        | :--- | :---: | ---: |
        | a | b | c |
        """))

        let attributed = MarkdownRichTextRenderer.attributedText(document)
        let ns = attributed.string as NSString
        let biRange = ns.range(of: "BoldItalic")
        let okRange = ns.range(of: "ok")
        let backslashRange = ns.range(of: "backslash")
        let protoRange = ns.range(of: "proto")
        try #require([biRange, okRange, backslashRange, protoRange].allSatisfy { $0.location != NSNotFound })

        let biFont = try #require(attributed.attribute(.font, at: biRange.location, effectiveRange: nil) as? NSFont)
        #expect(biFont.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(biFont.fontDescriptor.symbolicTraits.contains(.italic))
        #expect(attributed.attribute(.link, at: okRange.location, effectiveRange: nil) as? URL == URL(string: "https://example.com/ok"))
        #expect(attributed.attribute(.link, at: backslashRange.location, effectiveRange: nil) == nil)
        #expect(attributed.attribute(.link, at: protoRange.location, effectiveRange: nil) == nil)

        let segments = MarkdownRichTextRenderer.segments(document, figures: [:])
        #expect(segments.contains { segment in
            if case .table(let table, _) = segment {
                return table.rows.count == 2 && table.rows[0].count == 3
            }
            return false
        })
    }
}
#endif
