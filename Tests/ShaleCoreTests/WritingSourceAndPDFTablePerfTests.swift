import CoreGraphics
import Foundation
import Testing
@testable import ShaleCore

struct WritingSourceAndPDFTablePerfTests {
    @Test func writingSourceLineForEachSupportsEarlyExitAndAllNewlineKinds() {
        let source = "a\nb\r\nc\rd\u{0085}e\u{2028}f\u{2029}g"
        let full = WritingSourceLine.read(source)
        #expect(full.map(\.text) == ["a", "b", "c", "d", "e", "f", "g"])

        var seen: [String] = []
        WritingSourceLine.forEach(in: source) { content, _, _, _ in
            seen.append(String(content))
            return seen.count < 3
        }
        #expect(seen == ["a", "b", "c"])
    }

    @Test func renumberListHandlesUnicodeLineSeparatorsAndEarlyReject() {
        // Pressing Enter inside an ordered list after U+2028 / CRLF renumbers cleanly.
        let source = "Intro\r\n1. One\r\n2. Two\r\n"
        let insertAt = ("Intro\r\n1. One\r\n" as NSString).length
        let edit = MarkdownWritingTools.renumberList(
            in: source,
            range: NSRange(location: insertAt, length: 0),
            replacement: "2. Middle\r\n"
        )
        #expect(edit?.applying(to: source) == "Intro\r\n1. One\r\n2. Middle\r\n3. Two\r\n")

        // Ordinary typing in prose mid-line fast-rejects without altering anything.
        let prose = "This is a long prose paragraph with no list marker at the start"
        let proseEdit = MarkdownWritingTools.renumberList(
            in: prose,
            range: NSRange(location: 30, length: 0),
            replacement: "x"
        )
        #expect(proseEdit == nil)
    }

    @Test func wikiLinksStreamingSkipsFencedAndNonLinkParagraphs() {
        let source = """
        First paragraph without links.

        ```
        [[IgnoredInFence]]
        ```

        Second paragraph with [[Alpha]] and
        [[Beta|Display]] across lines.

        Third plain paragraph.
        """
        let links = WikiLink.parse(source)
        #expect(links.map(\.target) == ["Alpha", "Beta"])
        let ns = source as NSString
        #expect(ns.substring(with: links[0].range) == "[[Alpha]]")
        #expect(ns.substring(with: links[1].range) == "[[Beta|Display]]")
    }

    @Test func pdfTableColumnWidthsHandlesEmptyAndSqueezedCells() {
        let table = PDFTable(rows: [
            [NSAttributedString(string: ""), NSAttributedString(string: "Header")],
            [NSAttributedString(string: "Short"), NSAttributedString(string: "A much longer cell value")],
        ])
        let wide = table.columnWidths(total: 500)
        #expect(wide.count == 2)
        #expect(wide[0] >= 40)
        #expect(wide[1] > wide[0])

        let squeezed = table.columnWidths(total: 100)
        #expect(squeezed.count == 2)
        #expect(abs((squeezed[0] + squeezed[1]) - 100) < 0.01)
    }
}
