import Foundation
import Testing
@testable import ShaleCore

@Suite("Apple Ecosystem — Shortcuts, URL Router, and Spotlight Index")
struct ShaleEcosystemTests {
    // MARK: - URL Router Round-Trips

    @Test("All shale:// routes parse and round-trip losslessly")
    func urlRouterRoundTrips() throws {
        let routes: [ShaleURLRoute] = [
            .open(path: "/Users/test/notes/plan.md", headingSlug: "next-steps", lineNumber: 42),
            .open(path: "docs/README.md", headingSlug: nil, lineNumber: nil),
            .new(title: "Meeting Notes", body: "# Agenda\n\n- Action item 1\n- Action item 2", folderPath: "/Users/test/notes"),
            .new(title: nil, body: nil, folderPath: nil),
            .search(query: "liquid glass", limit: 15),
            .search(query: "swift 6", limit: nil),
            .outline(path: "/Users/test/notes/architecture.md"),
            .export(path: "/Users/test/notes/report.md", format: .pdf),
            .export(path: "/Users/test/notes/report.md", format: .html),
            .export(path: "/Users/test/notes/report.md", format: .rtf),
            .export(path: "/Users/test/notes/report.md", format: .markdown),
            .recent(limit: 5),
            .recent(limit: nil),
            .settings
        ]

        for route in routes {
            let built = try #require(ShaleURLRouter.url(for: route))
            #expect(built.scheme == "shale")
            #expect(ShaleURLRouter.parse(built) == .success(route))
        }
    }

    @Test("Router accepts case-insensitive scheme, host, export format, and query alias")
    func caseInsensitiveAndAliasParsing() throws {
        let exportURL = try #require(URL(string: "SHALE://EXPORT?path=/notes/spec.md&format=PDF"))
        #expect(ShaleURLRouter.parse(exportURL) == .success(.export(path: "/notes/spec.md", format: .pdf)))

        let searchURL = try #require(URL(string: "shale://Search?query=spotlight&limit=10"))
        #expect(ShaleURLRouter.parse(searchURL) == .success(.search(query: "spotlight", limit: 10)))

        let normalizedPathURL = try #require(URL(string: "shale://outline?path=/notes///sub//doc.md"))
        #expect(ShaleURLRouter.parse(normalizedPathURL) == .success(.outline(path: "/notes/sub/doc.md")))
    }

    @Test("Router rejects unsafe schemes, path traversal, control chars, and invalid bounds")
    func adversarialURLRejection() throws {
        let cases: [(String, ShaleURLRouteError)] = [
            ("https://open?path=/notes/a.md", .unsupportedScheme("https")),
            ("shale://unknown?path=/notes/a.md", .unknownRoute("unknown")),
            ("shale://open/extra?path=/notes/a.md", .unknownRoute("open/extra")),
            ("shale://open", .missingParameter("path")),
            ("shale://open?path=../secret.md", .unsafePath("../secret.md")),
            ("shale://open?path=/notes/../etc/passwd", .unsafePath("/notes/../etc/passwd")),
            ("shale://open?path=notes%5Csecret.md", .unsafePath("notes\\secret.md")),
            ("shale://open?path=/notes/a.md&line=0", .invalidParameter(name: "line", value: "0")),
            ("shale://open?path=/notes/a.md&line=-5", .invalidParameter(name: "line", value: "-5")),
            ("shale://open?path=/notes/a.md&line=abc", .invalidParameter(name: "line", value: "abc")),
            ("shale://search?q=%20%20", .invalidParameter(name: "q", value: "  ")),
            ("shale://search?q=swift&limit=101", .invalidParameter(name: "limit", value: "101")),
            ("shale://recent?limit=0", .invalidParameter(name: "limit", value: "0")),
            ("shale://export?path=/notes/a.md", .missingParameter("format")),
            ("shale://export?path=/notes/a.md&format=docx", .invalidParameter(name: "format", value: "docx")),
            ("shale://open?path=/notes/a%00.md", .invalidCharacter("path")),
            ("shale://search?q=hello%0Aworld", .invalidCharacter("q"))
        ]

        for (raw, expected) in cases {
            let url = try #require(URL(string: raw))
            #expect(ShaleURLRouter.parse(url) == .failure(expected), "URL: \(raw)")
        }

        // Builder also refuses unsafe routes.
        #expect(ShaleURLRouter.url(for: .open(path: "../etc/passwd")) == nil)
        #expect(ShaleURLRouter.url(for: .open(path: "/notes/a.md", lineNumber: 0)) == nil)
        #expect(ShaleURLRouter.url(for: .search(query: "   ")) == nil)
        #expect(ShaleURLRouter.url(for: .recent(limit: 500)) == nil)
    }

    // MARK: - Shortcuts Models

    @Test("Shortcuts actions map cleanly to routes, read-only flags, and Codable payloads")
    func shortcutsActionAndResultModels() throws {
        let openURL = try #require(URL(string: "shale://open?path=/notes/guide.md&heading=setup&line=12"))
        let action = try ShaleURLRouter.action(for: openURL).get()

        #expect(action == .openDocument(ShaleDocumentReference(path: "/notes/guide.md", headingSlug: "setup", lineNumber: 12)))
        #expect(action.isReadOnly)
        #expect(action.actionIdentifier == "com.andrewbierman.shale.shortcut.open-document")
        #expect(action.deepLinkRoute == .open(path: "/notes/guide.md", headingSlug: "setup", lineNumber: 12))

        let create = ShaleShortcutAction.createDocument(title: "Scratch", content: "Hello", folderPath: "/notes")
        #expect(!create.isReadOnly)
        #expect(create.deepLinkRoute == .new(title: "Scratch", body: "Hello", folderPath: "/notes"))

        let heading = OutlineHeading(level: 2, title: "Overview", slug: "overview", lineNumber: 4)
        let result = ShaleShortcutResult(
            actionIdentifier: ShaleShortcutAction.listOutline(path: "/notes/guide.md").actionIdentifier,
            summary: "Found 1 heading",
            payload: .headings([ShaleShortcutHeading(heading: heading)])
        )
        let roundTripped = try JSONDecoder().decode(
            ShaleShortcutResult.self,
            from: JSONEncoder().encode(result)
        )
        #expect(roundTripped == result)
        #expect(ShaleExportFormat.markdown.fileExtension == "md")
        #expect(ShaleExportFormat.pdf.fileExtension == "pdf")
    }

    // MARK: - Spotlight Document Index

    @Test("SpotlightDocumentIndexBuilder extracts title, headings, tags, snippet, and deterministic hash")
    func spotlightBuilderExtractsMetadata() throws {
        let markdown = """
        ---
        author: Ignored Frontmatter
        ---
        # **Shale** Architecture

        Build fast Markdown tools with #Swift and #apple/macos.
        Check [the spec](https://example.com/spec#not-a-tag) and `#inline-ignored`.

        ```swift
        // #code-fence-ignored
        let x = "#also-ignored"
        ```

        <!-- #comment-ignored -->

        ## Core Indexer

        - [x] Supports #swift deduplication and #spotlight-search!
        - Skips pure numeric #12345 markers.
        """

        let fileURL = URL(fileURLWithPath: "/Users/andrew/Documents/shale-arch.md")
        let modifiedAt = Date(timeIntervalSince1970: 1_750_000_000)
        let record = SpotlightDocumentIndexBuilder.build(
            markdown: markdown,
            fileURL: fileURL,
            modifiedAt: modifiedAt
        )

        #expect(record.id == "/Users/andrew/Documents/shale-arch.md")
        #expect(record.domainIdentifier == SpotlightDocumentRecord.defaultDomainIdentifier)
        #expect(record.title == "Shale Architecture")
        #expect(record.headings == ["**Shale** Architecture", "Core Indexer"])
        #expect(record.headingSlugs == ["shale-architecture", "core-indexer"])
        #expect(record.tags == ["swift", "apple/macos", "spotlight-search"])
        #expect(record.keywords.contains("swift"))
        #expect(record.keywords.contains("Core Indexer"))
        #expect(record.keywords.contains("shale-arch"))
        #expect(record.snippet.contains("Build fast Markdown tools"))
        #expect(record.snippet.contains("the spec"))
        #expect(!record.snippet.contains("https://example.com"))
        #expect(!record.snippet.contains("code-fence-ignored"))
        #expect(!record.snippet.contains("Ignored Frontmatter"))
        #expect(record.contentHash.count == 16)
        #expect(record.contentHash == SpotlightDocumentIndexBuilder.contentHash(for: markdown))
        #expect(record.wordCount == DocumentStats.compute(markdown).words)
        #expect(record.byteCount == markdown.utf8.count)
        #expect(record.modifiedAt == modifiedAt)

        // Codable round-trip preserves every field.
        let decoded = try JSONDecoder().decode(
            SpotlightDocumentRecord.self,
            from: JSONEncoder().encode(record)
        )
        #expect(decoded == record)

        // Frontmatter `title:` takes precedence over body H1 while remaining excluded from snippet.
        let frontmatterDoc = """
        ---
        title: Frontmatter Title
        ---
        # Body Heading

        Searchable body text.
        """
        let fmRecord = SpotlightDocumentIndexBuilder.build(markdown: frontmatterDoc)
        #expect(fmRecord.title == "Frontmatter Title")
        #expect(fmRecord.snippet == "Searchable body text.")
    }

    @Test("Spotlight snippet truncates on word boundary and falls back to title for heading-only docs")
    func spotlightSnippetEdgeCases() {
        let longBody = "# Title\n\n" + Array(repeating: "markdown", count: 30).joined(separator: " ")
        let snippet = SpotlightDocumentIndexBuilder.extractSnippet(from: longBody, maxLength: 40)
        #expect(snippet.count <= 40)
        #expect(snippet.hasSuffix("…"))
        #expect(!snippet.hasSuffix(" …"))

        let headingOnly = "# Only Heading\n\n```sh\necho hi\n```\n"
        let record = SpotlightDocumentIndexBuilder.build(markdown: headingOnly)
        #expect(record.title == "Only Heading")
        #expect(record.snippet == "Only Heading")
        #expect(record.id == "shale-doc-\(record.contentHash)")
    }

    @Test("SpotlightIndexDiff computes minimal upserts, deletions, and unchanged counts")
    func spotlightIndexDiff() {
        let docA1 = SpotlightDocumentIndexBuilder.build(id: "a", markdown: "# A\n\nInitial text")
        let docB1 = SpotlightDocumentIndexBuilder.build(id: "b", markdown: "# B\n\nUnchanged text")
        let docC1 = SpotlightDocumentIndexBuilder.build(id: "c", markdown: "# C\n\nWill be deleted")

        let docA2 = SpotlightDocumentIndexBuilder.build(id: "a", markdown: "# A\n\nUpdated text!")
        let docB2 = SpotlightDocumentIndexBuilder.build(id: "b", markdown: "# B\n\nUnchanged text")
        let docD2 = SpotlightDocumentIndexBuilder.build(id: "d", markdown: "# D\n\nBrand new")

        #expect(docA2.needsReindex(comparedTo: docA1))
        #expect(!docB2.needsReindex(comparedTo: docB1))
        #expect(docA2.needsReindex(previousHash: docA1.contentHash))
        #expect(!docB2.needsReindex(previousHash: docB1.contentHash))
        #expect(docD2.needsReindex(comparedTo: nil))

        let diff = SpotlightIndexDiff.compute(
            previous: [docA1, docB1, docC1],
            current: [docA2, docB2, docD2]
        )

        #expect(diff.upsert.map(\.id) == ["a", "d"])
        #expect(diff.deleteIDs == ["c"])
        #expect(diff.unchangedCount == 1)
        #expect(!diff.isEmpty)

        let noop = SpotlightIndexDiff.compute(previous: [docA2, docB2], current: [docA2, docB2])
        #expect(noop.isEmpty)
        #expect(noop.unchangedCount == 2)
    }
}
