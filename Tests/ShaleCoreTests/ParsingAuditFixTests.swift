import Foundation
import Testing
@testable import ShaleCore

@Suite("Parsing Audit Fixes")
struct ParsingAuditFixTests {
    // MARK: - Line endings

    @Test("AlertParser reads CRLF documents the same as LF documents")
    func alertParserHandlesCRLF() {
        let expected = [GitHubAlert(kind: .note, body: "Body", startLine: 1, endLine: 2)]
        #expect(AlertParser.parse("> [!NOTE]\n> Body\n") == expected)
        #expect(AlertParser.parse("> [!NOTE]\r\n> Body\r\n") == expected)
    }

    @Test("PreviewSegmenter finds alerts, tasks, and Mermaid fences in CRLF documents")
    func segmenterHandlesCRLF() {
        let lines = [
            "# Title", "", "> [!NOTE]", "> Body", "", "- [ ] one", "",
            "```mermaid", "graph TD", "```", "",
        ]
        let lf = lines.joined(separator: "\n")
        let crlf = lines.joined(separator: "\r\n")
        let lfSections = PreviewSegmenter.sections(markdown: lf, headings: OutlineParser.parse(lf))
        let crlfSections = PreviewSegmenter.sections(markdown: crlf, headings: OutlineParser.parse(crlf))

        #expect(crlfSections == lfSections)
        #expect(crlfSections.count == 1)
        #expect(crlfSections.first?.headingMarkdown == "# Title")
        #expect(segments(in: crlfSections) == [
            .alert(GitHubAlert(kind: .note, body: "Body", startLine: 3, endLine: 4)),
            .taskList([PreviewTaskRow(index: 0, lineNumber: 6, isChecked: false, text: "one", indentLevel: 0)]),
            .mermaid(body: "graph TD", source: "```mermaid\ngraph TD\n```"),
        ])
    }

    @Test("PreviewSegmenter detects a CRLF Mermaid fence without headings")
    func segmenterDetectsCRLFMermaid() {
        let sections = PreviewSegmenter.sections(markdown: "```mermaid\r\ngraph TD\r\n```\r\n", headings: [])
        #expect(sections.count == 1)
        #expect(segments(in: sections) == [
            .mermaid(body: "graph TD", source: "```mermaid\ngraph TD\n```"),
        ])
    }

    @Test("MarkdownSourceLine strips CRLF but keeps a lone trailing carriage return")
    func sourceLineSplit() {
        let contents = MarkdownSourceLine.split("a\r\nb\n\nc\r").map { String($0.content) }
        #expect(contents == ["a", "b", "", "c\r"])
    }

    // MARK: - Outline

    @Test("OutlineParser ignores a leading byte order mark")
    func outlineIgnoresByteOrderMark() {
        #expect(OutlineParser.parse("\u{FEFF}# Title\n") == [
            OutlineHeading(level: 1, title: "Title", slug: "title", lineNumber: 1),
        ])
        #expect(OutlineParser.parse("# A\n\u{FEFF}# B").map(\.title) == ["A"])
    }

    @Test("Slugs keep underscores like GitHub anchors")
    func slugKeepsUnderscores() {
        #expect(OutlineParser.slugify("snake_case API") == "snake_case-api")
        #expect(OutlineParser.parse("# snake_case API").map(\.slug) == ["snake_case-api"])
        #expect(OutlineParser.slugify("Café & tea") == "café--tea")
    }

    @Test("OutlineParser applies the ATX heading rules")
    func outlineATXRules() {
        let headings = OutlineParser.parse(
            "#NoSpace\n#\n# \n ### Indented ###\n    # Code\n####### Seven\n#\tTab"
        )
        #expect(headings.count == 2)
        #expect(headings.map(\.level) == [3, 1])
        #expect(headings.map(\.title) == ["Indented", "Tab"])
        #expect(headings.map(\.lineNumber) == [4, 7])
    }

    // MARK: - Fences

    @Test("A backtick run with backticks in its info string is not a fence")
    func inlineTripleBacktickIsNotAFence() {
        let markdown = "```a``` inline\n- [ ] task"
        let sections = PreviewSegmenter.sections(markdown: markdown, headings: OutlineParser.parse(markdown))
        #expect(sections.count == 1)
        #expect(segments(in: sections) == [
            .markdown("```a``` inline"),
            .taskList([PreviewTaskRow(index: 0, lineNumber: 2, isChecked: false, text: "task", indentLevel: 0)]),
        ])
    }

    @Test("Mermaid is detected from the first word of the info string")
    func mermaidInfoStringWithAttributes() {
        let markdown = "```mermaid theme=dark\ngraph TD\n```"
        let sections = PreviewSegmenter.sections(markdown: markdown, headings: [])
        #expect(segments(in: sections) == [
            .mermaid(body: "graph TD", source: "```mermaid theme=dark\ngraph TD\n```"),
        ])
    }

    @Test("An unclosed Mermaid fence still becomes a Mermaid segment")
    func unclosedMermaidFence() {
        let sections = PreviewSegmenter.sections(markdown: "```mermaid\ngraph TD", headings: [])
        #expect(segments(in: sections) == [
            .mermaid(body: "graph TD", source: "```mermaid\ngraph TD"),
        ])
    }

    // MARK: - Alerts

    @Test("An alert marker must be the first line of its blockquote")
    func alertMarkerMustStartQuote() {
        #expect(AlertParser.parse("> intro\n> [!NOTE]\n> body").isEmpty)
        #expect(AlertParser.parse("> intro\n\n> [!NOTE]\n> body") == [
            GitHubAlert(kind: .note, body: "body", startLine: 3, endLine: 4),
        ])
    }

    @Test("AlertParser keeps blank quote lines and accepts lowercase and empty alerts")
    func alertBodiesAndLineRanges() {
        let alerts = AlertParser.parse("> [!note]\n> a\n>\n> b\nplain\n> [!TIP]")
        #expect(alerts == [
            GitHubAlert(kind: .note, body: "a\n\nb", startLine: 1, endLine: 4),
            GitHubAlert(kind: .tip, body: "", startLine: 6, endLine: 6),
        ])
    }

    // MARK: - Export and document

    @Test("HTML export puts the task checkbox inside the item's first paragraph")
    func htmlTaskMarkerIsInline() throws {
        let html = try renderHTML("- [x] Done\n- [ ] Todo\n- Plain\n")
        #expect(html.contains("<li><p><input type=\"checkbox\" disabled checked> Done</p></li>"))
        #expect(html.contains("<li><p><input type=\"checkbox\" disabled> Todo</p></li>"))
        #expect(html.contains("<li><p>Plain</p></li>"))
        #expect(!html.contains("<li>[x]"))
        #expect(!html.contains("<li><input"))
    }

    @Test("HTML export keeps nested blocks after a task item's first paragraph")
    func htmlTaskItemWithNestedList() throws {
        let html = try renderHTML("- [x] Parent\n  - Child\n")
        #expect(html.contains(
            "<li><p><input type=\"checkbox\" disabled checked> Parent</p>\n<ul>\n<li><p>Child</p></li>\n</ul></li>"
        ))
    }

    @Test("MarkdownDocument equality is byte-exact")
    func documentEqualityIsByteExact() {
        let composed = MarkdownDocument(text: "\u{00E9}")
        let decomposed = MarkdownDocument(text: "e\u{0301}")
        #expect(composed != decomposed)
        #expect(composed == MarkdownDocument(text: "\u{00E9}"))
    }

    // MARK: - Wiki links

    @Test("WikiLink skips empty and bracketed targets")
    func wikiLinkTargets() {
        let links = WikiLink.parse("[[a]] [[ ]] [[b|c]] [[[d]]")
        #expect(links.map(\.target) == ["a", "b|c", "d"])
    }

    private func segments(in sections: [PreviewSection]) -> [PreviewSegment] {
        sections.flatMap(\.segments)
    }

    private func renderHTML(_ markdown: String) throws -> String {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        return try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))
    }
}
