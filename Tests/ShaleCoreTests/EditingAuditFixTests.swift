import Foundation
import Testing
@testable import ShaleCore

@Suite("Editing audit fixes")
struct EditingAuditFixTests {
    private func formatted(
        _ action: MarkdownFormatAction,
        _ source: String,
        _ location: Int,
        _ length: Int
    ) -> (text: String?, caret: Int) {
        let edit = MarkdownFormatter.apply(action, to: source, selection: NSRange(location: location, length: length))
        return (edit.applying(to: source), edit.selection.location)
    }

    // MARK: - ShaleConfig

    @Test("Toolbar defaults to icon-only on init, missing key, null, wrong type, and invalid value")
    func toolbarModeStyleDefaultsToCompactIcons() throws {
        #expect(ShaleConfig().toolbarModeStyle == "Compact Icons")
        #expect(try ShaleConfig.decode(Data("{}".utf8)) == ShaleConfig())

        let null = try ShaleConfig.decode(Data(#"{"toolbarModeStyle":null}"#.utf8))
        #expect(null.toolbarModeStyle == "Compact Icons")

        let wrongType = try ShaleConfig.decode(Data(#"{"toolbarModeStyle":3,"theme":"Nord","fontSize":17}"#.utf8))
        #expect(wrongType.toolbarModeStyle == "Compact Icons")
        #expect(wrongType.theme == "Nord")
        #expect(wrongType.fontSize == 17)

        let invalid = try ShaleConfig.decode(Data(#"{"toolbarModeStyle":"Floating"}"#.utf8))
        #expect(invalid.toolbarModeStyle == "Floating")
        #expect(invalid.validate().map(\.key) == ["toolbarModeStyle"])
        #expect(invalid.sanitized().toolbarModeStyle == "Compact Icons")
        #expect(invalid.sanitized() == ShaleConfig())
    }

    @Test("A wrong-typed value falls back to that key's default without rejecting the config")
    func wrongTypedValuesDecodeLeniently() throws {
        let json = #"{"theme":"Nord","fontSize":"17","showOutlineByDefault":"yes","readingWidth":680,"contentPadding":32}"#
        let config = try ShaleConfig.decode(Data(json.utf8))
        let defaults = ShaleConfig()
        #expect(config.theme == "Nord")
        #expect(config.contentPadding == 32)
        #expect(config.fontSize == defaults.fontSize)
        #expect(config.showOutlineByDefault == defaults.showOutlineByDefault)
        #expect(config.readingWidth == defaults.readingWidth)
        #expect(config.validate().isEmpty)
    }

    @Test("Malformed JSON and non-object documents still throw")
    func malformedConfigStillThrows() {
        #expect(throws: (any Error).self) {
            _ = try ShaleConfig.decode(Data(#"{"theme": "Nord""#.utf8))
        }
        #expect(throws: (any Error).self) {
            _ = try ShaleConfig.decode(Data("[1, 2]".utf8))
        }
    }

    @Test("docs/config.schema.json matches the config's keys and toolbar default")
    func schemaMatchesConfig() throws {
        let schemaURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/config.schema.json")
        let schemaObject = try JSONSerialization.jsonObject(with: try Data(contentsOf: schemaURL))
        let schema = try #require(schemaObject as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        let toolbar = try #require(properties["toolbarModeStyle"] as? [String: Any])

        #expect(toolbar["default"] as? String == "Compact Icons")
        let allowed = try #require(toolbar["enum"] as? [String])
        #expect(Set(allowed) == Set(ShaleConfig.allowedToolbarModeStyles))

        let encodedObject = try JSONSerialization.jsonObject(with: try ShaleConfig().encodedJSON())
        let encoded = try #require(encodedObject as? [String: Any])
        #expect(Set(properties.keys) == Set(encoded.keys))
    }

    // MARK: - MarkdownFormatter

    @Test("List actions number and prefix CRLF lines and keep the caret before the line ending")
    func listActionsHandleCRLF() {
        let numbered = formatted(.numberedList, "First\r\nSecond", 0, 13)
        #expect(numbered.text == "1. First\r\n2. Second")

        let bullet = formatted(.bulletList, "Item\r\nNext", 0, 0)
        #expect(bullet.text == "- Item\r\nNext")
        #expect(bullet.caret == 6)
    }

    @Test("Code block keeps the closing fence on its own line for CRLF and LF documents")
    func codeBlockPreservesLineEndings() {
        let crlf = formatted(.codeBlock, "a\r\nb", 0, 0)
        #expect(crlf.text == "```\r\na\r\n```\r\nb")
        #expect(crlf.caret == 6)

        let lastLine = formatted(.codeBlock, "a\r\nb", 3, 0)
        #expect(lastLine.text == "a\r\n```\r\nb\r\n```")

        let lf = formatted(.codeBlock, "a\nb", 0, 0)
        #expect(lf.text == "```\na\n```\nb")
        #expect(lf.caret == 5)
    }

    @Test("Inline wrap keeps surrounding whitespace and line breaks outside the delimiters")
    func inlineWrapTrimsSelectionWhitespace() {
        let trailingNewline = formatted(.bold, "Hello\nWorld", 0, 6)
        #expect(trailingNewline.text == "**Hello**\nWorld")
        #expect(trailingNewline.caret == 7)

        #expect(formatted(.bold, " word ", 0, 6).text == " **word** ")

        // Whitespace-only and empty selections keep wrapping in place.
        #expect(formatted(.bold, "a   b", 1, 3).text == "a**   **b")
        let caret = formatted(.bold, "ab", 1, 0)
        #expect(caret.text == "a****b")
        #expect(caret.caret == 3)
    }

    @Test("Italic adds to and removes from bold text instead of stripping the bold markers")
    func italicRespectsBoldDelimiterRuns() {
        #expect(formatted(.italic, "**bold**", 2, 4).text == "***bold***")
        #expect(formatted(.italic, "***bold***", 3, 4).text == "**bold**")
        #expect(formatted(.italic, "**bold**", 0, 8).text == "***bold***")
        #expect(formatted(.italic, "***bold***", 0, 10).text == "**bold**")

        // Plain italic still toggles, including an empty `*|*` pair.
        #expect(formatted(.italic, "*it*", 1, 2).text == "it")
        #expect(formatted(.italic, "**", 1, 0).text == "")
        #expect(formatted(.bold, "***both***", 3, 4).text == "*both*")
    }

    @Test("List actions replace an existing list marker and skip blank lines")
    func listActionsReplaceMarkersAndSkipBlankLines() {
        #expect(formatted(.taskList, "- Item", 0, 0).text == "- [ ] Item")
        #expect(formatted(.bulletList, "- [ ] Item", 0, 0).text == "- Item")
        #expect(formatted(.bulletList, "- Item", 0, 0).text == "Item")
        #expect(formatted(.numberedList, "- A\n- B", 0, 7).text == "1. A\n2. B")

        #expect(formatted(.numberedList, "A\n\nB", 0, 4).text == "1. A\n\n2. B")
        #expect(formatted(.bulletList, "A\n\nB", 0, 4).text == "- A\n\n- B")
        #expect(formatted(.heading(2), "A\n\nB", 0, 4).text == "## A\n\n## B")

        // A lone blank line still receives the marker, and blockquotes keep quoting list lines.
        let empty = formatted(.bulletList, "", 0, 0)
        #expect(empty.text == "- ")
        #expect(empty.caret == 2)
        #expect(formatted(.blockquote, "- Item", 0, 0).text == "> - Item")
        #expect(formatted(.blockquote, "A\n\nB", 0, 4).text == "> A\n> \n> B")
    }

    @Test("Formatter edits use UTF-16 selections around emoji and insert the link placeholder")
    func formatterUTF16AndLinkPlaceholder() {
        #expect(formatted(.bold, "a😀b", 1, 2).text == "a**😀**b")

        let link = formatted(.link, "see docs", 4, 4)
        #expect(link.text == "see [docs](url)")
        #expect(link.caret == 14)

        // Out-of-bounds selections clamp to the document end.
        #expect(formatted(.bold, "ab", 99, 5).text == "ab****")
    }

    // MARK: - MarkdownStreamRepair

    @Test("Only a run of exactly two dollars opens display math")
    func tripleDollarIsNotDisplayMath() {
        #expect(MarkdownStreamRepair.repair("Rating: $$$") == "Rating: $$$")
        #expect(MarkdownStreamRepair.repair("Rating: $$$\n\nHello **wor") == "Rating: $$$\n\nHello **wor**")
        #expect(MarkdownStreamRepair.repair("Price $$$ then\n$$\nE") == "Price $$$ then\n$$\nE\n$$")
        #expect(MarkdownStreamRepair.repair("$$\nE = mc^2") == "$$\nE = mc^2\n$$")
    }

    // MARK: - EditorFolding

    @Test("A backtick run followed by more backticks is inline code, not a fence opener")
    func inlineBackticksDoNotOpenAFoldFence() {
        let regions = EditorFolding.regions(in: "# A\n```x``` text\n## B\nbody")
        #expect(regions.map(\.startLine) == [1, 3])
        #expect(regions.map(\.kind) == [FoldableRegion.Kind.heading(level: 1), .heading(level: 2)])

        let fenced = EditorFolding.regions(in: "```swift\ncode\n```")
        #expect(fenced.map(\.kind) == [FoldableRegion.Kind.codeFence(language: "swift")])
        #expect(fenced.first?.endLine == 3)
    }

    // MARK: - Tables

    @Test("Tab in the last header cell of a body-less table stays in that cell and falls through")
    func tabInLastCellOfBodylessTable() throws {
        let source = "| A | B |\n| --- | --- |"
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 6, length: 0)))
        #expect(edit.fallsThrough)
        let result = try #require(edit.applying(to: source))
        #expect(result == "| A   | B   |\n| --- | --- |")
        #expect(edit.selection.location == (result as NSString).range(of: "B").location)

        let aligned = try #require(MarkdownWritingTools.tabInTable(result, selection: NSRange(location: 8, length: 0)))
        #expect(aligned.fallsThrough)
        #expect(aligned.applying(to: result) == result)
        #expect(aligned.selection.location == 8)

        // The first header cell still advances to the next cell.
        let first = try #require(MarkdownWritingTools.tabInTable(result, selection: NSRange(location: 2, length: 0)))
        #expect(!first.fallsThrough)
        #expect(first.selection.location == 8)
    }

    // MARK: - InlineMarkdownStyler

    @Test("Triple emphasis styles its content as both bold and italic")
    func tripleEmphasisIsBoldAndItalic() {
        let runs = InlineMarkdownStyler.styleRuns(in: "***both***", activeSelection: NSRange(location: 0, length: 0))
        let boldRanges = runs.filter { $0.kind == .bold }.map(\.range)
        let italicRanges = runs.filter { $0.kind == .italic }.map(\.range)
        #expect(boldRanges == [NSRange(location: 2, length: 5)])
        #expect(italicRanges == [NSRange(location: 3, length: 6)])
        #expect(runs.filter { $0.kind == .syntaxMarker(hidden: false) }.map(\.range) == [
            NSRange(location: 0, length: 2),
            NSRange(location: 7, length: 2),
            NSRange(location: 2, length: 1),
            NSRange(location: 9, length: 1)
        ])

        let mixed = InlineMarkdownStyler.styleRuns(in: "**bold** and *it*", activeSelection: NSRange(location: 0, length: 0))
        #expect(mixed.filter { $0.kind == .bold }.map(\.range) == [NSRange(location: 2, length: 4)])
        #expect(mixed.filter { $0.kind == .italic }.map(\.range) == [NSRange(location: 14, length: 2)])
    }

    // MARK: - TaskListEditor

    @Test("Lines that only resemble task items are not parsed as tasks")
    func taskListParseIgnoresNearMisses() {
        #expect(TaskListEditor.parse("- [ ]").isEmpty)
        #expect(TaskListEditor.parse("-[ ] a").isEmpty)
        #expect(TaskListEditor.parse("- [y] a").isEmpty)
        #expect(TaskListEditor.parse("- [ ] a").map(\.text) == ["a"])
    }
}
