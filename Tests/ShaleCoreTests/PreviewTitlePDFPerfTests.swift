import Foundation
import Testing
@testable import ShaleCore

@Suite("Preview Autolink, Streaming TitleExtractor, and PDF Table Perf")
struct PreviewTitlePDFPerfTests {
    @Test("PreviewParser zero-alloc autolink prefilter handles bare URLs, mixed-case WWW, emails, and plain prose")
    func previewAutolinkPrefilterParity() {
        let plain = PreviewParser.parse("Just prose with colons: time 12:30 and www without dot.")
        #expect(plain == [.paragraph([.text("Just prose with colons: time 12:30 and www without dot.")])])

        let withUpperWWW = PreviewParser.parse("Visit WWW.Example.com/docs or email hi@example.com or https://shale.app")
        guard case .paragraph(let spans) = withUpperWWW.first else {
            Issue.record("Expected paragraph block")
            return
        }
        let destinations = spans.compactMap { span -> String? in
            if case .link(let dest, _) = span { return dest }
            return nil
        }
        #expect(destinations.contains("http://WWW.Example.com/docs"))
        #expect(destinations.contains("mailto:hi@example.com"))
        #expect(destinations.contains("https://shale.app"))
    }

    @Test("TitleExtractor streaming reader resolves BOM, CRLF, frontmatter, unclosed frontmatter, and early H1")
    func streamingTitleExtractorParity() {
        let largeTail = String(repeating: "Body paragraph line without headings.\n", count: 400)

        let bomFrontmatter = "\u{FEFF}---\r\ntitle: \"Quarterly Plan\"\r\n---\r\n# Ignored H1\r\n" + largeTail
        #expect(TitleExtractor.extractFrontmatterTitle(from: bomFrontmatter) == "Quarterly Plan")
        #expect(
            TitleExtractor.resolveTitle(from: bomFrontmatter)
                == TitleExtractor.ResolvedTitle(title: "Quarterly Plan", source: .frontmatter)
        )

        let earlyH1 = "# Immediate Heading\n\n" + largeTail
        #expect(TitleExtractor.extractFrontmatterTitle(from: earlyH1) == nil)
        #expect(
            TitleExtractor.resolveTitle(from: earlyH1)
                == TitleExtractor.ResolvedTitle(title: "Immediate Heading", source: .atxHeading(level: 1))
        )

        let unclosedFrontmatter = "---\ntitle: Not Closed\n# Actual Body H1\n"
        #expect(TitleExtractor.extractFrontmatterTitle(from: unclosedFrontmatter) == nil)
        #expect(
            TitleExtractor.resolveTitle(from: unclosedFrontmatter)
                == TitleExtractor.ResolvedTitle(title: "Actual Body H1", source: .atxHeading(level: 1))
        )
    }

    @Test("MarkdownPDFRenderer exports multi-page repeating-header tables cleanly with single-pass framesetters")
    func pdfTableReuseRendersCleanly() throws {
        var rows = ["| Key | Description | Value |", "| :--- | :--- | ---: |"]
        for idx in 1...45 {
            rows.append("| Row \(idx) | Reusable CoreText framesetter cell content for row \(idx) | \(idx * 10) |")
        }
        let doc = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: rows.joined(separator: "\n")))
        let pdf = try MarkdownPDFRenderer.render(doc)
        #expect(pdf.count > 2_000)
        #expect(pdf.starts(with: Data("%PDF-".utf8)))
    }
}
