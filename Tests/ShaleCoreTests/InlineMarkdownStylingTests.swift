import Foundation
import Testing
@testable import ShaleCore

@Suite("InlineMarkdownStyler")
struct InlineMarkdownStylingTests {
    @Test("Hides heading and bold markers on inactive lines, reveals on active line")
    func activeLineRevealsSyntaxMarkers() {
        let source = "# Title\n**bold** text"
        // Caret on line 2 (`**bold** text`)
        let line2Offset = ("# Title\n" as NSString).length
        let runs = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: line2Offset + 2, length: 0)
        )

        let headingPrefix = runs.first { $0.range == NSRange(location: 0, length: 2) }
        #expect(headingPrefix?.kind == .syntaxMarker(hidden: true))

        let headingContent = runs.first { $0.kind == .heading(level: 1) }
        #expect(headingContent?.range == NSRange(location: 2, length: 5))

        let boldOpen = runs.first { $0.range == NSRange(location: line2Offset, length: 2) }
        #expect(boldOpen?.kind == .syntaxMarker(hidden: false))

        let boldText = runs.first { $0.kind == .bold }
        #expect(boldText?.range == NSRange(location: line2Offset + 2, length: 4))
    }

    @Test("Skips markdown parsing inside fenced code blocks")
    func fencedCodeBlocksAreNotParsed() {
        let source = "```swift\n# Not a heading\n**not bold**\n```"
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.allSatisfy { $0.kind == .codeFence })
        #expect(runs.count == 4)
    }

    @Test("Parses links, inline code, strikethrough, task checkboxes, and blockquotes")
    func parsesRichInlineAndBlockConstructs() {
        let source = """
        > Quote with `code` and [link](https://example.com)
        - [x] Done ~~old~~ *new*
        """
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.contains { $0.kind == .blockquote })
        #expect(runs.contains { $0.kind == .inlineCode })
        #expect(runs.contains { $0.kind == .link(url: "https://example.com") })
        #expect(runs.contains { $0.kind == .taskCheckbox(checked: true) })
        #expect(runs.contains { $0.kind == .strikethrough })
        #expect(runs.contains { $0.kind == .italic })
    }

    @Test("Handles emoji and UTF-16 surrogate pairs without invalid ranges")
    func utf16SafetyWithEmoji() {
        let source = "# 🚀 Launch\nSome **🔥 hot** foo_bar_baz text"
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))
        let total = source.utf16.count

        for run in runs {
            #expect(run.range.location >= 0)
            #expect(NSMaxRange(run.range) <= total)
        }
        #expect(runs.contains { $0.kind == .bold })
        // Intraword underscores should not trigger italic
        #expect(!runs.contains { $0.kind == .italic })
    }

    @Test("Styles GFM table headers, delimiters, rows, and pipe characters")
    func stylesGFMTables() {
        let source = """
        | Phase | Status |
        | :--- | :--- |
        | Local | Ready |
        """
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.contains { $0.kind == .tableHeader })
        #expect(runs.contains { $0.kind == .tableDelimiter })
        #expect(runs.contains { $0.kind == .tableRow })
        #expect(runs.filter { $0.kind == .tablePipe }.count == 9)
    }

    @Test("Extracts fenced code blocks with language tags and UTF-16 body ranges")
    func extractsCodeFenceBlocks() {
        let source = "Intro\n```swift\nlet x = 1\n```\nDone"
        let blocks = InlineMarkdownStyler.codeFenceBlocks(in: source)
        #expect(blocks.count == 1)
        #expect(blocks[0].language == "swift")
        #expect(blocks[0].source == "let x = 1")
        #expect((source as NSString).substring(with: blocks[0].bodyRange) == "let x = 1")
    }
}
