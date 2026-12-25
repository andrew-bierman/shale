import Foundation
import Testing
@testable import ShaleCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@Suite("Core audit regressions")
struct CoreAuditRegressionTests {
    // MARK: - HTML comments

    @Test("Checkboxes inside an HTML comment block are not tasks", arguments: ["\n", "\r\n"])
    func commentedTasksAreHidden(newline: String) {
        let source = [
            "- [ ] Before",
            "<!--",
            "- [ ] Hidden",
            "```",
            "-->",
            "- [x] After",
            "<!-- one line -->",
            "- [ ] Last",
        ].joined(separator: newline)

        #expect(TaskListEditor.parse(source).map(\.text) == ["Before", "After", "Last"])
        #expect(TaskListEditor.parse(source).map(\.lineNumber) == [1, 6, 8])
        #expect(TaskListEditor.toggleTask(in: source, onLine: 3) == source)
        #expect(TaskListEditor.taskStateRange(in: source, onLine: 3) == nil)
        // Index 1 is the second visible checkbox, not the commented one.
        #expect(TaskListEditor.toggleTask(in: source, at: 1)
            == source.replacingOccurrences(of: "[x] After", with: "[ ] After"))
    }

    @Test("Preview keeps a commented-out checklist inside its comment")
    func previewKeepsCommentWhole() {
        let comment = "<!--\n- [ ] Hidden\n-->"
        let sections = PreviewSegmenter.sections(markdown: comment, headings: [])
        #expect(sections.flatMap(\.segments) == [.markdown(comment)])
    }

    @Test("Comment markers inside code do not hide later tasks or folds")
    func commentMarkersInsideCode() {
        let fenced = "```html\n<!--\n```\n- [ ] Visible\n# Title\nbody"
        #expect(TaskListEditor.parse(fenced).map(\.text) == ["Visible"])
        #expect(EditorFolding.regions(in: fenced).map(\.startLine) == [1, 5])

        let indented = "    <!--\n\n- [ ] Visible\n\n# Title\nbody"
        #expect(TaskListEditor.parse(indented).map(\.text) == ["Visible"])
        #expect(EditorFolding.regions(in: indented).map(\.startLine) == [5])
    }

    @Test("Headings and fences inside an HTML comment do not fold or end the enclosing section",
          arguments: ["\n", "\r\n"])
    func commentedHeadingsDoNotFold(newline: String) {
        let source = ["# Plan", "<!--", "# Draft", "```", "-->", "Body 😀", "## Next", "End"].joined(separator: newline)
        let regions = EditorFolding.regions(in: source)

        #expect(regions.map(\.startLine) == [1, 7])
        #expect(regions.map(\.endLine) == [8, 8])
        #expect(regions.map(\.startLine) == OutlineParser.parse(source).map(\.lineNumber))
    }

    // MARK: - Rich text and PDF

    private func richText(_ markdown: String) -> NSAttributedString {
        MarkdownRichTextRenderer.attributedText(
            MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        )
    }

    private func style(of needle: String, in text: NSAttributedString) throws -> NSParagraphStyle {
        let range = (text.string as NSString).range(of: needle)
        try #require(range.location != NSNotFound)
        return try #require(
            text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        )
    }

    @Test("Every line of a list item's code block aligns under the item")
    func listCodeLinesAlign() throws {
        let text = richText("- ```\n  first\n  second\n  third\n  ```")
        let first = try style(of: "first", in: text)
        let second = try style(of: "second", in: text)
        let third = try style(of: "third", in: text)

        // Only the first line carries the bullet, so only it hangs into the margin.
        #expect(first.firstLineHeadIndent < first.headIndent)
        #expect(second.firstLineHeadIndent == first.headIndent)
        #expect(third.firstLineHeadIndent == first.headIndent)
    }

    @Test("Code lines are not separated by paragraph spacing")
    func codeLinesAreTight() throws {
        let text = richText("```\nfirst\nsecond\n```\n\nAfter")
        #expect(try style(of: "first", in: text).paragraphSpacing == 0)
        #expect(try style(of: "second", in: text).paragraphSpacing > 0)
    }

    @Test("Code and HTML blocks export without a trailing blank line", arguments: ["\n", "\r\n"])
    func blocksDropTheirFinalLineBreak(newline: String) {
        let code = richText(["```", "a", "b", "```", "", "After"].joined(separator: newline))
        #expect(code.string.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) == ["a", "b", "After", ""])

        let html = richText(["<div>", "x", "</div>", "", "After"].joined(separator: newline))
        #expect(html.string.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            == ["<div>", "x", "</div>", "After", ""])
    }

    // MARK: - Input cost

    @Test("Many unmatched backtick runs are scanned in near-linear time")
    func unmatchedBacktickRuns() {
        // Each `\``` leaves a one-backtick opener that no two-backtick run can close.
        let source = String(repeating: "\\`` ", count: 20_000)
        var spans: [Range<String.Index>] = []
        let elapsed = ContinuousClock().measure { spans = source.markdownCodeSpans() }
        #expect(spans.isEmpty)
        #expect(elapsed < .seconds(5))
    }

    @Test("Wiki links between many code spans are scanned in near-linear time")
    func wikiLinksBetweenCodeSpans() {
        let source = String(repeating: "`[[no]]` [[yes]] ", count: 15_000)
        var links: [WikiLink] = []
        let elapsed = ContinuousClock().measure { links = WikiLink.parse(source) }
        #expect(links.count == 15_000)
        #expect(links.allSatisfy { $0.target == "yes" })
        #expect(elapsed < .seconds(10))
    }

    @Test("Text resembling the math placeholder stays literal and is scanned once")
    func mathPlaceholderCollision() {
        let lookalike = "SHALETEX" + String(repeating: "X", count: 20_000)
        var blocks: [PreviewBlock] = []
        let elapsed = ContinuousClock().measure { blocks = PreviewParser.parse("\(lookalike)0Z and $x$") }
        #expect(blocks == [.paragraph([.text("\(lookalike)0Z and "), .math(body: "x", source: "$x$")])])
        #expect(elapsed < .seconds(5))
    }

    @Test("Code spans pair by exact length and skip escaped openers")
    func codeSpanPairing() {
        func spans(_ source: String) -> [String] { source.markdownCodeSpans().map { String(source[$0]) } }
        #expect(spans("``a`b`` `c`") == ["``a`b``", "`c`"])
        #expect(spans("`a ``b`` c") == ["``b``"])
        #expect(spans("\\`a` b`") == ["` b`"])
        #expect(spans("\\``a` b") == ["`a`"])
    }
}
