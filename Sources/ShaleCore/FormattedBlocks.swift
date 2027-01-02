import CoreGraphics
import Foundation

/// A fenced code block. Its fences are hidden; the language after the opening one is a label.
public struct FormattedCodeBlock: Equatable, Sendable {
    /// From the opening fence to the end of the closing one, or of the text.
    public let range: NSRange
    /// The line with the opening fence, without its line break.
    public let opening: NSRange
    public let closing: NSRange?
    /// What is written after the opening fence, which may be nothing.
    public let language: NSRange
    let marker: Character
    let firstLine: Int
    let lastLine: Int

    /// The lines of code, which may be none.
    var body: Range<Int> { (firstLine + 1)..<(closing == nil ? lastLine + 1 : lastLine) }

    static func find(
        in lines: inout [FormattedDocument.Line], fenced: IndexSet, text: NSString, hidden: inout [NSRange]
    ) -> [Self] {
        var blocks: [Self] = []
        var index = 0
        while let first = fenced.integerGreaterThanOrEqualTo(index) {
            func content(_ line: Int) -> Substring {
                Substring(text.substring(with: NSRange(location: lines[line].location, length: lines[line].end - lines[line].location)))
            }
            let opening = content(first)
            guard let fence = InlineMarkdownStyler.parseFenceOpener(opening) else {
                index = first + 1
                continue
            }
            var last = first + 1
            while last < lines.count,
                  !InlineMarkdownStyler.isFenceCloser(content(last), marker: fence.marker, minCount: fence.count) { last += 1 }
            let isClosed = last < lines.count
            if !isClosed { last = lines.count - 1 }
            for line in first...last { lines[line].isLiteral = true }

            let label = opening.drop(while: { $0 == " " || $0 == "\t" || $0 == fence.marker })
                .drop(while: { $0.isWhitespace })
            lines[first].fence = .opening
            lines[first].contentStart = lines[first].end - label.utf16.count
            hidden.append(NSRange(location: lines[first].location, length: lines[first].contentStart - lines[first].location))
            var closing: NSRange?
            if isClosed {
                lines[last].fence = .closing
                lines[last].contentStart = lines[last].end
                let range = NSRange(location: lines[last].location, length: lines[last].end - lines[last].location)
                closing = range
                hidden.append(range)
            }
            let location = lines[first].location
            blocks.append(Self(
                range: NSRange(location: location, length: lines[last].end - location),
                opening: NSRange(location: location, length: lines[first].end - location),
                closing: closing,
                language: NSRange(location: lines[first].contentStart, length: label.utf16.count),
                marker: fence.marker, firstLine: first, lastLine: last
            ))
            index = last + 1
        }
        return blocks
    }
}

/// Lines in a row that are quoted equally deep.
public struct FormattedQuote: Equatable, Sendable {
    public let range: NSRange
    public let depth: Int

    /// The `>` symbols a line starts with, and the space after each.
    static func prefix(in text: NSString, from start: Int, to end: Int) -> (range: NSRange, depth: Int) {
        var (offset, depth) = (start, 0)
        while offset < end, text.character(at: offset) == 0x3E {
            offset += 1
            depth += 1
            if offset < end, text.character(at: offset) == 0x20 { offset += 1 }
        }
        return (NSRange(location: start, length: offset - start), depth)
    }

    static func find(_ depths: [(line: Int, depth: Int)], in lines: [FormattedDocument.Line]) -> [Self] {
        var quotes: [Self] = []
        var previous = -2
        for (index, depth) in depths {
            let line = lines[index]
            var start = line.location
            if index == previous + 1, let last = quotes.last, last.depth == depth {
                start = last.range.location
                quotes.removeLast()
            }
            quotes.append(Self(range: NSRange(location: start, length: line.end - start), depth: depth))
            previous = index
        }
        return quotes
    }
}

/// A table that can be drawn in place of its pipes and dashes.
public struct FormattedTable: Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        public let text: String
        /// Where the text ends in the source.
        public let end: Int
    }

    public struct Row: Equatable, Sendable {
        /// The line, without its line break.
        public let range: NSRange
        public let cells: [Cell]
    }

    public let range: NSRange
    /// The header first. The line of dashes is not a row.
    public let rows: [Row]
    public let delimiter: NSRange
    public let alignments: [MarkdownTableAlignment]

    public var columnCount: Int { max(alignments.count, rows.map(\.cells.count).max() ?? 0) }

    /// Nil when the lines do not add up to a table, which are then shown as written.
    init?(lines: ArraySlice<FormattedDocument.Line>, text: NSString) {
        guard lines.count >= 2, let first = lines.first, let last = lines.last else { return nil }
        let parsed = lines.map { line -> (range: NSRange, row: TableRow?) in
            let range = NSRange(location: line.location, length: line.end - line.location)
            return (range, TableRow(WritingSourceLine(
                text: text.substring(with: range), location: line.location, ending: line.ending, isFenced: false
            )))
        }
        guard let alignments = parsed[1].row?.delimiterAlignments else { return nil }
        var rows: [Row] = []
        for (index, line) in parsed.enumerated() where index != 1 {
            guard let row = line.row else { return nil }
            rows.append(Row(range: line.range, cells: row.cells.map {
                Cell(text: $0.text, end: $0.contentStart + $0.text.utf16.count)
            }))
        }
        self.rows = rows
        delimiter = parsed[1].range
        self.alignments = alignments.map {
            switch ($0.left, $0.right) {
            case (true, true): .center
            case (true, false): .left
            case (false, true): .right
            case (false, false): .none
            }
        }
        range = NSRange(location: first.location, length: last.end - first.location)
    }

    /// Whether the cursor or the whole selection is in the table, which then shows its plain text.
    public func contains(_ selection: NSRange) -> Bool {
        selection.location >= range.location && NSMaxRange(selection) <= NSMaxRange(range)
    }

    /// Columns take the width they ask for when they fit. When they do not, the narrow ones still
    /// do and the wide ones share what is left, but none gets less than its longest word needs
    /// unless the words alone are too wide.
    public static func columnWidths(natural: [CGFloat], longestWord: [CGFloat], total: CGFloat) -> [CGFloat] {
        guard natural.reduce(0, +) > total else { return natural }
        let words = longestWord.reduce(0, +)
        guard words < total else { return longestWord.map { $0 * total / words } }
        var widths = natural
        var open = Array(natural.indices)
        var space = total
        while !open.isEmpty {
            let share = space / CGFloat(open.count)
            var fixed = open.filter { longestWord[$0] > share }
            for column in fixed { widths[column] = longestWord[column] }
            if fixed.isEmpty { fixed = open.filter { natural[$0] <= share } }
            guard !fixed.isEmpty else {
                for column in open { widths[column] = share }
                break
            }
            for column in fixed { space -= widths[column] }
            open.removeAll(where: fixed.contains)
        }
        return widths
    }
}
