import Foundation
import Testing
@testable import ShaleCore

@Suite("AlertParser & Utility Edge Cases")
struct AlertAndUtilityEdgeCaseTests {
    // MARK: - AlertParser

    @Test("AlertParser ignores alerts inside backtick and tilde fenced code blocks")
    func alertParserSkipsFencedCodeBlocks() {
        let md = """
        ```markdown
        > [!NOTE]
        > Inside backtick fence
        ```

        ~~~~md
        > [!WARNING]
        > Inside tilde fence
        ~~~
        > [!CAUTION]
        > Still inside 4-tilde fence
        ~~~~

        > [!TIP]
        > Live alert after fences
        """

        let alerts = AlertParser.parse(md)
        #expect(alerts == [
            GitHubAlert(kind: .tip, body: "Live alert after fences", startLine: 14, endLine: 15)
        ])
    }

    @Test("AlertParser ignores alerts inside single-line and multi-line HTML comments")
    func alertParserSkipsHTMLComments() {
        let md = """
        <!-- > [!NOTE] -->
        <!--
        > [!IMPORTANT]
        > Hidden inside comment
        -->
        > [!NOTE]
        > Visible alert
        <!--
        > [!WARNING]
        > Comment opened right after alert
        -->
        """

        let alerts = AlertParser.parse(md)
        #expect(alerts == [
            GitHubAlert(kind: .note, body: "Visible alert", startLine: 6, endLine: 7)
        ])
    }

    @Test("AlertParser enforces CommonMark 0..3 leading-space limit and preserves nested code fences")
    func alertParserIndentationAndNestedFences() {
        let md = """
            > [!NOTE]
            > Indented code block, not a blockquote

           > [!IMPORTANT]
           > Indented 3 spaces is valid
           > ```swift
           > let value = 42
           > ```
        """

        let alerts = AlertParser.parse(md)
        #expect(alerts.count == 1)
        #expect(alerts[0].kind == .important)
        #expect(alerts[0].startLine == 4)
        #expect(alerts[0].endLine == 8)
        #expect(alerts[0].id == "4-IMPORTANT")
        #expect(alerts[0].body.contains("let value = 42"))
    }

    @Test("AlertParser handles unclosed code fences without emitting bogus alerts")
    func alertParserUnclosedFence() {
        let md = """
        > [!NOTE]
        > Before fence
        ```md
        > [!CAUTION]
        > Never closed
        """

        let alerts = AlertParser.parse(md)
        #expect(alerts == [
            GitHubAlert(kind: .note, body: "Before fence", startLine: 1, endLine: 2)
        ])
    }

    @Test("AlertKind metadata is complete for every case")
    func alertKindMetadata() {
        let titles = AlertKind.allCases.map(\.displayTitle)
        let symbols = AlertKind.allCases.map(\.systemImageName)
        #expect(titles == ["Note", "Tip", "Important", "Warning", "Caution"])
        #expect(symbols.allSatisfy { !$0.isEmpty })
        #expect(Set(symbols).count == AlertKind.allCases.count)
    }

    // MARK: - TitleExtractor & MarkdownExportSnapshot

    @Test("TitleExtractor strips inline Markdown syntax and falls back cleanly")
    func titleExtractorEdgeCases() {
        #expect(TitleExtractor.extractTitle(from: "# Hello **Shale** `v1`") == "Hello Shale v1")
        #expect(TitleExtractor.extractTitle(from: "# See [Guide](https://example.com)") == "See Guide")
        #expect(TitleExtractor.extractTitle(from: "## Only H2\nBody") == "Untitled")
        #expect(
            TitleExtractor.extractTitle(from: "## Only H2", fileURL: URL(fileURLWithPath: "/docs/Quarterly Notes.md"))
                == "Quarterly Notes"
        )
        #expect(
            TitleExtractor.extractTitle(from: "", fileURL: URL(fileURLWithPath: "/docs/   .md"))
                == "Untitled"
        )
    }

    @Test("MarkdownExportSnapshot sanitizes invalid path characters and enforces 250-byte UTF-8 budget")
    func exportSnapshotSanitizationAndTruncation() {
        let unsafeTitle = "# Report: Q1/Q2\\Draft\u{0007}..."
        let snap = MarkdownExportSnapshot(markdown: unsafeTitle)
        #expect(!snap.basename.contains("/"))
        #expect(!snap.basename.contains("\\"))
        #expect(!snap.basename.contains(":"))
        #expect(!snap.basename.hasPrefix("."))
        #expect(!snap.basename.hasSuffix("."))

        let dotOnly = MarkdownExportSnapshot(markdown: "# ...", fileURL: URL(fileURLWithPath: "/docs/..."))
        #expect(dotOnly.basename == "Untitled")

        // Decomposed accented character expands in NFD UTF-8; ensure byte budget is respected safely.
        let longHeading = "# " + String(repeating: "é", count: 200)
        let truncated = MarkdownExportSnapshot(markdown: longHeading)
        #expect(!truncated.basename.isEmpty)
        #expect(truncated.basename.decomposedStringWithCanonicalMapping.utf8.count <= 250)
    }

    // MARK: - ChangeDebounce

    @Test("ChangeDebounce clamps maximumWait >= quiet, caps streaming edits, and resets cleanly")
    func changeDebounceWindowBehavior() {
        let start = ContinuousClock.now

        var clamped = ChangeDebounce(quiet: .milliseconds(500), maximumWait: .milliseconds(100))
        #expect(clamped.maximumWait == .milliseconds(500))
        #expect(clamped.delay(forChangeAt: start) == .milliseconds(500))

        var debounce = ChangeDebounce(quiet: .milliseconds(200), maximumWait: .milliseconds(500))
        #expect(debounce.delay(forChangeAt: start) == .milliseconds(200))
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(350))) == .milliseconds(150))
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(600))) == .zero)

        debounce.reset()
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(600))) == .milliseconds(200))
    }

    // MARK: - EditorSourceSync

    @Test("EditorSourceSync distinguishes local edits, external reloads, and no-op commits")
    func editorSourceSyncTransitions() {
        var sync = EditorSourceSync(source: "initial")
        #expect(sync.acceptDocument("initial") == false)
        #expect(sync.commit(editor: "initial", document: "initial") == .unchanged)

        // Pure local editor edit publishes editor content and updates synchronized baseline.
        #expect(sync.commit(editor: "local edit", document: "initial") == .publishEditor)
        #expect(sync.commit(editor: "local edit", document: "local edit") == .unchanged)

        // External document change takes precedence when editor still holds stale content.
        #expect(sync.commit(editor: "local edit", document: "external change") == .reloadDocument)
        #expect(sync.acceptDocument("external change") == false)
        #expect(sync.commit(editor: "external change", document: "external change") == .unchanged)
    }

    // MARK: - DocumentStats

    @Test("DocumentStats handles empty, whitespace-only, CRLF, and multi-scalar Unicode text")
    func documentStatsEdgeCases() {
        #expect(DocumentStats.compute("") == DocumentStats(words: 0, characters: 0, lines: 0))
        #expect(DocumentStats.compute("   \t\n  \n") == DocumentStats(words: 0, characters: 8, lines: 3))
        #expect(DocumentStats.compute("one two\r\nthree") == DocumentStats(words: 3, characters: 13, lines: 2))
        #expect(DocumentStats.compute("👋 café\n") == DocumentStats(words: 2, characters: 7, lines: 2))
    }
}
