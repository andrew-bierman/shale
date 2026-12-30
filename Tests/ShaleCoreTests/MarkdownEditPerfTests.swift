import Foundation
import Testing
@testable import ShaleCore

struct MarkdownEditPerfTests {
    @Test("typePair fast-rejects ordinary characters, skips over closing delimiters, and guards identifier quotes")
    func typePairFastPathAndWordBoundaries() throws {
        #expect(MarkdownWritingTools.typePair(in: "hello", selection: NSRange(location: 5, length: 0), input: "a") == nil)
        #expect(MarkdownWritingTools.typePair(in: "hello", selection: NSRange(location: 5, length: 0), input: "🚀") == nil)

        let openParen = try #require(MarkdownWritingTools.typePair(in: "fn", selection: NSRange(location: 2, length: 0), input: "("))
        #expect(openParen.replacement == "()")
        #expect(openParen.selection == NSRange(location: 3, length: 0))

        let skipClose = try #require(MarkdownWritingTools.typePair(in: "fn()", selection: NSRange(location: 3, length: 0), input: ")"))
        #expect(skipClose.replacement.isEmpty)
        #expect(skipClose.selection == NSRange(location: 4, length: 0))

        // Word-adjacent quote is not auto-paired
        #expect(MarkdownWritingTools.typePair(in: "don", selection: NSRange(location: 3, length: 0), input: "'") == nil)
        let spacedQuote = try #require(MarkdownWritingTools.typePair(in: "say ", selection: NSRange(location: 4, length: 0), input: "\""))
        #expect(spacedQuote.replacement == "\"\"")
    }

    @Test("overlappingLines binary search handles single caret, multi-line selection, indent/outdent, and callouts")
    func overlappingLinesAndCalloutCRLF() throws {
        let doc = "Intro\r\n- Item A\r\n- Item B\r\nTail"
        let ns = doc as NSString
        let itemARange = ns.range(of: "- Item A")
        let itemBRange = ns.range(of: "- Item B")
        let multiSel = NSRange(location: itemARange.location + 2, length: NSMaxRange(itemBRange) - (itemARange.location + 2))

        let indented = try #require(MarkdownWritingTools.indentList(in: doc, selection: multiSel, spaces: 2))
        #expect(indented.replacement == "  - Item A\r\n  - Item B")

        let outdented = try #require(MarkdownWritingTools.outdentList(
            in: "  - Item A\r\n  - Item B",
            selection: NSRange(location: 0, length: 22),
            spaces: 2
        ))
        #expect(outdented.replacement == "- Item A\r\n- Item B")

        let callout = try #require(MarkdownWritingTools.insertCallout(.note, in: doc, selection: NSRange(location: ns.length, length: 0)))
        #expect(callout.replacement == "\r\n> [!NOTE]\r\n> ")
    }

    @Test("renumberList updates shifted ordinals cleanly without ambiguous merges")
    func renumberListInsertion() throws {
        let list = "1. First\n2. Second\n3. Third"
        let insertAt = (list as NSString).range(of: "2. Second").location
        let edit = try #require(MarkdownWritingTools.renumberList(
            in: list,
            range: NSRange(location: insertAt, length: 0),
            replacement: "1. Inserted\n"
        ))
        let result = try #require(edit.applying(to: list))
        #expect(result == "1. First\n2. Inserted\n3. Second\n4. Third")
    }
}
