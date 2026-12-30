import Foundation
import Testing
@testable import ShaleCore

struct OutlineParserPerfTests {
    @Test func outlineParserHandlesBOMCRLFCommentsFencesAndClosingHashes() {
        let markdown = "\u{FEFF}#   Intro Title ###  \r\n" +
            "<!--\r\n" +
            "# Inside Comment\r\n" +
            "-->\r\n" +
            "```markdown\r\n" +
            "# Inside Fence\r\n" +
            "```\r\n" +
            "   ## Duplicate Heading\r\n" +
            "### Duplicate Heading ###\r\n" +
            "#### Café & 日本語 — Draft!\r\n" +
            "##### TrailingBareCR\r"

        let headings = OutlineParser.parse(markdown)
        #expect(headings.map(\.level) == [1, 2, 3, 4, 5])
        #expect(headings.map(\.title) == [
            "Intro Title",
            "Duplicate Heading",
            "Duplicate Heading",
            "Café & 日本語 — Draft!",
            "TrailingBareCR",
        ])
        #expect(headings.map(\.slug) == [
            "intro-title",
            "duplicate-heading",
            "duplicate-heading-1",
            "café--日本語--draft",
            "trailingbarecr",
        ])
        #expect(headings.map(\.lineNumber) == [1, 8, 9, 10, 11])

        // Verify resolve() and sourceRange(for:in:) match exact UTF-16 coordinates.
        for heading in headings {
            let range = OutlineParser.sourceRange(for: heading, in: markdown)
            let target = OutlineParser.resolve(lineNumber: heading.lineNumber, slug: heading.slug, in: markdown)
            #expect(range != nil)
            #expect(target?.heading == heading)
            #expect(target?.sourceRange == range)
            if let range {
                let ns = markdown as NSString
                #expect(ns.substring(with: range).contains(heading.title))
            }
        }
        #expect(OutlineParser.resolve(lineNumber: 0, slug: "intro-title", in: markdown) == nil)
        #expect(OutlineParser.resolve(lineNumber: 99, slug: "intro-title", in: markdown) == nil)
    }

    @Test func outlineParserSlugifyASCIIAndUnicodeEdgeCases() {
        #expect(OutlineParser.slugify("  ---Hello, World_2026!---  ") == "hello-world_2026")
        #expect(OutlineParser.slugify("---") == "")
        #expect(OutlineParser.slugify("A B  C") == "a-b--c")
        #expect(OutlineParser.slugify("Über_Test - Café") == "über_test---café")
    }
}
