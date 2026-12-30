import Foundation
import Testing
@testable import ShaleCore

@Suite("Renderer and Parser Fast Paths & Caching")
struct RendererAndParserPerfTests {
    @Test("MarkdownHTMLRenderer single-pass escaping handles plain ASCII, all 5 special chars, and UTF-8 emoji")
    func htmlEscapingAndBufferedRendering() throws {
        let markdown = """
        # Title & <Tag> "Quotes" 'Single'

        Plain ASCII paragraph without escapes.

        Café 🚀 & a < b > c "quoted" 'ok'

        > [!WARNING]
        > Watch out for `a < b && c > d "q" 's'`

        - [x] Done & verified
        - [ ] Pending <next>

        | Left | Center | Right |
        | :--- | :----: | ----: |
        | a & b | "c" | 'd' |

        ```mermaid
        graph TD
            A[Start] --> B[End]
        ```

        [Safe](https://example.com/?a=1&b=2) and [Unsafe](javascript:alert%281%29)
        """

        let exportDoc = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        let html = try #require(String(data: MarkdownHTMLRenderer.render(exportDoc), encoding: .utf8))

        #expect(html.contains("<title>Title &amp; &lt;Tag&gt; &quot;Quotes&quot; &#39;Single&#39;</title>"))
        #expect(html.contains("<p>Plain ASCII paragraph without escapes.</p>"))
        #expect(html.contains("Café 🚀 &amp; a &lt; b &gt; c “quoted” ‘ok’"))
        #expect(html.contains("<blockquote class=\"alert\">\n<p><strong>Warning</strong></p>"))
        #expect(html.contains("<code>a &lt; b &amp;&amp; c &gt; d &quot;q&quot; &#39;s&#39;</code>"))
        #expect(html.contains("<li><p>[x] Done &amp; verified</p></li>"))
        #expect(html.contains("<li><p>[ ] Pending &lt;next&gt;</p></li>"))
        #expect(html.contains("style=\"text-align: center\""))
        #expect(html.contains("<figure>\n<figcaption>Mermaid diagram source</figcaption>"))
        #expect(html.contains("<a href=\"https://example.com/?a=1&amp;b=2\">Safe</a>"))
        #expect(!html.contains("javascript:alert"))
        #expect(html.contains("and Unsafe"))
    }

    @Test("AlertParser fast-exit and cached parsing agree across documents")
    func alertParserPrefilterAndCache() {
        #expect(AlertParser.parse("").isEmpty)
        #expect(AlertParser.parse("# Plain document\n\n> Regular quote without markers\n").isEmpty)
        #expect(AlertParser.parse("Brackets [only] and bang ! separately").isEmpty)

        let source = """
        > [!NOTE]
        > First callout

        ```md
        > [!WARNING]
        > Ignored inside code fence
        ```

        > [!TIP]
        > Second callout
        """

        let first = AlertParser.parse(source)
        let second = AlertParser.parse(source)
        #expect(first == second)
        #expect(first.map(\.kind) == [.note, .tip])
        #expect(first.map(\.body) == ["First callout", "Second callout"])
    }

    @Test("TaskListEditor fast-exit and cached parsing preserve toggle fidelity")
    func taskListEditorPrefilterAndCache() {
        #expect(TaskListEditor.parse("").isEmpty)
        #expect(TaskListEditor.parse("- Regular bullet\n- Another [link](https://example.com)\n").isEmpty)

        let source = """
        - [ ] First task
        - [X] Second task
        ```
        - [ ] Ignored in code fence
        ```
        * [x] Third task
        """

        let first = TaskListEditor.parse(source)
        let second = TaskListEditor.parse(source)
        #expect(first == second)
        #expect(first.map(\.isChecked) == [false, true, true])
        #expect(first.map(\.text) == ["First task", "Second task", "Third task"])

        let toggled = TaskListEditor.toggleTask(in: source, at: 0)
        #expect(TaskListEditor.parse(toggled).map(\.isChecked) == [true, true, true])
    }

    @Test("EditorFolding fast-exit, cache, and identical-text remap fast path")
    func editorFoldingPrefilterAndCache() {
        #expect(EditorFolding.regions(in: "").isEmpty)
        #expect(EditorFolding.regions(in: "Just plain text\nacross multiple lines\n").isEmpty)

        let source = """
        # Intro
        Hello world

        ```swift
        let x = 1
        ```

        ## Next
        Body line
        """

        let first = EditorFolding.regions(in: source)
        let second = EditorFolding.regions(in: source)
        #expect(first == second)
        #expect(first.count == 3)

        let folded: Set<Int> = [1, 4]
        #expect(EditorFolding.remapStartLines(folded, from: source, to: source) == folded)
        #expect(EditorFolding.remapStartLines(folded, from: source, to: "\n" + source) == [2, 5])
    }
}
