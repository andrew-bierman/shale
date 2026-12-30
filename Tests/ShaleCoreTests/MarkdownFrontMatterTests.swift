import Testing
@testable import ShaleCore

@Suite("MarkdownFrontMatter")
struct MarkdownFrontMatterTests {
    private func detect(_ markdown: String) -> MarkdownFrontMatter? {
        MarkdownFrontMatter.detect(in: MarkdownSourceLine.split(markdown).map(\.content))
    }

    private func sections(_ markdown: String) -> [PreviewSection] {
        PreviewSegmenter.sections(markdown: markdown, headings: OutlineParser.parse(markdown))
    }

    // MARK: Detection

    @Test("Finds keys, lists, nested values, comments, and blank lines")
    func detectsFrontMatter() {
        let markdown = """
        ---

        title: Detected
        # A comment
        tags:
        - one
        -
        nested:
          child: value

        summary: |
          Two
          lines
        "quoted key": yes
        'other key': no
        og.image-url_2:
        ---
        Body
        """
        let frontMatter = detect(markdown)
        #expect(frontMatter?.lineRange == 1...17)
        #expect(frontMatter?.yamlLines.count == 15)
        #expect(frontMatter?.yamlLines.first == "")
        #expect(frontMatter?.yamlLines[1] == "title: Detected")
        #expect(frontMatter?.yamlLines.last == "og.image-url_2:")
    }

    @Test("Accepts either closing delimiter, trailing spaces, and a block that ends the file", arguments: [
        "---\ntitle: X\n---\nBody",
        "---\ntitle: X\n...\nBody",
        "---  \ntitle: X\n---\t \nBody",
        "---\ntitle: X\n---",
        "\u{FEFF}---\ntitle: X\n---\nBody",
        "---\r\ntitle: X\r\n---\r\nBody\r\n",
        "\u{FEFF}---\r\ntitle: X\r\n...\r\nBody\r\n",
    ])
    func acceptsDelimiterVariants(markdown: String) {
        #expect(detect(markdown) == MarkdownFrontMatter(yamlLines: ["title: X"]))
        #expect(detect(markdown)?.lineRange == 1...3)
    }

    @Test("Accepts lines that kept their carriage return")
    func acceptsCarriageReturns() {
        let lines: [Substring] = ["---\r", "title: X\r", "\r", "---\r", "Body\r"]
        #expect(MarkdownFrontMatter.detect(in: lines) == MarkdownFrontMatter(yamlLines: ["title: X", ""]))
    }

    @Test("The block ends at the first closing delimiter")
    func stopsAtFirstClose() {
        #expect(detect("---\na: 1\n---\nb: 2\n---\n")?.lineRange == 1...3)
    }

    @Test("Rejects anything that is not plainly front matter", arguments: [
        "",
        "---",
        "title: X\n---\n",
        // A leading thematic break followed by prose.
        "---\nSome prose.\n\n---\n",
        "---\ntitle: X\nSome prose.\n---\n",
        "---\nSee also: this page\n---\n",
        "---\nhttps://example.com\n---\n",
        // A real heading between two rules.
        "---\n# Heading\n---\n",
        "---\n\n# Heading\n\ntitle: X\n---\n",
        // No key before the list or the indented text.
        "---\n- item\n---\n",
        "---\n    code\n---\n",
        // Empty, unclosed, or closed only by an indented or longer rule.
        "---\n---\n",
        "---\n\n---\n",
        "---\ntitle: X\n",
        "---\ntitle: X\n ---\n",
        "---\ntitle: X\n----\n",
        // The opener is not exactly `---` on line 1.
        "\n---\ntitle: X\n---\n",
        "Intro\n---\ntitle: X\n---\n",
        " ---\ntitle: X\n---\n",
        "----\ntitle: X\n---\n",
        "***\ntitle: X\n***\n",
        "...\ntitle: X\n...\n",
    ])
    func rejectsOtherDocuments(markdown: String) {
        #expect(detect(markdown) == nil)
    }

    @Test("The fence is longer than any backtick run in the YAML")
    func fenceOutgrowsBackticks() {
        #expect(
            MarkdownFrontMatter(yamlLines: ["title: `x`"]).fencedMarkdown
                == "```yaml\ntitle: `x`\n```"
        )
        #expect(
            MarkdownFrontMatter(yamlLines: ["usage: |", "  ````sh", "  ls", "  ````"]).fencedMarkdown
                == "`````yaml\nusage: |\n  ````sh\n  ls\n  ````\n`````"
        )
    }

    // MARK: Preview

    @Test("The preview shows a YAML block and keeps later line numbers")
    func segmentsFrontMatter() {
        let markdown = """
        ---
        title: Segmented
        tags:
          - one
        ---

        - [ ] First

        # Heading

        > [!NOTE]
        > Body

        - [x] Second
        """
        let result = sections(markdown)
        #expect(result.count == 2)
        #expect(result.first?.anchorID == "preamble")
        #expect(result.first?.segments == [
            .markdown("```yaml\ntitle: Segmented\ntags:\n  - one\n```"),
            .taskList([PreviewTaskRow(index: 0, lineNumber: 7, isChecked: false, text: "First", indentLevel: 0)]),
        ])
        #expect(result.last?.heading?.lineNumber == 9)
        #expect(result.last?.headingMarkdown == "# Heading")
        #expect(result.last?.segments == [
            .alert(GitHubAlert(kind: .note, body: "Body", startLine: 11, endLine: 12)),
            .taskList([PreviewTaskRow(index: 1, lineNumber: 14, isChecked: true, text: "Second", indentLevel: 0)]),
        ])
    }

    @Test("Text after the block is its own segment in a document without headings")
    func segmentsWithoutHeadings() {
        let result = sections("---\nlayout: post\n---\nPlain body.")
        #expect(result.count == 1)
        #expect(result.first?.anchorID == "root")
        #expect(result.first?.segments == [
            .markdown("```yaml\nlayout: post\n```"),
            .markdown("Plain body."),
        ])
    }

    @Test("A checkbox in the YAML is not an interactive row, and later rows keep their task index")
    func checkboxInFrontMatterIsNotATaskRow() throws {
        let markdown = "---\ntodo:\n- [ ] yaml item\n---\n- [ ] Real row"
        let task = try #require(TaskListEditor.parse(markdown).first { $0.lineNumber == 5 })
        #expect(sections(markdown).first?.segments == [
            .markdown("```yaml\ntodo:\n- [ ] yaml item\n```"),
            .taskList([
                PreviewTaskRow(index: task.index, lineNumber: 5, isChecked: false, text: "Real row", indentLevel: 0),
            ]),
        ])
    }

    @Test("CRLF and a byte order mark do not reach the YAML block")
    func segmentsCRLFAndByteOrderMark() {
        let result = sections("\u{FEFF}---\r\ntitle: Windows\r\n---\r\n\r\n# Heading\r\n")
        #expect(result.count == 2)
        #expect(result.first?.segments == [.markdown("```yaml\ntitle: Windows\n```")])
        #expect(result.last?.heading?.lineNumber == 5)
    }

    @Test("A leading thematic break and an unclosed block stay Markdown")
    func leavesOtherDocumentsAlone() {
        let thematicBreak = "---\nJust prose here.\n\n---"
        #expect(sections(thematicBreak).first?.segments == [.markdown(thematicBreak)])

        let unclosed = "---\ntitle: Still writing"
        #expect(sections(unclosed).first?.segments == [.markdown(unclosed)])
    }

    @Test("Front matter syntax below a heading stays Markdown")
    func ignoresBlockBelowHeading() {
        let result = sections("# Top\n---\ntitle: Not front matter\n---")
        #expect(result.count == 1)
        #expect(result.first?.segments == [.markdown("---\ntitle: Not front matter\n---")])
    }

    @Test("Stale headings that cut the block short leave it as Markdown")
    func staleHeadingInsideBlockStaysMarkdown() {
        let markdown = "---\ntitle: Stale\n# Comment\n---\nBody"
        // What the outline held before it skipped front matter: a heading on the YAML comment.
        let stale = [OutlineHeading(level: 1, title: "Comment", slug: "comment", lineNumber: 3)]
        let result = PreviewSegmenter.sections(markdown: markdown, headings: stale)
        #expect(result.count == 2)
        #expect(result.first?.segments == [.markdown("---\ntitle: Stale")])
        #expect(result.last?.headingMarkdown == "# Comment")
        #expect(result.last?.segments == [.markdown("---\nBody")])
    }

    // MARK: Outline

    @Test("A YAML comment is not a heading, and later headings keep line numbers and slugs")
    func outlineSkipsFrontMatter() {
        let markdown = "---\ntitle: Outline\n# Setup\n---\n\n# Setup\n\n## Details\n"
        let headings = OutlineParser.parse(markdown)
        #expect(headings.map(\.title) == ["Setup", "Details"])
        #expect(headings.map(\.lineNumber) == [6, 8])
        #expect(headings.map(\.slug) == ["setup", "details"])

        #expect(OutlineParser.resolve(lineNumber: 3, slug: "setup", in: markdown) == nil)
        #expect(OutlineParser.resolve(lineNumber: 6, slug: "setup", in: markdown)?.heading == headings.first)
    }

    @Test("The outline skips front matter in CRLF files and files with a byte order mark")
    func outlineSkipsFrontMatterWithCRLF() {
        let headings = OutlineParser.parse("\u{FEFF}---\r\nname: crlf\r\n# comment\r\n---\r\n# Real\r\n")
        #expect(headings.map(\.title) == ["Real"])
        #expect(headings.map(\.lineNumber) == [5])
    }

    @Test("A code fence inside the YAML does not hide the headings after it")
    func outlineIgnoresFenceInFrontMatter() {
        let headings = OutlineParser.parse("---\nusage: |\n  ```sh\n---\n# After fence\n")
        #expect(headings.map(\.title) == ["After fence"])
    }

    @Test("Real headings survive when the document only looks like front matter", arguments: [
        "---\n# Between rules\n---\n",
        "---\nIntro prose.\n\n# Between rules\n\n---\n",
        "---\ntitle: Unclosed\n\n# Between rules\n",
    ])
    func outlineKeepsRealHeadings(markdown: String) {
        #expect(OutlineParser.parse(markdown).map(\.title) == ["Between rules"])
    }
}
