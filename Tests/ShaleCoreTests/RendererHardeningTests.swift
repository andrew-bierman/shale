import Foundation
import Testing
@testable import ShaleCore

@Suite("Renderer hardening")
struct RendererHardeningTests {
    // MARK: HTML structure

    @Test func tablesExportAsTablesWithColumnAlignment() throws {
        let html = try render("""
        | Name | Qty | Note |
        |:-----|----:|:----:|
        | Tea & milk | **3** | `x<y` |
        """)

        #expect(html.contains("<table>\n<thead>\n<tr>"))
        #expect(html.contains("<th style=\"text-align: left\">Name</th>"))
        #expect(html.contains("<th style=\"text-align: right\">Qty</th>"))
        #expect(html.contains("<th style=\"text-align: center\">Note</th>"))
        #expect(html.contains("<td style=\"text-align: left\">Tea &amp; milk</td>"))
        #expect(html.contains("<td style=\"text-align: right\"><strong>3</strong></td>"))
        #expect(html.contains("<td style=\"text-align: center\"><code>x&lt;y</code></td>"))
        #expect(html.contains("</tbody>\n</table>"))
        // The pipe syntax must not leak into the page as a run-on paragraph.
        #expect(!html.contains("|"))
    }

    @Test func tablesWithoutAlignmentOmitTheStyleAttribute() throws {
        let markdown = """
        | A | B |
        |---|---|
        | 1 | 2 |
        """
        let html = try render(markdown)
        #expect(html.contains("<tr><th>A</th><th>B</th></tr>"))
        #expect(html.contains("<tr><td>1</td><td>2</td></tr>"))
        #expect(!html.contains("text-align"))

        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        #expect(document.blocks == [
            .table(
                alignments: [nil, nil],
                header: [[.text("A")], [.text("B")]],
                rows: [[[.text("1")], [.text("2")]]]
            )
        ])
    }

    @Test func richTextKeepsOneLinePerTableRow() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        | A | B |
        |---|---|
        | 1 | 2 |
        """))
        #expect(try MarkdownRichTextRenderer.render(document).plainText == "A\tB\n1\t2\n")
    }

    @Test func taskMarkersStayInsideTheItemParagraph() throws {
        let html = try render("""
        - [x] Done
        - [ ] Todo
        - Plain
        """)

        #expect(html.contains("<li><p>[x] "))
        #expect(html.contains("<li><p>[ ] "))
        #expect(!html.contains("<li>[x] <p>"))
        #expect(!html.contains("<li>[ ] <p>"))
        #expect(html.contains("<li><p>Plain</p></li>"))
    }

    @Test func autolinksStayClickableAndEscaped() throws {
        let html = try render("See <https://example.com/a?b=1&c=2> now.")
        #expect(html.contains(
            "<a href=\"https://example.com/a?b=1&amp;c=2\">https://example.com/a?b=1&amp;c=2</a>"
        ))
    }

    @Test func headingsWithoutSlugCharactersGetDistinctFallbackIDs() throws {
        let html = try render("""
        # !!!

        # ???
        """)
        #expect(html.contains("<h1 id=\"heading\">!!!</h1>"))
        #expect(html.contains("<h1 id=\"heading-1\">???</h1>"))
    }

    // MARK: HTML injection

    @Test func obfuscatedSchemesAndRawMarkupNeverBecomeLiveHTML() throws {
        let html = try render("""
        [a](JAVASCRIPT:alert(1)) [b](&#106;avascript:alert(1)) [c](javascript&colon;alert(1))
        [d](VBScript:msgbox(1)) [e](DATA:text/html;base64,PHNjcmlwdD4=) [f](<  javascript:alert(1)>)
        [h](java&#9;script:alert(1)) [i](/local/path) [j](relative.html)

        Inline <img src=x onerror=alert(1)> and <style>body{display:none}</style>.

        </style><script>alert(1)</script>
        """)

        #expect(!html.contains("<a "))
        #expect(!html.contains("<script"))
        #expect(!html.contains("<img"))
        // Only the wrapper's own stylesheet element may exist.
        #expect(html.components(separatedBy: "<style>").count == 2)
        #expect(html.components(separatedBy: "</style>").count == 2)
    }

    @Test func titleCannotCloseTheTitleElement() throws {
        let html = try render("""
        # </title><script>alert(1)</script>

        Body
        """)

        #expect(html.components(separatedBy: "</title>").count == 2)
        #expect(!html.contains("<script"))
        #expect(html.contains("<p>Body</p>"))
    }

    @Test func codeFenceInfoStringCannotInjectMarkup() throws {
        let html = try render("""
        ~~~"><script>alert(1)</script> onload="x"
        code & <b>
        ~~~
        """)

        #expect(html.contains("<pre><code>code &amp; &lt;b&gt;\n</code></pre>"))
        #expect(!html.contains("<script"))
        #expect(!html.contains("onload=\"x\""))
    }

    // MARK: Export document and snapshot

    @Test func emptyDocumentExportsAnEmptyUntitledPage() throws {
        let snapshot = MarkdownExportSnapshot(markdown: "")
        #expect(snapshot.title == "Untitled")
        #expect(snapshot.basename == "Untitled")

        let document = MarkdownExportDocument(snapshot: snapshot)
        #expect(document.blocks.isEmpty)
        let html = try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))
        #expect(html.contains("<title>Untitled</title>"))
        #expect(html.contains("<main>\n\n</main>"))
    }

    @Test func exportIsDeterministic() {
        let markdown = """
        # Title

        ## Title

        | A | B |
        |---|---|
        | 1 | 2 |

        - [x] Done
        """
        let first = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        let second = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        #expect(first == second)
        #expect(MarkdownHTMLRenderer.render(first) == MarkdownHTMLRenderer.render(second))
    }

    @Test func snapshotFallsBackToTheFileNameWithoutAHeading() {
        let snapshot = MarkdownExportSnapshot(
            markdown: "No heading here",
            fileURL: URL(fileURLWithPath: "/documents/Trip Plan.md")
        )
        #expect(snapshot.title == "Trip Plan")
        #expect(snapshot.basename == "Trip Plan")
    }

    @Test func snapshotBasenameNeverStartsWithADot() {
        let snapshot = MarkdownExportSnapshot(markdown: "# .env notes")
        #expect(snapshot.title == ".env notes")
        #expect(snapshot.basename == "env notes")
    }

    @Test func snapshotBasenameDropsUnicodeLineSeparators() {
        let snapshot = MarkdownExportSnapshot(
            markdown: "Body",
            fileURL: URL(fileURLWithPath: "/documents/A\u{2028}B.md")
        )
        #expect(!snapshot.basename.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) }))
        #expect(snapshot.basename == "A-B")
    }

    // MARK: Code fences

    @Test func fenceInfoStringAttributesDoNotHideTheLanguage() {
        #expect(CodeFenceLanguage(fenceTag: "swift {1,3}") == .swift)
        #expect(CodeFenceLanguage(fenceTag: "swift{1,3}") == .swift)
        #expect(CodeFenceLanguage(fenceTag: "js title=\"x\"") == .javascript)
        #expect(CodeFenceLanguage(fenceTag: "TS,linenos") == .typescript)
        #expect(CodeFenceLanguage(fenceTag: "\tPython  {3}\n") == .python)
        #expect(CodeFenceLanguage(fenceTag: "c++ {2}") == .cpp)
        #expect(CodeFenceLanguage(fenceTag: "C#") == .csharp)
        #expect(CodeFenceLanguage(fenceTag: "{.swift}") == nil)
        #expect(CodeFenceLanguage(fenceTag: " ") == nil)
        #expect(CodeFenceLanguage(fenceTag: "swiftly") == nil)
    }

    @Test func commonFenceAliasesResolve() {
        let aliases: [String: CodeFenceLanguage] = [
            "jsx": .javascript, "mjs": .javascript, "cjs": .javascript, "TSX": .typescript,
            "zsh": .bash, "golang": .go, "patch": .diff, "htm": .html,
            "cc": .cpp, "cxx": .cpp, "hpp": .cpp, "kts": .kotlin
        ]
        for (tag, language) in aliases {
            #expect(CodeFenceLanguage(fenceTag: tag) == language, "Alias \(tag)")
        }
    }

    @Test func emptySourceAndUnknownInfoStringsStayPlain() async {
        let highlighter = CodeFenceHighlighter()
        let empty = await highlighter.highlight("", fenceTag: "swift {1,3}", appearance: .light)
        #expect(empty.source.isEmpty)
        #expect(empty.styledText == nil)
        #expect(empty.backgroundColor == nil)

        let unknown = await highlighter.highlight("x = 1\n", fenceTag: "{.unknown}", appearance: .dark)
        #expect(unknown.source == "x = 1\n")
        #expect(unknown.styledText == nil)
        #expect(unknown.backgroundColor == nil)
    }

    private func render(_ markdown: String) throws -> String {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        return try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))
    }
}
