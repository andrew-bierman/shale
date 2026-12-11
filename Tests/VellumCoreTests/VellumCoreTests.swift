import Foundation
import Testing
@testable import VellumCore

@Suite("VellumCore")
struct VellumCoreTests {
    @Test("MarkdownDocument stores and mutates UTF-8 text")
    func markdownDocumentRoundtrip() {
        var doc = MarkdownDocument(text: "# Hello\n\nBody")
        #expect(doc.text == "# Hello\n\nBody")
        doc.text += "\n- [ ] Task"
        #expect(doc.text.contains("- [ ] Task"))
    }

    @Test("OutlineParser extracts headings, deduplicates slugs, and skips code fences")
    func outlineParserExtractsHeadings() {
        let md = """
        # Vellum Guide

        ```markdown
        # Not A Heading
        ## Also Ignored
        ```

        ## Features ##
        ### Details
        ## Features
        ###### Deepest
        ####### Too Deep
        """

        let headings = OutlineParser.parse(md)
        #expect(headings.count == 5)
        #expect(headings[0] == OutlineHeading(level: 1, title: "Vellum Guide", slug: "vellum-guide", lineNumber: 1))
        #expect(headings[1] == OutlineHeading(level: 2, title: "Features", slug: "features", lineNumber: 8))
        #expect(headings[2] == OutlineHeading(level: 3, title: "Details", slug: "details", lineNumber: 9))
        #expect(headings[3] == OutlineHeading(level: 2, title: "Features", slug: "features-1", lineNumber: 10))
        #expect(headings[4] == OutlineHeading(level: 6, title: "Deepest", slug: "deepest", lineNumber: 11))
    }

    @Test("TaskListEditor toggles checkboxes non-destructively and skips code blocks")
    func taskListEditorTogglesCleanly() {
        let md = """
        - [ ] First task
          * [x] Nested done
        ```
        - [ ] Inside fence
        ```
        + [ ] Third task
        """

        let items = TaskListEditor.parse(md)
        #expect(items.count == 3)
        #expect(items[0].isChecked == false)
        #expect(items[1].isChecked == true)
        #expect(items[2].isChecked == false)

        let toggledFirst = TaskListEditor.toggleTask(in: md, at: 0)
        #expect(toggledFirst.contains("- [x] First task"))
        #expect(toggledFirst.contains("  * [x] Nested done"))
        #expect(toggledFirst.contains("- [ ] Inside fence"))

        let toggledSecond = TaskListEditor.toggleTask(in: toggledFirst, onLine: 2)
        #expect(toggledSecond.contains("  * [ ] Nested done"))
        #expect(toggledSecond.contains("+ [ ] Third task"))
    }

    @Test("TaskListEditor preserves CRLF line endings")
    func taskListEditorPreservesCRLF() {
        let md = "- [ ] Alpha\r\n- [x] Beta\r\n"
        let updated = TaskListEditor.toggleTask(in: md, at: 0)
        #expect(updated == "- [x] Alpha\r\n- [x] Beta\r\n")
    }

    @Test("AlertParser extracts all five GitHub alert types")
    func alertParserExtractsAlerts() {
        let md = """
        > [!NOTE]
        > Useful context.

        > [!TIP]
        > Helpful shortcut.

        > [!IMPORTANT]
        > Key detail.

        > [!WARNING]
        > Watch out.

        > [!CAUTION]
        > Destructive action.
        """

        let alerts = AlertParser.parse(md)
        #expect(alerts.count == 5)
        #expect(alerts.map(\.kind) == [.note, .tip, .important, .warning, .caution])
        #expect(alerts[0].body == "Useful context.")
        #expect(alerts[4].body == "Destructive action.")
    }

    @Test("TitleExtractor prefers first H1 and falls back to filename or Untitled")
    func titleExtractorResolution() {
        let mdWithH1 = """
        ```md
        # Ignored
        ```
        # Real Title
        """
        let url = URL(fileURLWithPath: "/tmp/notes-draft.md")

        #expect(TitleExtractor.extractTitle(from: mdWithH1, fileURL: url) == "Real Title")
        #expect(TitleExtractor.extractTitle(from: "No heading here", fileURL: url) == "notes-draft")
        #expect(TitleExtractor.extractTitle(from: "No heading here", fileURL: nil) == "Untitled")
    }
}
