import Foundation
import Testing
@testable import ShaleCore

struct MarkdownTableWikiLinksTests {
    // MARK: - MarkdownTable (tabInTable)

    @Test("tabInTable rejects malformed tables and non-table contexts")
    func tabInTableRejectsMalformedTables() {
        // Single-row table without delimiter row
        #expect(MarkdownWritingTools.tabInTable("| A | B |", selection: NSRange(location: 2, length: 0)) == nil)

        // Caret on delimiter row (activeRow == 1)
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        #expect(MarkdownWritingTools.tabInTable(table, selection: NSRange(location: 12, length: 0)) == nil)

        // Mismatched column counts
        let mismatched = "| A | B |\n| --- | --- |\n| 1 | 2 | 3 |"
        #expect(MarkdownWritingTools.tabInTable(mismatched, selection: NSRange(location: 2, length: 0)) == nil)

        // Header row looks like an alignment/delimiter row
        let alignmentHeader = "| --- | --- |\n| --- | --- |\n| 1 | 2 |"
        #expect(MarkdownWritingTools.tabInTable(alignmentHeader, selection: NSRange(location: 2, length: 0)) == nil)

        // Body row looks like an alignment/delimiter row
        let alignmentBody = "| A | B |\n| --- | --- |\n| --- | --- |"
        #expect(MarkdownWritingTools.tabInTable(alignmentBody, selection: NSRange(location: 2, length: 0)) == nil)

        // Invalid delimiter cells (zero dashes or non-dash characters)
        #expect(MarkdownWritingTools.tabInTable("| A | B |\n| : | --- |\n| 1 | 2 |", selection: NSRange(location: 2, length: 0)) == nil)
        #expect(MarkdownWritingTools.tabInTable("| A | B |\n| -a- | --- |\n| 1 | 2 |", selection: NSRange(location: 2, length: 0)) == nil)

        // Single pipe on a line is not a table row
        #expect(MarkdownWritingTools.tabInTable("|\n---", selection: NSRange(location: 0, length: 0)) == nil)

        // Fenced code block containing table syntax
        let fenced = "```markdown\n| A | B |\n| --- | --- |\n| 1 | 2 |\n```"
        #expect(MarkdownWritingTools.tabInTable(fenced, selection: NSRange(location: 14, length: 0)) == nil)

        // Non-empty selection or out-of-bounds selection
        #expect(MarkdownWritingTools.tabInTable(table, selection: NSRange(location: 2, length: 2)) == nil)
        #expect(MarkdownWritingTools.tabInTable(table, selection: NSRange(location: 999, length: 0)) == nil)

        // Caret outside leading/trailing pipe boundaries
        let indented = "  | A | B |\n  | --- | --- |\n  | 1 | 2 |"
        #expect(MarkdownWritingTools.tabInTable(indented, selection: NSRange(location: 0, length: 0)) == nil)
    }

    @Test("tabInTable preserves alignments, GFM single-hyphen delimiters, and column widths")
    func tabInTableAlignmentsAndSingleHyphen() throws {
        let source = "| A | Left | Right | Center |\n| - | :- | -: | :-: |\n| 1 | x | y | z |"
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 2, length: 0)))

        let expected = """
        | A   | Left | Right | Center |
        | --- | :--- | ----: | :----: |
        | 1   | x    | y     | z      |
        """
        #expect(edit.replacement == expected)
        #expect(!edit.fallsThrough)
        #expect((edit.replacement as NSString).substring(with: NSRange(location: edit.selection.location, length: 4)) == "Left")
    }

    @Test("tabInTable ignores escaped pipes and pipes inside inline code spans")
    func tabInTableEscapedAndCodePipes() throws {
        let source = "| A \\| B | `x|y` | C\\\\|\n| --- | --- | --- |\n| 1 | 2 | 3 |"
        // Note: `C\\|` has an escaped backslash before `|`, so `|` IS a trailing separator.
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 2, length: 0)))

        let expected = """
        | A \\| B | `x|y` | C\\\\ |
        | ------ | ----- | --- |
        | 1      | 2     | 3   |
        """
        #expect(edit.replacement == expected)
        #expect(!edit.fallsThrough)
    }

    @Test("tabInTable supports tables without outer pipes, indentation prefix, and CRLF endings")
    func tabInTableOuterPipesPrefixAndCRLF() throws {
        let noOuter = "A | B\n--- | ---\n1 | 222"
        let noOuterEdit = try #require(MarkdownWritingTools.tabInTable(noOuter, selection: NSRange(location: 0, length: 0)))
        #expect(noOuterEdit.replacement == "A   | B\n--- | ---\n1   | 222")

        let indentedCRLF = "  | A | B |\r\n  | --- | --- |\r\n  | 1 | 2 |"
        let crlfEdit = try #require(MarkdownWritingTools.tabInTable(indentedCRLF, selection: NSRange(location: 4, length: 0)))
        #expect(crlfEdit.replacement == "  | A   | B   |\r\n  | --- | --- |\r\n  | 1   | 2   |")
    }

    @Test("tabInTable wraps across rows, skips delimiter row, and handles body-less and final cells")
    func tabInTableNavigationAndFallsThrough() throws {
        // Header last cell -> body row 0, col 0 (skipping delimiter row)
        let twoBody = "| A   | B   |\n| --- | --- |\n| 1   | 2   |"
        let headerLastCaret = ("| A   | B" as NSString).length
        let skipDelimiter = try #require(MarkdownWritingTools.tabInTable(twoBody, selection: NSRange(location: headerLastCaret, length: 0)))
        #expect(skipDelimiter.range.length == 0)
        #expect(!skipDelimiter.fallsThrough)
        #expect((twoBody as NSString).substring(with: NSRange(location: skipDelimiter.selection.location, length: 1)) == "1")

        // Body-less 2-row table: last header cell falls through
        let bodyless = "| A   | B   |\n| --- | --- |"
        let bodylessEdit = try #require(MarkdownWritingTools.tabInTable(bodyless, selection: NSRange(location: headerLastCaret, length: 0)))
        #expect(bodylessEdit.range.length == 0)
        #expect(bodylessEdit.fallsThrough)
        #expect(bodylessEdit.selection.location == headerLastCaret)

        // Final cell of final body row falls through and preserves relative caret offset after formatting
        let unformatted = "| A | B |\n| - | - |\n| 1 | hello |"
        let caretInHello = (unformatted as NSString).length - 4 // after "hel"
        let finalEdit = try #require(MarkdownWritingTools.tabInTable(unformatted, selection: NSRange(location: caretInHello, length: 0)))
        #expect(finalEdit.fallsThrough)
        #expect(finalEdit.replacement == "| A   | B     |\n| --- | ----- |\n| 1   | hello |")
        #expect((finalEdit.replacement as NSString).substring(with: NSRange(location: finalEdit.selection.location, length: 2)) == "lo")
    }

    @Test("tabInTable computes accurate UTF-16 caret offsets around emoji")
    func tabInTableUTF16EmojiCaret() throws {
        let source = "| 👋 | Next |\n| --- | --- |\n| a | b |"
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 2, length: 0)))
        #expect((edit.replacement as NSString).substring(with: NSRange(location: edit.selection.location, length: 4)) == "Next")
    }

    // MARK: - WikiLink.parse

    @Test("WikiLink.parse trims targets, skips empty/bracketed/multiline tokens, and tracks UTF-16 ranges")
    func wikiLinkParseEdgeCases() {
        let source = "Start 👋 [[  First Note  ]] and [[   ]] and [[a [b]] and [[a [[Second]] and [[line\nbreak]]"
        let links = WikiLink.parse(source)
        #expect(links.map(\.target) == ["First Note", "Second"])

        let nsSource = source as NSString
        #expect(nsSource.substring(with: links[0].range) == "[[  First Note  ]]")
        #expect(nsSource.substring(with: links[1].range) == "[[Second]]")
    }

    @Test("WikiLink.parse ignores escaped brackets, inline code spans, and fenced blocks")
    func wikiLinkParseEscapesCodeAndFences() {
        let source = """
        \\[[Escaped]] \\\\[[Real]] `[[InCode]]` `unclosed [[Half` ]]

        ```
        [[FencedBacktick]]
        ```

        ~~~
        [[FencedTilde]]
        ~~~

        Paragraph line one
        with [[MultilinePara]] link.
        """
        let links = WikiLink.parse(source)
        #expect(links.map(\.target) == ["Real", "MultilinePara"])

        let nsSource = source as NSString
        #expect(nsSource.substring(with: links[0].range) == "[[Real]]")
        #expect(nsSource.substring(with: links[1].range) == "[[MultilinePara]]")
    }

    // MARK: - WikiLinkResolver

    @Test("WikiLinkResolver handles unsaved, invalid, missing, ambiguous, extension-qualified, and inaccessible cases")
    func wikiLinkResolverCases() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("shale-wikilink-tests-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("notes", isDirectory: true)
        let other = root.appendingPathComponent("other", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = sub.appendingPathComponent("Index.md")
        try "# Index".write(to: source, atomically: true, encoding: .utf8)

        // Unsaved
        #expect(WikiLinkResolver.resolve("Note", from: nil) == .unsaved)
        #expect(WikiLinkResolver.resolve("Note", from: URL(string: "https://example.com/Index.md")) == .unsaved)

        // Invalid tokens
        for bad in ["", ".", "..", "a/b", "a\\b", "a:b", "a\nb", "a\tb"] {
            #expect(WikiLinkResolver.resolve(bad, from: source) == .invalid)
        }

        // Inaccessible folder mismatch or non-file URL
        #expect(WikiLinkResolver.resolve("Note", from: source, folder: other) == .inaccessible)
        #expect(WikiLinkResolver.resolve("Note", from: source, folder: URL(string: "https://example.com/")) == .inaccessible)

        // Directory with .md extension is not a regular file -> .missing
        let dirAsMD = sub.appendingPathComponent("Folder.md", isDirectory: true)
        try fm.createDirectory(at: dirAsMD, withIntermediateDirectories: true)
        #expect(WikiLinkResolver.resolve("Folder", from: source) == .missing)

        // Non-markdown file -> .missing
        let txtFile = sub.appendingPathComponent("Plain.txt")
        try "hello".write(to: txtFile, atomically: true, encoding: .utf8)
        #expect(WikiLinkResolver.resolve("Plain", from: source) == .missing)

        // Ambiguous .md + .markdown vs explicit extension disambiguation
        let mdFile = sub.appendingPathComponent("Topic.md")
        let markdownFile = sub.appendingPathComponent("Topic.markdown")
        try "# Topic".write(to: mdFile, atomically: true, encoding: .utf8)
        try "# Topic".write(to: markdownFile, atomically: true, encoding: .utf8)
        #expect(WikiLinkResolver.resolve("Topic", from: source) == .ambiguous)
        #expect(foundPath("Topic.md", from: source) == mdFile.resolvingSymlinksInPath().path)
        #expect(foundPath("Topic.markdown", from: source) == markdownFile.resolvingSymlinksInPath().path)

        // Read-only candidate -> .inaccessible (unless running as root)
        if geteuid() != 0 {
            let locked = sub.appendingPathComponent("Locked.md")
            try "# Locked".write(to: locked, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: locked.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
            #expect(WikiLinkResolver.resolve("Locked", from: source) == .inaccessible)
        }
    }

    @Test("WikiLinkResolver.canonicalURL standardizes relative segments and symlinks")
    func wikiLinkCanonicalURL() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("shale-canonical-\(UUID().uuidString)", isDirectory: true)
        let realDir = root.appendingPathComponent("real", isDirectory: true)
        try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let target = realDir.appendingPathComponent("Note.md")
        try "# Note".write(to: target, atomically: true, encoding: .utf8)

        let linkDir = root.appendingPathComponent("link", isDirectory: true)
        try fm.createSymbolicLink(at: linkDir, withDestinationURL: realDir)

        let viaSymlinkAndDotDot = linkDir.appendingPathComponent("../link/Note.md")
        #expect(WikiLinkResolver.canonicalURL(viaSymlinkAndDotDot) == WikiLinkResolver.canonicalURL(target))
    }

    // MARK: - MarkdownHTMLRenderer

    @Test("MarkdownHTMLRenderer renders tables with column alignments and bodyless headers")
    func htmlRendererTablesAndAlignments() throws {
        let markdown = """
        | Default | Left | Center | Right |
        | --- | :--- | :---: | ---: |
        | `a` | **b** | ~~c~~ | [d](https://example.com) |

        | OnlyHead | Col2 |
        | --- | --- |
        """
        let html = try renderHTML(title: "Tables & <Title>", markdown: markdown)

        #expect(html.contains("<title>Tables &amp; &lt;Title&gt;</title>"))
        #expect(html.contains("<th>Default</th>"))
        #expect(html.contains("<th style=\"text-align: left\">Left</th>"))
        #expect(html.contains("<th style=\"text-align: center\">Center</th>"))
        #expect(html.contains("<th style=\"text-align: right\">Right</th>"))
        #expect(html.contains("<td><code>a</code></td>"))
        #expect(html.contains("<td style=\"text-align: left\"><strong>b</strong></td>"))
        #expect(html.contains("<td style=\"text-align: center\"><del>c</del></td>"))
        #expect(html.contains("<td style=\"text-align: right\"><a href=\"https://example.com\">d</a></td>"))

        // Second table has no body rows -> no <tbody> for that table
        let secondTableRange = try #require(html.range(of: "<th>OnlyHead</th>"))
        let afterSecondTable = String(html[secondTableRange.lowerBound...])
        let closingTable = try #require(afterSecondTable.range(of: "</table>"))
        let secondTableHTML = String(afterSecondTable[..<closingTable.upperBound])
        #expect(!secondTableHTML.contains("<tbody>"))
    }

    @Test("MarkdownHTMLRenderer disambiguates duplicate heading IDs and falls back on empty slugs")
    func htmlRendererHeadingIDs() throws {
        let markdown = """
        # Repeat
        ## Repeat
        ### Repeat
        # !!!
        # !!!
        """
        let html = try renderHTML(title: "Headings", markdown: markdown)

        #expect(html.contains("<h1 id=\"repeat\">Repeat</h1>"))
        #expect(html.contains("<h2 id=\"repeat-1\">Repeat</h2>"))
        #expect(html.contains("<h3 id=\"repeat-2\">Repeat</h3>"))
        #expect(html.contains("<h1 id=\"heading\">!!!</h1>"))
        #expect(html.contains("<h1 id=\"heading-1\">!!!</h1>"))
    }

    @Test("MarkdownHTMLRenderer renders task lists, alerts, and mermaid figures safely")
    func htmlRendererTaskListsAlertsAndMermaid() throws {
        let markdown = """
        - [x] Done task
        - [ ] Open task

          Second paragraph

        > [!WARNING]
        > Watch out & stay safe

        ```mermaid
        graph TD;
          A-->B;
        ```
        """
        let html = try renderHTML(title: "Blocks", markdown: markdown)

        #expect(html.contains("<li><p>[x] Done task</p></li>"))
        #expect(html.contains("<li><p>[ ] Open task</p>\n<p>Second paragraph</p></li>"))
        #expect(html.contains("<blockquote class=\"alert\">\n<p><strong>Warning</strong></p>\n<p>Watch out &amp; stay safe</p>\n</blockquote>"))
        #expect(html.contains("<figure>\n<figcaption>Mermaid diagram source</figcaption>\n<pre><code>graph TD;\n  A--&gt;B;\n</code></pre>\n</figure>"))
    }

    @Test("MarkdownHTMLRenderer rejects unsafe link destinations while escaping safe ones")
    func htmlRendererLinkSanitization() throws {
        let markdown = "[OK](https://example.com/a?x=1&y=2) [LeadingSpace](< http://example.com>) [Backslash](<https://example.com\\path>) [NoHost](http://) [EmptyMail](mailto:) [Relative](relative/page.html) [EmptyDest]()"
        let html = try renderHTML(title: "Links 'Test' \"Quote\"", markdown: markdown)

        #expect(html.contains("<title>Links &#39;Test&#39; &quot;Quote&quot;</title>"))
        #expect(html.contains("<a href=\"https://example.com/a?x=1&amp;y=2\">OK</a>"))
        // cmark trims the space inside angle brackets, so this destination is a safe link.
        #expect(html.contains("<a href=\"http://example.com\">LeadingSpace</a> Backslash NoHost EmptyMail Relative EmptyDest"))
        #expect(!html.contains("href=\" http"))
        #expect(!html.contains("href=\"relative"))
    }

    /// The temporary folder is behind a symlink, so compare resolved paths.
    private func foundPath(_ token: String, from source: URL) -> String? {
        guard case .found(let url) = WikiLinkResolver.resolve(token, from: source) else { return nil }
        return url.resolvingSymlinksInPath().path
    }

    private func renderHTML(title: String, markdown: String) throws -> String {
        // A snapshot takes its title from the first H1, else from the file name.
        let fileURL = URL(fileURLWithPath: "/\(title).md")
        let snapshot = MarkdownExportSnapshot(markdown: markdown, fileURL: fileURL)
        let document = MarkdownExportDocument(snapshot: snapshot)
        return try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))
    }
}
