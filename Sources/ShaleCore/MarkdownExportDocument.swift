internal import Markdown

/// Platform-independent formatting shared by the document export renderers.
public struct MarkdownExportDocument: Sendable, Equatable {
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
