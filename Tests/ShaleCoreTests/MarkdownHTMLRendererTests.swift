import Foundation
import Testing
@testable import ShaleCore

struct MarkdownHTMLRendererTests {
    @Test func rendersStandaloneUTF8WithSemanticFormatting() throws {
        let html = try render("""
        # Café & tea

        3. **Bold** and *italic*
           - Nested ~~obsolete~~

        > Quoted & readable

        First\\
        Second

        ---

        ~~~swift
        let tag = "<em>"
        ~~~
        """)

        #expect(html.hasPrefix("<!doctype html>\n<html>"))
        #expect(html.hasSuffix("</body>\n</html>"))
        #expect(html.contains("<meta charset=\"utf-8\">"))
        #expect(html.contains("<title>Café &amp; tea</title>"))
        #expect(html.contains("<style>"))
        #expect(html.contains("<h1 id=\"café--tea\">Café &amp; tea</h1>"))
        #expect(html.contains("<ol start=\"3\">"))
        #expect(html.contains("<strong>Bold</strong> and <em>italic</em>"))
        #expect(html.contains("<ul>\n<li><p>Nested <del>obsolete</del></p></li>"))
        #expect(html.contains("<blockquote>\n<p>Quoted &amp; readable</p>\n</blockquote>"))
        #expect(html.contains("First<br>\nSecond"))
        #expect(html.contains("<hr>"))
        #expect(html.contains("<pre><code>let tag = &quot;&lt;em&gt;&quot;\n</code></pre>"))
    }

    @Test func linksRemainNavigableAndUntrustedMarkupStaysText() throws {
        let html = try render("""
        # Overview

        [Jump](#overview) [External](https://example.com/?one=1&two=2) [Mail](mailto:someone@example.com)

        [**Unsafe**](javascript:alert%281%29) [Local](file:///etc/hosts) [Relative](//example.com/path) [Data](data:text/plain,hello)

        Literal <em>inline</em> and ![Café & tea](https://example.com/image.png).

        <script>illustration</script>
        """)

        #expect(html.contains("<a href=\"#overview\">Jump</a>"))
        #expect(html.contains("<h1 id=\"overview\">Overview</h1>"))
        #expect(html.contains("<a href=\"https://example.com/?one=1&amp;two=2\">External</a>"))
        #expect(html.contains("<a href=\"mailto:someone@example.com\">Mail</a>"))
        #expect(html.contains("<p><strong>Unsafe</strong> Local Relative Data</p>"))
        #expect(html.contains("Literal &lt;em&gt;inline&lt;/em&gt; and Café &amp; tea."))
        #expect(html.contains("&lt;script&gt;illustration&lt;/script&gt;"))
        #expect(!html.contains("<script"))
        #expect(!html.contains("<img"))
        #expect(!html.contains("image.png"))
    }

    @Test func allocatesDistinctIDsForCollidingHeadings() throws {
        let html = try render("""
        # Title

        ## Title-1

        ## **Title**

        [Jump to repeat](#title-2)
        """)

        #expect(html.contains("<h1 id=\"title\">Title</h1>"))
        #expect(html.contains("<h2 id=\"title-1\">Title-1</h2>"))
        #expect(html.contains("<h2 id=\"title-2\"><strong>Title</strong></h2>"))
        #expect(html.contains("<a href=\"#title-2\">Jump to repeat</a>"))
    }

    @Test func numbersRepeatedHeadingsAcrossLiteralSuffixes() throws {
        let headings = Array(repeating: "# Title", count: 5_000)
        let markdown = (["# Title-2"] + headings + ["# Title-1"]).joined(separator: "\n\n")
        let html = try render(markdown)

        #expect(html.contains("<h1 id=\"title-2\">Title-2</h1>"))
        #expect(html.contains("<h1 id=\"title-3\">Title</h1>"))
        #expect(html.contains("<h1 id=\"title-5000\">Title</h1>"))
        #expect(html.contains("<h1 id=\"title-1-1\">Title-1</h1>"))
    }

    @Test func rendersAlertsTablesTaskListsAndMermaidFigures() throws {
        let html = try render("""
        > [!WARNING]
        > Mind the **gap**.

        - [x] Done
        - [ ] Todo

        | Name | Count | Align |
        | :--- | :---: | ---: |
        | Alpha | 1 | Right |

        ```mermaid
        flowchart LR
            A --> B
        ```
        """)

        #expect(html.contains("<blockquote class=\"alert\">\n<p><strong>Warning</strong></p>\n<p>Mind the <strong>gap</strong>.</p>\n</blockquote>"))
        #expect(html.contains("<li><p>[x] Done</p></li>"))
        #expect(html.contains("<li><p>[ ] Todo</p></li>"))
        #expect(html.contains("<th style=\"text-align: left\">Name</th>"))
        #expect(html.contains("<th style=\"text-align: center\">Count</th>"))
        #expect(html.contains("<th style=\"text-align: right\">Align</th>"))
        #expect(html.contains("<td style=\"text-align: right\">Right</td>"))
        #expect(html.contains("<figure>\n<figcaption>Mermaid diagram source</figcaption>\n<pre><code>flowchart LR"))
    }

    @Test func preservesNestedTaskItemBlocksAndRejectsControlOrBackslashLinks() throws {
        let html = try render("""
        - [x] First paragraph

          Second paragraph inside task item.

        [Backslash](https://example.com/a\\b) [Space](<https://example.com/ok >) [Safe](https://example.com/ok)
        """)

        #expect(html.contains("<li><p>[x] First paragraph</p>\n<p>Second paragraph inside task item.</p></li>"))
        #expect(html.contains("<a href=\"https://example.com/ok\">Safe</a>"))
        #expect(!html.contains("https://example.com/a\\b"))
        #expect(!html.contains("href=\"https://example.com/ok \""))
    }

    private func render(_ markdown: String) throws -> String {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        return try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))
    }
}
