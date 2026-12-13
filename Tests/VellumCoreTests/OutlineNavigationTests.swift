import Foundation
import Testing
import VellumCore

struct OutlineNavigationTests {
    @Test("Outline and editor agree on exact occurrences and UTF-16 ranges", arguments: ["\n", "\r\n"])
    func headingRanges(lineEnding: String) throws {
        let markdown = [
            "", "# 日本😀", "", "## Topic", "### Topic", "## Topic-1",
            "```", "# Hidden", "```", "## Café",
        ].joined(separator: lineEnding)
        let headings = OutlineParser.parse(markdown)
        #expect(headings.map(\.lineNumber) == [2, 4, 5, 6, 10])
        #expect(headings.map(\.level) == [1, 2, 3, 2, 2])
        #expect(headings.map(\.slug) == ["日本", "topic", "topic-1", "topic-1", "café"])

        let duplicate = try #require(OutlineParser.resolve(lineNumber: 5, slug: "topic-1", in: markdown))
        let numeric = try #require(OutlineParser.resolve(lineNumber: 6, slug: "topic-1", in: markdown))
        #expect(duplicate.sourceRange == NSRange(location: 14 + 4 * lineEnding.utf16.count, length: 9))
        #expect(numeric.sourceRange == NSRange(location: 23 + 5 * lineEnding.utf16.count, length: 10))
        #expect((markdown as NSString).substring(with: duplicate.sourceRange) == "### Topic")
        #expect((markdown as NSString).substring(with: numeric.sourceRange) == "## Topic-1")
        #expect(OutlineParser.resolve(lineNumber: 4, slug: "topic-1", in: markdown) == nil)
        #expect(OutlineParser.resolve(lineNumber: 8, slug: "hidden", in: markdown) == nil)
    }

    @Test("Each pane reveals an activation once and can reveal the same row again")
    func panesConsumeIndependently() throws {
        let markdown = "# Intro"
        let heading = try #require(OutlineParser.parse(markdown).first)
        let source = OutlineNavigation.SourceVersion(documentID: UUID(), revision: 0)
        var navigation = OutlineNavigation()
        navigation.activate(heading, in: source)
        let first = try #require(navigation.request?.token)

        let deferred = navigation.consume(first, in: .preview, source: source, markdown: markdown) { _ in false }
        #expect(deferred == nil)
        let editor = navigation.consume(first, in: .editor, source: source, markdown: markdown)
        let preview = navigation.consume(first, in: .preview, source: source, markdown: markdown)
        #expect(editor?.sourceRange == NSRange(location: 0, length: 7))
        #expect(editor == preview)
        let alreadyShown = navigation.consume(first, in: .editor, source: source, markdown: markdown)
        #expect(alreadyShown == nil)

        navigation.activate(heading, in: source)
        let repeatToken = try #require(navigation.request?.token)
        #expect(repeatToken != first)
        let superseded = navigation.consume(first, in: .preview, source: source, markdown: markdown)
        #expect(superseded == nil)
        let repeated = navigation.consume(repeatToken, in: .editor, source: source, markdown: markdown)
        #expect(repeated == editor)
    }

    @Test("Editing or replacing a document invalidates a queued heading despite matching line and slug")
    func staleActivation() throws {
        let original = "# Topic\nold section\n# Topic\nremaining section\n# Topic"
        let revised = "# Topic\nremaining section\n# Topic"
        let selected = try #require(OutlineParser.parse(original).last(where: { $0.lineNumber == 3 }))
        let replacement = try #require(OutlineParser.parse(revised).last)
        #expect(selected.id == replacement.id)
        let documentID = UUID()
        let originalSource = OutlineNavigation.SourceVersion(documentID: documentID, revision: 0)
        let revisedSource = OutlineNavigation.SourceVersion(documentID: documentID, revision: 1)
        let otherDocument = OutlineNavigation.SourceVersion(documentID: UUID(), revision: 1)
        var navigation = OutlineNavigation()
        navigation.activate(selected, in: originalSource)
        let staleToken = try #require(navigation.request?.token)
        let replacedHeading = navigation.consume(staleToken, in: .editor, source: revisedSource, markdown: revised)
        #expect(replacedHeading == nil)
        navigation.sourceDidChange(to: revisedSource)
        #expect(navigation.request == nil)

        navigation.activate(replacement, in: revisedSource)
        let current = try #require(navigation.request?.token)
        let revealed = navigation.consume(current, in: .editor, source: revisedSource, markdown: revised)
        #expect(revealed?.heading == replacement)
        let other = navigation.consume(current, in: .preview, source: otherDocument, markdown: revised)
        #expect(other == nil)
        navigation.sourceDidChange(to: otherDocument)
        #expect(navigation.request == nil)
    }
}
