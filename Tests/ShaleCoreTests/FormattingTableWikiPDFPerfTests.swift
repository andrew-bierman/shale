import Foundation
import Testing
@testable import ShaleCore

struct FormattingTableWikiPDFPerfTests {
    @Test("tabInTable aligns multi-byte emoji tables, preserves escaped and code pipes, and advances across rows")
    func tabInTableEmojiAndCodePipes() throws {
        let table = """
        Intro line without pipes

        | Col | Value |
        | --- | ---: |
        | 🚀 `a|b` | 1\\|2 |
        | Next | 42 |
        """
        let ns = table as NSString
        let rocketLoc = ns.range(of: "🚀").location
        let edit = try #require(MarkdownWritingTools.tabInTable(table, selection: NSRange(location: rocketLoc, length: 0)))
        #expect(edit.replacement.contains("| 🚀 `a|b` |"))
        #expect(edit.replacement.contains("| 1\\|2  |"))
        #expect(!edit.fallsThrough)

        let updated = ns.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        let afterValue = updated.substring(from: edit.selection.location)
        #expect(afterValue.hasPrefix("1\\|2"))
    }

    @Test("WikiLink.parse skips non-wikilink paragraphs, honors escapes/code spans, and keeps exact UTF-16 ranges")
    func wikiLinkParseRangesAndPrefilter() {
        let markdown = """
        Plain paragraph one without links.

        Another paragraph with `[[ignored-code]]` and \\[[escaped]] and emoji 🚀 [[Alpha Note]] plus [[Beta]].

        ```markdown
        [[fenced]]
        ```

        Final [[Gamma]]
        """
        let links = WikiLink.parse(markdown)
        #expect(links.map(\.target) == ["Alpha Note", "Beta", "Gamma"])
        let ns = markdown as NSString
        #expect(ns.substring(with: links[0].range) == "[[Alpha Note]]")
        #expect(ns.substring(with: links[1].range) == "[[Beta]]")
        #expect(ns.substring(with: links[2].range) == "[[Gamma]]")
    }

    @Test("MarkdownFormatter toggles lists, tasks, headings, and CRLF code blocks without duplicating markers")
    func formatterListsTasksHeadingsAndCRLF() {
        let mixed = "- [x] Done\n* Bullet\n\n3. Numbered"
        let allRange = NSRange(location: 0, length: (mixed as NSString).length)

        let asTasks = MarkdownFormatter.apply(.taskList, to: mixed, selection: allRange)
        #expect(asTasks.replacement == "- [x] Done\n- [ ] Bullet\n\n- [ ] Numbered")

        let untoggledTasks = MarkdownFormatter.apply(
            .taskList,
            to: asTasks.replacement,
            selection: NSRange(location: 0, length: (asTasks.replacement as NSString).length)
        )
        #expect(untoggledTasks.replacement == "Done\nBullet\n\nNumbered")

        let numbered = MarkdownFormatter.apply(.numberedList, to: mixed, selection: allRange)
        #expect(numbered.replacement == "1. Done\n2. Bullet\n\n3. Numbered")

        let heading = MarkdownFormatter.apply(.heading(2), to: "# Title\n\nBody", selection: NSRange(location: 0, length: 13))
        #expect(heading.replacement == "## Title\n\n## Body")

        let crlfDoc = "first\r\nsecond"
        let lastLineOffset = (crlfDoc as NSString).range(of: "second").location
        let fenced = MarkdownFormatter.apply(.codeBlock, to: crlfDoc, selection: NSRange(location: lastLineOffset, length: 0))
        #expect(fenced.replacement == "```\r\nsecond\r\n```")
    }
}
