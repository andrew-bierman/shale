import Foundation
import Testing
@testable import ShaleCore

@Suite("ShaleCore")
struct ShaleCoreTests {
    @Test("MarkdownDocument stores and mutates UTF-8 text")
    func markdownDocumentRoundtrip() {
        var doc = MarkdownDocument(text: "# Hello\n\nBody")
        #expect(doc.text == "# Hello\n\nBody")
        doc.text += "\n- [ ] Task"
        #expect(doc.text.contains("- [ ] Task"))
    }

    @Test("A source change invalidates a queued heading even when the outline stays identical")
    func headingSourceRevision() {
        var document = MarkdownDocument(text: "# Setup\nFirst\n# Setup\nSecond")
        let oldVersion = document.sourceRevision
        let identity = document.identity
        let headings = OutlineParser.parse(document.text)

        document.text = "# Setup\nSecond\n# Setup\nFirst"

        #expect(OutlineParser.parse(document.text) == headings)
        #expect(document.identity == identity)
        #expect(document.sourceRevision != oldVersion)
        #expect(MarkdownDocument(text: document.text).identity != identity)
    }

    @Test("OutlineParser extracts headings, deduplicates slugs, and skips code fences")
    func outlineParserExtractsHeadings() {
        let md = """
        # Shale Guide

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
        #expect(headings[0] == OutlineHeading(level: 1, title: "Shale Guide", slug: "shale-guide", lineNumber: 1))
        #expect(headings[1] == OutlineHeading(level: 2, title: "Features", slug: "features", lineNumber: 8))
        #expect(headings[2] == OutlineHeading(level: 3, title: "Details", slug: "details", lineNumber: 9))
        #expect(headings[3] == OutlineHeading(level: 2, title: "Features", slug: "features-1", lineNumber: 10))
        #expect(headings[4] == OutlineHeading(level: 6, title: "Deepest", slug: "deepest", lineNumber: 11))
    }

    @Test("Duplicate outline headings reveal the original UTF-16 line under LF and CRLF")
    func duplicateHeadingSourceRange() throws {
        for newline in ["\n", "\r\n"] {
            let before = ["# Overview", "🙂", "## Setup", "", ""].joined(separator: newline)
            let source = before + "## Setup" + newline
            let headings = OutlineParser.parse(source)
            #expect(headings.map(\.lineNumber) == [1, 3, 5])
            let second = try #require(headings.first(where: { $0.slug == "setup-1" }))
            let range = try #require(OutlineParser.sourceRange(for: second, in: source))
            #expect(range.location == before.utf16.count)
            #expect((source as NSString).substring(with: range) == "## Setup")
        }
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

    @Test("Split preview task targeting preserves line endings and Unicode",
          arguments: ["\n", "\r\n"])
    func taskStateRangeMatchesPreviewLine(ending: String) throws {
        let source = "Lead 📝\u{2028}- [ ] decoy\(ending)- [ ] target\(ending)+ [X] done\(ending)"
        let expected = "Lead 📝\u{2028}- [ ] decoy\(ending)- [x] target\(ending)+ [X] done\(ending)"
        let tasks = TaskListEditor.parse(source)
        #expect(tasks.map(\.lineNumber) == [2, 3])
        #expect(tasks.map(\.text) == ["target", "done"])

        let task = try #require(tasks.first)
        let range = try #require(TaskListEditor.taskStateRange(in: source, onLine: task.lineNumber))
        let edited = (source as NSString).replacingCharacters(in: range, with: "x")
        #expect(edited.utf8.elementsEqual(expected.utf8))
        #expect(TaskListEditor.toggleTask(in: source, at: task.index).utf8.elementsEqual(expected.utf8))
    }

    @Test("Deferred task targeting follows a shifted checkbox",
          arguments: ["\n", "\r\n"])
    func deferredTaskRangeFollowsUniqueTarget(ending: String) throws {
        let original = "- [ ] target\(ending)"
        let current = "- [ ] decoy\(ending)📝\(ending)- [ ] target\(ending)"
        let expected = "- [ ] decoy\(ending)📝\(ending)- [x] target\(ending)"
        let task = try #require(TaskListEditor.parse(original).first)
        let range = try #require(TaskListEditor.taskStateRange(for: task, renderedIn: original, current: current))
        let edited = (current as NSString).replacingCharacters(in: range, with: "x")
        #expect(edited.utf8.elementsEqual(expected.utf8))
    }

    @Test("Deferred task targeting cannot follow a title to a different row",
          arguments: ["\n", "\r\n"])
    func deferredTaskRangeRejectsTransferredTitle(ending: String) throws {
        let original = "# First\(ending)- [ ] target\(ending)# Second\(ending)- [ ] decoy\(ending)"
        let committed = "# First\(ending)- [ ] renamed\(ending)# Second\(ending)- [ ] target\(ending)"
        let task = try #require(TaskListEditor.parse(original).first)
        let range = TaskListEditor.taskStateRange(for: task, renderedIn: original, current: committed)
        let result = range.map { (committed as NSString).replacingCharacters(in: $0, with: "x") } ?? committed
        #expect(range == nil)
        #expect(result.utf8.elementsEqual(committed.utf8))
    }

    @Test("Deferred task targeting preserves an untouched row before an edit")
    func deferredTaskRangeKeepsUntouchedPrefix() throws {
        let original = "- [ ] target\n- [ ] before\n"
        let current = "- [ ] target\n- [ ] after\n"
        let task = try #require(TaskListEditor.parse(original).first)
        let range = try #require(TaskListEditor.taskStateRange(for: task, renderedIn: original, current: current))
        #expect((current as NSString).replacingCharacters(in: range, with: "x") == "- [x] target\n- [ ] after\n")
    }

    @Test("Unchanged Markdown keeps the clicked duplicate's line")
    func deferredTaskRangeKeepsUnchangedDuplicate() throws {
        let original = "- [ ] target\n- [ ] target\n"
        let task = try #require(TaskListEditor.parse(original).last)
        let range = try #require(TaskListEditor.taskStateRange(for: task, renderedIn: original, current: original))
        #expect((original as NSString).replacingCharacters(in: range, with: "x") == "- [ ] target\n- [x] target\n")
    }

    @Test("Deferred tasks with an ambiguous or missing target are skipped")
    func deferredTaskRangeRejectsAmbiguousOrMissingTarget() throws {
        let original = "- [ ] target\n"
        let duplicate = "- [ ] target\n- [x] target\n"
        let task = try #require(TaskListEditor.parse(original).first)
        let duplicateTask = try #require(TaskListEditor.parse(duplicate).first)
        #expect(TaskListEditor.taskStateRange(for: task, renderedIn: original, current: duplicate) == nil)
        #expect(TaskListEditor.taskStateRange(for: duplicateTask, renderedIn: duplicate, current: original) == nil)
        #expect(TaskListEditor.taskStateRange(for: task, renderedIn: original, current: "- [ ] decoy\n") == nil)
        #expect(TaskListEditor.taskStateRange(for: task, renderedIn: original, current: "```\n- [ ] target\n```\n") == nil)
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

    @Test("indentList and outdentList adjust list indentation and preserve CRLF")
    func listIndentAndOutdent() throws {
        let md = "- First\r\n- Second\r\n1. Third\r\n"
        let indented = try #require(
            MarkdownWritingTools.indentList(in: md, selection: NSRange(location: 0, length: 16))
        )
        #expect(indented.applying(to: md) == "  - First\r\n  - Second\r\n1. Third\r\n")

        let singleIndent = try #require(
            MarkdownWritingTools.indentList(in: "- Item", selection: NSRange(location: 3, length: 0))
        )
        #expect(singleIndent.applying(to: "- Item") == "  - Item")
        #expect(singleIndent.selection == NSRange(location: 5, length: 0))

        let outdented = try #require(
            MarkdownWritingTools.outdentList(in: "  - Item", selection: NSRange(location: 5, length: 0))
        )
        #expect(outdented.applying(to: "  - Item") == "- Item")
        #expect(outdented.selection == NSRange(location: 3, length: 0))

        let tabOutdent = try #require(
            MarkdownWritingTools.outdentList(in: "\t- Tabbed", selection: NSRange(location: 1, length: 0))
        )
        #expect(tabOutdent.applying(to: "\t- Tabbed") == "- Tabbed")
        #expect(tabOutdent.selection == NSRange(location: 0, length: 0))

        #expect(MarkdownWritingTools.indentList(in: "Plain paragraph", selection: NSRange(location: 0, length: 0)) == nil)
        #expect(MarkdownWritingTools.outdentList(in: "- No indent", selection: NSRange(location: 0, length: 0)) == nil)
        #expect(MarkdownWritingTools.indentList(in: "```\n- Fenced\n```", selection: NSRange(location: 4, length: 8)) == nil)
    }

    @Test("toggleTask toggles single and multi-line checkboxes and skips fenced blocks")
    func toggleTaskSelection() throws {
        let single = "- [ ] Buy milk"
        let checked = try #require(MarkdownWritingTools.toggleTask(in: single, selection: NSRange(location: 6, length: 0)))
        #expect(checked.applying(to: single) == "- [x] Buy milk")
        #expect(checked.selection == NSRange(location: 6, length: 0))

        let multi = "* [X] Done\n+ [ ] Todo\nPlain\n"
        let toggled = try #require(
            MarkdownWritingTools.toggleTask(in: multi, selection: NSRange(location: 0, length: multi.utf16.count))
        )
        #expect(toggled.applying(to: multi) == "* [ ] Done\n+ [x] Todo\nPlain\n")

        #expect(MarkdownWritingTools.toggleTask(in: "```\n- [ ] Fenced\n```", selection: NSRange(location: 4, length: 10)) == nil)
        #expect(MarkdownWritingTools.toggleTask(in: "- Regular bullet", selection: NSRange(location: 0, length: 0)) == nil)
    }

    @Test("insertCallout inserts GitHub alerts at caret and wraps selections")
    func insertCalloutVariants() throws {
        let empty = ""
        let note = try #require(MarkdownWritingTools.insertCallout(.note, in: empty, selection: NSRange(location: 0, length: 0)))
        #expect(note.applying(to: empty) == "> [!NOTE]\n> ")
        #expect(note.selection == NSRange(location: 12, length: 0))

        let midLine = "Intro"
        let tip = try #require(MarkdownWritingTools.insertCallout(.tip, in: midLine, selection: NSRange(location: 5, length: 0)))
        #expect(tip.applying(to: midLine) == "Intro\n> [!TIP]\n> ")

        let body = "Line one\r\nLine two"
        let warning = try #require(
            MarkdownWritingTools.insertCallout(.warning, in: body, selection: NSRange(location: 0, length: body.utf16.count))
        )
        #expect(warning.applying(to: body) == "> [!WARNING]\r\n> Line one\r\n> Line two")

        let midSelection = try #require(
            MarkdownWritingTools.insertCallout(.note, in: "Say hello", selection: NSRange(location: 4, length: 5))
        )
        #expect(midSelection.applying(to: "Say hello") == "Say \n> [!NOTE]\n> hello")
    }

    @Test("Table editing helpers insert tables, rows, columns, and delete body rows")
    func tableEditingHelpers() throws {
        let inserted = try #require(
            MarkdownWritingTools.insertTable(columns: 2, rows: 1, in: "Intro", selection: NSRange(location: 5, length: 0))
        )
        let table = try #require(inserted.applying(to: "Intro"))
        #expect(table == "Intro\n| Header 1 | Header 2 |\n| -------- | -------- |\n|          |          |")

        let base = """
        | Name | Role |
        | :--- | ---: |
        | Ada  | Eng  |
        """
        let caretInBody = (base as NSString).range(of: "Ada").location
        let withRowBelow = try #require(
            MarkdownWritingTools.insertTableRow(in: base, selection: NSRange(location: caretInBody, length: 0), above: false)
        )
        let afterRowBelow = try #require(withRowBelow.applying(to: base))
        #expect(afterRowBelow == """
        | Name | Role |
        | :--- | ---: |
        | Ada  | Eng  |
        |      |      |
        """)

        let withRowAbove = try #require(
            MarkdownWritingTools.insertTableRow(in: base, selection: NSRange(location: caretInBody, length: 0), above: true)
        )
        #expect(withRowAbove.applying(to: base) == """
        | Name | Role |
        | :--- | ---: |
        |      |      |
        | Ada  | Eng  |
        """)

        let withCol = try #require(
            MarkdownWritingTools.insertTableColumn(in: base, selection: NSRange(location: caretInBody, length: 0), after: true)
        )
        #expect(withCol.applying(to: base) == """
        | Name | Header | Role |
        | :--- | ------ | ---: |
        | Ada  |        | Eng  |
        """)

        let deleted = try #require(
            MarkdownWritingTools.deleteTableRow(in: afterRowBelow, selection: NSRange(location: caretInBody, length: 0))
        )
        #expect(deleted.applying(to: afterRowBelow) == """
        | Name | Role |
        | :--- | ---: |
        |      |      |
        """)

        // Header and delimiter rows cannot be deleted.
        #expect(MarkdownWritingTools.deleteTableRow(in: base, selection: NSRange(location: 2, length: 0)) == nil)
        #expect(MarkdownWritingTools.insertTable(columns: 0, rows: 1, in: "", selection: NSRange(location: 0, length: 0)) == nil)
    }
}
