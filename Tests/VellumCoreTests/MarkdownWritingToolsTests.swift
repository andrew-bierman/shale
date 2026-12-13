import Foundation
import Testing
@testable import VellumCore

@Suite("Markdown writing tools")
struct MarkdownWritingToolsTests {
    @Test func insertionRenumbersOneListAndMapsCaret() throws {
        let source = "9. first\r\n   1. nested\r\n10. second\r\n\r\n30. another\r\n42. unchanged"
        let insertion = (source as NSString).range(of: "10. second").location
        let edit = try #require(MarkdownWritingTools.renumberList(
            in: source, range: NSRange(location: insertion, length: 0), replacement: "1. added\r\n"
        ))
        let expected = "9. first\r\n   1. nested\r\n10. added\r\n11. second\r\n\r\n30. another\r\n42. unchanged"
        #expect(edit.applying(to: source) == expected)
        #expect(edit.selection.location == (expected as NSString).range(of: "11. second").location)
    }

    @Test func completingAMarkerBetweenExistingItemsRenumbersBothSides() throws {
        let source = "7. First\n1.\n8. Following"
        let caret = (source as NSString).range(of: "1.").location + 2
        let edit = try #require(MarkdownWritingTools.renumberList(
            in: source, range: NSRange(location: caret, length: 0), replacement: " "
        ))
        #expect(edit.applying(to: source) == "7. First\n8. \n9. Following")
        #expect(edit.selection.location == caret + 1)
    }

    @Test func deletingFirstItemPreservesOriginalStart() throws {
        let source = "7) A\n8) B\n9) C\n\n```md\n1. code\n8. still code\n```"
        let edit = try #require(MarkdownWritingTools.renumberList(
            in: source, range: NSRange(location: 0, length: 5), replacement: ""
        ))
        #expect(edit.applying(to: source) == "7) B\n8) C\n\n```md\n1. code\n8. still code\n```")
        #expect(edit.selection.location == 0)
    }

    @Test func ordinaryTypingDoesNotRenumberAndFencesStayLiteral() {
        let source = "1. first\n9. second\n\n```\n1. code\n9. code\n```"
        let body = NSRange(location: (source as NSString).range(of: "first").location + 5, length: 0)
        #expect(MarkdownWritingTools.renumberList(in: source, range: body, replacement: "!") == nil)
        let fenced = NSRange(location: (source as NSString).range(of: "9. code").location, length: 0)
        #expect(MarkdownWritingTools.renumberList(in: source, range: fenced, replacement: "1. added\n") == nil)
    }

    @Test func tableTabAlignsEscapedPipesAndCodeSpansThenSkipsDelimiter() throws {
        let source = "| Key | Note |\r\n| :--- | ---: |\r\n| 👩🏽‍💻 | a\\|b |\r\n| `a|b` | |"
        let caret = (source as NSString).range(of: "Note").location
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: caret, length: 0)))
        let result = try #require(edit.applying(to: source))
        #expect(result == "| Key   | Note |\r\n| :---- | ---: |\r\n| 👩🏽‍💻     | a\\|b |\r\n| `a|b` |      |")
        #expect(edit.selection.location == (result as NSString).range(of: "👩🏽‍💻").location)
    }

    @Test func lastCellFallsThroughAndMalformedTablesAreUntouched() throws {
        let source = "A | B\n--- | ---\nvalue | end"
        let caret = (source as NSString).range(of: "end").location + 1
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: caret, length: 0)))
        #expect(edit.fallsThrough)
        let result = try #require(edit.applying(to: source))
        #expect(edit.selection.location == (result as NSString).range(of: "end").location + 1)
        #expect(MarkdownWritingTools.tabInTable("one | two\n--- | invalid", selection: NSRange(location: 1, length: 0)) == nil)
    }

    @Test func cellNavigationCanMoveOnlyTheCaret() throws {
        let source = "| A   | B   |\n| --- | --- |\n| C   |     |"
        let edit = try #require(MarkdownWritingTools.tabInTable(source, selection: NSRange(location: 2, length: 0)))
        #expect(edit.applying(to: source) == source)
        #expect(edit.selection.location == (source as NSString).range(of: "B").location)
    }

    @Test func pairsUseNativeUTF16Selections() throws {
        let range = NSRange(location: "👨‍👩‍👧‍👦 ".utf16.count, length: 0)
        let source = "👨‍👩‍👧‍👦 "
        let edit = try #require(MarkdownWritingTools.typePair(in: source, selection: range, input: "("))
        #expect(edit.applying(to: source) == source + "()")
        #expect(edit.selection.location == range.location + 1)
        let skip = try #require(MarkdownWritingTools.typePair(in: source + "()", selection: edit.selection, input: ")"))
        #expect(skip.applying(to: source + "()") == source + "()")
        #expect(skip.selection.location == range.location + 2)
        #expect(MarkdownWritingTools.typePair(in: source, selection: NSRange(location: 1, length: 0), input: "(") == nil)
    }

    @Test func keepsLiteralQuotesSelectionAndPastedStringsNative() {
        #expect(MarkdownWritingTools.typePair(in: "can", selection: NSRange(location: 3, length: 0), input: "'") == nil)
        #expect(MarkdownWritingTools.typePair(in: "\\", selection: NSRange(location: 1, length: 0), input: "\"") == nil)
        #expect(MarkdownWritingTools.typePair(in: "word", selection: NSRange(location: 0, length: 4), input: "[") == nil)
        #expect(MarkdownWritingTools.typePair(in: "", selection: NSRange(location: 0, length: 0), input: "(pasted)") == nil)
    }

    @Test func recognizesOnlyActiveWikiTokens() {
        let source = "👩🏽‍💻 [[ Design ]] \\[[literal]] `[[code]]` ``code ` [[nested]]``\r\n~~~\r\n[[fenced]]\r\n~~~\r\n`wrapped\r\n[[inline-code]]` and [[Next.md]]"
        let links = WikiLink.parse(source)
        #expect(links.map(\.target) == ["Design", "Next.md"])
        #expect(links.map { (source as NSString).substring(with: $0.range) } == ["[[ Design ]]", "[[Next.md]]"])
    }

    @Test func siblingResolutionUsesDiskAndRejectsEscapes() throws {
        let fm = FileManager.default
        // A disk-backed fixture independent of the process temporary directory.
        let cache = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = cache.appendingPathComponent("VellumCoreTests-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = folder.appendingPathComponent("Source.md")
        let unique = folder.appendingPathComponent("Design.md")
        let second = folder.appendingPathComponent("Design.markdown")
        let outside = root.appendingPathComponent("Secret.md")
        for url in [source, unique, outside] { try Data("Markdown".utf8).write(to: url) }
        #expect(WikiLinkResolver.resolve("Design", from: source) == .found(unique))
        #expect(WikiLinkResolver.resolve("absent", from: source) == .missing)
        #expect(WikiLinkResolver.resolve("Design", from: nil) == .unsaved)
        #expect(WikiLinkResolver.resolve("../Secret", from: source) == .invalid)
        #expect(WikiLinkResolver.resolve("Design", from: source, folder: root) == .inaccessible)
        try Data().write(to: second)
        #expect(WikiLinkResolver.resolve("Design", from: source) == .ambiguous)
        #expect(WikiLinkResolver.resolve("Design.markdown", from: source) == .found(second))
        try fm.createSymbolicLink(at: folder.appendingPathComponent("Escapes.md"), withDestinationURL: outside)
        #expect(WikiLinkResolver.resolve("Escapes", from: source) == .inaccessible)
    }
}
