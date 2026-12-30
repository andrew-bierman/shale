import Foundation

/// Column alignment for GitHub Flavored Markdown tables.
public enum MarkdownTableAlignment: String, CaseIterable, Hashable, Sendable {
    case left
    case center
    case right
    case none
}

extension MarkdownWritingTools {
    public static func tabInTable(_ source: String, selection: NSRange) -> MarkdownEdit? {
        guard selection.length == 0, let block = TableBlock.locate(in: source, selection: selection),
              block.activeRow != 1,
              let activeCell = block.rows[block.activeRow].cells.firstIndex(where: {
                  $0.source.contains(selection.location) || $0.source.upperBound == selection.location
              }) else { return nil }

        // Wrapping from a row's final cell skips the delimiter row; with no row to land on
        // (including a body-less table) the caret is already in the last cell.
        let count = block.columnCount
        let followingRow = block.activeRow == 0 ? 2 : block.activeRow + 1
        let last = activeCell == count - 1 && followingRow >= block.rows.count
        let nextColumn = last ? activeCell : (activeCell + 1) % count
        let nextRow = last || activeCell + 1 < count ? block.activeRow : followingRow

        let (formatted, caret) = block.format(
            targetRow: nextRow,
            targetColumn: nextColumn,
            caretOffsetInCell: last ? max(0, selection.location - block.rows[block.activeRow].cells[activeCell].contentStart) : 0
        )

        if (source as NSString).substring(with: block.range) == formatted {
            return .selectionOnly(from: selection.location, to: last ? selection.location : caret, fallsThrough: last)
        }
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret, fallsThrough: last)
    }

    /// Inserts a blank GFM table with `columns` columns and `rows` body rows at `selection`.
    public static func insertTable(columns: Int = 2, rows: Int = 2, in source: String, selection: NSRange) -> MarkdownEdit? {
        guard columns >= 1, rows >= 1, let range = source.editorRange(selection) else { return nil }
        let nl = source.contains("\r\n") ? "\r\n" : "\n"
        let needsLeadingNewline = selection.location > 0 && {
            let prev = source.index(before: range.lowerBound)
            return !source[prev].isNewline
        }()
        let headers = (1...columns).map { "Header \($0)" }
        let headerLine = "| " + headers.joined(separator: " | ") + " |"
        let delimiterLine = "| " + headers.map { String(repeating: "-", count: $0.count) }.joined(separator: " | ") + " |"
        let emptyCells = headers.map { String(repeating: " ", count: $0.count) }.joined(separator: " | ")
        let bodyLine = "| " + emptyCells + " |"
        let tableLines = [headerLine, delimiterLine] + Array(repeating: bodyLine, count: rows)
        let prefix = needsLeadingNewline ? nl : ""
        let replacement = prefix + tableLines.joined(separator: nl)
        let caret = selection.location + prefix.utf16.count + 2
        return MarkdownEdit(range: selection, replacement: replacement, caret: caret)
    }

    /// Inserts an empty row into the active GFM table (`above: true` inserts above the active body row).
    public static func insertTableRow(in source: String, selection: NSRange, above: Bool = false) -> MarkdownEdit? {
        guard let block = TableBlock.locate(in: source, selection: selection) else { return nil }
        if above && block.activeRow <= 1 { return nil }
        let insertIndex = block.activeRow == 0 ? 2 : (above ? block.activeRow : block.activeRow + 1)
        var grid = block.cellTexts
        let emptyRow = Array(repeating: "", count: block.columnCount)
        grid.insert(emptyRow, at: insertIndex)

        var rowMeta = block.rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        let template = rowMeta[min(block.activeRow, rowMeta.count - 1)]
        rowMeta.insert(template, at: insertIndex)

        let (formatted, caret) = TableBlock.formatGrid(
            grid,
            alignments: block.alignments,
            rowMeta: rowMeta,
            lineEndings: block.lineEndingsWithExtraRow(at: insertIndex),
            startLocation: block.range.location,
            targetRow: insertIndex,
            targetColumn: 0,
            caretOffsetInCell: 0
        )
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }

    /// Inserts a new column into the active GFM table (`after: true` inserts to the right of the active column).
    public static func insertTableColumn(in source: String, selection: NSRange, after: Bool = true) -> MarkdownEdit? {
        guard let block = TableBlock.locate(in: source, selection: selection),
              block.activeRow != 1,
              let activeCell = block.rows[block.activeRow].cells.firstIndex(where: {
                  $0.source.contains(selection.location) || $0.source.upperBound == selection.location
              }) else { return nil }
        let insertCol = after ? activeCell + 1 : activeCell
        var grid = block.cellTexts
        for row in grid.indices {
            let value = row == 0 ? "Header" : ""
            grid[row].insert(value, at: insertCol)
        }
        var alignments = block.alignments
        alignments.insert(TableRow.Alignment("---", minimumDashes: 3)!, at: insertCol)

        let rowMeta = block.rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        let (formatted, caret) = TableBlock.formatGrid(
            grid,
            alignments: alignments,
            rowMeta: rowMeta,
            lineEndings: block.lineEndings,
            startLocation: block.range.location,
            targetRow: block.activeRow,
            targetColumn: insertCol,
            caretOffsetInCell: 0
        )
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }

    /// Deletes the active body row from a GFM table (header and delimiter rows are preserved).
    public static func deleteTableRow(in source: String, selection: NSRange) -> MarkdownEdit? {
        guard let block = TableBlock.locate(in: source, selection: selection),
              block.activeRow >= 2 else { return nil }
        var grid = block.cellTexts
        grid.remove(at: block.activeRow)

        var rowMeta = block.rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        rowMeta.remove(at: block.activeRow)

        var endings = block.lineEndings
        if block.activeRow < endings.count {
            endings.remove(at: block.activeRow)
        } else if !endings.isEmpty {
            endings.removeLast()
        }

        let targetRow = min(block.activeRow, grid.count - 1)
        let (formatted, caret) = TableBlock.formatGrid(
            grid,
            alignments: block.alignments,
            rowMeta: rowMeta,
            lineEndings: endings,
            startLocation: block.range.location,
            targetRow: targetRow == 1 ? 0 : targetRow,
            targetColumn: 0,
            caretOffsetInCell: 0
        )
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }

    /// Deletes the active column from a GFM table (refusing to remove the sole remaining column).
    public static func deleteTableColumn(in source: String, selection: NSRange) -> MarkdownEdit? {
        guard let block = TableBlock.locate(in: source, selection: selection),
              block.columnCount > 1,
              block.activeRow != 1,
              let activeCell = block.rows[block.activeRow].cells.firstIndex(where: {
                  $0.source.contains(selection.location) || $0.source.upperBound == selection.location
              }) else { return nil }
        var grid = block.cellTexts
        for row in grid.indices {
            grid[row].remove(at: activeCell)
        }
        var alignments = block.alignments
        alignments.remove(at: activeCell)

        let rowMeta = block.rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        let targetCol = min(activeCell, alignments.count - 1)
        let (formatted, caret) = TableBlock.formatGrid(
            grid,
            alignments: alignments,
            rowMeta: rowMeta,
            lineEndings: block.lineEndings,
            startLocation: block.range.location,
            targetRow: block.activeRow,
            targetColumn: targetCol,
            caretOffsetInCell: 0
        )
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }

    /// Updates the delimiter alignment (`:---`, `:---:`, `---:`, or `---`) of the active column.
    public static func setTableColumnAlignment(
        _ alignment: MarkdownTableAlignment,
        in source: String,
        selection: NSRange
    ) -> MarkdownEdit? {
        guard let block = TableBlock.locate(in: source, selection: selection),
              let activeCell = block.rows[block.activeRow].cells.firstIndex(where: {
                  $0.source.contains(selection.location) || $0.source.upperBound == selection.location
              }) else { return nil }
        let token: String = switch alignment {
        case .left: ":---"
        case .center: ":---:"
        case .right: "---:"
        case .none: "---"
        }
        guard let parsed = TableRow.Alignment(token, minimumDashes: 3) else { return nil }
        var alignments = block.alignments
        alignments[activeCell] = parsed

        let rowMeta = block.rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        let caretOffset = max(0, selection.location - block.rows[block.activeRow].cells[activeCell].contentStart)
        let (formatted, caret) = TableBlock.formatGrid(
            block.cellTexts,
            alignments: alignments,
            rowMeta: rowMeta,
            lineEndings: block.lineEndings,
            startLocation: block.range.location,
            targetRow: block.activeRow,
            targetColumn: activeCell,
            caretOffsetInCell: caretOffset
        )
        if (source as NSString).substring(with: block.range) == formatted {
            return nil
        }
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }

    /// Normalizes column widths and alignment padding for the active GFM table.
    public static func formatTable(in source: String, selection: NSRange) -> MarkdownEdit? {
        guard let block = TableBlock.locate(in: source, selection: selection) else { return nil }
        let activeCell = block.rows[block.activeRow].cells.firstIndex(where: {
            $0.source.contains(selection.location) || $0.source.upperBound == selection.location
        }) ?? 0
        let caretOffset = max(0, selection.location - block.rows[block.activeRow].cells[activeCell].contentStart)
        let (formatted, caret) = block.format(
            targetRow: block.activeRow,
            targetColumn: activeCell,
            caretOffsetInCell: caretOffset
        )
        if (source as NSString).substring(with: block.range) == formatted {
            return nil
        }
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }

    /// Moves the active GFM table body row up (`direction < 0`) or down (`direction > 0`).
    public static func moveTableRow(in source: String, selection: NSRange, direction: Int) -> MarkdownEdit? {
        guard direction != 0,
              let block = TableBlock.locate(in: source, selection: selection),
              block.activeRow >= 2 else { return nil }
        let targetRow = direction < 0 ? block.activeRow - 1 : block.activeRow + 1
        guard targetRow >= 2, targetRow < block.rows.count else { return nil }

        let activeCell = block.rows[block.activeRow].cells.firstIndex(where: {
            $0.source.contains(selection.location) || $0.source.upperBound == selection.location
        }) ?? 0
        let caretOffset = max(0, selection.location - block.rows[block.activeRow].cells[activeCell].contentStart)

        var grid = block.cellTexts
        grid.swapAt(block.activeRow, targetRow)

        var rowMeta = block.rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        rowMeta.swapAt(block.activeRow, targetRow)

        let (formatted, caret) = TableBlock.formatGrid(
            grid,
            alignments: block.alignments,
            rowMeta: rowMeta,
            lineEndings: block.lineEndings,
            startLocation: block.range.location,
            targetRow: targetRow,
            targetColumn: activeCell,
            caretOffsetInCell: caretOffset
        )
        return MarkdownEdit(range: block.range, replacement: formatted, caret: caret)
    }
}

private struct TableBlock {
    let rows: [TableRow]
    let alignments: [TableRow.Alignment]
    let activeRow: Int
    let range: NSRange
    let lineEndings: [String]

    var columnCount: Int { alignments.count }
    var cellTexts: [[String]] { rows.map { $0.cells.map(\.text) } }

    static func locate(in source: String, selection: NSRange) -> TableBlock? {
        guard source.editorRange(selection) != nil else { return nil }
        let lines = WritingSourceLine.read(source)
        guard let lineIndex = lineIndex(containing: selection.location, in: lines),
              let caretRow = TableRow(lines[lineIndex]) else { return nil }

        var aboveRows: [TableRow] = []
        var start = lineIndex
        while start > 0, let parsed = TableRow(lines[start - 1]) {
            aboveRows.append(parsed)
            start -= 1
        }
        var rows: [TableRow] = []
        rows.reserveCapacity(aboveRows.count + 4)
        rows.append(contentsOf: aboveRows.reversed())
        rows.append(caretRow)
        var end = lineIndex + 1
        while end < lines.count, let parsed = TableRow(lines[end]) {
            rows.append(parsed)
            end += 1
        }

        let count = caretRow.cells.count
        guard rows.count >= 2, rows.allSatisfy({ $0.cells.count == count }),
              rows[0].alignments == nil, let alignments = rows[1].delimiterAlignments,
              rows.dropFirst(2).allSatisfy({ $0.alignments == nil }) else { return nil }

        let range = NSRange(location: lines[start].location, length: lines[end - 1].end - lines[start].location)
        let endings = (start..<(end - 1)).map { lines[$0].ending }
        return TableBlock(rows: rows, alignments: alignments, activeRow: lineIndex - start, range: range, lineEndings: endings)
    }

    private static func lineIndex(containing utf16Location: Int, in lines: [WritingSourceLine]) -> Int? {
        var low = 0
        var high = lines.count
        while low < high {
            let mid = low + (high - low) / 2
            if lines[mid].location <= utf16Location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let candidate = low - 1
        guard candidate >= 0, utf16Location <= lines[candidate].end else { return nil }
        return candidate
    }

    func lineEndingsWithExtraRow(at insertIndex: Int) -> [String] {
        let fallback = lineEndings.first ?? "\n"
        var endings = lineEndings
        let pos = min(insertIndex, endings.count)
        endings.insert(fallback, at: pos)
        return endings
    }

    func format(targetRow: Int, targetColumn: Int, caretOffsetInCell: Int) -> (String, Int) {
        let meta = rows.map { (prefix: $0.prefix, suffix: $0.suffix, leading: $0.hasLeadingPipe, trailing: $0.hasTrailingPipe) }
        return Self.formatGrid(
            cellTexts,
            alignments: alignments,
            rowMeta: meta,
            lineEndings: lineEndings,
            startLocation: range.location,
            targetRow: targetRow,
            targetColumn: targetColumn,
            caretOffsetInCell: caretOffsetInCell
        )
    }

    static func formatGrid(
        _ grid: [[String]],
        alignments: [TableRow.Alignment],
        rowMeta: [(prefix: String, suffix: String, leading: Bool, trailing: Bool)],
        lineEndings: [String],
        startLocation: Int,
        targetRow: Int,
        targetColumn: Int,
        caretOffsetInCell: Int
    ) -> (String, Int) {
        let count = alignments.count
        let widths = alignments.enumerated().map { column, alignment in
            var width = 3 + alignment.count
            for row in grid.indices where row != 1 {
                let cellWidth = grid[row][column].count
                if cellWidth > width { width = cellWidth }
            }
            return width
        }
        var formatted = ""
        formatted.reserveCapacity(grid.count * (count * 8 + 4))
        var formattedUTF16 = 0
        var caret = startLocation
        for (row, cells) in grid.enumerated() {
            let layout = rowMeta[row]
            formatted += layout.prefix
            formattedUTF16 += layout.prefix.utf16.count
            for column in 0..<count {
                let leadingSpace = layout.leading || column > 0
                if leadingSpace {
                    formatted.append(" ")
                    formattedUTF16 += 1
                }
                let text = row == 1 ? alignments[column].delimiter(width: widths[column]) : cells[column]
                let textUTF16 = text.utf16.count
                if row == targetRow && column == targetColumn {
                    let offset = min(caretOffsetInCell, textUTF16)
                    caret = startLocation + formattedUTF16 + offset
                }
                formatted += text
                formattedUTF16 += textUTF16
                if column < count - 1 || layout.trailing {
                    let padCount = widths[column] - text.count + 1
                    if padCount > 0 {
                        formatted += String(repeating: " ", count: padCount)
                        formattedUTF16 += padCount
                    }
                    formatted.append("|")
                    formattedUTF16 += 1
                }
            }
            formatted += layout.suffix
            formattedUTF16 += layout.suffix.utf16.count
            if row < lineEndings.count {
                let ending = lineEndings[row]
                formatted += ending
                formattedUTF16 += ending.utf16.count
            }
        }
        return (formatted, caret)
    }
}

private struct TableRow {
    struct Cell {
        let text: String
        let source: ClosedRange<Int>
        let contentStart: Int
    }

    struct Alignment {
        let left: Bool
        let right: Bool
        var count: Int { (left ? 1 : 0) + (right ? 1 : 0) }

        init?(_ value: String, minimumDashes: Int = 3) {
            left = value.first == ":"
            right = value.last == ":"
            let dashes = value.dropFirst(left ? 1 : 0).dropLast(right ? 1 : 0)
            guard dashes.count >= minimumDashes, dashes.allSatisfy({ $0 == "-" }) else { return nil }
        }

        func delimiter(width: Int) -> String {
            (left ? ":" : "") + String(repeating: "-", count: width - count) + (right ? ":" : "")
        }
    }

    let cells: [Cell]
    let prefix: String
    let suffix: String
    let hasLeadingPipe: Bool
    let hasTrailingPipe: Bool

    var alignments: [Alignment]? {
        let result = cells.compactMap { Alignment($0.text) }
        return result.count == cells.count ? result : nil
    }

    /// GFM accepts a single hyphen in each delimiter cell, as in `|:-:|-|`.
    var delimiterAlignments: [Alignment]? {
        let result = cells.compactMap { Alignment($0.text, minimumDashes: 1) }
        return result.count == cells.count ? result : nil
    }

    init?(_ line: WritingSourceLine) {
        guard !line.isFenced else { return nil }
        let text = line.text
        guard text.utf8.contains(UInt8(ascii: "|")) else { return nil }
        let code = text.utf8.contains(UInt8(ascii: "`")) ? text.markdownCodeSpans() : []
        var nextSpan = 0
        var separators: [String.Index] = []
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "|", !text.isMarkdownEscaped(at: idx) {
                while nextSpan < code.count, code[nextSpan].upperBound <= idx { nextSpan += 1 }
                if nextSpan >= code.count || !code[nextSpan].contains(idx) {
                    separators.append(idx)
                }
            }
            idx = text.index(after: idx)
        }
        guard !separators.isEmpty,
              let firstContent = text.firstIndex(where: { !$0.isWhitespace }),
              let lastContent = text.lastIndex(where: { !$0.isWhitespace }) else { return nil }
        let leading = separators.first == firstContent
        let trailing = separators.last == lastContent
        if leading && trailing && separators.count == 1 { return nil }
        let start = leading ? text.index(after: separators.removeFirst()) : firstContent
        let end = trailing ? separators.removeLast() : text.index(after: lastContent)
        guard start <= end else { return nil }

        var cells: [Cell] = []
        cells.reserveCapacity(separators.count + 1)
        var cursorIndex = text.startIndex
        var cursorUTF16 = 0
        func utf16Offset(of target: String.Index) -> Int {
            cursorUTF16 += text[cursorIndex..<target].utf16.count
            cursorIndex = target
            return cursorUTF16
        }

        var cellStart = start
        for cellIndex in 0...separators.count {
            let cellEnd = cellIndex < separators.count ? separators[cellIndex] : end
            let raw = text[cellStart..<cellEnd]
            let leadingWhitespace = raw.prefix(while: { $0.isWhitespace })
            let payload = raw.dropFirst(leadingWhitespace.count)
            let trimmed = payload.trimmingCharacters(in: .whitespaces)
            let startUTF16 = utf16Offset(of: cellStart)
            let endUTF16 = utf16Offset(of: cellEnd)
            cells.append(Cell(
                text: trimmed,
                source: (line.location + startUTF16)...(line.location + endUTF16),
                contentStart: line.location + startUTF16 + leadingWhitespace.utf16.count
            ))
            if cellEnd < end { cellStart = text.index(after: cellEnd) }
        }
        self.cells = cells
        self.hasLeadingPipe = leading
        self.hasTrailingPipe = trailing
        self.prefix = String(text[..<start])
        self.suffix = trailing ? String(text[text.index(after: end)...]) : String(text[end...])
    }
}
