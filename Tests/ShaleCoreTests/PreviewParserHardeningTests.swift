import Foundation
import Testing
@testable import ShaleCore

@Suite("Preview parser hardening")
struct PreviewParserHardeningTests {
    private func segments(_ markdown: String) -> [PreviewSegment] {
        PreviewSegmenter.sections(markdown: markdown, headings: []).first?.segments ?? []
    }

    // MARK: - AlertParser

    @Test("AlertParser reads CRLF documents line by line")
    func alertParserHandlesCRLF() {
        let source = "> [!NOTE]\r\n> Body line\r\n\r\nAfter\r\n"
        #expect(AlertParser.parse(source) == [
            GitHubAlert(kind: .note, body: "Body line", startLine: 1, endLine: 2)
        ])
    }

    @Test("AlertParser only honors a marker on the first line of a blockquote")
    func alertMarkerMustOpenTheQuote() {
        #expect(AlertParser.parse("> Intro\n> [!NOTE]\n> Body").isEmpty)
        #expect(AlertParser.parse("> [!BOGUS]\n> [!NOTE]\n> Body").isEmpty)
        #expect(AlertParser.parse("> Intro\n\n> [!NOTE]\n> Body") == [
            GitHubAlert(kind: .note, body: "Body", startLine: 3, endLine: 4)
        ])
    }

    @Test("AlertParser accepts case variants and rejects unknown kinds and trailing text")
    func alertHeaderVariants() {
        #expect(AlertParser.parse("> [!tip]  \n> Body") == [
            GitHubAlert(kind: .tip, body: "Body", startLine: 1, endLine: 2)
        ])
        #expect(AlertParser.parse("> [!NOTE]") == [
            GitHubAlert(kind: .note, body: "", startLine: 1, endLine: 1)
        ])
        #expect(AlertParser.parse("> [!WARNING]\n> Body\nTrailing") == [
            GitHubAlert(kind: .warning, body: "Body", startLine: 1, endLine: 2)
        ])
        #expect(AlertParser.parse("> [!BOGUS]\n> Body").isEmpty)
        #expect(AlertParser.parse("> [!NOTE] extra\n> Body").isEmpty)
        #expect(AlertParser.parse("> > [!NOTE]\n> > Body").isEmpty)
        #expect(AlertParser.parse("").isEmpty)

        #expect(AlertParser.matchAlertHeader(" [!Caution]\t") == .caution)
        #expect(AlertParser.matchAlertHeader("[!]") == nil)
        #expect(AlertParser.matchAlertHeader("[!") == nil)
        #expect(AlertParser.matchAlertHeader("") == nil)
    }

    // MARK: - PreviewSegmenter

    @Test("PreviewSegmenter renders alerts and Mermaid fences in CRLF documents")
    func segmenterHandlesCRLFAlertsAndMermaid() {
        let alert = "> [!NOTE]\r\n> Body line\r\n\r\nAfter\r\n"
        #expect(segments(alert) == [
            .alert(GitHubAlert(kind: .note, body: "Body line", startLine: 1, endLine: 2)),
            .markdown("\r\nAfter\r\n")
        ])

        let diagram = "```mermaid\r\ngraph TD\r\n```\r\n"
        #expect(segments(diagram) == [
            .mermaid(body: "graph TD\r", source: "```mermaid\r\ngraph TD\r\n```\r")
        ])
    }

    @Test("PreviewSegmenter does not treat triple-backtick inline code as an opening fence")
    func segmenterIgnoresBacktickInfoStrings() {
        let source = "```js``` is inline\n\n- [ ] Task\n"
        #expect(segments(source) == [
            .markdown("```js``` is inline\n"),
            .taskList([PreviewTaskRow(index: 0, lineNumber: 3, isChecked: false, text: "Task", indentLevel: 0)])
        ])
    }

    @Test("PreviewSegmenter matches fence characters and lengths")
    func segmenterFenceMatching() {
        let shorterClose = "````\n```\n- [ ] x\n````\n- [ ] y"
        #expect(segments(shorterClose) == [
            .markdown("````\n```\n- [ ] x\n````"),
            .taskList([PreviewTaskRow(index: 0, lineNumber: 5, isChecked: false, text: "y", indentLevel: 0)])
        ])

        let tildeDiagram = "~~~mermaid\n```\nA-->B\n~~~~"
        #expect(segments(tildeDiagram) == [
            .mermaid(body: "```\nA-->B", source: "~~~mermaid\n```\nA-->B\n~~~~")
        ])

        let unterminated = "```mermaid\ngraph TD"
        #expect(segments(unterminated) == [
            .mermaid(body: "graph TD", source: "```mermaid\ngraph TD")
        ])
    }

    @Test("PreviewSegmenter keeps a quote whose marker is not on its first line as Markdown")
    func segmenterLeavesLateMarkersInQuote() {
        let source = "> Intro\n> [!NOTE]\n> Body"
        #expect(segments(source) == [
            .markdown(source)
        ])
    }

    @Test("PreviewSegmenter clamps stale heading lines and keeps section identifiers stable")
    func segmenterHeadingBoundsAndIdentifiers() throws {
        let stale = OutlineHeading(level: 1, title: "X", slug: "x", lineNumber: 99)
        let clamped = PreviewSegmenter.sections(markdown: "a\nb", headings: [stale])
        try #require(clamped.count == 2)
        #expect(clamped.map(\.id) == ["preamble", "99-x"])
        #expect(clamped[0].segments == [.markdown("a\nb")])
        #expect(clamped[1].headingMarkdown == nil)
        #expect(clamped[1].segments.isEmpty)

        let zero = OutlineHeading(level: 1, title: "X", slug: "x", lineNumber: 0)
        let fromStart = PreviewSegmenter.sections(markdown: "a\nb", headings: [zero])
        try #require(fromStart.count == 1)
        #expect(fromStart[0].headingMarkdown == "a")
        #expect(fromStart[0].segments == [.markdown("b")])

        let document = Array(repeating: "Plain line", count: 5_000).joined(separator: "\n")
        #expect(segments(document) == [.markdown(document)])
        #expect(
            PreviewSegmenter.sections(markdown: document, headings: [])
                == PreviewSegmenter.sections(markdown: document, headings: [])
        )
    }

    // MARK: - Table tab navigation

    @Test("Tab in the last header cell of a header-only table falls through in place")
    func tabInHeaderOnlyTable() throws {
        let source = "| A | B |\n| --- | --- |"
        let caret = (source as NSString).range(of: "B").location
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: caret, length: 0)))
        let result = try #require(edit.applying(to: source))
        #expect(result == "| A   | B   |\n| --- | --- |")
        #expect(edit.fallsThrough)
        #expect(edit.selection.location == (result as NSString).range(of: "B").location)
    }

    @Test("Tab accepts short GFM delimiter cells such as :-: and -:")
    func tabWithShortDelimiterRow() throws {
        let source = "| A | B |\n|:-:|-:|\n| 1 | 2 |"
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 2, length: 0)))
        let result = try #require(edit.applying(to: source))
        #expect(result == "| A     | B    |\n| :---: | ---: |\n| 1     | 2    |")
        #expect(!edit.fallsThrough)
        #expect(edit.selection.location == (result as NSString).range(of: "B").location)
    }

    @Test("Tab moves from a single-column header into the first body row")
    func tabInSingleColumnTable() throws {
        let source = "| A |\n| --- |\n| 1 |"
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 2, length: 0)))
        let result = try #require(edit.applying(to: source))
        #expect(result == "| A   |\n| --- |\n| 1   |")
        #expect(!edit.fallsThrough)
        #expect(edit.selection.location == (result as NSString).range(of: "1").location)
    }

    @Test("Tab leaves malformed, fenced, and non-table text alone")
    func tabOutsideWellFormedTables() {
        func tab(_ source: String, at location: Int) -> MarkdownEdit? {
            MarkdownWritingTools.tabInTable(source, selection: NSRange(location: location, length: 0))
        }
        #expect(tab("| A | B |\n| --- |\n| 1 | 2 |", at: 2) == nil)
        #expect(tab("| A | B |\n| --- | --- |\n| 1 | 2 |", at: 12) == nil)
        #expect(tab("```\n| A | B |\n| --- | --- |\n```", at: 6) == nil)
        #expect(tab("plain text", at: 3) == nil)
        #expect(tab("", at: 0) == nil)
        #expect(tab("|", at: 0) == nil)
        #expect(tab("||\n||", at: 1) == nil)
        #expect(tab("| A |", at: 99) == nil)
        #expect(MarkdownWritingTools.tabInTable("| A | B |\n| --- | --- |", selection: NSRange(location: 2, length: 1)) == nil)
    }

    @Test("Tab never traps at any caret position in small or ragged tables")
    func tabSurvivesEveryCaretPosition() {
        for source in ["| a |\n|-|", "a|b\n-|-\n|", "||\n||", "| 😀 | b |\n| - | - |", "|\n|\n|"] {
            for location in 0...source.utf16.count {
                let selection = NSRange(location: location, length: 0)
                if let edit = MarkdownWritingTools.tabInTable(source, selection: selection) {
                    #expect(edit.applying(to: source) != nil)
                }
            }
        }
    }

    // MARK: - PreviewParser

    @Test("PreviewParser survives empty, truncated, and mid-construct input")
    func parserSurvivesTruncatedInput() {
        let inputs = [
            "", "\n", "\r\n", "\r", "a", "$", "$$", "$$$", "$$$$", "$$\n$$", "$$\n", "\\$", "$\\", "`$",
            "> $$", "> $$\n> x", "- [", "- [ ", "- [x", "- [x]", "1. [ ]", "|", "| a |\n|", "```", "~~~",
            "```mermaid", "> ```mermaid", "😀$😀$", "$a$1", "\t$x$\t", "> [!", "> [!]", "> [!NOTE", "[!NOTE]",
            "$$a$$\r\n$$\r\nb\r\n$$"
        ]
        for input in inputs {
            #expect(PreviewParser.parse(input) == PreviewParser.parse(input))
            #expect(PreviewSegmenter.sections(markdown: input, headings: []).count == 1)
            #expect(AlertParser.parse(input).count <= 1)
        }
        #expect(PreviewParser.parse("").isEmpty)
        #expect(PreviewParser.parse("\r\n").isEmpty)
        #expect(PreviewParser.parse("$") == [.paragraph([.text("$")])])
        #expect(PreviewParser.parse("$$") == [.paragraph([.text("$$")])])
    }

    @Test("Currency, escaped dollars, and empty display delimiters stay literal")
    func literalDollars() {
        #expect(PreviewParser.parse("It costs $5 and $10.") == [.paragraph([.text("It costs $5 and $10.")])])
        #expect(PreviewParser.parse("Keep \\$x\\$ here") == [.paragraph([.text("Keep $x$ here")])])
        #expect(PreviewParser.parse("$$\n$$") == [.paragraph([.text("$$"), .softBreak, .text("$$")])])
    }

    @Test("Display math and heading math are extracted")
    func displayAndHeadingMath() {
        #expect(PreviewParser.parse("$$\nx\n$$") == [.displayMath(body: "x", source: "$$\nx\n$$")])
        #expect(PreviewParser.parse("# Area $x^2$") == [
            .heading(level: 1, content: [.text("Area "), .math(body: "x^2", source: "$x^2$")])
        ])
    }

    @Test("Fenced and indented code keep dollars and inner fence markers literal")
    func codeBlocksStayLiteral() {
        func codeBody(_ source: String) -> String? {
            let blocks = PreviewParser.parse(source)
            guard blocks.count == 1, case .code(let body, _) = blocks[0] else { return nil }
            return body
        }
        #expect(codeBody("~~~tex\n$a$ and $$b$$\n~~~") == "$a$ and $$b$$\n")
        #expect(codeBody("```\n~~~\n```") == "~~~\n")
        #expect(codeBody("````\n```\ncode\n````") == "```\ncode\n")
        #expect(codeBody("    $a$") == "$a$\n")
        #expect(codeBody("~~~\nopen")?.trimmingCharacters(in: .newlines) == "open")
    }

    @Test("Alert markers need a known kind on the first line of the quote")
    func parserAlertEdges() {
        #expect(PreviewParser.parse("> [!TIP]") == [.alert(.tip, [])])
        #expect(PreviewParser.parse("> [!note]\n> Body") == [.alert(.note, [.paragraph([.text("Body")])])])
        #expect(PreviewParser.parse("> [!BOGUS]\n> Text") == [
            .quote([.paragraph([.text("[!BOGUS]"), .softBreak, .text("Text")])])
        ])
        #expect(PreviewParser.parse("> Intro\n> [!NOTE]") == [
            .quote([.paragraph([.text("Intro"), .softBreak, .text("[!NOTE]")])])
        ])
    }

    @Test("Tables pad short rows, drop extra cells, and unescape pipes")
    func parserTableShapes() throws {
        let blocks = PreviewParser.parse("| A \\| B | C |\n| :-: | --: |\n| 1 |\n| 1 | 2 | 3 |")
        try #require(blocks.count == 1)
        guard case .table(let table) = blocks[0] else {
            Issue.record("Expected a table, got \(blocks)")
            return
        }
        #expect(table.alignments == [.center, .right])
        #expect(table.header == [[.text("A | B")], [.text("C")]])
        #expect(table.rows == [[[.text("1")], []], [[.text("1")], [.text("2")]]])
    }

    @Test("Header-only tables parse and a mismatched delimiter row is not a table")
    func parserTableBoundaries() {
        let headerOnly = PreviewParser.parse("A | B\n--- | ---")
        if headerOnly.count == 1, case .table(let table) = headerOnly[0] {
            #expect(table.header == [[.text("A")], [.text("B")]])
            #expect(table.rows.isEmpty)
            #expect(table.alignments.count == 2)
            #expect(table.alignments.allSatisfy { $0 == nil })
        } else {
            Issue.record("Expected a header-only table, got \(headerOnly)")
        }

        let mismatched = PreviewParser.parse("| A | B |\n| --- |\n| 1 | 2 |")
        #expect(!mismatched.contains {
            if case .table = $0 { return true }
            return false
        })
    }
}
