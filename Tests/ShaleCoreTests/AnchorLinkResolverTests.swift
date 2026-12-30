import Foundation
import Testing
@testable import ShaleCore

@Suite("Same-document anchor links")
struct AnchorLinkResolverTests {
    private func line(of link: String, in markdown: String) throws -> Int? {
        let url = try #require(URL(string: link))
        return AnchorLinkResolver.heading(for: url, in: OutlineParser.parse(markdown))?.lineNumber
    }

    @Test("A fragment finds its heading by slug, by case, and by title", arguments: [
        ("#install", 2),
        ("#getting-started", 3),
        ("#Getting-Started", 3),
        ("#INSTALL", 2),
        ("#Getting%20Started", 3),
        ("#%69nstall", 2),
        ("#snake_case-api", 4),
    ])
    func matches(link: String, expected: Int) throws {
        let markdown = "# Guide\n## Install\n## Getting Started\n## snake_case API"
        #expect(try line(of: link, in: markdown) == expected)
    }

    @Test("Suffixes tell duplicate headings apart")
    func duplicateHeadings() throws {
        let markdown = "# Usage\n# Usage\n# Usage"
        #expect(try line(of: "#usage", in: markdown) == 1)
        #expect(try line(of: "#usage-1", in: markdown) == 2)
        #expect(try line(of: "#Usage-2", in: markdown) == 3)
        #expect(try line(of: "#usage-3", in: markdown) == nil)
    }

    @Test("An exact slug wins over an earlier match that ignores case")
    func exactSlugWins() throws {
        let headings = [
            OutlineHeading(level: 1, title: "Setup", slug: "Setup", lineNumber: 1),
            OutlineHeading(level: 1, title: "setup", slug: "setup", lineNumber: 2),
        ]
        let url = try #require(URL(string: "#setup"))
        #expect(AnchorLinkResolver.heading(for: url, in: headings)?.lineNumber == 2)
    }

    @Test("Non-ASCII titles match in percent-encoded form", arguments: [
        ("#caf%C3%A9--tea", 1),
        ("#CAF%C3%89--tea", 1),
        ("#cafe%CC%81--tea", 1),
        ("#%E5%AE%89%E8%A3%85", 2),
    ])
    func nonASCIITitles(link: String, expected: Int) throws {
        #expect(try line(of: link, in: "# Café & tea\n# 安装") == expected)
    }

    @Test("GitHub's leading hyphen for an emoji title is accepted")
    func emojiTitle() throws {
        #expect(try line(of: "#-launch", in: "# Intro\n# 🚀 Launch") == 2)
    }

    @Test("A fragment without letters or digits does not match a symbol-only title")
    func symbolOnlyFragment() throws {
        #expect(try line(of: "#--", in: "# 😀\n# Install") == nil)
    }

    @Test("An anchor that no heading has is still a same-document anchor")
    func unknownAnchor() throws {
        let url = try #require(URL(string: "#missing"))
        #expect(AnchorLinkResolver.isSameDocumentAnchor(url))
        #expect(AnchorLinkResolver.heading(for: url, in: OutlineParser.parse("# Install")) == nil)
        #expect(AnchorLinkResolver.heading(for: url, in: []) == nil)
    }

    @Test("Other URLs are left alone, even when the fragment names a heading", arguments: [
        "#",
        "https://example.com/#a",
        "https://example.com#a",
        "//example.com#a",
        "other.md#a",
        "/other.md#a",
        "./#a",
        "?page=2#a",
        "mailto:a@example.com",
        "file:///tmp/other.md#a",
    ])
    func otherURLs(link: String) throws {
        let url = try #require(URL(string: link))
        #expect(!AnchorLinkResolver.isSameDocumentAnchor(url))
        #expect(AnchorLinkResolver.heading(for: url, in: OutlineParser.parse("# A")) == nil)
    }

    @Test("A matched heading names the preview section to scroll to")
    func headingIsAPreviewAnchor() throws {
        let markdown = "[Install](#install)\n\n# Guide\n\n## Install\n\nSteps."
        let headings = OutlineParser.parse(markdown)
        let url = try #require(URL(string: "#install"))
        let heading = try #require(AnchorLinkResolver.heading(for: url, in: headings))
        let sections = PreviewSegmenter.sections(markdown: markdown, headings: headings)
        #expect(sections.contains { $0.anchorID == heading.id })
    }
}
