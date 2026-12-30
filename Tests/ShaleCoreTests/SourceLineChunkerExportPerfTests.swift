import Foundation
import Testing
@testable import ShaleCore

@Suite("SourceLine, Chunker, and Export Hot Paths")
struct SourceLineChunkerExportPerfTests {
    @Test("MarkdownSourceLine.split computes exact UTF-16 ranges across ASCII, BMP, astral emoji, LF, and CRLF")
    func testMarkdownSourceLineUTF16Exactness() {
        let samples = [
            "",
            "\n",
            "\r\n",
            "alpha\nbeta\ngamma",
            "alpha\r\nbeta\r\ngamma\r\n",
            "# Café ☕\r\nFeather 🪶 and flag 🇺🇸\nPlain ASCII tail\r\n",
            "Trailing CR without LF\r\nNext\r"
        ]

        for sample in samples {
            let lines = MarkdownSourceLine.split(sample)
            let nsString = sample as NSString
            for line in lines {
                let extracted = nsString.substring(with: line.utf16Range)
                #expect(extracted == String(line.content))
            }
        }
    }

    @Test("HTMLCommentBlock zero-alloc UTF-8 scanner matches CommonMark indentation and inline/multi-line closing rules")
    func testHTMLCommentBlockUTF8Scanner() {
        var tracker = HTMLCommentBlock()
        #expect(tracker.consume("    <!-- four spaces is indented code, not comment -->"[...]) == false)
        #expect(tracker.consume("   <!-- single-line comment -->"[...]) == true)
        #expect(tracker.consume("Normal paragraph after single-line comment"[...]) == false)

        #expect(tracker.consume("<!-- multi-line start"[...]) == true)
        #expect(tracker.consume("    indented body inside open comment"[...]) == true)
        #expect(tracker.consume("end with --> trailing text"[...]) == true)
        #expect(tracker.consume("Outside again"[...]) == false)

        // Degenerate `<!-->` closes immediately on the opening line.
        #expect(tracker.consume("<!-->"[...]) == true)
        #expect(tracker.consume("After degenerate comment"[...]) == false)
    }

    @Test("MarkdownChunker streaming slice splitter preserves exact chunk boundaries, CRLF bytes, and definition detection")
    func testMarkdownChunkerStreamingAndDefinitions() {
        let prose = (0..<260).map { "Line \($0) with [inline](https://example.com) text" }.joined(separator: "\n")
            + "\n\n"
            + (0..<260).map { "Second section \($0)" }.joined(separator: "\n")
        let chunks = MarkdownChunker.chunks(for: prose, maxLines: 180)
        #expect(chunks.count > 1)
        #expect(chunks.joined(separator: "\n") == prose)

        let exactTrailingNewline = Array(repeating: "word", count: 200).joined(separator: "\n") + "\n"
        let exactChunks = MarkdownChunker.chunks(for: exactTrailingNewline, maxLines: 200)
        #expect(exactChunks.count == 2)
        #expect(exactChunks.joined(separator: "\n") == exactTrailingNewline)

        // Unicode reference definition keeps document whole.
        let withUnicodeDef = prose + "\n\n  [création-ref]: https://example.com/fr"
        #expect(MarkdownChunker.chunks(for: withUnicodeDef, maxLines: 180) == [withUnicodeDef])

        // `[]:` edge case matches `body.first == "[" && body.contains("]:")`
        let emptyBracketDef = prose + "\n[]: https://example.com"
        #expect(MarkdownChunker.chunks(for: emptyBracketDef, maxLines: 180) == [emptyBracketDef])

        // Non-leading `[id]:` inside prose must NOT be treated as a reference definition.
        let inlineColonAfterBracket = prose + "\nParagraph mentioning [note]: inline text"
        #expect(MarkdownChunker.chunks(for: inlineColonAfterBracket, maxLines: 180).count > 1)
    }

    @Test("MarkdownExportDocument.isMermaid and nested mermaidSources handle case, attributes, and deep nesting")
    func testMermaidDetectionAndNestedCollection() {
        #expect(MarkdownExportDocument.isMermaid(nil) == false)
        #expect(MarkdownExportDocument.isMermaid("") == false)
        #expect(MarkdownExportDocument.isMermaid("mermaid") == true)
        #expect(MarkdownExportDocument.isMermaid("  MeRmAiD   theme=dark ") == true)
        #expect(MarkdownExportDocument.isMermaid("mermaidjs") == false)

        let doc = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        # Architecture

        > [!NOTE]
        > ```MERMAID
        > graph TD
        >   A --> B
        > ```

        - Item 1
          ```mermaid title="Flow"
          sequenceDiagram
            Alice->>Bob: Hi
          ```
        """))
        #expect(doc.mermaidSources.count == 2)
    }
}
