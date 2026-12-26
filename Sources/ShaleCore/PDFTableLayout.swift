import CoreGraphics
import CoreText
import Foundation

/// A table ready to draw: cell text with its fonts and alignment, the header first.
struct PDFTable {
    static let padding: CGFloat = 4
    static let emptyRowHeight: CGFloat = 14

    let rows: [[NSAttributedString]]

    /// Columns take their natural width when the table fits, and share the squeeze when it does not.
    func columnWidths(total: CGFloat) -> [CGFloat] {
        let count = rows.map(\.count).max() ?? 0
        guard count > 0 else { return [] }
        let minimum = min(total / CGFloat(count), 40)
        let natural = (0..<count).map { column in
            rows.reduce(minimum) { widest, row in
                guard column < row.count else { return widest }
                let line = CTLineCreateWithAttributedString(row[column])
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                return max(widest, ceil(width) + 2 * Self.padding + 1)
            }
        }
        let sum = natural.reduce(0, +)
        guard sum > total else { return natural }
        let share = (total - minimum * CGFloat(count)) / (sum - minimum * CGFloat(count))
        return natural.map { minimum + ($0 - minimum) * share }
    }

    func height(of row: [NSAttributedString], widths: [CGFloat]) -> CGFloat {
        let text = zip(row, widths).map { cell, width -> CGFloat in
            let framesetter = CTFramesetterCreateWithAttributedString(cell)
            let limit = CGSize(width: width - 2 * Self.padding, height: .greatestFiniteMagnitude)
            return ceil(CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, CFRange(location: 0, length: 0), nil, limit, nil
            ).height)
        }.max() ?? 0
        return max(Self.emptyRowHeight, text) + 2 * Self.padding
    }
}

extension PDFPageWriter {
    /// Breaks between rows, repeating the header. A row taller than a page continues on the next.
    func write(_ table: PDFTable, indent: CGFloat) throws {
        let widths = table.columnWidths(total: content.width - indent)
        guard let header = table.rows.first, !widths.isEmpty else { return }
        let headerHeight = table.height(of: header, widths: widths)
        let repeatsHeader = headerHeight < content.height / 3

        for (index, row) in table.rows.enumerated() {
            let repeated = index > 0 && repeatsHeader ? header : nil
            var needed = table.height(of: row, widths: widths)
            if index == 0, table.rows.count > 1 {
                // Keep the header with the first row under it.
                needed += min(table.height(of: table.rows[1], widths: widths), content.height / 3)
            }
            if needed > remaining, !isEmpty, needed <= content.height - (repeated == nil ? 0 : headerHeight) {
                newPage()
                if let repeated { try draw(repeated, of: table, widths: widths, indent: indent, repeating: nil) }
            }
            try draw(row, of: table, widths: widths, indent: indent, repeating: repeated)
        }
        y -= Self.blockSpacing
    }

    private func draw(
        _ row: [NSAttributedString],
        of table: PDFTable,
        widths: [CGFloat],
        indent: CGFloat,
        repeating header: [NSAttributedString]?
    ) throws {
        let framesetters = row.map { CTFramesetterCreateWithAttributedString($0) }
        var offsets = [Int](repeating: 0, count: row.count)
        // Where this row started on a page that holds nothing else it could give up.
        var freshTop: CGFloat?
        if isEmpty { freshTop = y }

        while true {
            let space = remaining - 2 * PDFTable.padding
            var x = content.minX + indent
            var used: CGFloat = 0
            var advanced = false
            var finished = true
            for (column, width) in widths.enumerated() {
                defer { x += width }
                guard column < row.count, offsets[column] < row[column].length else { continue }
                if space >= 1 {
                    let rect = CGRect(
                        x: x + PDFTable.padding, y: y - PDFTable.padding - space,
                        width: width - 2 * PDFTable.padding, height: space
                    )
                    let frame = CTFramesetterCreateFrame(
                        framesetters[column], CFRange(location: offsets[column], length: 0),
                        CGPath(rect: rect, transform: nil), nil
                    )
                    let visible = CTFrameGetVisibleStringRange(frame)
                    if visible.length > 0 {
                        used = max(used, draw(frame, in: rect))
                        offsets[column] += visible.length
                        advanced = true
                    }
                }
                if offsets[column] < row[column].length { finished = false }
            }

            let height = max(used, PDFTable.emptyRowHeight) + 2 * PDFTable.padding
            let fits = advanced || (finished && height <= remaining)
            if fits {
                stroke(widths: widths, x: content.minX + indent, height: min(height, remaining))
                y -= min(height, remaining)
                if finished { return }
            } else if let freshTop, y >= freshTop {
                throw MarkdownPDFRenderer.ConversionError.paginationStalled
            }
            newPage()
            if let header { try draw(header, of: table, widths: widths, indent: indent, repeating: nil) }
            freshTop = y
        }
    }

    private func stroke(widths: [CGFloat], x: CGFloat, height: CGFloat) {
        context.saveGState()
        context.setStrokeColor(gray: 0.6, alpha: 1)
        context.setLineWidth(0.5)
        var left = x
        for width in widths {
            context.stroke(CGRect(x: left, y: y - height, width: width, height: height))
            left += width
        }
        context.restoreGState()
    }
}
