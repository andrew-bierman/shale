import Foundation
import Testing
@testable import ShaleCore

struct OutlineReviewFixTests {
    @Test("Outline and Preview distinguish indented code from top-level fences", arguments: ["\n", "\r\n"])
    func fenceIndentation(newline: String) throws {
        let source = [
            "    ```",
            "",
            "## First",
            "",
            "   ```md",
            "    ```",
            "## Inside the fence",
            "   ```",
            "## Second",
        ].joined(separator: newline)
        let headings = OutlineParser.parse(source)
        let sections = OutlinePreviewContent.sections(in: source, headings: headings)

        #expect(headings.map(\.lineNumber) == [3, 9])
        #expect(headings.map(\.slug) == ["first", "second"])
        #expect(OutlineParser.resolve(lineNumber: 9, slug: "second", in: source)?.heading.id == "9-second")
        #expect(sections.dropFirst().map(\.id) == ["3-first", "9-second"])
        let first = try #require(sections.first { $0.id == "3-first" })
        #expect(String(first.body.characters).contains("## Inside the fence"))
    }

    @Test("Preview recovers an empty row in an ordered-list table", arguments: ["\n", "\r\n"])
    func nestedTableRowBoundaries(newline: String) throws {
        let source = [
            "## Topic",
            "",
            "100. List item",
            "",
            "     | Alpha | Beta |",
            "     | --- | --- |",
            "     | One | Two |",
            "     | | |",
            "     | Three | Four |",
            "",
            "101. Next item",
        ].joined(separator: newline)
        let section = try #require(OutlinePreviewContent.sections(in: source, headings: OutlineParser.parse(source)).last)
        let rows = String(section.body.characters).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("|") }

        #expect(rows == ["| Alpha | Beta |", "| --- | --- |", "| One | Two |", "| | |", "| Three | Four |"])
    }

    @Test("Preview renders each pipe line once and preserves trailing empty rows", arguments: ["\n", "\r\n"])
    func tableRowBoundaries(newline: String) throws {
        let header = ["| Alpha | Beta |", "| --- | --- |"]
        let scenarios = [
            (source: ["| | |", "| One | Two |", "| | |"], expected: ["| | |", "| One | Two |", "| | |"]),
            (source: ["|", "| One | Two |"], expected: ["|", "| One | Two |"]),
            (source: ["    | | |", "| One | Two |"], expected: ["| | |", "| One | Two |"]),
            (source: ["| \u{00A0} | |", "| One | Two |"], expected: ["| \u{00A0} |  |", "| One | Two |"]),
        ]

        for scenario in scenarios {
            let source = (["## Topic", ""] + header + scenario.source).joined(separator: newline)
            let section = try #require(OutlinePreviewContent.sections(in: source, headings: OutlineParser.parse(source)).last)
            let lines = String(section.body.characters).split(separator: "\n").map(String.init)
            #expect(lines == header + scenario.expected)
        }
    }

    @Test("Preview retains empty table headers even when Foundation emits no cells", arguments: ["\n", "\r\n"])
    func emptyTableHeaders(newline: String) throws {
        let emptyTable = ["| | |", "| :--- | ---: |", "| | |"]
        for table in [emptyTable, emptyTable + ["| One | Two |"]] {
            let source = (table + ["", "## Next", "After the table."]).joined(separator: newline)
            let sections = OutlinePreviewContent.sections(in: source, headings: OutlineParser.parse(source))
            let intro = try #require(sections.first)
            let next = try #require(sections.last)
            #expect(String(intro.body.characters).split(separator: "\n").map(String.init) == table)
            #expect(String(next.body.characters) == "After the table.")
        }
    }

    @Test("Preview preserves block structure and references under an Outline anchor", arguments: ["\n", "\r\n"])
    func blockFormattingAcrossSections(newline: String) throws {
        let source = [
            "## Topic",
            "",
            "| **Alpha** | Beta |",
            "| :--- | ---: |",
            "| | |",
            "| One | [guide][ref] |",
            "| Three | |",
            "",
            "> Quoted *note*.",
            "> A second line.",
            "> > Nested [guide][ref].",
            "",
            "- Parent",
            "  - Nested item",
            "    1. Numbered child",
            "- Sibling",
            "",
            "## Topic",
            "[ref]: https://example.com/guide",
        ].joined(separator: newline)
        let headings = OutlineParser.parse(source)
        let sections = OutlinePreviewContent.sections(in: source, headings: headings)
        let firstTopic = try #require(sections.first { $0.id == headings.first?.id })
        let body = String(firstTopic.body.characters)
        let link = URL(string: "https://example.com/guide")!

        #expect(sections.dropFirst().map(\.id) == headings.map(\.id))
        #expect(body.contains("| Alpha | Beta |\n| :--- | ---: |\n| | |\n| One | guide |\n| Three |  |"))
        #expect(body.contains("> Quoted note.\n> A second line.\n> > Nested guide."))
        #expect(body.contains("• Parent\n  • Nested item\n    1. Numbered child\n• Sibling"))
        #expect(firstTopic.body.runs.compactMap(\.link) == [link, link])
        #expect(firstTopic.body.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    }

    @Test("Reference definitions apply across separate heading anchors")
    func referenceLinksAcrossSections() {
        let source = """
        Read [**guide**][ref].

        ## Next
        [second][ref]

        ## Next
        - Plain item

        ```md
        ## Not an anchor
        ```

        [ref]: https://example.com/guide
        """
        let headings = OutlineParser.parse(source)
        let sections = OutlinePreviewContent.sections(in: source, headings: headings)

        #expect(sections.dropFirst().map(\.id) == headings.map(\.id))
        #expect(headings.map(\.title) == ["Next", "Next"])
        #expect(String(sections[0].body.characters) == "Read guide.")
        #expect(sections[0].body.runs.compactMap(\.link) == [URL(string: "https://example.com/guide")!])
        #expect(sections[1].body.runs.compactMap(\.link) == [URL(string: "https://example.com/guide")!])
        #expect(String(sections[2].body.characters).contains("• Plain item"))
        #expect(String(sections[2].body.characters).contains("## Not an anchor"))
        #expect(!String(sections[2].body.characters).contains("[ref]:"))
    }

    @Test("Preview renders multi-level quotes and ordered/unordered lists cleanly in single-pass intent scan")
    func multiLevelQuotesAndMixedLists() throws {
        let source = """
        ## Notes

        > Level 1
        > > Level 2
        > > > Level 3

        1. First
           - Bullet child
        2. Second
        """
        let sections = OutlinePreviewContent.sections(in: source, headings: OutlineParser.parse(source))
        let notes = try #require(sections.last)
        let body = String(notes.body.characters)
        #expect(body.contains("> Level 1"))
        #expect(body.contains("> > Level 2"))
        #expect(body.contains("> > > Level 3"))
        #expect(body.contains("1. First"))
        #expect(body.contains("• Bullet child"))
        #expect(body.contains("2. Second"))
    }

    @Test("Composition publishes only against the source it started from")
    func compositionReconcilesWithCurrentDocument() {
        let original = "- [ ] task\nDraft"
        let toggled = "- [x] task\nDraft"
        let composed = "- [ ] task\nDraft 日本語"
        var uninterrupted = EditorSourceSync(source: original)
        #expect(uninterrupted.commit(editor: composed, document: original) == .publishEditor)
        #expect(uninterrupted.commit(editor: composed, document: composed) == .unchanged)

        var interrupted = EditorSourceSync(source: original)
        #expect(interrupted.commit(editor: composed, document: toggled) == .reloadDocument)
        #expect(interrupted.commit(editor: toggled, document: toggled) == .unchanged)
        #expect(interrupted.commit(editor: toggled + " 日本語", document: toggled) == .publishEditor)
    }

    @Test("Externally changed Unicode bytes invalidate a stale editor buffer")
    func sourceSyncUsesExactBytes() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        var sync = EditorSourceSync(source: composed)
        #expect(sync.commit(editor: composed + "!", document: decomposed) == .reloadDocument)
        let unchanged = sync.acceptDocument(decomposed)
        let changed = sync.acceptDocument(composed)
        #expect(!unchanged)
        #expect(changed)
    }
}
