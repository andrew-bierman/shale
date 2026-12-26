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
            blocks.map { renderBlock($0) }.joined(separator: "\n")
        }

        private mutating func renderBlock(_ block: MarkdownExportDocument.Block) -> String {
            switch block {
            case let .heading(level, content):
                let id = headingID(for: content)
                return "<h\(level) id=\"\(escape(id))\">\(renderInline(content))</h\(level)>"
            case let .paragraph(content):
                return "<p>\(renderInline(content))</p>"
            case let .unorderedList(items):
                return "<ul>\n\(renderItems(items))\n</ul>"
            case let .orderedList(start, items):
                let ordinal = start == 1 ? "" : " start=\"\(start)\""
                return "<ol\(ordinal)>\n\(renderItems(items))\n</ol>"
            case let .codeBlock(language, code):
                let source = "<pre><code>\(escape(code))</code></pre>"
                guard MarkdownExportDocument.isMermaid(language) else { return source }
                return "<figure>\n<figcaption>Mermaid diagram source</figcaption>\n\(source)\n</figure>"
            case let .blockQuote(blocks):
                return "<blockquote>\n\(renderBlocks(blocks))\n</blockquote>"
            case let .alert(kind, blocks):
                let title = "<p><strong>\(kind.displayTitle)</strong></p>"
                return "<blockquote class=\"alert\">\n\(title)\n\(renderBlocks(blocks))\n</blockquote>"
            case .thematicBreak:
                return "<hr>"
            case let .rawHTML(html):
                return "<pre><code>\(escape(html))</code></pre>"
            case let .table(alignments, header, rows):
                var lines = ["<table>", "<thead>", renderRow(header, tag: "th", alignments: alignments), "</thead>"]
                if !rows.isEmpty {
                    lines.append("<tbody>")
                    lines.append(contentsOf: rows.map { renderRow($0, tag: "td", alignments: alignments) })
                    lines.append("</tbody>")
                }
                lines.append("</table>")
                return lines.joined(separator: "\n")
            }
        }

        private func renderRow(
            _ cells: [[MarkdownExportDocument.Inline]],
            tag: String,
            alignments: [MarkdownExportDocument.ColumnAlignment?]
        ) -> String {
            var row = "<tr>"
            for (index, cell) in cells.enumerated() {
                var style = ""
                if index < alignments.count, let alignment = alignments[index] {
                    switch alignment {
                    case .left: style = " style=\"text-align: left\""
                    case .center: style = " style=\"text-align: center\""
                    case .right: style = " style=\"text-align: right\""
                    }
                }
                row += "<\(tag)\(style)>\(renderInline(cell))</\(tag)>"
            }
            return row + "</tr>"
        }

        private mutating func renderItems(_ items: [MarkdownExportDocument.Item]) -> String {
            items.map { item in
                let marker = item.isChecked.map { $0 ? "[x] " : "[ ] " } ?? ""
                // Keep the task marker on the same line as the item's first paragraph.
                if !marker.isEmpty, case let .paragraph(content)? = item.blocks.first {
                    let first = "<p>\(marker)\(renderInline(content))</p>"
                    let rest = Array(item.blocks.dropFirst())
                    return rest.isEmpty ? "<li>\(first)</li>" : "<li>\(first)\n\(renderBlocks(rest))</li>"
                }
                return "<li>\(marker)\(renderBlocks(item.blocks))</li>"
            }.joined(separator: "\n")
        }

        private mutating func headingID(for content: [MarkdownExportDocument.Inline]) -> String {
            let slug = OutlineParser.slugify(content.map(plainText).joined())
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

    private static func renderInline(_ content: [MarkdownExportDocument.Inline]) -> String {
        content.map { inline in
            switch inline {
            case let .text(text), let .rawHTML(text):
                return escape(text)
            case let .image(alt, source):
                guard let source, source.lowercased().hasPrefix("https:"), let href = safeDestination(source) else {
                    return escape(alt)
                }
                return "<a href=\"\(escape(href))\">\(escape(alt))</a>"
            case let .emphasis(children):
                return "<em>\(renderInline(children))</em>"
            case let .strong(children):
                return "<strong>\(renderInline(children))</strong>"
            case let .strikethrough(children):
                return "<del>\(renderInline(children))</del>"
            case let .link(destination, children):
                let label = renderInline(children)
                guard let href = safeDestination(destination) else { return label }
                return "<a href=\"\(escape(href))\">\(label)</a>"
            case let .code(code):
                return "<code>\(escape(code))</code>"
            case .softBreak:
                return "\n"
            case .lineBreak:
                return "<br>\n"
            }
        }.joined()
    }

    private static func plainText(_ inline: MarkdownExportDocument.Inline) -> String {
        switch inline {
        case let .text(text), let .rawHTML(text), let .image(text, _), let .code(text):
            return text
        case let .emphasis(children), let .strong(children), let .strikethrough(children), let .link(_, children):
            return children.map(plainText).joined()
        case .softBreak, .lineBreak:
            return " "
        }
    }

    private static func safeDestination(_ destination: String?) -> String? {
        guard let destination, destination == destination.trimmingCharacters(in: .whitespacesAndNewlines),
              destination.rangeOfCharacter(from: .controlCharacters) == nil,
              !destination.contains("\\"),
              let components = URLComponents(string: destination)
        else { return nil }

        switch components.scheme?.lowercased() {
        case "http", "https":
            guard let host = components.host, !host.isEmpty else { return nil }
        case "mailto":
            guard !components.path.isEmpty else { return nil }
        case nil:
            guard destination.hasPrefix("#") else { return nil }
        default:
            return nil
        }

        return destination
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
