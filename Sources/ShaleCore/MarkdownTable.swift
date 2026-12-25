import Foundation

extension MarkdownWritingTools {
    public static func tabInTable(_ source: String, selection: NSRange) -> MarkdownEdit? {
        guard selection.length == 0, source.editorRange(selection) != nil else { return nil }
        let lines = WritingSourceLine.read(source)
        guard let lineIndex = lines.firstIndex(where: { $0.location <= selection.location && selection.location <= $0.end }),
              let caretRow = TableRow(lines[lineIndex]) else { return nil }

        var start = lineIndex
        while start > 0, TableRow(lines[start - 1]) != nil { start -= 1 }
        var end = lineIndex + 1
        while end < lines.count, TableRow(lines[end]) != nil { end += 1 }
        let rows = lines[start..<end].compactMap(TableRow.init)
        let activeRow = lineIndex - start
        let count = caretRow.cells.count
        guard rows.count >= 2, activeRow != 1, rows.allSatisfy({ $0.cells.count == count }),
              rows[0].alignments == nil, let alignments = rows[1].delimiterAlignments,
              rows.dropFirst(2).allSatisfy({ $0.alignments == nil }),
              let activeCell = caretRow.cells.firstIndex(where: {
                  $0.source.contains(selection.location) || $0.source.upperBound == selection.location
              }) else { return nil }

        let widths = alignments.enumerated().map { column, alignment in
            rows.indices.filter { $0 != 1 }.reduce(3 + alignment.count) { width, row in
                max(width, rows[row].cells[column].text.count)
            }
        }
        // Wrapping from a row's final cell skips the delimiter row; with no row to land on
        // (including a body-less table) the caret is already in the last cell.
        let followingRow = activeRow == 0 ? 2 : activeRow + 1
        let last = activeCell == count - 1 && followingRow >= rows.count
        let nextColumn = last ? activeCell : (activeCell + 1) % count
        let nextRow = last || activeCell + 1 < count ? activeRow : followingRow
        var formatted = ""
        var caret = lines[start].location
        for (row, layout) in rows.enumerated() {
            formatted += layout.prefix
            for (column, cell) in layout.cells.enumerated() {
                let leadingSpace = layout.hasLeadingPipe || column > 0
                if leadingSpace { formatted += " " }
                let text = row == 1 ? alignments[column].delimiter(width: widths[column]) : cell.text
                if row == nextRow && column == nextColumn {
                    let offset = last ? min(max(0, selection.location - cell.contentStart), text.utf16.count) : 0
                    caret = lines[start].location + formatted.utf16.count + offset
                }
                formatted += text
                if column < count - 1 || layout.hasTrailingPipe {
                    formatted += String(repeating: " ", count: widths[column] - text.count + 1)
                    formatted += "|"
                }
            }
            formatted += layout.suffix
            if start + row < end - 1 { formatted += lines[start + row].ending }
        }

        let original = NSRange(location: lines[start].location, length: lines[end - 1].end - lines[start].location)
        if (source as NSString).substring(with: original) == formatted {
            return .selectionOnly(from: selection.location, to: last ? selection.location : caret, fallsThrough: last)
        }
        return MarkdownEdit(range: original, replacement: formatted, caret: caret, fallsThrough: last)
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
