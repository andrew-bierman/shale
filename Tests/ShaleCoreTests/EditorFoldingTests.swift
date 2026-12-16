import Foundation
import Testing
@testable import ShaleCore

@Suite("EditorFolding")
struct EditorFoldingTests {
    @Test("Computes heading and code-fence fold regions and prefers innermost code fence")
    func computesHeadingAndFenceRegions() {
        let markdown = """
        # Plan

        Intro paragraph.

        ## Steps

        ```swift
        # Not a heading
        let x = 1
        ```

        ## Next
        Done.
        """
        let regions = EditorFolding.regions(in: markdown)
        #expect(regions.count == 4)

        #expect(regions[0].kind == .heading(level: 1))
        #expect(regions[0].startLine == 1)
        #expect(regions[0].endLine == 13)

        #expect(regions[1].kind == .heading(level: 2))
        #expect(regions[1].startLine == 5)
        #expect(regions[1].endLine == 10)

        #expect(regions[2].kind == .codeFence(language: "swift"))
        #expect(regions[2].startLine == 7)
        #expect(regions[2].endLine == 10)

        #expect(regions[3].kind == .heading(level: 2))
        #expect(regions[3].startLine == 12)
        #expect(regions[3].endLine == 13)

        let codeOffset = (markdown as NSString).range(of: "let x = 1").location
        let inner = EditorFolding.region(containing: codeOffset, in: markdown)
        #expect(inner?.kind == .codeFence(language: "swift"))
        #expect(inner?.startLine == 7)
    }
}
