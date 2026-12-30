import Foundation

/// Renders the export document as a standalone UTF-8 HTML file.
public enum MarkdownHTMLRenderer {
    /// Visual color theme applied to exported standalone HTML.
    public enum ExportTheme: String, CaseIterable, Equatable, Sendable {
        case system
        case light
        case dark
        case sepia
    }

    /// Configurable HTML export presentation options.
    public struct Options: Equatable, Sendable {
        public var theme: ExportTheme
        public var includeTableOfContents: Bool
        public var includePrintStyles: Bool
        public var styledTaskLists: Bool
        public var styledAlerts: Bool

        /// Preset enabling semantic GitHub alerts, styled task checkboxes, TOC, and print CSS.
        public static let enhanced = Options(
            theme: .system,
            includeTableOfContents: true,
            includePrintStyles: true,
            styledTaskLists: true,
            styledAlerts: true
        )

        public init(
            theme: ExportTheme = .system,
            includeTableOfContents: Bool = false,
            includePrintStyles: Bool = true,
            styledTaskLists: Bool = false,
            styledAlerts: Bool = false
        ) {
            self.theme = theme
            self.includeTableOfContents = includeTableOfContents
            self.includePrintStyles = includePrintStyles
            self.styledTaskLists = styledTaskLists
            self.styledAlerts = styledAlerts
        }
    }

    public static func render(_ document: MarkdownExportDocument) -> Data {
        render(document, options: Options())
    }

    public static func render(_ document: MarkdownExportDocument, options: Options) -> Data {
        var renderer = Renderer(
            styledTaskLists: options.styledTaskLists,
            styledAlerts: options.styledAlerts
        )
        let body = renderer.renderBlocks(document.blocks)
        let tocMarkup = options.includeTableOfContents ? renderTableOfContents(document.tableOfContents) : ""
        let mainContent = tocMarkup.isEmpty ? body : "\(tocMarkup)\n\(body)"
        let css = stylesheet(for: options)
        let html = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline';">
        <title>\(escape(document.title))</title>
        <style>
        \(css)
        </style>
        </head>
        <body>
        <main>
        \(mainContent)
        </main>
        </body>
        </html>
        """
        return Data(html.utf8)
    }

    private static func renderTableOfContents(_ entries: [MarkdownExportDocument.HeadingEntry]) -> String {
        guard !entries.isEmpty else { return "" }
        var output = "<nav class=\"toc\" aria-label=\"Table of contents\">\n<h2>Contents</h2>\n<ul>"
        for entry in entries {
            let clamped = max(1, min(6, entry.level))
            output.append("\n<li class=\"toc-level-")
            output.append(String(clamped))
            output.append("\"><a href=\"#")
            appendEscaped(entry.id, to: &output)
            output.append("\">")
            appendEscaped(entry.title, to: &output)
            output.append("</a></li>")
        }
        output.append("\n</ul>\n</nav>")
        return output
    }

    private static func stylesheet(for options: Options) -> String {
        let themeRules: String
        switch options.theme {
        case .system:
            themeRules = """
            :root { color-scheme: light dark; --bg: #ffffff; --fg: #1f2328; --muted: #59636e; --border: #d1d9e0; --code-bg: color-mix(in srgb, currentColor 8%, transparent); --alert-note: #0969da; --alert-tip: #1a7f37; --alert-important: #8250df; --alert-warning: #9a6700; --alert-caution: #cf222e; }
            @media (prefers-color-scheme: dark) { :root { --bg: #0d1117; --fg: #e6edf3; --muted: #9198a1; --border: #30363d; --alert-note: #4493f8; --alert-tip: #3fb950; --alert-important: #ab7df8; --alert-warning: #d29922; --alert-caution: #f85149; } }
            """
        case .light:
            themeRules = ":root { color-scheme: light; --bg: #ffffff; --fg: #1f2328; --muted: #59636e; --border: #d1d9e0; --code-bg: #f6f8fa; --alert-note: #0969da; --alert-tip: #1a7f37; --alert-important: #8250df; --alert-warning: #9a6700; --alert-caution: #cf222e; }"
        case .dark:
            themeRules = ":root { color-scheme: dark; --bg: #0d1117; --fg: #e6edf3; --muted: #9198a1; --border: #30363d; --code-bg: #161b22; --alert-note: #4493f8; --alert-tip: #3fb950; --alert-important: #ab7df8; --alert-warning: #d29922; --alert-caution: #f85149; }"
        case .sepia:
            themeRules = ":root { color-scheme: light; --bg: #f8f1e3; --fg: #3b2f23; --muted: #6e5d4f; --border: #d8cbb8; --code-bg: #efe5d3; --alert-note: #1d5fa7; --alert-tip: #2d6a4f; --alert-important: #6b46a8; --alert-warning: #9c6615; --alert-caution: #b5302a; }"
        }

        var css = """
        \(themeRules)
        body { font: 1rem/1.6 system-ui, sans-serif; color: var(--fg); background: var(--bg); max-width: 72ch; margin: 2rem auto; padding: 0 1rem; }
        pre, code { font-family: ui-monospace, monospace; }
        pre { padding: 1rem; background: var(--code-bg); border-radius: 6px; white-space: pre-wrap; }
        pre, a { overflow-wrap: anywhere; }
        blockquote { margin-inline: 0; padding-inline-start: 1rem; border-inline-start: 0.2rem solid var(--border); }
        blockquote.alert { padding: 0.75rem 1rem; border-radius: 6px; background: var(--code-bg); }
        blockquote.alert .alert-title { margin-top: 0; }
        blockquote.alert-note { border-inline-start-color: var(--alert-note); }
        blockquote.alert-note .alert-title { color: var(--alert-note); }
        blockquote.alert-tip { border-inline-start-color: var(--alert-tip); }
        blockquote.alert-tip .alert-title { color: var(--alert-tip); }
        blockquote.alert-important { border-inline-start-color: var(--alert-important); }
        blockquote.alert-important .alert-title { color: var(--alert-important); }
        blockquote.alert-warning { border-inline-start-color: var(--alert-warning); }
        blockquote.alert-warning .alert-title { color: var(--alert-warning); }
        blockquote.alert-caution { border-inline-start-color: var(--alert-caution); }
        blockquote.alert-caution .alert-title { color: var(--alert-caution); }
        li.task-item { list-style: none; }
        .task-checkbox { margin-inline-end: 0.4rem; vertical-align: middle; }
        nav.toc { padding: 0.75rem 1rem; margin-bottom: 1.5rem; border: 1px solid var(--border); border-radius: 8px; }
        nav.toc h2 { margin-top: 0; font-size: 1rem; }
        nav.toc ul { list-style: none; padding-inline-start: 0; margin: 0; }
        nav.toc li.toc-level-2 { padding-inline-start: 1rem; }
        nav.toc li.toc-level-3 { padding-inline-start: 2rem; }
        nav.toc li.toc-level-4, nav.toc li.toc-level-5, nav.toc li.toc-level-6 { padding-inline-start: 3rem; }
        table { border-collapse: collapse; }
        th, td { border: 1px solid var(--border); padding: 0.25rem 0.5rem; }
        """

        if options.includePrintStyles {
            css += """

            @media print {
              :root { color-scheme: light; --bg: #ffffff; --fg: #111111; --border: #cccccc; --code-bg: #f5f5f5; }
              body { max-width: none; margin: 0; padding: 0; background: #ffffff; color: #111111; }
              h1, h2, h3, h4, h5, h6 { break-after: avoid; page-break-after: avoid; }
              pre, blockquote, table, figure, nav.toc { break-inside: avoid; page-break-inside: avoid; }
              a { color: inherit; text-decoration: underline; }
            }
            """
        }
        return css
    }

    private struct Renderer {
        let styledTaskLists: Bool
        let styledAlerts: Bool
        private var headingIDs: Set<String> = []
        private var nextHeadingSuffix: [String: Int] = [:]

        init(styledTaskLists: Bool = false, styledAlerts: Bool = false) {
            self.styledTaskLists = styledTaskLists
            self.styledAlerts = styledAlerts
        }

        mutating func renderBlocks(_ blocks: [MarkdownExportDocument.Block]) -> String {
            var output = ""
            output.reserveCapacity(blocks.count * 64)
            appendBlocks(blocks[...], to: &output)
            return output
        }

        private mutating func appendBlocks(_ blocks: ArraySlice<MarkdownExportDocument.Block>, to output: inout String) {
            var isFirst = true
            for block in blocks {
                if !isFirst { output.append("\n") }
                isFirst = false
                appendBlock(block, to: &output)
            }
        }

        private mutating func appendBlock(_ block: MarkdownExportDocument.Block, to output: inout String) {
            switch block {
            case let .heading(level, content):
                let id = headingID(for: content)
                output.append("<h")
                output.append(String(level))
                output.append(" id=\"")
                appendEscaped(id, to: &output)
                output.append("\">")
                appendInline(content, to: &output)
                output.append("</h")
                output.append(String(level))
                output.append(">")
            case let .paragraph(content):
                output.append("<p>")
                appendInline(content, to: &output)
                output.append("</p>")
            case let .unorderedList(items):
                output.append("<ul>\n")
                appendItems(items, to: &output)
                output.append("\n</ul>")
            case let .orderedList(start, items):
                if start == 1 {
                    output.append("<ol>\n")
                } else {
                    output.append("<ol start=\"")
                    output.append(String(start))
                    output.append("\">\n")
                }
                appendItems(items, to: &output)
                output.append("\n</ol>")
            case let .codeBlock(language, code):
                if MarkdownExportDocument.isMermaid(language) {
                    output.append("<figure>\n<figcaption>Mermaid diagram source</figcaption>\n<pre><code>")
                    appendEscaped(code, to: &output)
                    output.append("</code></pre>\n</figure>")
                } else {
                    output.append("<pre><code>")
                    appendEscaped(code, to: &output)
                    output.append("</code></pre>")
                }
            case let .blockQuote(blocks):
                output.append("<blockquote>\n")
                appendBlocks(blocks[...], to: &output)
                output.append("\n</blockquote>")
            case let .alert(kind, blocks):
                if styledAlerts {
                    let slug = kind.rawValue.lowercased()
                    output.append("<blockquote class=\"alert alert-")
                    output.append(slug)
                    output.append("\" role=\"note\" aria-label=\"")
                    appendEscaped(kind.displayTitle, to: &output)
                    output.append("\">\n<p class=\"alert-title\"><strong>")
                    appendEscaped(kind.displayTitle, to: &output)
                    output.append("</strong></p>\n")
                } else {
                    output.append("<blockquote class=\"alert\">\n<p><strong>")
                    appendEscaped(kind.displayTitle, to: &output)
                    output.append("</strong></p>\n")
                }
                appendBlocks(blocks[...], to: &output)
                output.append("\n</blockquote>")
            case .thematicBreak:
                output.append("<hr>")
            case let .rawHTML(html):
                output.append("<pre><code>")
                appendEscaped(html, to: &output)
                output.append("</code></pre>")
            case let .table(alignments, header, rows):
                output.append("<table>\n<thead>\n")
                appendRow(header, tag: "th", alignments: alignments, to: &output)
                output.append("\n</thead>")
                if !rows.isEmpty {
                    output.append("\n<tbody>")
                    for row in rows {
                        output.append("\n")
                        appendRow(row, tag: "td", alignments: alignments, to: &output)
                    }
                    output.append("\n</tbody>")
                }
                output.append("\n</table>")
            }
        }

        private func appendRow(
            _ cells: [[MarkdownExportDocument.Inline]],
            tag: String,
            alignments: [MarkdownExportDocument.ColumnAlignment?],
            to output: inout String
        ) {
            output.append("<tr>")
            for (index, cell) in cells.enumerated() {
                output.append("<")
                output.append(tag)
                if index < alignments.count, let alignment = alignments[index] {
                    switch alignment {
                    case .left: output.append(" style=\"text-align: left\"")
                    case .center: output.append(" style=\"text-align: center\"")
                    case .right: output.append(" style=\"text-align: right\"")
                    }
                }
                output.append(">")
                appendInline(cell, to: &output)
                output.append("</")
                output.append(tag)
                output.append(">")
            }
            output.append("</tr>")
        }

        private mutating func appendItems(_ items: [MarkdownExportDocument.Item], to output: inout String) {
            for (index, item) in items.enumerated() {
                if index > 0 { output.append("\n") }
                if styledTaskLists, let isChecked = item.isChecked {
                    let stateClass = isChecked ? "task-checked" : "task-unchecked"
                    let checkbox = isChecked
                        ? "<input type=\"checkbox\" class=\"task-checkbox\" disabled checked aria-label=\"Completed task\"> "
                        : "<input type=\"checkbox\" class=\"task-checkbox\" disabled aria-label=\"Incomplete task\"> "
                    if case let .paragraph(content)? = item.blocks.first {
                        output.append("<li class=\"task-item ")
                        output.append(stateClass)
                        output.append("\"><p>")
                        output.append(checkbox)
                        appendInline(content, to: &output)
                        output.append("</p>")
                        if item.blocks.count > 1 {
                            output.append("\n")
                            appendBlocks(item.blocks.dropFirst(), to: &output)
                        }
                        output.append("</li>")
                    } else {
                        output.append("<li class=\"task-item ")
                        output.append(stateClass)
                        output.append("\">")
                        output.append(checkbox)
                        appendBlocks(item.blocks[...], to: &output)
                        output.append("</li>")
                    }
                    continue
                }
                let marker = item.isChecked.map { $0 ? "[x] " : "[ ] " } ?? ""
                // Keep the task marker on the same line as the item's first paragraph.
                if !marker.isEmpty, case let .paragraph(content)? = item.blocks.first {
                    output.append("<li><p>")
                    output.append(marker)
                    appendInline(content, to: &output)
                    output.append("</p>")
                    if item.blocks.count > 1 {
                        output.append("\n")
                        appendBlocks(item.blocks.dropFirst(), to: &output)
                    }
                    output.append("</li>")
                } else {
                    output.append("<li>")
                    output.append(marker)
                    appendBlocks(item.blocks[...], to: &output)
                    output.append("</li>")
                }
            }
        }

        private mutating func headingID(for content: [MarkdownExportDocument.Inline]) -> String {
            MarkdownExportDocument.allocateHeadingID(
                for: content,
                usedIDs: &headingIDs,
                nextSuffix: &nextHeadingSuffix
            )
        }
    }

    private static func appendInline(_ content: [MarkdownExportDocument.Inline], to output: inout String) {
        for inline in content {
            switch inline {
            case let .text(text), let .rawHTML(text):
                appendEscaped(text, to: &output)
            case let .image(alt, _):
                appendEscaped(alt, to: &output)
            case let .emphasis(children):
                output.append("<em>")
                appendInline(children, to: &output)
                output.append("</em>")
            case let .strong(children):
                output.append("<strong>")
                appendInline(children, to: &output)
                output.append("</strong>")
            case let .strikethrough(children):
                output.append("<del>")
                appendInline(children, to: &output)
                output.append("</del>")
            case let .link(destination, children):
                if let href = safeDestination(destination) {
                    output.append("<a href=\"")
                    appendEscaped(href, to: &output)
                    output.append("\">")
                    appendInline(children, to: &output)
                    output.append("</a>")
                } else {
                    appendInline(children, to: &output)
                }
            case let .code(code):
                output.append("<code>")
                appendEscaped(code, to: &output)
                output.append("</code>")
            case .softBreak:
                output.append("\n")
            case .lineBreak:
                output.append("<br>\n")
            }
        }
    }

    private static func safeDestination(_ destination: String?) -> String? {
        MarkdownExportDocument.safeLinkDestination(destination)
    }

    /// Single-pass UTF-8 HTML escaper with a zero-allocation fast path when no special characters appear.
    private static func escape(_ text: String) -> String {
        var needsEscape = false
        for byte in text.utf8 {
            if byte == 0x26 || byte == 0x3C || byte == 0x3E || byte == 0x22 || byte == 0x27 {
                needsEscape = true
                break
            }
        }
        guard needsEscape else { return text }
        var output = ""
        output.reserveCapacity(text.utf8.count + 16)
        appendEscaped(text, to: &output)
        return output
    }

    private static func appendEscaped(_ text: String, to output: inout String) {
        let utf8 = text.utf8
        var sliceStart = utf8.startIndex
        var index = sliceStart
        while index < utf8.endIndex {
            let entity: String?
            switch utf8[index] {
            case 0x26: entity = "&amp;"
            case 0x3C: entity = "&lt;"
            case 0x3E: entity = "&gt;"
            case 0x22: entity = "&quot;"
            case 0x27: entity = "&#39;"
            default: entity = nil
            }
            if let entity {
                if sliceStart < index {
                    output.append(contentsOf: text[sliceStart..<index])
                }
                output.append(entity)
                index = utf8.index(after: index)
                sliceStart = index
            } else {
                index = utf8.index(after: index)
            }
        }
        if sliceStart == utf8.startIndex {
            output.append(text)
        } else if sliceStart < utf8.endIndex {
            output.append(contentsOf: text[sliceStart..<utf8.endIndex])
        }
    }
}
