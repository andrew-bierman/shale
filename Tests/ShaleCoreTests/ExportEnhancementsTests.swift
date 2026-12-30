import Foundation
import Testing
@testable import ShaleCore
#if os(macOS)
import AppKit
import PDFKit
#endif

@Suite("Export Enhancements — Alerts, TOC, Print CSS, and Sanitization")
struct ExportEnhancementsTests {
    // MARK: - Table of Contents & Anchor Synchronization

    @Test("MarkdownExportDocument.tableOfContents deduplicates colliding headings to match HTML IDs")
    func tableOfContentsMatchesHTMLAnchors() throws {
        let markdown = """
        # Architecture

        ## **Setup**

        ## Setup

        ### Setup-1
        """
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        #expect(document.tableOfContents == [
            .init(level: 1, title: "Architecture", id: "architecture"),
            .init(level: 2, title: "Setup", id: "setup"),
            .init(level: 2, title: "Setup", id: "setup-1"),
            .init(level: 3, title: "Setup-1", id: "setup-1-1")
        ])

        let html = try #require(
            String(
                data: MarkdownHTMLRenderer.render(document, options: .init(includeTableOfContents: true)),
                encoding: .utf8
            )
        )
        #expect(html.contains("<nav class=\"toc\" aria-label=\"Table of contents\">"))
        for entry in document.tableOfContents {
            #expect(html.contains("<a href=\"#\(entry.id)\">"))
            #expect(html.contains("id=\"\(entry.id)\""))
        }
    }

    // MARK: - GitHub Alerts, Themes, Print CSS, and Styled Task Lists

    @Test("MarkdownHTMLRenderer renders all 5 GitHub alerts with semantic classes and ARIA labels")
    func htmlRendersAllGitHubAlerts() throws {
        let markdown = """
        > [!NOTE]
        > Note details.

        > [!TIP]
        > Tip details.

        > [!IMPORTANT]
        > Important details.

        > [!WARNING]
        > Warning details.

        > [!CAUTION]
        > Caution details.
        """
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))
        let compatHTML = try #require(String(data: MarkdownHTMLRenderer.render(document), encoding: .utf8))
        #expect(compatHTML.contains("<blockquote class=\"alert\">\n<p><strong>Warning</strong></p>"))

        let html = try #require(
            String(
                data: MarkdownHTMLRenderer.render(document, options: .init(styledAlerts: true)),
                encoding: .utf8
            )
        )

        for kind in AlertKind.allCases {
            let slug = kind.rawValue.lowercased()
            #expect(html.contains("class=\"alert alert-\(slug)\" role=\"note\" aria-label=\"\(kind.displayTitle)\""))
            #expect(html.contains("<p class=\"alert-title\"><strong>\(kind.displayTitle)</strong></p>"))
        }
        #expect(html.contains("Content-Security-Policy"))
        #expect(html.contains("@media print"))
    }

    @Test("MarkdownHTMLRenderer supports light, dark, sepia, system themes, print toggle, and styled task checkboxes")
    func htmlThemesPrintAndStyledTasks() throws {
        let markdown = """
        # Release Checklist

        - [x] Ship core
        - [ ] Ship docs
        """
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: markdown))

        let sepia = try #require(
            String(
                data: MarkdownHTMLRenderer.render(
                    document,
                    options: .init(theme: .sepia, includePrintStyles: false, styledTaskLists: true)
                ),
                encoding: .utf8
            )
        )
        #expect(sepia.contains("#f8f1e3"))
        #expect(!sepia.contains("@media print"))
        #expect(sepia.contains("<li class=\"task-item task-checked\"><p><input type=\"checkbox\" class=\"task-checkbox\" disabled checked aria-label=\"Completed task\"> Ship core</p></li>"))
        #expect(sepia.contains("<li class=\"task-item task-unchecked\"><p><input type=\"checkbox\" class=\"task-checkbox\" disabled aria-label=\"Incomplete task\"> Ship docs</p></li>"))

        let dark = try #require(
            String(
                data: MarkdownHTMLRenderer.render(document, options: .init(theme: .dark)),
                encoding: .utf8
            )
        )
        #expect(dark.contains("color-scheme: dark"))
        #expect(dark.contains("@media print"))
    }

    // MARK: - Shared URL Sanitization

    @Test("safeLinkDestination strictly allowlists http/https/mailto/#anchor and blocks dangerous inputs")
    func sharedLinkDestinationSanitization() {
        #expect(MarkdownExportDocument.safeLinkDestination("https://example.com/a?x=1") == "https://example.com/a?x=1")
        #expect(MarkdownExportDocument.safeLinkDestination("http://localhost:8080") == "http://localhost:8080")
        #expect(MarkdownExportDocument.safeLinkDestination("mailto:user@example.com") == "mailto:user@example.com")
        #expect(MarkdownExportDocument.safeLinkDestination("#section-2") == "#section-2")

        let rejected = [
            "",
            "#",
            "#has space",
            "javascript:alert(1)",
            "JaVaScRiPt:alert(1)",
            "vbscript:msgbox(1)",
            "data:text/html,<script>",
            "file:///etc/passwd",
            "//evil.example.com/phish",
            "/etc/passwd",
            "relative/page.html",
            "mailto:",
            "https://",
            " https://example.com ",
            "https://example.com/a\\b",
            "https://example.com/a\n"
        ]
        for candidate in rejected {
            #expect(MarkdownExportDocument.safeLinkDestination(candidate) == nil, "Expected nil for \(candidate)")
        }
    }

    #if os(macOS)
    // MARK: - Rich Text Alerts & PDF Options

    @Test("MarkdownRichTextRenderer styles GitHub alert titles with accent colors and enforces safeLinkDestination")
    func richTextAlertColorsAndSafeLinks() throws {
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        > [!CAUTION]
        > Careful here.

        [ok](https://example.com) [local](/etc/passwd) [js](javascript:alert%281%29)
        """))

        let attributed = MarkdownRichTextRenderer.attributedText(document)
        let nsString = attributed.string as NSString
        let cautionLoc = nsString.range(of: "Caution").location
        let okLoc = nsString.range(of: "ok").location
        let localLoc = nsString.range(of: "local").location
        let jsLoc = nsString.range(of: "js").location

        let cautionColor = try #require(attributed.attribute(.foregroundColor, at: cautionLoc, effectiveRange: nil) as? NSColor)
        #expect(cautionColor != .black)
        #expect(attributed.attribute(.link, at: okLoc, effectiveRange: nil) != nil)
        #expect(attributed.attribute(.link, at: localLoc, effectiveRange: nil) == nil)
        #expect(attributed.attribute(.link, at: jsLoc, effectiveRange: nil) == nil)
    }

    @Test("MarkdownPDFRenderer supports TOC, page numbers, custom margins, and author metadata")
    func pdfRendererOptions() throws {
        let body = (1...80).map { "Section paragraph \($0) with enough text to span pages." }.joined(separator: "\n\n")
        let document = MarkdownExportDocument(snapshot: MarkdownExportSnapshot(markdown: """
        # Executive Summary

        ## Implementation Plan

        \(body)
        """))

        let pdfData = try MarkdownPDFRenderer.render(
            document,
            options: .init(
                pageSize: CGSize(width: 612, height: 792),
                margins: 54,
                includeTableOfContents: true,
                showPageNumbers: true,
                author: "Shale Author"
            )
        )
        let pdf = try #require(PDFDocument(data: pdfData))
        #expect(pdf.pageCount >= 2)
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String == "Shale Author")

        let firstPageText = try #require(pdf.page(at: 0)?.string)
        #expect(firstPageText.contains("Contents"))
        #expect(firstPageText.contains("Implementation Plan"))
        #expect(firstPageText.contains("Page 1"))

        let secondPageText = try #require(pdf.page(at: 1)?.string)
        #expect(secondPageText.contains("Page 2"))
    }
    #endif
}
