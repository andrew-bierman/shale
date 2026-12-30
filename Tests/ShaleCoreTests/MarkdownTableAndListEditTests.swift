import Foundation
import Testing
@testable import ShaleCore

@Suite("Markdown Table and List Editing Actions")
struct MarkdownTableAndListEditTests {
    @Test("Inserts, aligns, formats, moves rows, and deletes columns on GFM tables")
    func tableColumnAlignmentFormatMoveAndDelete() throws {
        let raw = """
        | Name | Score | Notes |
        | --- | --- | --- |
        | Alpha | 10 | First |
        | Beta | 250 | Second |
        """
        let ns = raw as NSString
        let scoreLoc = ns.range(of: "Score").location

        // Right-align Score column.
        let aligned = try #require(
            MarkdownWritingTools.setTableColumnAlignment(.right, in: raw, selection: NSRange(location: scoreLoc, length: 0))
        )
        let afterAlign = try #require(aligned.applying(to: raw))
        #expect(afterAlign.contains("| ----: |"))

        // Center-align Score column.
        let scoreLoc2 = (afterAlign as NSString).range(of: "Score").location
        let centered = try #require(
            MarkdownWritingTools.setTableColumnAlignment(.center, in: afterAlign, selection: NSRange(location: scoreLoc2, length: 0))
        )
        let afterCenter = try #require(centered.applying(to: afterAlign))
        #expect(afterCenter.contains("| :---: |"))

        // Formatting an already-normalized table returns nil.
        #expect(MarkdownWritingTools.formatTable(in: afterCenter, selection: NSRange(location: scoreLoc2, length: 0)) == nil)

        // Formatting a ragged table normalizes padding cleanly.
        let ragged = "| A | LongHeader |\n| - | - |\n| 1 | 2 |"
        let formattedEdit = try #require(MarkdownWritingTools.formatTable(in: ragged, selection: NSRange(location: 2, length: 0)))
        let formatted = try #require(formattedEdit.applying(to: ragged))
        #expect(formatted == "| A   | LongHeader |\n| --- | ---------- |\n| 1   | 2          |")

        // Move body row Beta up above Alpha.
        let betaLoc = (afterCenter as NSString).range(of: "Beta").location
        let movedUp = try #require(
            MarkdownWritingTools.moveTableRow(in: afterCenter, selection: NSRange(location: betaLoc, length: 0), direction: -1)
        )
        let afterMove = try #require(movedUp.applying(to: afterCenter))
        let alphaIdx = (afterMove as NSString).range(of: "Alpha").location
        let betaIdx = (afterMove as NSString).range(of: "Beta").location
        #expect(betaIdx < alphaIdx)

        // Moving the top body row further up (into delimiter/header) is refused.
        #expect(MarkdownWritingTools.moveTableRow(in: afterMove, selection: NSRange(location: betaIdx, length: 0), direction: -1) == nil)

        // Delete the middle column (Score).
        let scoreLoc3 = (afterMove as NSString).range(of: "Score").location
        let deletedCol = try #require(
            MarkdownWritingTools.deleteTableColumn(in: afterMove, selection: NSRange(location: scoreLoc3, length: 0))
        )
        let afterDelete = try #require(deletedCol.applying(to: afterMove))
        #expect(!afterDelete.contains("Score"))
        #expect(!afterDelete.contains("250"))
        #expect(afterDelete.contains("Alpha"))
        #expect(afterDelete.contains("Second"))

        // Refuses to delete the sole remaining column of a 1-column table.
        let oneCol = "| Only |\n| --- |\n| Val |"
        #expect(MarkdownWritingTools.deleteTableColumn(in: oneCol, selection: NSRange(location: 2, length: 0)) == nil)
    }

    @Test("Toggles bullet and numbered list types while preserving indentation and task checkboxes")
    func toggleListTypeRoundTrip() throws {
        let bullets = "- First\n  - Nested\n- [ ] Keep task\n"
        let editToOrdered = try #require(
            MarkdownWritingTools.toggleListType(in: bullets, selection: NSRange(location: 0, length: (bullets as NSString).length))
        )
        let ordered = try #require(editToOrdered.applying(to: bullets))
        #expect(ordered == "1. First\n  2. Nested\n- [ ] Keep task\n")

        let editBackToBullets = try #require(
            MarkdownWritingTools.toggleListType(in: ordered, selection: NSRange(location: 0, length: (ordered as NSString).length))
        )
        let roundTripped = try #require(editBackToBullets.applying(to: ordered))
        #expect(roundTripped == "- First\n  - Nested\n- [ ] Keep task\n")

        // Plain lines convert to bullets cleanly.
        let plain = "Alpha\nBeta"
        let promoted = try #require(
            MarkdownWritingTools.toggleListType(in: plain, selection: NSRange(location: 0, length: (plain as NSString).length))
        )
        #expect(promoted.applying(to: plain) == "- Alpha\n- Beta")
    }

    @Test("Moves list items up and down and explicitly renumbers out-of-order lists")
    func moveListItemAndRenumberAtSelection() throws {
        let list = "- 🚀 Alpha\n- Beta\n- Gamma\n"
        let ns = list as NSString
        let betaLoc = ns.range(of: "Beta").location

        let movedUp = try #require(
            MarkdownWritingTools.moveListItem(in: list, selection: NSRange(location: betaLoc, length: 0), direction: -1)
        )
        let afterUp = try #require(movedUp.applying(to: list))
        #expect(afterUp == "- Beta\n- 🚀 Alpha\n- Gamma\n")

        let alphaLoc = (afterUp as NSString).range(of: "Alpha").location
        let movedDown = try #require(
            MarkdownWritingTools.moveListItem(in: afterUp, selection: NSRange(location: alphaLoc, length: 0), direction: 1)
        )
        #expect(movedDown.applying(to: afterUp) == "- Beta\n- Gamma\n- 🚀 Alpha\n")

        // Refuses moving the first item up or last item down.
        #expect(MarkdownWritingTools.moveListItem(in: list, selection: NSRange(location: 0, length: 0), direction: -1) == nil)
        let gammaLoc = ns.range(of: "Gamma").location
        #expect(MarkdownWritingTools.moveListItem(in: list, selection: NSRange(location: gammaLoc, length: 0), direction: 1) == nil)

        // Explicitly renumbers an out-of-order numbered list at selection.
        let messy = "1. One\n7. Two\n99. Three\n"
        let twoLoc = (messy as NSString).range(of: "Two").location
        let renumbered = try #require(
            MarkdownWritingTools.renumberListAtSelection(in: messy, selection: NSRange(location: twoLoc, length: 0))
        )
        #expect(renumbered.applying(to: messy) == "1. One\n2. Two\n3. Three\n")

        // Already sequential list returns nil.
        let clean = "1. One\n2. Two\n3. Three\n"
        #expect(MarkdownWritingTools.renumberListAtSelection(in: clean, selection: NSRange(location: 2, length: 0)) == nil)
    }

    @Test("Indent, outdent, task toggle, and callout insertion preserve CRLF and guard fenced blocks")
    func indentOutdentTaskAndCalloutEdgeCases() throws {
        let crlf = "- [ ] Buy milk\r\n- [x] Pack tent\r\n"
        let toggled = try #require(
            MarkdownWritingTools.toggleTask(in: crlf, selection: NSRange(location: 0, length: (crlf as NSString).length))
        )
        #expect(toggled.applying(to: crlf) == "- [x] Buy milk\r\n- [ ] Pack tent\r\n")

        let indented = try #require(MarkdownWritingTools.indentList(in: crlf, selection: NSRange(location: 0, length: 0)))
        let afterIndent = try #require(indented.applying(to: crlf))
        #expect(afterIndent.hasPrefix("  - [ ] Buy milk\r\n"))

        let outdented = try #require(MarkdownWritingTools.outdentList(in: afterIndent, selection: NSRange(location: 2, length: 0)))
        #expect(outdented.applying(to: afterIndent) == crlf)

        // Wrapping multi-line selection in a WARNING callout preserves CRLF.
        let notes = "Check brakes\r\nCheck tires"
        let callout = try #require(
            MarkdownWritingTools.insertCallout(.warning, in: notes, selection: NSRange(location: 0, length: (notes as NSString).length))
        )
        #expect(callout.applying(to: notes) == "> [!WARNING]\r\n> Check brakes\r\n> Check tires")

        // Fenced code blocks are not treated as list items.
        let fenced = "```md\n- not a list\n```"
        let insideFence = (fenced as NSString).range(of: "not a list").location
        #expect(MarkdownWritingTools.indentList(in: fenced, selection: NSRange(location: insideFence, length: 0)) == nil)
    }
}
