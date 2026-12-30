import Foundation
internal import Markdown

/// Platform-independent formatting shared by the document export renderers.
public struct MarkdownExportDocument: Sendable, Equatable {
    /// A resolved heading entry with its deduplicated GitHub-style anchor identifier.
    public struct HeadingEntry: Sendable, Equatable, Hashable {
        public let level: Int
        public let title: String
        public let id: String

        public init(level: Int, title: String, id: String) {
            self.level = level
            self.title = title
            self.id = id
        }
    }

    public let title: String
    public let blocks: [Block]

    public init(snapshot: MarkdownExportSnapshot) {
        title = snapshot.title
        blocks = Document(parsing: snapshot.markdown).children.map(Self.block)
    }

    public enum Block: Sendable, Equatable {
        case heading(level: Int, content: [Inline])
        case paragraph([Inline])
        case unorderedList([Item])
        case orderedList(start: UInt, items: [Item])
        case codeBlock(language: String?, code: String)
        case blockQuote([Block])
        /// A GitHub callout: a quote that opens with `[!NOTE]` and the like.
        case alert(kind: AlertKind, content: [Block])
        case thematicBreak
        /// Untrusted source text. Render it as text.
        case rawHTML(String)
        /// A pipe table. Every row holds one inline run per cell.
        case table(alignments: [ColumnAlignment?], header: [[Inline]], rows: [[[Inline]]])
    }

    public enum ColumnAlignment: Sendable, Equatable {
        case left, center, right
    }

    public struct Item: Sendable, Equatable {
        public let blocks: [Block]
        public let isChecked: Bool?
    }

    public enum Inline: Sendable, Equatable {
        case text(String)
        case emphasis([Inline])
        case strong([Inline])
        case strikethrough([Inline])
        /// Untrusted destination. Renderers validate it before making it clickable.
        case link(destination: String?, content: [Inline])
        case image(alt: String, source: String?)
        case code(String)
        case softBreak
        case lineBreak
        /// Untrusted source text. Render it as text.
        case rawHTML(String)
    }

    /// The source of every Mermaid block, for the app to draw.
    public var mermaidSources: [String] {
        var collected: [String] = []
        Self.collectMermaidSources(in: blocks, into: &collected)
        return collected
    }

    /// Deduplicated heading entries in document order, matching HTML anchor IDs.
    public var tableOfContents: [HeadingEntry] {
        var entries: [HeadingEntry] = []
        var usedIDs: Set<String> = []
        var nextSuffix: [String: Int] = [:]
        Self.collectHeadings(in: blocks, into: &entries, usedIDs: &usedIDs, nextSuffix: &nextSuffix)
        return entries
    }

    /// Flattens inline export nodes to plain readable text.
    public static func plainText(of content: [Inline]) -> String {
        if content.count == 1, case let .text(single) = content[0] {
            return single
        }
        var buffer = ""
        appendPlainText(content, to: &buffer)
        return buffer
    }

    static func appendPlainText(_ content: [Inline], to output: inout String) {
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

    /// Validates an export link destination against a strict allowlist (`http`, `https`, `mailto`,
    /// or non-empty in-document `#anchor`), rejecting control characters, backslashes, protocol-relative
    /// URLs, and script/data/file schemes.
    public static func safeLinkDestination(_ destination: String?) -> String? {
        guard let destination, !destination.isEmpty else { return nil }
        let utf8 = destination.utf8
        if utf8.count >= 2 {
            let i0 = utf8.startIndex
            let i1 = utf8.index(after: i0)
            if utf8[i0] == 0x2F && utf8[i1] == 0x2F { // "//"
                return nil
            }
        }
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
            guard utf8.first == 0x23, utf8.count > 1 else { return nil } // '#anchor'
            if utf8.contains(0x20) { return nil }
        default:
            return nil
        }

        return destination
    }

    static func allocateHeadingID(
        for content: [Inline],
        usedIDs: inout Set<String>,
        nextSuffix: inout [String: Int]
    ) -> String {
        let slug = OutlineParser.slugify(plainText(of: content))
        let base = slug.isEmpty ? "heading" : slug
        if usedIDs.insert(base).inserted {
            return base
        }
        var suffix = nextSuffix[base, default: 1]
        while true {
            let id = "\(base)-\(suffix)"
            suffix += 1
            if usedIDs.insert(id).inserted {
                nextSuffix[base] = suffix
                return id
            }
        }
    }

    private static func collectHeadings(
        in blocks: [Block],
        into out: inout [HeadingEntry],
        usedIDs: inout Set<String>,
        nextSuffix: inout [String: Int]
    ) {
        for block in blocks {
            switch block {
            case let .heading(level, content):
                let title = plainText(of: content)
                let id = allocateHeadingID(for: content, usedIDs: &usedIDs, nextSuffix: &nextSuffix)
                out.append(HeadingEntry(level: level, title: title, id: id))
            case let .blockQuote(children), let .alert(_, children):
                collectHeadings(in: children, into: &out, usedIDs: &usedIDs, nextSuffix: &nextSuffix)
            case let .unorderedList(items), let .orderedList(_, items):
                for item in items {
                    collectHeadings(in: item.blocks, into: &out, usedIDs: &usedIDs, nextSuffix: &nextSuffix)
                }
            case .paragraph, .codeBlock, .thematicBreak, .rawHTML, .table:
                break
            }
        }
    }

    static func isMermaid(_ language: String?) -> Bool {
        guard let language else { return false }
        let firstToken = language.drop(while: \.isWhitespace).prefix(while: { !$0.isWhitespace })
        guard firstToken.utf8.count == 7 else { return false }
        let target: StaticString = "mermaid"
        let ptr = target.utf8Start
        var offset = 0
        for byte in firstToken.utf8 {
            let lower = (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z")) ? (byte | 0x20) : byte
            if lower != ptr[offset] { return false }
            offset += 1
        }
        return offset == 7
    }

    private static func collectMermaidSources(in blocks: [Block], into out: inout [String]) {
        for block in blocks {
            switch block {
            case let .codeBlock(language, code):
                if isMermaid(language) { out.append(code) }
            case let .blockQuote(children), let .alert(_, children):
                collectMermaidSources(in: children, into: &out)
            case let .unorderedList(items), let .orderedList(_, items):
                for item in items {
                    collectMermaidSources(in: item.blocks, into: &out)
                }
            case .heading, .paragraph, .thematicBreak, .rawHTML, .table:
                break
            }
        }
    }

    private static func quote(_ node: BlockQuote) -> Block {
        let children = node.children.map(block)
        guard case let .paragraph(content)? = children.first else { return .blockQuote(children) }
        let breakIndex = content.firstIndex { $0 == .softBreak || $0 == .lineBreak }
        var marker = ""
        for inline in content[..<(breakIndex ?? content.endIndex)] {
            guard case let .text(string) = inline else { return .blockQuote(children) }
            marker += string
        }
        guard let kind = AlertParser.matchAlertHeader(marker) else { return .blockQuote(children) }
        let rest = breakIndex.map { Array(content[content.index(after: $0)...]) } ?? []
        let body = (rest.isEmpty ? [] : [Block.paragraph(rest)]) + children.dropFirst()
        return .alert(kind: kind, content: body)
    }

    private static func block(_ node: any Markup) -> Block {
        switch node {
        case let heading as Heading:
            .heading(level: heading.level, content: heading.children.map(inline))
        case let paragraph as Paragraph:
            .paragraph(paragraph.children.map(inline))
        case let list as UnorderedList:
            .unorderedList(list.listItems.map(item))
        case let list as OrderedList:
            .orderedList(start: list.startIndex, items: list.listItems.map(item))
        case let code as CodeBlock:
            .codeBlock(language: code.language, code: code.code)
        case let blockQuote as BlockQuote:
            quote(blockQuote)
        case is ThematicBreak:
            .thematicBreak
        case let html as HTMLBlock:
            .rawHTML(html.rawHTML)
        case let table as Table:
            .table(
                alignments: table.columnAlignments.map(columnAlignment),
                header: table.head.children.map { cell in cell.children.map(inline) },
                rows: table.body.children.map { row in
                    row.children.map { cell in cell.children.map(inline) }
                }
            )
        default:
            .paragraph([.text(node.format())])
        }
    }

    private static func columnAlignment(_ alignment: Table.ColumnAlignment?) -> ColumnAlignment? {
        switch alignment {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case nil: return nil
        }
    }

    private static func item(_ node: ListItem) -> Item {
        Item(blocks: node.children.map(block), isChecked: node.checkbox.map { $0 == .checked })
    }

    private static func inline(_ node: any Markup) -> Inline {
        switch node {
        case let text as Text:
            .text(text.string)
        case let emphasis as Emphasis:
            .emphasis(emphasis.children.map(inline))
        case let strong as Strong:
            .strong(strong.children.map(inline))
        case let strike as Strikethrough:
            .strikethrough(strike.children.map(inline))
        case let link as Link:
            .link(destination: link.destination, content: link.children.map(inline))
        case let image as Image:
            .image(alt: image.plainText, source: image.source)
        case let code as InlineCode:
            .code(code.code)
        case is SoftBreak:
            .softBreak
        case is LineBreak:
            .lineBreak
        case let html as InlineHTML:
            .rawHTML(html.rawHTML)
        default:
            .text(node.format())
        }
    }
}
