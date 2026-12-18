import Foundation
import Testing
@testable import ShaleCore

@Suite("ShaleCore Edge Cases")
struct ShaleCoreEdgeCaseTests {
    @Test("MarkdownStreamRepair preserves escaped markers and math inside code blocks")
    func streamRepairEscapesAndCodeFences() {
        #expect(MarkdownStreamRepair.repair("Escaped \\*not italic") == "Escaped \\*not italic")
        #expect(MarkdownStreamRepair.repair("Escaped \\`not code") == "Escaped \\`not code")
        #expect(MarkdownStreamRepair.repair("Escaped \\$\\$not math") == "Escaped \\$\\$not math")

        let mathInCode = """
        ```tex
        $$
        E = mc^2
        ```
        """
        #expect(MarkdownStreamRepair.repair(mathInCode) == mathInCode)
    }

    @Test("MarkdownStreamRepair closes tilde fences, multiline trailing bold, and links with queries")
    func streamRepairTildeMultilineAndQueryLinks() {
        #expect(MarkdownStreamRepair.repair("~~~python\nx = 1") == "~~~python\nx = 1\n~~~")
        #expect(MarkdownStreamRepair.repair("First line\nSecond **bold") == "First line\nSecond **bold**")
        #expect(
            MarkdownStreamRepair.repair("See [API](https://example.com?a=1&b=2")
                == "See [API](https://example.com?a=1&b=2)"
        )
    }

    @Test("PreviewSegmenter ignores alerts inside code fences and handles empty/CRLF documents")
    func previewSegmenterEdgeCases() {
        let fencedAlert = """
        # Docs

        ```md
        > [!NOTE]
        > Inside fence
        ```
        """
        let sections = PreviewSegmenter.sections(markdown: fencedAlert, headings: OutlineParser.parse(fencedAlert))
        #expect(sections.count == 1)
        #expect(sections[0].segments.allSatisfy {
            if case .alert = $0 { return false }
            return true
        })

        let emptySections = PreviewSegmenter.sections(markdown: "", headings: [])
        #expect(emptySections.count == 1)
        #expect(emptySections[0].segments.isEmpty)

        let crlf = "- [ ] First\r\n- [x] Second\r\n"
        let taskSections = PreviewSegmenter.sections(markdown: crlf, headings: [])
        let expectedTasks = TaskListEditor.parse(crlf)
        #expect(expectedTasks.count == 2)
        if case .taskList(let rows) = taskSections.first?.segments.first {
            #expect(rows.map(\.index) == expectedTasks.map(\.index))
            #expect(rows.map(\.isChecked) == [false, true])
        } else {
            Issue.record("Expected taskList segment for CRLF task list")
        }
    }

    @Test("EditorFolding handles nested H1/H2/H3 hierarchies, empty headings, and empty documents")
    func editorFoldingNestedHierarchy() {
        #expect(EditorFolding.regions(in: "").isEmpty)
        #expect(EditorFolding.regions(in: "# Lonely Heading").isEmpty)

        let doc = """
        # Root
        ## Section A
        ### Sub A
        Detail
        ## Section B
        End
        """
        let regions = EditorFolding.regions(in: doc)
        #expect(regions.count == 4)
        #expect(regions[0].kind == .heading(level: 1))
        #expect(regions[0].startLine == 1)
        #expect(regions[0].endLine == 6)

        #expect(regions[1].kind == .heading(level: 2))
        #expect(regions[1].startLine == 2)
        #expect(regions[1].endLine == 4)

        #expect(regions[2].kind == .heading(level: 3))
        #expect(regions[2].startLine == 3)
        #expect(regions[2].endLine == 4)

        #expect(regions[3].kind == .heading(level: 2))
        #expect(regions[3].startLine == 5)
        #expect(regions[3].endLine == 6)

        let caretOnSectionB = (doc as NSString).range(of: "## Section B").location
        let regionAtHeader = EditorFolding.region(containing: caretOnSectionB, in: doc)
        #expect(regionAtHeader?.startLine == 5)
    }

    @Test("ShaleConfig rejects invalid JSON, ignores unknown keys, and preserves current defaults")
    func shaleConfigEdgeCases() throws {
        #expect(throws: (any Error).self) {
            _ = try ShaleConfig.decode(Data("{ not valid json".utf8))
        }

        let json = """
        {
          "futureUnknownKey": 123,
          "theme": "Tokyo Night"
        }
        """
        let config = try ShaleConfig.decode(Data(json.utf8))
        #expect(config.theme == "Tokyo Night")
        #expect(config.readingWidth == "Full Width")
        #expect(config.toolbarModeStyle == "Minimal Toggle")
        #expect(config.hideTitleBar == false)
        #expect(config.titleBarStyle == TitleBarStyle.softBlur.rawValue)
        #expect(config.showPinButtonInToolbar == true)
        #expect(config.showSectionCollapseChevrons == true)
        #expect(config.repairStreamingMarkdown == true)

        var custom = config
        custom.titleBarStyle = TitleBarStyle.solid.rawValue
        custom.showPinButtonInToolbar = false
        let roundTripped = try ShaleConfig.decode(custom.encodedJSON())
        #expect(roundTripped.titleBarStyle == "Solid")
        #expect(roundTripped.showPinButtonInToolbar == false)
    }
}
