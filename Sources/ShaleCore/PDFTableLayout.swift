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
        var count = 0
        for row in rows where row.count > count {
            count = row.count
        }
        guard count > 0 else { return [] }
        let minimum = min(total / CGFloat(count), 40)
        let emptyCellWidth = 2 * Self.padding + 1
        var natural = [CGFloat](repeating: minimum, count: count)
        for row in rows {
            for column in 0..<row.count {
                let cell = row[column]
                let candidate: CGFloat
                if cell.length == 0 {
                    candidate = emptyCellWidth
                } else {
                    let line = CTLineCreateWithAttributedString(cell)
                    let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                    candidate = ceil(width) + emptyCellWidth
                }
                if candidate > natural[column] {
                    natural[column] = candidate
                }
            }
        }
        var sum: CGFloat = 0
        for width in natural {
            sum += width
        }
        guard sum > total else { return natural }
        let share = (total - minimum * CGFloat(count)) / (sum - minimum * CGFloat(count))
        for i in 0..<count {
            natural[i] = minimum + (natural[i] - minimum) * share
        }
        return natural
    }

    func height(of row: [NSAttributedString], widths: [CGFloat]) -> CGFloat {
        height(of: row.map { CTFramesetterCreateWithAttributedString($0) }, widths: widths)
    }

    func height(of framesetters: [CTFramesetter], widths: [CGFloat]) -> CGFloat {
        var maxTextHeight: CGFloat = 0
        for (framesetter, width) in zip(framesetters, widths) {
            let limit = CGSize(width: width - 2 * Self.padding, height: .greatestFiniteMagnitude)
            let measured = ceil(CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, CFRange(location: 0, length: 0), nil, limit, nil
            ).height)
            if measured > maxTextHeight {
                maxTextHeight = measured
            }
        }
        return max(Self.emptyRowHeight, maxTextHeight) + 2 * Self.padding
    }
}

extension PDFPageWriter {
    private struct PreparedRow {
        let cells: [NSAttributedString]
        let framesetters: [CTFramesetter]
        let height: CGFloat
    }

    /// Breaks between rows, repeating the header. A row taller than a page continues on the next.
    func write(_ table: PDFTable, indent: CGFloat) throws {
        let widths = table.columnWidths(total: content.width - indent)
        guard !table.rows.isEmpty, !widths.isEmpty else { return }

        // Build CoreText framesetters and measure row heights once per cell instead of 3-4x per row.
        let preparedRows = table.rows.map { row -> PreparedRow in
            let framesetters = row.map { CTFramesetterCreateWithAttributedString($0) }
            return PreparedRow(
                cells: row,
                framesetters: framesetters,
                height: table.height(of: framesetters, widths: widths)
            )
        }
        let header = preparedRows[0]
        let repeatsHeader = header.height < content.height / 3

        for (index, row) in preparedRows.enumerated() {
            let repeated = index > 0 && repeatsHeader ? header : nil
            var needed = row.height
            if index == 0, preparedRows.count > 1 {
                // Keep the header with the first row under it.
                needed += min(preparedRows[1].height, content.height / 3)
            }
            if needed > remaining, !isEmpty, needed <= content.height - (repeated == nil ? 0 : header.height) {
                newPage()
                if let repeated { try draw(repeated, widths: widths, indent: indent, repeating: nil) }
            }
            try draw(row, widths: widths, indent: indent, repeating: repeated)
        }
        y -= Self.blockSpacing
    }

    private func draw(
        _ row: PreparedRow,
        widths: [CGFloat],
        indent: CGFloat,
        repeating header: PreparedRow?
    ) throws {
        var offsets = [Int](repeating: 0, count: row.cells.count)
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
                guard column < row.cells.count, offsets[column] < row.cells[column].length else { continue }
                if space >= 1 {
                    let rect = CGRect(
                        x: x + PDFTable.padding, y: y - PDFTable.padding - space,
                        width: width - 2 * PDFTable.padding, height: space
                    )
                    let frame = CTFramesetterCreateFrame(
                        row.framesetters[column], CFRange(location: offsets[column], length: 0),
                        CGPath(rect: rect, transform: nil), nil
                    )
                    let visible = CTFrameGetVisibleStringRange(frame)
                    if visible.length > 0 {
                        used = max(used, draw(frame, in: rect))
                        offsets[column] += visible.length
                        advanced = true
                    }
                }
                if offsets[column] < row.cells[column].length { finished = false }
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
            if let header { try draw(header, widths: widths, indent: indent, repeating: nil) }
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
