import Foundation
import Testing
import ShaleCore

@Suite("OutlineNavigation")
struct OutlineNavigationTests {
    @Test("Outline and editor agree on exact occurrences and UTF-16 ranges", arguments: ["\n", "\r\n"])
    func headingRanges(lineEnding: String) throws {
        let markdown = [
            "", "# 日本😀", "", "## Topic", "### Topic", "## Topic-1",
            "```", "# Hidden", "```", "## Café",
        ].joined(separator: lineEnding)
        let headings = OutlineParser.parse(markdown)
        #expect(headings.map(\.lineNumber) == [2, 4, 5, 6, 10])
        #expect(headings.map(\.level) == [1, 2, 3, 2, 2])
        #expect(headings.map(\.slug) == ["日本", "topic", "topic-1", "topic-1", "café"])

        let duplicate = try #require(OutlineParser.resolve(lineNumber: 5, slug: "topic-1", in: markdown))
        let numeric = try #require(OutlineParser.resolve(lineNumber: 6, slug: "topic-1", in: markdown))
        #expect(duplicate.sourceRange == NSRange(location: 14 + 4 * lineEnding.utf16.count, length: 9))
        #expect(numeric.sourceRange == NSRange(location: 23 + 5 * lineEnding.utf16.count, length: 10))
        #expect((markdown as NSString).substring(with: duplicate.sourceRange) == "### Topic")
        #expect((markdown as NSString).substring(with: numeric.sourceRange) == "## Topic-1")
        #expect(OutlineParser.resolve(lineNumber: 4, slug: "topic-1", in: markdown) == nil)
        #expect(OutlineParser.resolve(lineNumber: 8, slug: "hidden", in: markdown) == nil)
    }

    @Test("Each pane reveals an activation once and can reveal the same row again")
    func panesConsumeIndependently() throws {
        let markdown = "# Intro"
        let heading = try #require(OutlineParser.parse(markdown).first)
        let source = OutlineNavigation.SourceVersion(documentID: UUID(), revision: 0)
        var navigation = OutlineNavigation()
        navigation.activate(heading, in: source)
        let first = try #require(navigation.request?.token)

        let deferred = navigation.consume(first, in: .preview, source: source, markdown: markdown) { _ in false }
        #expect(deferred == nil)
        let editor = navigation.consume(first, in: .editor, source: source, markdown: markdown)
        let preview = navigation.consume(first, in: .preview, source: source, markdown: markdown)
        #expect(editor?.sourceRange == NSRange(location: 0, length: 7))
        #expect(editor == preview)
        let alreadyShown = navigation.consume(first, in: .editor, source: source, markdown: markdown)
        #expect(alreadyShown == nil)

        navigation.activate(heading, in: source)
        let repeatToken = try #require(navigation.request?.token)
        #expect(repeatToken != first)
        let superseded = navigation.consume(first, in: .preview, source: source, markdown: markdown)
        #expect(superseded == nil)
        let repeated = navigation.consume(repeatToken, in: .editor, source: source, markdown: markdown)
        #expect(repeated == editor)
    }

    @Test("Editing or replacing a document invalidates a queued heading despite matching line and slug")
    func staleActivation() throws {
        let original = "# Topic\nold section\n# Topic\nremaining section\n# Topic"
        let revised = "# Topic\nremaining section\n# Topic"
        let selected = try #require(OutlineParser.parse(original).last(where: { $0.lineNumber == 3 }))
        let replacement = try #require(OutlineParser.parse(revised).last)
        #expect(selected.id == replacement.id)
        let documentID = UUID()
        let originalSource = OutlineNavigation.SourceVersion(documentID: documentID, revision: 0)
        let revisedSource = OutlineNavigation.SourceVersion(documentID: documentID, revision: 1)
        let otherDocument = OutlineNavigation.SourceVersion(documentID: UUID(), revision: 1)
        var navigation = OutlineNavigation()
        navigation.activate(selected, in: originalSource)
        let staleToken = try #require(navigation.request?.token)
        let replacedHeading = navigation.consume(staleToken, in: .editor, source: revisedSource, markdown: revised)
        #expect(replacedHeading == nil)
        navigation.sourceDidChange(to: revisedSource)
        #expect(navigation.request == nil)

        navigation.activate(replacement, in: revisedSource)
        let current = try #require(navigation.request?.token)
        let revealed = navigation.consume(current, in: .editor, source: revisedSource, markdown: revised)
        #expect(revealed?.heading == replacement)
        let other = navigation.consume(current, in: .preview, source: otherDocument, markdown: revised)
        #expect(other == nil)
        navigation.sourceDidChange(to: otherDocument)
        #expect(navigation.request == nil)
    }

    // MARK: - Cursor Breadcrumbs

    @Test("Computes cursor breadcrumb trail across nested headings, siblings, skipped levels, and resets")
    func cursorBreadcrumbs() {
        let markdown = [
            "Preamble line",      // 1
            "# Guide",            // 2
            "Intro body",         // 3
            "## Setup",           // 4
            "### macOS",          // 5
            "Install steps",      // 6
            "### iOS",            // 7
            "## Usage",           // 8
            "#### Deep Note",     // 9 (skipped H3)
            "# Appendix",         // 10
            "Closing notes",      // 11
        ].joined(separator: "\n")

        let headings = OutlineParser.parse(markdown)

        #expect(OutlineNavigation.breadcrumbs(forLine: 0, in: headings).isEmpty)
        #expect(OutlineNavigation.breadcrumbs(forLine: 1, in: headings).isEmpty)
        #expect(OutlineNavigation.breadcrumbPath(forLine: 1, in: markdown) == nil)

        #expect(OutlineNavigation.breadcrumbs(forLine: 2, in: headings).map(\.title) == ["Guide"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 3, in: headings).map(\.title) == ["Guide"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 4, in: headings).map(\.title) == ["Guide", "Setup"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 6, in: headings).map(\.title) == ["Guide", "Setup", "macOS"])
        #expect(OutlineNavigation.breadcrumbPath(forLine: 6, in: markdown) == "Guide › Setup › macOS")
        #expect(OutlineNavigation.breadcrumbPath(forLine: 6, in: headings, separator: " > ") == "Guide > Setup > macOS")
        #expect(OutlineNavigation.breadcrumbs(forLine: 7, in: headings).map(\.title) == ["Guide", "Setup", "iOS"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 8, in: headings).map(\.title) == ["Guide", "Usage"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 9, in: headings).map(\.title) == ["Guide", "Usage", "Deep Note"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 10, in: headings).map(\.title) == ["Appendix"])
        #expect(OutlineNavigation.breadcrumbs(forLine: 50, in: headings).map(\.title) == ["Appendix"])
        #expect(OutlineNavigation.activeHeading(forLine: 6, in: markdown)?.title == "macOS")
        #expect(OutlineNavigation.activeHeading(forLine: 1, in: markdown) == nil)
    }

    @Test("Breadcrumbs tolerate out-of-order heading arrays cleanly")
    func breadcrumbsOutOfOrderHeadings() {
        let h2 = OutlineHeading(level: 2, title: "Child", slug: "child", lineNumber: 5)
        let h1 = OutlineHeading(level: 1, title: "Root", slug: "root", lineNumber: 1)
        let h3 = OutlineHeading(level: 3, title: "Leaf", slug: "leaf", lineNumber: 9)

        #expect(OutlineNavigation.breadcrumbs(forLine: 10, in: [h3, h1, h2]).map(\.title) == ["Root", "Child", "Leaf"])
    }

    // MARK: - Parent, Sibling, and Adjacent Heading Navigation

    @Test("Navigates parent, next/previous siblings, and respects parent scope boundaries")
    func parentAndSiblingNavigation() {
        let markdown = [
            "# Doc A",           // 1  [0]
            "## Section 1",      // 2  [1]
            "### Detail 1a",     // 3  [2]
            "body line",         // 4
            "### Detail 1b",     // 5  [3]
            "## Section 2",      // 6  [4]
            "#### Skipped 2a",   // 7  [5]
            "### Detail 2b",     // 8  [6]
            "#### Deep 2b-i",    // 9  [7]
            "## Section 3",      // 10 [8]
            "# Doc B",           // 11 [9]
            "## B-Section 1",    // 12 [10]
        ].joined(separator: "\n")

        let headings = OutlineParser.parse(markdown)
        #expect(headings.count == 11)

        let docA = headings[0]
        let sec1 = headings[1]
        let detail1a = headings[2]
        let detail1b = headings[3]
        let sec2 = headings[4]
        let skipped2a = headings[5]
        let detail2b = headings[6]
        let deep2bi = headings[7]
        let sec3 = headings[8]
        let docB = headings[9]
        let bSec1 = headings[10]

        // Parent navigation
        #expect(OutlineNavigation.parentHeading(of: docA, in: headings) == nil)
        #expect(OutlineNavigation.parentHeading(of: docB, in: headings) == nil)
        #expect(OutlineNavigation.parentHeading(of: sec1, in: headings) == docA)
        #expect(OutlineNavigation.parentHeading(of: detail1a, in: headings) == sec1)
        #expect(OutlineNavigation.parentHeading(of: skipped2a, in: headings) == sec2)
        #expect(OutlineNavigation.parentHeading(of: detail2b, in: headings) == sec2)
        #expect(OutlineNavigation.parentHeading(of: deep2bi, in: headings) == detail2b)
        #expect(OutlineNavigation.parentHeading(of: bSec1, in: headings) == docB)
        #expect(OutlineNavigation.parentHeading(forLine: 4, in: markdown) == sec1)

        // Next sibling navigation (skips descendants, stops at parent boundary)
        #expect(OutlineNavigation.nextSibling(of: docA, in: headings) == docB)
        #expect(OutlineNavigation.nextSibling(of: docB, in: headings) == nil)
        #expect(OutlineNavigation.nextSibling(of: sec1, in: headings) == sec2)
        #expect(OutlineNavigation.nextSibling(of: sec2, in: headings) == sec3)
        #expect(OutlineNavigation.nextSibling(of: sec3, in: headings) == nil)
        #expect(OutlineNavigation.nextSibling(of: detail1a, in: headings) == detail1b)
        #expect(OutlineNavigation.nextSibling(of: detail1b, in: headings) == nil)
        #expect(OutlineNavigation.nextSibling(of: skipped2a, in: headings) == nil)
        #expect(OutlineNavigation.nextSibling(forLine: 4, in: markdown) == detail1b)

        // Previous sibling navigation (skips descendants, stops at parent boundary)
        #expect(OutlineNavigation.previousSibling(of: docA, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(of: docB, in: headings) == docA)
        #expect(OutlineNavigation.previousSibling(of: sec1, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(of: sec2, in: headings) == sec1)
        #expect(OutlineNavigation.previousSibling(of: sec3, in: headings) == sec2)
        #expect(OutlineNavigation.previousSibling(of: bSec1, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(of: detail1b, in: headings) == detail1a)
        #expect(OutlineNavigation.previousSibling(of: detail1a, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(of: detail2b, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(of: deep2bi, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(forLine: 5, in: markdown) == detail1a)

        // Missing heading returns nil
        let orphan = OutlineHeading(level: 2, title: "Missing", slug: "missing", lineNumber: 99)
        #expect(OutlineNavigation.parentHeading(of: orphan, in: headings) == nil)
        #expect(OutlineNavigation.nextSibling(of: orphan, in: headings) == nil)
        #expect(OutlineNavigation.previousSibling(of: orphan, in: headings) == nil)

        // Linear adjacent headings
        #expect(OutlineNavigation.nextHeading(afterLine: 0, in: headings) == docA)
        #expect(OutlineNavigation.nextHeading(afterLine: 4, in: headings) == detail1b)
        #expect(OutlineNavigation.nextHeading(afterLine: 12, in: headings) == nil)
        #expect(OutlineNavigation.previousHeading(beforeLine: 1, in: headings) == nil)
        #expect(OutlineNavigation.previousHeading(beforeLine: 4, in: headings) == detail1a)
        #expect(OutlineNavigation.previousHeading(beforeLine: 12, in: headings) == docB)
    }

    // MARK: - Outline Hierarchy Diagnostics

    @Test("Clean heading hierarchy produces zero lint diagnostics")
    func lintCleanHierarchy() {
        let markdown = """
        ---
        # YAML comment should not count as an H1
        title: Clean Guide
        ---
        # Main Title
        ## Overview
        ### Architecture
        ## Usage
        ### Shortcuts
        #### Keyboard
        ## Appendix
        """

        #expect(OutlineNavigation.lint(markdown).isEmpty)

        let bodyOnly = """
        # Main Title
        ## Overview
        ### Architecture
        ## Usage
        ### Shortcuts
        #### Keyboard
        ## Appendix
        """
        #expect(OutlineNavigation.lint(headings: OutlineParser.parse(bodyOnly)).isEmpty)
    }

    @Test("Lint detects skipped heading levels, multiple H1s, empty titles, and duplicate titles", arguments: ["\n", "\r\n"])
    func lintDetectsAllIssueKinds(newline: String) {
        let markdown = [
            "\u{FEFF}# Intro",   // 1: first H1
            "### Skipped",       // 2: skipped H1 -> H3
            "##   ",             // 3: empty H2 title
            "### ###",           // 4: empty H3 title (closing hashes only)
            "```markdown",       // 5: fenced code start
            "# Fenced H1",       // 6: ignored
            "##### Fenced Skip", // 7: ignored
            "```",               // 8: fenced code end
            "<!--",              // 9: comment start
            "# Comment H1",      // 10: ignored
            "-->",               // 11: comment end
            "# Intro",           // 12: multiple H1 (first=1) AND duplicate title "Intro" (first=1)
            "##  skipped ",      // 13: duplicate title "skipped" (first=2)
        ].joined(separator: newline)

        let issues = OutlineNavigation.lint(markdown)
        #expect(issues == [
            OutlineLintIssue(
                lineNumber: 2,
                level: 3,
                title: "Skipped",
                kind: .skippedHeadingLevel(from: 1, to: 3)
            ),
            OutlineLintIssue(
                lineNumber: 3,
                level: 2,
                title: "",
                kind: .emptyHeadingTitle
            ),
            OutlineLintIssue(
                lineNumber: 4,
                level: 3,
                title: "",
                kind: .emptyHeadingTitle
            ),
            OutlineLintIssue(
                lineNumber: 12,
                level: 1,
                title: "Intro",
                kind: .multipleH1(firstLineNumber: 1)
            ),
            OutlineLintIssue(
                lineNumber: 12,
                level: 1,
                title: "Intro",
                kind: .duplicateHeadingTitle(title: "Intro", firstLineNumber: 1)
            ),
            OutlineLintIssue(
                lineNumber: 13,
                level: 2,
                title: "skipped",
                kind: .duplicateHeadingTitle(title: "skipped", firstLineNumber: 2)
            ),
        ])

        #expect(issues[0].message.contains("H1"))
        #expect(issues[0].message.contains("H3"))
        #expect(issues[1].message.contains("empty"))
        #expect(issues[3].message.contains("line 1"))
        #expect(issues[4].message.contains("Intro"))
    }

    @Test("Lint works directly on pre-parsed or manually constructed OutlineHeading arrays")
    func lintFromHeadingsArray() async {
        let headings = [
            OutlineHeading(level: 1, title: "Alpha", slug: "alpha", lineNumber: 1),
            OutlineHeading(level: 2, title: "   ", slug: "", lineNumber: 3),
            OutlineHeading(level: 5, title: "Deep", slug: "deep", lineNumber: 6),
            OutlineHeading(level: 1, title: "ALPHA", slug: "alpha-1", lineNumber: 10),
        ]

        let issues = OutlineNavigation.lint(headings: headings)
        #expect(issues.map(\.kind) == [
            .emptyHeadingTitle,
            .skippedHeadingLevel(from: 2, to: 5),
            .multipleH1(firstLineNumber: 1),
            .duplicateHeadingTitle(title: "ALPHA", firstLineNumber: 1),
        ])
        #expect(Set(issues).count == 4)

        let transferred = await Task.detached { issues }.value
        #expect(transferred == issues)
    }

    @Test("Binary-searched navigation handles duplicate-line headings and hash-free lint fast path")
    func duplicateLineNavigationAndHashFreeLint() {
        #expect(OutlineNavigation.lint("Plain prose paragraph without any heading markers.\nSecond line.").isEmpty)

        let first = OutlineHeading(level: 2, title: "Alpha", slug: "alpha", lineNumber: 10)
        let secondSameLine = OutlineHeading(level: 2, title: "Beta", slug: "beta", lineNumber: 10)
        let child = OutlineHeading(level: 3, title: "Detail", slug: "detail", lineNumber: 15)
        let next = OutlineHeading(level: 2, title: "Gamma", slug: "gamma", lineNumber: 20)
        let headings = [first, secondSameLine, child, next]

        #expect(OutlineNavigation.nextSibling(of: first, in: headings) == secondSameLine)
        #expect(OutlineNavigation.nextSibling(of: secondSameLine, in: headings) == next)
        #expect(OutlineNavigation.previousSibling(of: secondSameLine, in: headings) == first)
        #expect(OutlineNavigation.parentHeading(of: child, in: headings) == secondSameLine)
        #expect(OutlineNavigation.nextHeading(afterLine: 10, in: headings) == child)
        #expect(OutlineNavigation.previousHeading(beforeLine: 10, in: headings) == nil)
        #expect(OutlineNavigation.previousHeading(beforeLine: 15, in: headings) == secondSameLine)
    }
}

@Suite("TitleExtractor")
struct TitleExtractorTests {
    @Test("Extracts quoted, unquoted, escaped, and block-scalar YAML frontmatter titles", arguments: ["\n", "\r\n"])
    func frontmatterTitles(newline: String) {
        let unquoted = [
            "\u{FEFF}---",
            "author: Andrew",
            "title: Shale Architecture Notes # draft",
            "---",
            "# Heading Title",
        ].joined(separator: newline)
        #expect(TitleExtractor.extractFrontmatterTitle(from: unquoted) == "Shale Architecture Notes")
        #expect(
            TitleExtractor.resolveTitle(from: unquoted)
                == TitleExtractor.ResolvedTitle(title: "Shale Architecture Notes", source: .frontmatter)
        )

        let doubleQuoted = [
            "---",
            #"title: "Shale: \"v2\" \\ Issue #133" # comment"#,
            "...",
            "# Fallback",
        ].joined(separator: newline)
        #expect(TitleExtractor.extractTitle(from: doubleQuoted) == #"Shale: "v2" \ Issue #133"#)

        let singleQuoted = [
            "---",
            "title: 'Andrew''s C:\\Notes #1' # comment",
            "---",
            "# Fallback",
        ].joined(separator: newline)
        #expect(TitleExtractor.extractTitle(from: singleQuoted) == "Andrew's C:\\Notes #1")

        let unquotedHash = [
            "---",
            "title: C# Guide",
            "---",
        ].joined(separator: newline)
        #expect(TitleExtractor.extractTitle(from: unquotedHash) == "C# Guide")

        let foldedScalar = [
            "---",
            "title: >-",
            "  Streaming Markdown",
            "  Architecture",
            "---",
            "# Fallback",
        ].joined(separator: newline)
        #expect(TitleExtractor.extractTitle(from: foldedScalar) == "Streaming Markdown Architecture")
    }

    @Test("Ignores empty, null, nested, malformed, or unclosed frontmatter titles and skips YAML comments")
    func frontmatterFallbacks() {
        let url = URL(fileURLWithPath: "/docs/design-doc.md")

        let nestedOnly = """
        ---
        author:
          title: Staff Engineer
        # YAML comment should not become H1
        ---
        # Document Heading
        """
        #expect(TitleExtractor.extractFrontmatterTitle(from: nestedOnly) == nil)
        #expect(TitleExtractor.extractTitle(from: nestedOnly, fileURL: url) == "Document Heading")

        for emptyValue in ["", "\"\"", "\"   \"", "''", "null", "NULL", "~", "# just comment", "\"unclosed"] {
            let doc = "---\ntitle: \(emptyValue)\n---\n# Real Heading"
            #expect(TitleExtractor.extractFrontmatterTitle(from: doc) == nil)
            #expect(TitleExtractor.extractTitle(from: doc, fileURL: url) == "Real Heading")
        }

        let unclosed = """
        ---
        title: Never Closed
        # Actual H1
        """
        #expect(TitleExtractor.extractFrontmatterTitle(from: unclosed) == nil)
        #expect(TitleExtractor.extractTitle(from: unclosed, fileURL: url) == "Actual H1")
    }

    @Test("Extracts Setext H1 headings and respects document order against ATX H1")
    func setextAndATXPrecedence() {
        let setextH1 = """
        **Shale** *Guide*
        =================

        # Later ATX H1
        """
        #expect(
            TitleExtractor.resolveTitle(from: setextH1)
                == TitleExtractor.ResolvedTitle(title: "Shale Guide", source: .setextHeading(level: 1))
        )

        let atxFirst = """
        # First ATX

        Second Setext
        =============
        """
        #expect(
            TitleExtractor.resolveTitle(from: atxFirst)
                == TitleExtractor.ResolvedTitle(title: "First ATX", source: .atxHeading(level: 1))
        )

        let hiddenSetext = """
        ```markdown
        Hidden Fence Title
        ==================
        ```

        <!--
        Hidden Comment Title
        ====================
        -->

        #
        ===

        - List Item
        ===

        > Blockquote
        ===

        Visible Title
        ===
        """
        #expect(TitleExtractor.extractTitle(from: hiddenSetext) == "Visible Title")
    }

    @Test("Preserves H1-only default while allowing optional fallback to any ATX or Setext heading")
    func headingLevelFallbackOptions() {
        let url = URL(fileURLWithPath: "/docs/quarterly-notes.md")

        let setextH2 = """
        Quarterly Summary
        -----------------

        Body text.
        """
        #expect(TitleExtractor.extractTitle(from: setextH2) == "Untitled")
        #expect(TitleExtractor.extractTitle(from: setextH2, fileURL: url) == "quarterly-notes")
        #expect(
            TitleExtractor.resolveTitle(from: setextH2, fileURL: url, fallbackToAnyHeading: false)
                == TitleExtractor.ResolvedTitle(title: "quarterly-notes", source: .filename)
        )
        #expect(
            TitleExtractor.resolveTitle(from: setextH2, fileURL: url, fallbackToAnyHeading: true)
                == TitleExtractor.ResolvedTitle(title: "Quarterly Summary", source: .setextHeading(level: 2))
        )

        let atxH2 = "## Only Section\nBody"
        #expect(TitleExtractor.extractTitle(from: atxH2) == "Untitled")
        #expect(
            TitleExtractor.resolveTitle(from: atxH2, fallbackToAnyHeading: true)
                == TitleExtractor.ResolvedTitle(title: "Only Section", source: .atxHeading(level: 2))
        )
        #expect(
            TitleExtractor.resolveTitle(from: "Plain body only")
                == TitleExtractor.ResolvedTitle(title: "Untitled", source: .untitled)
        )
    }
}
