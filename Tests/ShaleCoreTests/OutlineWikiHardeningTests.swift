import Foundation
import Testing
@testable import ShaleCore

@Suite("Outline, title, wiki link, and stats hardening")
struct OutlineWikiHardeningTests {
    // MARK: - OutlineParser

    @Test("ATX headings follow CommonMark marker, indentation, and closing-sequence rules", arguments: ["\n", "\r\n"])
    func atxHeadingRules(newline: String) {
        let source = [
            "#NoSpace",
            "####### Seven",
            "   ### Indented ###",
            "    # Code",
            "# C#",
            "## Trailing #  ",
            "#",
            "## ##",
            "#\tTabbed",
            "\\# Escaped",
            "###### Six",
        ].joined(separator: newline)
        let headings = OutlineParser.parse(source)

        #expect(headings.map(\.lineNumber) == [3, 5, 6, 9, 11])
        #expect(headings.map(\.level) == [3, 1, 2, 1, 6])
        #expect(headings.map(\.title) == ["Indented", "C#", "Trailing", "Tabbed", "Six"])
        #expect(headings.map(\.slug) == ["indented", "c", "trailing", "tabbed", "six"])
    }

    @Test("Empty and whitespace-only documents have no headings and resolve nothing")
    func emptyDocuments() {
        for source in ["", "\n", "\r\n", "   ", " \t \n\n  "] {
            #expect(OutlineParser.parse(source).isEmpty)
            #expect(OutlineParser.resolve(lineNumber: 1, slug: "", in: source) == nil)
        }
        #expect(OutlineParser.resolve(lineNumber: 0, slug: "a", in: "# A") == nil)
        #expect(OutlineParser.resolve(lineNumber: 99, slug: "a", in: "# A") == nil)
        #expect(OutlineParser.resolve(lineNumber: 1, slug: "b", in: "# A") == nil)
        #expect(OutlineParser.resolve(lineNumber: 1, slug: "a", in: "# A")?.sourceRange == NSRange(location: 0, length: 3))
    }

    @Test("Fences need a matching marker and length to close, and stay open when unterminated")
    func fenceMatching() {
        let source = [
            "~~~",
            "# In tilde",
            "```",
            "# Still in tilde",
            "~~~",
            "# After",
            "````",
            "# In four",
            "```",
            "# Still in four",
            "````",
            "## Out",
            "```swift",
            "# Unterminated",
        ].joined(separator: "\n")
        let headings = OutlineParser.parse(source)

        #expect(headings.map(\.lineNumber) == [6, 12])
        #expect(headings.map(\.title) == ["After", "Out"])
    }

    @Test("Headings inside HTML comment blocks are not outline entries", arguments: ["\n", "\r\n"])
    func htmlCommentsHideHeadings(newline: String) {
        let source = [
            "# Top",
            "<!--",
            "# Hidden",
            "## Also hidden -->",
            "## Visible",
            "<!-- # one-liner -->",
            "### After one-liner",
            "```",
            "<!--",
            "```",
            "#### After fence",
            "    <!--",
            "##### Still visible",
            "<!-- unterminated",
            "# Lost",
        ].joined(separator: newline)
        let headings = OutlineParser.parse(source)

        #expect(headings.map(\.lineNumber) == [1, 5, 7, 11, 13])
        #expect(headings.map(\.title) == ["Top", "Visible", "After one-liner", "After fence", "Still visible"])
        #expect(OutlineParser.resolve(lineNumber: 3, slug: "hidden", in: source) == nil)
    }

    @Test("Heading identifiers stay unique for duplicate and symbol-only titles")
    func identifiersAreUnique() {
        let headings = OutlineParser.parse("# Dup\n# Dup\n# 😀\n# 😀\n# Dup-1")

        #expect(headings.count == 5)
        #expect(headings.prefix(4).map(\.slug) == ["dup", "dup-1", "", "-1"])
        #expect(Set(headings.map(\.id)).count == 5)
        #expect(OutlineParser.slugify("Hello, World!") == "hello-world")
        #expect(OutlineParser.slugify("  --A  B--  ") == "a--b")
        #expect(OutlineParser.slugify("") == "")
    }

    @Test("A heading with a very long whitespace run parses in linear time")
    func longHeadingLine() {
        let gap = String(repeating: " ", count: 100_000)
        let headings = OutlineParser.parse("# a\(gap)b #\n## next ##")

        #expect(headings.count == 2)
        #expect(headings.first?.title.count == 100_002)
        #expect(headings.first?.title.hasPrefix("a ") == true)
        #expect(headings.first?.title.hasSuffix(" b") == true)
        #expect(headings.last?.title == "next")
    }

    // MARK: - OutlineNavigation

    @Test("A queued heading that is not in the delivered text stays pending instead of resolving")
    func navigationWithMissingHeading() throws {
        let heading = try #require(OutlineParser.parse("# A").first)
        let source = OutlineNavigation.SourceVersion(documentID: UUID(), revision: 7)
        var navigation = OutlineNavigation()
        navigation.sourceDidChange(to: source)
        #expect(navigation.request == nil)

        navigation.activate(heading, in: source)
        let token = try #require(navigation.request?.token)
        let missing = navigation.consume(token, in: .editor, source: source, markdown: "")
        #expect(missing == nil)
        navigation.sourceDidChange(to: source)
        #expect(navigation.request?.token == token)
        let found = navigation.consume(token, in: .editor, source: source, markdown: "# A")
        #expect(found?.heading == heading)
    }

    // MARK: - OutlinePreviewContent

    @Test("Plain fallback sections split on heading lines")
    func plainSectionsSplitOnHeadings() {
        let source = "intro\n# A\nbody a\n# B\nbody b"
        let sections = OutlinePreviewContent.plainSections(in: source, headings: OutlineParser.parse(source))

        #expect(sections.map(\.id) == ["", "2-a", "4-b"])
        #expect(sections.map { String($0.title.characters) } == ["", "A", "B"])
        #expect(sections.map { String($0.body.characters) } == ["intro", "body a", "body b"])
    }

    @Test("Plain fallback sections tolerate headings that no longer match the text")
    func plainSectionsWithStaleHeadings() {
        let stale = [
            OutlineHeading(level: 1, title: "Gone", slug: "gone", lineNumber: 40),
            OutlineHeading(level: 2, title: "Earlier", slug: "earlier", lineNumber: 2),
        ]
        let sections = OutlinePreviewContent.plainSections(in: "one\ntwo", headings: stale)
        #expect(sections.map(\.id) == ["", "40-gone", "2-earlier"])
        #expect(sections.map { String($0.body.characters) } == ["one\ntwo", "", ""])

        let zero = [OutlineHeading(level: 1, title: "Zero", slug: "zero", lineNumber: 0)]
        let fromStart = OutlinePreviewContent.plainSections(in: "one\ntwo", headings: zero)
        #expect(fromStart.map { String($0.body.characters) } == ["", "one\ntwo"])
    }

    // MARK: - TitleExtractor

    @Test("The title is the first H1 as rendered, without inline Markdown syntax")
    func titleDropsInlineMarkup() {
        let marked = "# **Shale** [Guide](https://example.com) `v2`"
        #expect(TitleExtractor.extractTitle(from: marked) == "Shale Guide v2")
        #expect(TitleExtractor.extractTitle(from: "## Sub\n# Plain Title\n# Second") == "Plain Title")
        #expect(TitleExtractor.extractTitle(from: "# snake_case & co") == "snake_case & co")
    }

    @Test("Documents without a real H1 fall back to the file name, then to Untitled")
    func titleFallbacks() {
        let url = URL(fileURLWithPath: "/documents/notes-draft.md")
        let hidden = "<!--\n# Hidden\n-->\n# Shown"

        #expect(TitleExtractor.extractTitle(from: hidden, fileURL: url) == "Shown")
        for source in ["", " \n\t\n", "#", "## Only a subsection"] {
            #expect(TitleExtractor.extractTitle(from: source, fileURL: url) == "notes-draft")
            #expect(TitleExtractor.extractTitle(from: source) == "Untitled")
        }
    }

    // MARK: - WikiLink

    @Test("Wiki tokens keep their whole payload and skip empty, nested, and unterminated brackets")
    func wikiTokenShapes() {
        let source = "[[A]] [[]] [[ ]] [[B|Alias]] [[C#Head]] ![[Embed]] [[x [[Inner]] y]] [[a]b]] [[[Triple]]] [[open"
        let links = WikiLink.parse(source)

        #expect(links.map(\.target) == ["A", "B|Alias", "C#Head", "Embed", "Inner", "Triple"])
        #expect(links.map { (source as NSString).substring(with: $0.range) } == [
            "[[A]]", "[[B|Alias]]", "[[C#Head]]", "[[Embed]]", "[[Inner]]", "[[Triple]]",
        ])
    }

    @Test("Bracket fragments never produce a link or crash")
    func wikiFragments() {
        for source in ["", "[", "[[", "[[]", "]]", "[[]]", "[[\n]]", "[[a\n]]", "[[a\r\n]]", "\\[[a]]"] {
            #expect(WikiLink.parse(source).isEmpty)
        }
    }

    @Test("Code spans, escapes, and fences take precedence over wiki brackets")
    func wikiPrecedence() {
        #expect(WikiLink.parse("[[a `b]]` c and `x` [[Real]]").map(\.target) == ["Real"])
        #expect(WikiLink.parse("\\[[No]] \\\\[[Yes]]").map(\.target) == ["Yes"])
        #expect(WikiLink.parse("~~~\n[[fenced]]\n~~~\n[[After]]").map(\.target) == ["After"])
        #expect(WikiLink.parse("```\n[[never]]\n\n[[still fenced]]").isEmpty)
    }

    @Test("Wiki ranges are UTF-16 offsets into the whole document")
    func wikiRangeOffsets() {
        let source = "😀 intro\r\n\r\n日本 [[Page One]] é"
        let links = WikiLink.parse(source)

        #expect(links.map(\.target) == ["Page One"])
        #expect(links.map(\.range) == [NSRange(location: 15, length: 12)])
        #expect(links.map { (source as NSString).substring(with: $0.range) } == ["[[Page One]]"])
    }

    @Test("Long bracket-heavy lines are scanned once")
    func wikiLongLines() {
        let brackets = String(repeating: "[[", count: 20_000) + "[[End]]"
        let links = WikiLink.parse(brackets)
        #expect(links.map(\.target) == ["End"])
        #expect(links.map(\.range) == [NSRange(location: 40_000, length: 7)])

        let coordinates = String(repeating: "[[1,2],[3,4]],", count: 20_000)
        #expect(WikiLink.parse(coordinates).isEmpty)
    }

    @Test("Resolution compares whole file names and ignores directories")
    func wikiResolutionNames() throws {
        let fm = FileManager.default
        let cache = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = cache.appendingPathComponent("ShaleOutlineWikiTests-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = folder.appendingPathComponent("Source.md")
        let design = folder.appendingPathComponent("Design.md")
        let versioned = folder.appendingPathComponent("v1.2.md")
        for url in [source, design, versioned] { try Data("Markdown".utf8).write(to: url) }
        try fm.createDirectory(
            at: folder.appendingPathComponent("Folder.md", isDirectory: true), withIntermediateDirectories: true
        )

        #expect(WikiLinkResolver.resolve("Design", from: source) == .found(design))
        #expect(WikiLinkResolver.resolve("v1.2", from: source) == .found(versioned))
        #expect(WikiLinkResolver.resolve("Folder", from: source) == .missing)
        for token in ["Design|Alias", "Design#Intro", "Design%2Emd", "..%2FDesign", "Desi"] {
            #expect(WikiLinkResolver.resolve(token, from: source) == .missing)
        }
    }

    // MARK: - DocumentStats

    @Test("Whitespace and line endings are not words, and CRLF is one line break")
    func statsWhitespaceAndLineEndings() {
        #expect(DocumentStats.compute("  \t  ") == DocumentStats(words: 0, characters: 5, lines: 1))
        #expect(DocumentStats.compute("\r\n") == DocumentStats(words: 0, characters: 1, lines: 2))
        #expect(DocumentStats.compute("a\r\nb\r\n") == DocumentStats(words: 2, characters: 4, lines: 3))
        #expect(DocumentStats.compute("one\n\n\ntwo") == DocumentStats(words: 2, characters: 9, lines: 4))
    }

    @Test("Characters are counted by grapheme and words by whitespace runs")
    func statsUnicode() {
        #expect(DocumentStats.compute("日本語のテキスト") == DocumentStats(words: 1, characters: 8, lines: 1))
        #expect(DocumentStats.compute("👨‍👩‍👧") == DocumentStats(words: 1, characters: 1, lines: 1))

        let text = "well-known co\u{301}te\u{00A0}x 👨‍👩‍👧"
        let stats = DocumentStats.compute(text)
        #expect(stats.words == 4)
        #expect(stats.characters == text.count)
        #expect(stats.characters < text.utf16.count)
    }
}
