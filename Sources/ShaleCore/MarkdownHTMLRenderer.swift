import Foundation

/// Renders the export document as a standalone UTF-8 HTML file.
public enum MarkdownHTMLRenderer {
    public static func render(_ document: MarkdownExportDocument) -> Data {
        var renderer = Renderer()
        let body = renderer.renderBlocks(document.blocks)
        let html = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(document.title))</title>
        <style>
        :root { color-scheme: light dark; }
        body { font: 1rem/1.6 system-ui, sans-serif; max-width: 72ch; margin: 2rem auto; padding: 0 1rem; }
        pre, code { font-family: ui-monospace, monospace; }
        pre { padding: 1rem; background: color-mix(in srgb, currentColor 8%, transparent); white-space: pre-wrap; }
        pre, a { overflow-wrap: anywhere; }
        blockquote { margin-inline: 0; padding-inline-start: 1rem; border-inline-start: 0.2rem solid; }
        table { border-collapse: collapse; }
        th, td { border: 1px solid; padding: 0.25rem 0.5rem; }
        </style>
        </head>
        <body>
        <main>
        \(body)
        </main>
        </body>
        </html>
        """
        return Data(html.utf8)
    }

    private struct Renderer {
        private var headingIDs: Set<String> = []
        private var nextHeadingSuffix: [String: Int] = [:]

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
                output.append("<blockquote class=\"alert\">\n<p><strong>")
                output.append(kind.displayTitle)
                output.append("</strong></p>\n")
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
            let plain: String
            if content.count == 1, case let .text(single) = content[0] {
                plain = single
            } else {
                var buffer = ""
                appendPlainText(content, to: &buffer)
                plain = buffer
            }
            let slug = OutlineParser.slugify(plain)
            let base = slug.isEmpty ? "heading" : slug
            if headingIDs.insert(base).inserted {
                return base
            }

            var suffix = nextHeadingSuffix[base, default: 1]
            while true {
                let id = "\(base)-\(suffix)"
                suffix += 1
                if headingIDs.insert(id).inserted {
                    nextHeadingSuffix[base] = suffix
                    return id
                }
            }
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

    private static func appendPlainText(_ content: [MarkdownExportDocument.Inline], to output: inout String) {
        for inline in content {
            switch inline {
            case let .text(text), let .rawHTML(text), let .image(text, _), let .code(text):
                output.append(text)
            case let .emphasis(children), let .strong(children), let .strikethrough(children), let .link(_, children):
                appendPlainText(children, to: &output)
            case .softBreak, .lineBreak:
                output.append(" ")
            }
        }
    }

    private static func safeDestination(_ destination: String?) -> String? {
        guard let destination, !destination.isEmpty else { return nil }
        let utf8 = destination.utf8
        var hasNonASCII = false
        for byte in utf8 {
            if byte < 0x20 || byte == 0x7F || byte == 0x5C { // ASCII control or '\\'
                return nil
            }
            if byte >= 0x80 {
                hasNonASCII = true
            }
        }
        if hasNonASCII {
            guard destination == destination.trimmingCharacters(in: .whitespacesAndNewlines),
                  destination.rangeOfCharacter(from: .controlCharacters) == nil
            else { return nil }
        } else {
            guard let first = utf8.first, let last = utf8.last,
                  first != 0x20, last != 0x20
            else { return nil }
        }
        guard let components = URLComponents(string: destination) else { return nil }

        switch components.scheme?.lowercased() {
        case "http", "https":
            guard let host = components.host, !host.isEmpty else { return nil }
        case "mailto":
            guard !components.path.isEmpty else { return nil }
        case nil:
            guard utf8.first == 0x23 else { return nil } // '#'
        default:
            return nil
        }

        return destination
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
