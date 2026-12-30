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

    @Test("Detects YAML frontmatter, skips YAML comments as headings, and supports dot-fence close")
    func detectsFrontmatterRegions() {
        let yamlDoc = """
        ---
        title: Release Plan
        # YAML comment must not become an H1
        tags: [swift, markdown]
        ---

        # Overview
        Body text.
        """
        let regions = EditorFolding.regions(in: yamlDoc)
        #expect(regions.count == 2)
        #expect(regions[0].kind == .frontmatter)
        #expect(regions[0].startLine == 1)
        #expect(regions[0].endLine == 5)
        #expect(EditorFolding.frontmatterStartLine(in: yamlDoc) == 1)
        #expect(regions[1].kind == .heading(level: 1))
        #expect(regions[1].startLine == 7)

        let dotClosed = "\u{FEFF}---\nkey: value\n...\n# Next\nLine"
        let dotRegions = EditorFolding.regions(in: dotClosed)
        #expect(dotRegions.first?.kind == .frontmatter)
        #expect(dotRegions.first?.endLine == 3)

        // Unclosed leading horizontal rule is not frontmatter.
        let unclosed = "---\nJust a rule\n# Title\nBody"
        #expect(EditorFolding.frontmatterStartLine(in: unclosed) == nil)
    }

    @Test("Detects multi-line GitHub callouts across all AlertKinds and prefers callout over enclosing heading")
    func detectsCalloutRegions() {
        let markdown = """
        # Guide

        > [!NOTE]
        > First note line.
        > Second note line.

        > [!warning]
        > Case-insensitive marker works.

        > [!TIP]

        > Regular blockquote line 1
        > Regular blockquote line 2
        """
        let regions = EditorFolding.regions(in: markdown)
        let callouts = regions.filter {
            if case .callout = $0.kind { return true }
            return false
        }
        #expect(callouts.count == 2)
        #expect(callouts[0].kind == .callout(kind: .note))
        #expect(callouts[0].startLine == 3)
        #expect(callouts[0].endLine == 5)
        #expect(callouts[1].kind == .callout(kind: .warning))
        #expect(callouts[1].startLine == 7)
        #expect(callouts[1].endLine == 8)
        #expect(EditorFolding.calloutStartLines(in: markdown) == [3, 7])

        let noteBodyOffset = (markdown as NSString).range(of: "First note line").location
        #expect(EditorFolding.region(containing: noteBodyOffset, in: markdown)?.kind == .callout(kind: .note))
        let ancestry = EditorFolding.regions(containing: noteBodyOffset, in: markdown)
        #expect(ancestry.map(\.kind) == [.heading(level: 1), .callout(kind: .note)])
    }

    @Test("Supports nested H1-H6 heading-level fold/unfold and bulk kind selectors")
    func headingLevelFoldAndUnfold() {
        let markdown = """
        # H1
        Intro
        ## H2A
        Details A
        ### H3
        Deep
        #### H4
        Deeper
        ##### H5
        Deepest
        ###### H6
        Leaf
        ## H2B
        Details B
        ```go
        fmt.Println("hi")
        ```
        """
        #expect(EditorFolding.headingStartLines(in: markdown, atLevel: 1) == [1])
        #expect(EditorFolding.headingStartLines(in: markdown, atLevel: 2) == [3, 13])
        #expect(EditorFolding.headingStartLines(in: markdown, atLevel: 6) == [11])
        #expect(EditorFolding.headingStartLines(in: markdown, atLevel: 0).isEmpty)
        #expect(EditorFolding.headingStartLines(in: markdown, atLevel: 7).isEmpty)
        #expect(EditorFolding.headingStartLines(in: markdown, minLevel: 4) == [7, 9, 11])
        #expect(EditorFolding.codeFenceStartLines(in: markdown) == [15])

        var folded: Set<Int> = []
        folded = EditorFolding.foldHeadingLevel(2, in: markdown, folded: folded)
        #expect(folded == [3, 13])
        folded = EditorFolding.foldHeadings(minLevel: 5, in: markdown, folded: folded)
        #expect(folded == [3, 9, 11, 13])
        folded = EditorFolding.unfoldHeadingLevel(2, in: markdown, folded: folded)
        #expect(folded == [9, 11])
        folded = EditorFolding.unfoldHeadings(minLevel: 5, in: markdown, folded: folded)
        #expect(folded.isEmpty)

        let all = EditorFolding.foldAll(in: markdown)
        #expect(all == [1, 3, 5, 7, 9, 11, 13, 15])
    }

    @Test("Cursor fold queries report hidden offsets, ranges, body ranges, and snap visibleOffset safely")
    func cursorFoldQueriesAndVisibleOffset() {
        let markdown = """
        # Section
        Line inside section
        ## Subsection
        Nested body
        # After
        Visible tail
        """
        let ns = markdown as NSString
        let headerEnd = ns.range(of: "# Section").length
        let nestedBodyOffset = ns.range(of: "Nested body").location
        let afterOffset = ns.range(of: "Visible tail").location

        let foldedSub = EditorFolding.toggleFold(at: nestedBodyOffset, in: markdown, folded: [])
        #expect(foldedSub == [3])
        #expect(EditorFolding.isOffsetFolded(nestedBodyOffset, in: markdown, folded: foldedSub))
        #expect(!EditorFolding.isOffsetFolded(headerEnd, in: markdown, folded: foldedSub))
        #expect(!EditorFolding.isOffsetFolded(afterOffset, in: markdown, folded: foldedSub))

        // Folding all H1s folds both line 1 (# Section) and line 5 (# After), snapping nested cursors to line 1's header end.
        let foldedBoth = EditorFolding.foldHeadingLevel(1, in: markdown, folded: foldedSub)
        #expect(foldedBoth == [1, 3, 5])
        let snapped = EditorFolding.visibleOffset(for: nestedBodyOffset, in: markdown, folded: foldedBoth)
        #expect(snapped == headerEnd)
        #expect(!EditorFolding.isOffsetFolded(snapped, in: markdown, folded: foldedBoth))
        #expect(EditorFolding.isRangeFolded(NSRange(location: nestedBodyOffset, length: 6), in: markdown, folded: foldedBoth))
        #expect(EditorFolding.foldedBodyRanges(in: markdown, folded: foldedBoth).count == 3)
    }

    @Test("Persistent fold-state string and JSON serialization round-trip and prune stale lines")
    func foldStateSerializationRoundTrip() {
        let markdown = """
        ---
        title: Notes
        ---
        # Alpha
        Body A
        ## Beta
        Body B
        """
        let serialized = EditorFolding.serializeFoldedLines([6, 1, 4, 0, -2])
        #expect(serialized == "1,4,6")
        #expect(EditorFolding.deserializeFoldedLines(serialized) == [1, 4, 6])
        #expect(EditorFolding.deserializeFoldedLines("1, 4, bogus, 99, 6", validIn: markdown) == [1, 4, 6])

        let jsonData = EditorFolding.encodeFoldState([1, 4, 99], for: markdown)
        #expect(!jsonData.isEmpty)
        #expect(EditorFolding.decodeFoldState(jsonData, for: markdown) == [1, 4])
        #expect(EditorFolding.decodeFoldState(Data("not json".utf8), for: markdown).isEmpty)
    }

    @Test("Incremental edit-offset remapping shifts, preserves, and drops folded lines accurately")
    func incrementalEditOffsetRemapping() {
        let old = "# 🚀 First\nBody 1\n## Second\nBody 2\n## Third\nBody 3\n"
        let ns = old as NSString
        let folded: Set<Int> = [3, 5]

        // 1. Insert two lines at the very start of the document.
        let prepended = EditorFolding.remapStartLines(folded, in: old, editing: NSRange(location: 0, length: 0), replacement: "Intro\nLine 2\n")
        #expect(prepended == [5, 7])

        // 2. Inline single-line edit on a folded header keeps its fold intact.
        let secondLoc = ns.range(of: "Second").location
        let inlineEdited = EditorFolding.remapStartLines(folded, in: old, editing: NSRange(location: secondLoc, length: 6), replacement: "Updated")
        #expect(inlineEdited == [3, 5])

        // 3. Whole-line deletion of line 3 drops line 3 and shifts line 5 up by 1.
        let line3Range = ns.lineRange(for: NSRange(location: secondLoc, length: 0))
        let deletedHeader = EditorFolding.remapStartLines(folded, in: old, editing: line3Range, replacement: "")
        #expect(deletedHeader == [4])

        // 4. Insert a line inside Body 1 shifts lines 3 and 5 down by 1.
        let body1End = NSMaxRange(ns.range(of: "Body 1"))
        let insertedLine = EditorFolding.remapStartLines(folded, in: old, editing: NSRange(location: body1End, length: 0), replacement: "\nExtra")
        #expect(insertedLine == [4, 6])

        // 5. Differential parity check against full-string remapStartLines.
        let newDoc = ns.replacingCharacters(in: NSRange(location: body1End, length: 0), with: "\nExtra")
        #expect(insertedLine == EditorFolding.remapStartLines(folded, from: old, to: newDoc))
    }
}
