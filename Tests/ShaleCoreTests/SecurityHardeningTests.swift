import Foundation
import Testing
@testable import ShaleCore

@Suite("Security Hardening")
struct SecurityHardeningTests {
    @Test("MarkdownExportSnapshot sanitizes path-traversal titles and filenames")
    func snapshotSanitizesTraversalAndControlCharacters() {
        let traversalTitles = [
            "../../etc/passwd",
            "..",
            ".",
            "foo/bar\\baz:qux",
            "doc\0name\u{0007}\n\r\t",
        ]

        for raw in traversalTitles {
            let fromTitle = MarkdownExportSnapshot(markdown: "# \(raw)")
            assertSafeBasename(fromTitle.basename)

            let fakeURL = URL(fileURLWithPath: "/tmp/\(raw).md")
            let fromURL = MarkdownExportSnapshot(markdown: "# Safe Heading", fileURL: fakeURL)
            assertSafeBasename(fromURL.basename)
        }

        #expect(MarkdownExportSnapshot(markdown: "# ..").basename == "Untitled")
        #expect(MarkdownExportSnapshot(markdown: "# .").basename == "Untitled")
    }

    @Test("MarkdownExportSnapshot bounds 300-byte multibyte UTF-8 and emoji basenames")
    func snapshotBoundsLongMultibyteBasenames() {
        let emojiTitle = String(repeating: "🪶", count: 100) // 400 UTF-8 bytes
        let emojiSnapshot = MarkdownExportSnapshot(markdown: "# \(emojiTitle)")
        assertSafeBasename(emojiSnapshot.basename)
        #expect((emojiSnapshot.basename + ".html").decomposedStringWithCanonicalMapping.utf8.count <= 255)

        let accentedTitle = String(repeating: "é", count: 150) // 300+ decomposed UTF-8 bytes
        let accentedSnapshot = MarkdownExportSnapshot(markdown: "# \(accentedTitle)")
        assertSafeBasename(accentedSnapshot.basename)
        #expect((accentedSnapshot.basename + ".html").decomposedStringWithCanonicalMapping.utf8.count <= 255)
    }

    @Test("MarkdownHTMLRenderer blocks XSS and dangerous URL schemes")
    func htmlRendererBlocksDangerousSchemesAndXSS() throws {
        let markdown = """
        # Title <script>alert(1)</script> " onclick="alert(1)

        [js](javascript:alert(1))
        [JS](JaVaScRiPt:alert(1))
        [data](data:text/html,<script>alert(1)</script>)
        [vb](vbscript:msgbox(1))
        [file](file:///etc/passwd)
        [proto](//evil.com/phish)
        [attr](https://example.com/"onclick="alert(1))
        [safe](https://example.com/docs)

        <script>alert("raw")</script>
        """
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        let html = try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))

        #expect(!html.contains("<script>"))
        #expect(!html.contains("href=\"javascript:"))
        #expect(!html.contains("href=\"JaVaScRiPt:"))
        #expect(!html.contains("href=\"data:"))
        #expect(!html.contains("href=\"vbscript:"))
        #expect(!html.contains("href=\"file:"))
        #expect(!html.contains("href=\"//evil.com"))
        #expect(!html.contains("onclick=\"alert(1)\""))
        #expect(html.contains("<a href=\"https://example.com/docs\">safe</a>"))
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("WikiLinkResolver rejects traversal, control characters, and symlink escapes")
    func wikiLinkResolverRejectsTraversalAndSymlinks() throws {
        let fm = FileManager.default
        let cache = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = cache.appendingPathComponent("ShaleSecurityTests-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("notes", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = folder.appendingPathComponent("Source.md")
        let validTarget = folder.appendingPathComponent("Target.md")
        let nonMarkdownInside = folder.appendingPathComponent("secret.txt")
        let outsideMarkdown = root.appendingPathComponent("Outside.md")
        try Data("# Source".utf8).write(to: source)
        try Data("# Target".utf8).write(to: validTarget)
        try Data("plain".utf8).write(to: nonMarkdownInside)
        try Data("# Outside".utf8).write(to: outsideMarkdown)

        let invalidTokens = [
            "",
            ".",
            "..",
            "../Outside",
            "sub/Target",
            "sub\\Target",
            "C:Target",
            "Target\0",
            "Target\n",
            "Target\u{001F}",
        ]
        for token in invalidTokens {
            #expect(WikiLinkResolver.resolve(token, from: source) == .invalid)
        }

        let escapingSymlink = folder.appendingPathComponent("Escape.md")
        try fm.createSymbolicLink(at: escapingSymlink, withDestinationURL: outsideMarkdown)
        #expect(WikiLinkResolver.resolve("Escape", from: source) == .inaccessible)

        let nonMarkdownSymlink = folder.appendingPathComponent("NonMarkdown.md")
        try fm.createSymbolicLink(at: nonMarkdownSymlink, withDestinationURL: nonMarkdownInside)
        #expect(WikiLinkResolver.resolve("NonMarkdown", from: source) == .inaccessible)

        #expect(WikiLinkResolver.resolve("Target", from: source) == .found(validTarget))
    }

    @Test("MarkdownFormatter.pasteURL rejects dangerous schemes")
    func pasteURLRejectsDangerousSchemes() {
        let source = "click here"
        let selection = NSRange(location: 0, length: 5)

        #expect(MarkdownFormatter.pasteURL("javascript:alert(1)", into: source, selection: selection) == nil)
        #expect(MarkdownFormatter.pasteURL("JaVaScRiPt:alert(1)", into: source, selection: selection) == nil)
        #expect(MarkdownFormatter.pasteURL("file:///etc/passwd", into: source, selection: selection) == nil)
        #expect(MarkdownFormatter.pasteURL("data:text/html,<script>alert(1)</script>", into: source, selection: selection) == nil)

        let allowed = MarkdownFormatter.pasteURL("https://example.com/path", into: source, selection: selection)
        #expect(allowed?.replacement == "[click](https://example.com/path)")
    }

    private func assertSafeBasename(_ basename: String) {
        #expect(!basename.isEmpty)
        #expect(basename != ".")
        #expect(basename != "..")
        #expect(!basename.contains("/"))
        #expect(!basename.contains("\\"))
        #expect(!basename.contains(":"))
        #expect(!basename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }))
    }
}
