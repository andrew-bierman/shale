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
}
