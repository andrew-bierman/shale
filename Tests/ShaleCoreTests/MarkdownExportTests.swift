import Foundation
import Testing
@testable import ShaleCore

struct MarkdownExportTests {
    @Test func snapshotKeepsActiveTextAndSeparatesTitleFromBasename() {
        var document = MarkdownDocument(text: "# Création 🪶\r\n\r\nEdited e\u{301}  \r\n\tTail\r\n")
        let originalBytes = Array(document.text.utf8)
        let snapshot = MarkdownExportSnapshot(
            markdown: document.text,
            fileURL: URL(fileURLWithPath: "/documents/Work Notes.markdown")
        )
        document.text = "Later edit"

        #expect(Array(snapshot.markdown.utf8) == originalBytes)
        #expect(snapshot.title == "Création 🪶")
        #expect(snapshot.basename == "Work Notes")
    }

    @Test func snapshotSanitizesExportBasenames() {
        let snapshot = MarkdownExportSnapshot(markdown: "# Café / notes: draft")
        #expect(snapshot.title == "Café / notes: draft")
        #expect(snapshot.basename == "Café - notes- draft")
        #expect(MarkdownExportSnapshot(markdown: "# ...").basename == "Untitled")
        #expect(MarkdownExportSnapshot(
            markdown: "# Safe title",
            fileURL: URL(fileURLWithPath: "/documents/::.md")
        ).basename == "Safe title")
    }

    @Test func fitsLongExistingDocumentNameForBothExports() {
        let sourceStem = String(repeating: "a", count: 252)
        let snapshot = MarkdownExportSnapshot(
            markdown: "# Different title",
            fileURL: URL(fileURLWithPath: "/documents/\(sourceStem).md")
        )

        #expect(snapshot.basename == String(sourceStem.prefix(250)))
        #expect((snapshot.basename + ".pdf").utf8.count == 254)
        #expect((snapshot.basename + ".html").utf8.count == 255)
    }

    @Test func fitsTitleDerivedNameWithoutSplittingCharacters() {
        let prefix = String(repeating: "a", count: 249)
        let title = prefix + "🇺🇸 and more"
        let snapshot = MarkdownExportSnapshot(markdown: "# \(title)")

        #expect(snapshot.title == title)
        #expect(snapshot.basename == prefix)
    }

    @Test func fitsTitleWhenFileSystemDecomposesAccents() {
        let title = String(repeating: "é", count: 140)
        let snapshot = MarkdownExportSnapshot(markdown: "# \(title)")

        #expect(snapshot.basename == String(title.prefix(83)))
        #expect((snapshot.basename + ".html").decomposedStringWithCanonicalMapping.utf8.count <= 255)
    }

    @Test func parsesFormattingAndNestedLists() {
        let snapshot = MarkdownExportSnapshot(markdown: """
        # Guide

        A *quiet* **strong** [link](https://example.com) and `code`.

        3. First
           - Nested
        4. Second

        ```swift
        let title = "旅"
        ```
        """)
        let parsed = MarkdownExportDocument(snapshot: snapshot)

        #expect(parsed.blocks == [
            .heading(level: 1, content: [.text("Guide")]),
            .paragraph([
                .text("A "), .emphasis([.text("quiet")]), .text(" "),
                .strong([.text("strong")]), .text(" "),
                .link(destination: "https://example.com", content: [.text("link")]),
                .text(" and "), .code("code"), .text(".")
            ]),
            .orderedList(start: 3, items: [
                .init(blocks: [
                    .paragraph([.text("First")]),
                    .unorderedList([.init(blocks: [.paragraph([.text("Nested")])], isChecked: nil)])
                ], isChecked: nil),
                .init(blocks: [.paragraph([.text("Second")])], isChecked: nil)
            ]),
            .codeBlock(language: "swift", code: "let title = \"旅\"\n")
        ])
    }

    @Test func preservesLiteralHTMLAndImageAltText() {
        let snapshot = MarkdownExportSnapshot(markdown: """
        <div>Literal</div>

        ![Photo *caption*](https://example.com/photo.png)
        """)
        let blocks = MarkdownExportDocument(snapshot: snapshot).blocks
        #expect(blocks.first == .rawHTML("<div>Literal</div>\n"))
        #expect(blocks.last == .paragraph([.image(alt: "Photo caption", source: "https://example.com/photo.png")]))
    }

    @Test func alertsHaveATitleAndDiagramsKeepLabelledSource() {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        > [!WARNING]
        > Mind the gap.

        > Plain quote [!NOTE]

        ```mermaid
        flowchart LR
            A --> B
        ```
        """))
        #expect(document.blocks.first == .alert(kind: .warning, content: [.paragraph([.text("Mind the gap.")])]))
        #expect(document.blocks[1] == .blockQuote([.paragraph([.text("Plain quote [!NOTE]")])]))
        #expect(document.mermaidSources == ["flowchart LR\n    A --> B\n"])

        let html = String(decoding: MarkdownHTMLRenderer.render(document), as: UTF8.self)
        #expect(html.contains("<strong>Warning</strong>"))
        #expect(!html.contains("[!WARNING]"))
        #expect(html.contains("<figcaption>Mermaid diagram source</figcaption>"))
    }

    @Test func richTextRendererPreservesPlainTextFormattingListsAndSafeLinks() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        # Export Heading

        Paragraph with **bold**, *italic*, `inlineCode`, and [Safe](https://example.com) plus [Trimmed]( https://bad.example.com ).

        - [x] Done item
        - [ ] Open item
        """))

        let rendered = try MarkdownRichTextRenderer.render(document)
        #expect(!rendered.rtf.isEmpty)
        #expect(rendered.plainText.contains("Export Heading"))
        #expect(rendered.plainText.contains("inlineCode"))
        #expect(rendered.plainText.contains("☑\tDone item"))
        #expect(rendered.plainText.contains("☐\tOpen item"))
    }
}
