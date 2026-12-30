import Testing
@testable import ShaleCore

@Suite("PreviewSegmenter")
struct PreviewSegmenterTests {
    @Test("Splits headings, inline task lists, alerts, code blocks, and mermaid diagrams in order")
    func segmentsDocumentInOrder() {
        let markdown = """
        Intro line.

        # Acceptance checklist

        - [x] Agree on format
          - [ ] Nested task

        > [!WARNING]
        > Keep backups before testing.

        ```sh
        - [ ] Not a task inside code
        ```

        ```mermaid
        flowchart LR
            A --> B
        ```
        """
        let headings = OutlineParser.parse(markdown)
        let sections = PreviewSegmenter.sections(markdown: markdown, headings: headings)

        #expect(sections.count == 2)
        #expect(sections[0].anchorID == "preamble")
        #expect(sections[0].headingMarkdown == nil)
        #expect(sections[0].segments == [.markdown("Intro line.\n")])

        let mainSection = sections[1]
        #expect(mainSection.heading?.title == "Acceptance checklist")
        #expect(mainSection.headingMarkdown == "# Acceptance checklist")
        #expect(mainSection.segments.count == 4)
        #expect(mainSection.segments[0] == .taskList([
            PreviewTaskRow(index: 0, lineNumber: 5, isChecked: true, text: "Agree on format", indentLevel: 0),
            PreviewTaskRow(index: 1, lineNumber: 6, isChecked: false, text: "Nested task", indentLevel: 1),
        ]))
        #expect(mainSection.segments[1] == .alert(
            GitHubAlert(kind: .warning, body: "Keep backups before testing.", startLine: 8, endLine: 9)
        ))
        #expect(mainSection.segments[2] == .markdown("\n```sh\n- [ ] Not a task inside code\n```\n"))
        #expect(mainSection.segments[3] == .mermaid(
            body: "flowchart LR\n    A --> B",
            source: "```mermaid\nflowchart LR\n    A --> B\n```"
        ))
    }

    @Test("Handles bracket-free prose fast path, unsorted headings, and concurrent cached lookups")
    func handlesFastPathsAndConcurrentCaching() async {
        let proseOnly = """
        Opening paragraph without tasks or alerts.

        # Overview

        Pure prose body line one.
        Pure prose body line two.

        ## Details

        More prose content here.
        """
        let sortedHeadings = OutlineParser.parse(proseOnly)
        let reversedHeadings = Array(sortedHeadings.reversed())

        let expected = PreviewSegmenter.sections(markdown: proseOnly, headings: sortedHeadings)
        #expect(expected.count == 3)
        #expect(expected[0].anchorID == "preamble")
        #expect(expected[1].heading?.title == "Overview")
        #expect(expected[2].heading?.title == "Details")

        // Unsorted heading input must produce the exact same section list.
        #expect(PreviewSegmenter.sections(markdown: proseOnly, headings: reversedHeadings) == expected)

        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    PreviewSegmenter.sections(markdown: proseOnly, headings: sortedHeadings) == expected
                }
            }
            for await matched in group {
                #expect(matched)
            }
        }
    }

    @Test("Handles CRLF mermaid fences, uppercase language info, tab-indented tasks, and whitespace-only markdown gaps")
    func handlesCRLFMermaidTabsAndWhitespaceGaps() {
        let markdown = "   \t  \r\n# Section\r\n\r\n\t- [x] Tabbed task\r\n\r\n```MERMAID\r\ngraph TD\r\nA-->B\r\n```\r\n\r\n```mermaid-extra\r\nnot mermaid\r\n```"
        let headings = OutlineParser.parse(markdown)
        let sections = PreviewSegmenter.sections(markdown: markdown, headings: headings)

        #expect(sections.count == 1)
        #expect(sections[0].heading?.title == "Section")
        #expect(sections[0].segments.count == 3)
        #expect(sections[0].segments[0] == .taskList([
            PreviewTaskRow(index: 0, lineNumber: 4, isChecked: true, text: "Tabbed task", indentLevel: 1),
        ]))
        #expect(sections[0].segments[1] == .mermaid(
            body: "graph TD\r\nA-->B\r",
            source: "```MERMAID\r\ngraph TD\r\nA-->B\r\n```\r"
        ))
        guard case .markdown(let trailing) = sections[0].segments[2] else {
            Issue.record("Expected non-mermaid fence to remain markdown")
            return
        }
        #expect(trailing.contains("```mermaid-extra"))
    }
}
