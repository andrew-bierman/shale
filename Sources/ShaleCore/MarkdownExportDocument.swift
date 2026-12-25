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
        case image(alt: String)
        case code(String)
        case softBreak
        case lineBreak
        /// Untrusted source text. Render it as text.
        case rawHTML(String)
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
        case let quote as BlockQuote:
            .blockQuote(quote.children.map(block))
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
            .image(alt: image.plainText)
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
