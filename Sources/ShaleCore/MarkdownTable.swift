import Foundation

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
        guard let lineIndex = lines.firstIndex(where: { $0.location <= selection.location && selection.location <= $0.end }),
              let caretRow = TableRow(lines[lineIndex]) else { return nil }

        var start = lineIndex
        while start > 0, TableRow(lines[start - 1]) != nil { start -= 1 }
        var end = lineIndex + 1
        while end < lines.count, TableRow(lines[end]) != nil { end += 1 }
        let rows = lines[start..<end].compactMap(TableRow.init)
        let count = caretRow.cells.count
        guard rows.count >= 2, rows.allSatisfy({ $0.cells.count == count }),
              rows[0].alignments == nil, let alignments = rows[1].delimiterAlignments,
              rows.dropFirst(2).allSatisfy({ $0.alignments == nil }) else { return nil }

        let range = NSRange(location: lines[start].location, length: lines[end - 1].end - lines[start].location)
        let endings = (start..<(end - 1)).map { lines[$0].ending }
        return TableBlock(rows: rows, alignments: alignments, activeRow: lineIndex - start, range: range, lineEndings: endings)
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
            grid.indices.filter { $0 != 1 }.reduce(3 + alignment.count) { width, row in
                max(width, grid[row][column].count)
            }
        }
        var formatted = ""
        var caret = startLocation
        for (row, cells) in grid.enumerated() {
            let layout = rowMeta[row]
            formatted += layout.prefix
            for column in 0..<count {
                let leadingSpace = layout.leading || column > 0
                if leadingSpace { formatted += " " }
                let text = row == 1 ? alignments[column].delimiter(width: widths[column]) : cells[column]
                if row == targetRow && column == targetColumn {
                    let offset = min(caretOffsetInCell, text.utf16.count)
                    caret = startLocation + formatted.utf16.count + offset
                }
                formatted += text
                if column < count - 1 || layout.trailing {
                    formatted += String(repeating: " ", count: widths[column] - text.count + 1)
                    formatted += "|"
                }
            }
            formatted += layout.suffix
            if row < lineEndings.count { formatted += lineEndings[row] }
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
        let code = text.markdownCodeSpans()
        var separators = text.indices.filter { index in
            text[index] == "|" && !text.isMarkdownEscaped(at: index) && !code.contains(where: { $0.contains(index) })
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
        var cellStart = start
        for cellEnd in separators + [end] {
            let raw = text[cellStart..<cellEnd]
            let leadingWhitespace = raw.prefix(while: { $0.isWhitespace })
            let payload = raw.dropFirst(leadingWhitespace.count)
            let trimmed = payload.trimmingCharacters(in: .whitespaces)
            cells.append(Cell(text: trimmed,
                              source: (line.location + text[..<cellStart].utf16.count)...(line.location + text[..<cellEnd].utf16.count),
                              contentStart: line.location + text[..<cellStart].utf16.count + leadingWhitespace.utf16.count))
            if cellEnd < end { cellStart = text.index(after: cellEnd) }
        }
        self.cells = cells
        self.hasLeadingPipe = leading
        self.hasTrailingPipe = trailing
        self.prefix = String(text[..<start])
        self.suffix = trailing ? String(text[text.index(after: end)...]) : String(text[end...])
    }
}
