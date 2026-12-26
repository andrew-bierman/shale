#if os(macOS)
import AppKit
import PDFKit
import Testing
@testable import ShaleCore

struct PDFLayoutTests {
    private func document(_ markdown: String) -> MarkdownExportDocument {
        MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
    }

    private func pdf(_ markdown: String, figures: [String: Data] = [:]) throws -> PDFDocument {
        try #require(PDFDocument(data: MarkdownPDFRenderer.render(document(markdown), figures: figures)))
    }

    private func text(_ pdf: PDFDocument) -> String {
        (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
    }

    @Test func longTableRepeatsItsHeaderAndKeepsEveryCell() throws {
        let rows = (1...60).map { String(format: "| Row%02d | Value%02d |", $0, $0) }
        let pdf = try pdf((["| NameHeader | ValueHeader |", "| --- | ---: |"] + rows).joined(separator: "\n"))
        #expect(pdf.pageCount > 1)
        for index in 0..<pdf.pageCount {
            #expect(pdf.page(at: index)?.string?.contains("NameHeader") == true)
        }
        let extracted = text(pdf)
        for number in 1...60 {
            #expect(extracted.contains(String(format: "Row%02d", number)))
            #expect(extracted.contains(String(format: "Value%02d", number)))
        }
    }

    @Test func oversizedEmptyAndWideTablesFinish() throws {
        let long = (1...900).map { "word\($0)" }.joined(separator: " ")
        let tall = try pdf("| A | B |\n| - | - |\n| \(long) | |\n| after | row |")
        #expect(tall.pageCount > 1)
        let tallText = text(tall)
        #expect(tallText.contains("word900"))
        #expect(tallText.contains("after"))

        let cells = (1...12).map { "col\($0)" }
        let wide = try pdf([
            "| " + cells.joined(separator: " | ") + " |",
            "|" + String(repeating: " - |", count: 12),
            "| " + cells.joined(separator: " | ") + " |"
        ].joined(separator: "\n"))
        #expect(wide.pageCount == 1)
    }

    @Test func safeLinksAreAnnotationsAndUnsafeOnesArePlainText() throws {
        let pdf = try pdf("""
        [web](https://example.com/a) and [mail](mailto:a@example.com) and [bad](javascript:alert%281%29).

        | cell |
        | --- |
        | [table](https://example.com/b) |

        ![picture](https://example.com/p.png)
        """)
        let page = try #require(pdf.page(at: 0))
        let urls = Set(page.annotations.compactMap { $0.url?.absoluteString })
        #expect(urls == [
            "https://example.com/a", "mailto:a@example.com", "https://example.com/b", "https://example.com/p.png"
        ])
        #expect(page.string?.contains("bad") == true)
    }

    @Test func aLinkedImageKeepsTheLinkTarget() throws {
        let badge = try pdf("[![build](https://img.example.com/x.svg)](https://ci.example.com/run)")
        let page = try #require(badge.page(at: 0))
        #expect(page.annotations.compactMap { $0.url?.absoluteString } == ["https://ci.example.com/run"])
    }

    private func pixels(_ markdown: String) throws -> Data {
        let page = try #require(try pdf(markdown).page(at: 0))
        let size = page.bounds(for: .mediaBox).size
        let context = try #require(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: Int(size.width) * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        page.draw(with: .mediaBox, to: context)
        let bytes = try #require(context.data)
        return Data(bytes: bytes, count: Int(size.width) * Int(size.height) * 4)
    }

    @Test func strikeAndCodeShadingAreDrawn() throws {
        #expect(try pixels("struck words") != pixels("~~struck words~~"))
        #expect(try shadedPixels("```\ncode\n```") > 100)
        #expect(try shadedPixels("code") == 0)
    }

    /// Pixels of the light gray behind code.
    private func shadedPixels(_ markdown: String) throws -> Int {
        let data = try pixels(markdown)
        return stride(from: 0, to: data.count, by: 4).count { index in
            data[index + 3] == 255 && (235...239).contains(data[index]) && (235...239).contains(data[index + 1])
        }
    }

    @Test func paperFollowsTheRegion() {
        #expect(MarkdownPDFRenderer.pageSize(for: Locale(identifier: "de_DE")) == CGSize(width: 595, height: 842))
        #expect(MarkdownPDFRenderer.pageSize(for: Locale(identifier: "en_US")) == CGSize(width: 612, height: 792))
    }

    @Test func diagramsAreDrawnFromFiguresAndFallBackToSource() throws {
        let markdown = "```mermaid\nflowchart LR\n    A --> B\n```"
        let source = try #require(document(markdown).mermaidSources.first)
        let figure = try MarkdownPDFRenderer.render(document("FigureStandIn"))

        let drawn = text(try pdf(markdown, figures: [source: figure]))
        #expect(drawn.contains("FigureStandIn"))
        #expect(!drawn.contains("flowchart LR"))
        #expect(text(try pdf(markdown)).contains("flowchart LR"))
        #expect(text(try pdf(markdown, figures: [source: Data("broken".utf8)])).contains("flowchart LR"))
    }
}
#endif
