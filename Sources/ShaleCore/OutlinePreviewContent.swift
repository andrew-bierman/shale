import Foundation

/// Parses one document so reference definitions are visible from every section.
public enum OutlinePreviewContent {
    public struct Section: Identifiable, Sendable {
        public let heading: OutlineHeading?
        public fileprivate(set) var title = AttributedString()
        public fileprivate(set) var body = AttributedString()

        public var id: String { heading?.id ?? "" }
    }

    public static func sections(in markdown: String, headings: [OutlineHeading]) -> [Section] {
        guard let rendered = try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .full, appliesSourcePositionAttributes: true)
        ) else {
            return plainSections(in: markdown, headings: headings)
        }

        var sections = [Section(heading: nil)] + headings.map { Section(heading: $0) }
        let sourceLines = MarkdownSourceLine.split(markdown).map(\.content)
        var section = 0
        var line = 1
        var previousBlock: Int?
        var startedListItems: Set<Int> = []
        var previousEndLine = 0
        var tableRow: TableRow?

        for run in rendered.runs {
            let position = run.markdownSourcePosition
            let previousLine = line
            line = position?.startLine ?? line
            let components = run.presentationIntent?.components ?? []
            let cell = TableCell(components)
            var continuedTableDepth: Int?
            var continuationIndent = 0
            if let row = tableRow, row.id != cell?.rowID {
                row.append(to: &sections[section].body)
                continuedTableDepth = row.quoteDepth
                if let cell, cell.tableID == row.tableID, cell.isInList,
                   sourceLines.indices.contains(previousEndLine - 1), sourceLines.indices.contains(line - 1) {
                    let previousIndent = sourceLines[previousEndLine - 1].prefix { $0 == " " }.count
                    let nextIndent = sourceLines[line - 1].prefix { $0 == " " }.count
                    continuationIndent = min(previousIndent, nextIndent)
                }
                tableRow = nil
            }
            if tableRow == nil, let position {
                recoverEmptyTableRows(
                    in: sourceLines, before: position.startLine, continuing: continuedTableDepth,
                    continuationIndent: continuationIndent,
                    body: &sections[section].body, endLine: &previousEndLine
                )
            }
            while section < headings.count, headings[section].lineNumber <= line {
                section += 1
                previousBlock = nil
                startedListItems.removeAll()
            }

            var text = AttributedString(rendered[run.range])
            text.markdownSourcePosition = nil
            text.presentationIntent = nil
            if case .header = components.first?.kind,
               sections[section].heading?.lineNumber == line {
                sections[section].title.append(text)
                previousEndLine = max(previousEndLine, position?.endLine ?? line)
                continue
            }

            var quoteDepth = 0
            var listItemIdentity: Int?
            var listItemOrdinal = 0
            var listDepth = 0
            var isOrderedList = false
            var sawListContainer = false
            for component in components {
                switch component.kind {
                case .blockQuote:
                    quoteDepth += 1
                case .listItem(let ordinal):
                    listDepth += 1
                    if listItemIdentity == nil {
                        listItemIdentity = component.identity
                        listItemOrdinal = ordinal
                    }
                case .orderedList:
                    if !sawListContainer {
                        sawListContainer = true
                        isOrderedList = true
                    }
                case .unorderedList:
                    if !sawListContainer {
                        sawListContainer = true
                        isOrderedList = false
                    }
                default:
                    break
                }
            }

            if let cell {
                if tableRow == nil {
                    appendBlockBreak(to: &sections[section].body, blankLine: line > previousEndLine + 1)
                    tableRow = TableRow(
                        id: cell.rowID, tableID: cell.tableID,
                        cells: Array(repeating: AttributedString(), count: cell.columnCount),
                        quoteDepth: quoteDepth,
                        separator: cell.isHeader && sourceLines.indices.contains(line) ? String(sourceLines[line]) : nil
                    )
                }
                tableRow?.cells[cell.column].append(text)
                previousBlock = cell.rowID
                previousEndLine = max(previousEndLine, cell.isHeader ? line + 1 : (position?.endLine ?? line))
                continue
            }

            let block = components.first?.identity
            if block != previousBlock {
                appendBlockBreak(to: &sections[section].body, blankLine: line > previousEndLine + 1)
            }
            if block != previousBlock || line != previousLine {
                if quoteDepth > 0 {
                    sections[section].body.append(quotePrefixAttributed(depth: quoteDepth))
                }
                if let itemIdentity = listItemIdentity {
                    let sourceLine = sourceLines.indices.contains(line - 1) ? sourceLines[line - 1] : ""
                    let sourceIndent = sourceLine.prefix { $0 == " " || $0 == "\t" }
                    if !sourceIndent.isEmpty {
                        sections[section].body.append(AttributedString(String(sourceIndent)))
                    } else if listDepth > 1 {
                        sections[section].body.append(AttributedString(String(repeating: "  ", count: listDepth - 1)))
                    }
                    if startedListItems.insert(itemIdentity).inserted {
                        sections[section].body.append(isOrderedList ? AttributedString("\(listItemOrdinal). ") : bulletAttributed)
                    }
                }
            }
            if case .codeBlock = components.first?.kind { text.inlinePresentationIntent = .code }
            // Foundation represents a soft line break as a synthetic space in full mode.
            if position == nil, text.characters.elementsEqual(" ") { text = newlineAttributed }
            sections[section].body.append(text)
            previousBlock = block
            previousEndLine = max(previousEndLine, position?.endLine ?? previousEndLine)
        }
        tableRow?.append(to: &sections[section].body)
        recoverEmptyTableRows(
            in: sourceLines, before: sourceLines.count + 1, continuing: tableRow?.quoteDepth,
            body: &sections[section].body, endLine: &previousEndLine
        )

        for index in sections.indices where sections[index].title.characters.isEmpty {
            if let heading = sections[index].heading {
                sections[index].title = AttributedString(heading.title)
            }
        }
        return sections
    }

    private static let newlineAttributed = AttributedString("\n")
    private static let doubleNewlineAttributed = AttributedString("\n\n")
    private static let bulletAttributed = AttributedString("• ")
    private static let spaceAttributed = AttributedString(" ")
    private static let pipeCloseAttributed = AttributedString(" |")
    private static let quotePrefix1 = AttributedString("> ")
    private static let quotePrefix2 = AttributedString("> > ")
    private static let quotePrefix3 = AttributedString("> > > ")

    private static func quotePrefixAttributed(depth: Int) -> AttributedString {
        switch depth {
        case 1: quotePrefix1
        case 2: quotePrefix2
        case 3: quotePrefix3
        default: AttributedString(String(repeating: "> ", count: depth))
        }
    }

    private static func appendBlockBreak(to body: inout AttributedString, blankLine: Bool) {
        guard let last = body.characters.last else { return }
        if !last.isNewline {
            body.append(blankLine ? doubleNewlineAttributed : newlineAttributed)
        } else if blankLine {
            body.append(newlineAttributed)
        }
    }

    private struct TableCell {
        let rowID: Int
        let tableID: Int
        let column: Int
        let columnCount: Int
        let isHeader: Bool
        let isInList: Bool

        init?(_ components: [PresentationIntent.IntentType]) {
            guard components.count >= 3,
                  case .tableCell(let column) = components[0].kind,
                  case .table(let columns) = components[2].kind,
                  columns.indices.contains(column) else { return nil }
            self.column = column
            columnCount = columns.count
            rowID = components[1].identity
            tableID = components[2].identity
            isInList = components.contains { if case .listItem = $0.kind { true } else { false } }
            if case .tableHeaderRow = components[1].kind { isHeader = true }
            else { isHeader = false }
        }
    }

    private struct TableRow {
        let id: Int
        let tableID: Int
        var cells: [AttributedString]
        let quoteDepth: Int
        let separator: String?

        func append(to body: inout AttributedString) {
            var row = quoteDepth == 0
                ? AttributedString("|")
                : AttributedString(String(repeating: "> ", count: quoteDepth) + "|")
            for cell in cells {
                row.append(OutlinePreviewContent.spaceAttributed)
                row.append(cell)
                row.append(OutlinePreviewContent.pipeCloseAttributed)
            }
            if let separator { row.append(AttributedString("\n" + separator)) }
            body.append(row)
        }
    }

    // A delimiter-only row has no Foundation runs. Recover it only in the
    // source gap between runs, and require either a preceding row or a valid header separator.
    private static func recoverEmptyTableRows(
        in lines: [Substring], before nextLine: Int, continuing quoteDepth: Int?,
        continuationIndent: Int = 0,
        body: inout AttributedString, endLine: inout Int
    ) {
        let gapEnd = min(lines.count, nextLine - 1)
        guard endLine < gapEnd else { return }
        var index = endLine
        var activeDepth = quoteDepth
        while index < gapEnd {
            let indent = activeDepth == nil ? 0 : continuationIndent
            guard let row = TableSourceLine(lines[index], continuationIndent: indent), row.isEmpty else {
                activeDepth = nil
                index += 1
                continue
            }
            if activeDepth == row.quoteDepth {
                appendBlockBreak(to: &body, blankLine: false)
                body.append(AttributedString(String(lines[index])))
                index += 1
                endLine = index
            } else if index + 1 < gapEnd,
                      let separator = TableSourceLine(lines[index + 1]),
                      separator.isSeparator(for: row) {
                appendBlockBreak(to: &body, blankLine: index > endLine)
                body.append(AttributedString(lines[index...index + 1].joined(separator: "\n")))
                activeDepth = row.quoteDepth
                index += 2
                endLine = index
            } else {
                activeDepth = nil
                index += 1
            }
        }
    }

    private struct TableSourceLine {
        let content: Substring
        let quoteDepth: Int

        init?(_ source: Substring, continuationIndent: Int = 0) {
            var content = source
            var depth = 0
            while true {
                let indent = content.prefix { $0 == " " }
                let allowedIndent = depth == 0 ? continuationIndent + 3 : 3
                guard indent.count <= allowedIndent else { return nil }
                content = content.dropFirst(indent.count)
                guard content.first == ">" else { break }
                depth += 1
                content = content.dropFirst()
                if content.first == " " || content.first == "\t" { content = content.dropFirst() }
            }
            guard content.utf8.first != 0x09, content.utf8.contains(UInt8(ascii: "|")) else { return nil }
            self.content = content
            quoteDepth = depth
        }

        var isEmpty: Bool { content.allSatisfy { $0 == "|" || Self.isPadding($0) } }

        func isSeparator(for header: Self) -> Bool {
            let columns = cells
            return quoteDepth == header.quoteDepth && !columns.isEmpty && columns.count == header.cells.count
                && columns.allSatisfy { column in
                    var rule = column.drop(while: Self.isPadding)
                    while let last = rule.last, Self.isPadding(last) { rule = rule.dropLast() }
                    if rule.first == ":" { rule = rule.dropFirst() }
                    if rule.last == ":" { rule = rule.dropLast() }
                    return !rule.isEmpty && rule.allSatisfy { $0 == "-" }
                }
        }

        private var cells: [Substring] {
            var row = content
            while let last = row.last, Self.isPadding(last) { row = row.dropLast() }
            if row.first == "|" { row = row.dropFirst() }
            if row.last == "|" { row = row.dropLast() }
            return row.split(separator: "|", omittingEmptySubsequences: false)
        }

        private static func isPadding(_ char: Character) -> Bool { char == " " || char == "\t" }
    }

    static func plainSections(in markdown: String, headings: [OutlineHeading]) -> [Section] {
        let lines = MarkdownSourceLine.split(markdown).map(\.content)
        // Headings may be stale relative to `markdown`, so clamp every bound to the current lines.
        func clamp(_ line: Int, atLeast lower: Int = 0) -> Int { max(lower, min(line, lines.count)) }
        let introEnd = clamp(headings.first.map { $0.lineNumber - 1 } ?? lines.count)
        let intro = Section(heading: nil, body: AttributedString(lines[..<introEnd].joined(separator: "\n")))
        return [intro] + headings.enumerated().map { index, heading in
            let start = clamp(heading.lineNumber)
            let end = clamp(index + 1 < headings.count ? headings[index + 1].lineNumber - 1 : lines.count, atLeast: start)
            return Section(
                heading: heading,
                title: AttributedString(heading.title),
                body: AttributedString(lines[start..<end].joined(separator: "\n"))
            )
        }
    }
}
