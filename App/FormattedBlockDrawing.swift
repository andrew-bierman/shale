import ShaleCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension NSAttributedString.Key {
    /// What to draw behind, or in place of, the lines of a block.
    static let inlineDecoration = NSAttributedString.Key("shale.inlineDecoration")
    /// The row of a drawn table that a line stands for, or `InlineTableLook.delimiterRow`.
    static let inlineTableRow = NSAttributedString.Key("shale.inlineTableRow")
}

/// One block's decoration. Two blocks side by side stay apart because each has its own.
final class InlineDecoration: NSObject {
    enum Kind {
        case quote(depth: Int)
        /// `bottomInset` is the room left under the block for the cursor at the end of the text.
        case code(bottomInset: CGFloat)
        case rule
        case table(InlineTableLook)
    }

    static let quoteIndent: CGFloat = 14
    static let codeIndent: CGFloat = 12

    let kind: Kind
    let color: InlineColor

    init(_ kind: Kind, color: InlineColor) {
        self.kind = kind
        self.color = color
    }
}

/// A table's cells with their styles, measured for the width of the page.
final class InlineTableLook {
    static let delimiterRow = -1
    private static let padding = CGSize(width: 10, height: 6)

    let table: FormattedTable
    private let rows: [[NSAttributedString]]
    private var measured: (width: CGFloat, columns: [CGFloat], heights: [CGFloat])?

    init(_ table: FormattedTable, fontSize: CGFloat, palette: EditorPalette) {
        self.table = table
        rows = table.rows.enumerated().map { index, row in
            (0..<table.columnCount).map { column in
                Self.cell(
                    column < row.cells.count ? row.cells[column].text : "",
                    alignment: column < table.alignments.count ? table.alignments[column] : .none,
                    isHeader: index == 0, fontSize: fontSize, palette: palette
                )
            }
        }
    }

    private static func cell(
        _ source: String, alignment: MarkdownTableAlignment, isHeader: Bool, fontSize: CGFloat, palette: EditorPalette
    ) -> NSAttributedString {
        var source = source.replacingOccurrences(of: "\\|", with: "|")
        for tag in ["<br>", "<br/>", "<br />"] { source = source.replacingOccurrences(of: tag, with: "\n") }
        let paragraph = NSMutableParagraphStyle()
        switch alignment {
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        case .left, .none: paragraph.alignment = .natural
        }
        let weight: InlineFont.Weight = isHeader ? .semibold : .regular
        let text = NSMutableAttributedString(string: source, attributes: [
            .font: InlineFont.systemFont(ofSize: fontSize, weight: weight),
            .foregroundColor: palette.text,
            .paragraphStyle: paragraph,
        ])
        var hidden: [NSRange] = []
        let runs = InlineMarkdownStyler.inlineRuns(in: source)
        for (index, run) in runs.enumerated() {
            switch run.kind {
            case .bold: addTrait(bold: true, to: text, range: run.range)
            case .italic: addTrait(bold: false, to: text, range: run.range)
            case .strikethrough:
                text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run.range)
            case .inlineCode:
                text.addAttributes([
                    .font: InlineFont.monospacedSystemFont(ofSize: max(11, fontSize - 1.5), weight: weight),
                    .backgroundColor: palette.accent.withAlphaComponent(0.10),
                ], range: run.range)
            case .link:
                text.addAttributes([
                    .foregroundColor: palette.accent, .underlineStyle: NSUnderlineStyle.single.rawValue,
                ], range: run.range)
            case .syntaxMarker:
                // A link with no label would vanish.
                let isEmpty = index + 1 < runs.count && runs[index + 1].range.location == NSMaxRange(run.range)
                    && runs[index + 1].kind == run.kind
                let closesEmpty = index > 0 && NSMaxRange(runs[index - 1].range) == run.range.location
                    && runs[index - 1].kind == run.kind
                if !isEmpty, !closesEmpty { hidden.append(run.range) }
            default: break
            }
        }
        for range in hidden.sorted(by: { $0.location > $1.location }) { text.deleteCharacters(in: range) }
        return text
    }

    private static func addTrait(bold: Bool, to text: NSMutableAttributedString, range: NSRange) {
        text.enumerateAttribute(.font, in: range) { value, range, _ in
            guard let font = value as? InlineFont else { return }
            var traits = font.fontDescriptor.symbolicTraits
            #if os(macOS)
            traits.insert(bold ? .bold : .italic)
            let styled = InlineFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize)
            #else
            traits.insert(bold ? .traitBold : .traitItalic)
            let styled = font.fontDescriptor.withSymbolicTraits(traits).map { InlineFont(descriptor: $0, size: font.pointSize) }
            #endif
            if let styled { text.addAttribute(.font, value: styled, range: range) }
        }
    }

    private static func longestWord(in cell: NSAttributedString) -> CGFloat {
        var widest: CGFloat = 0
        (cell.string as NSString).enumerateSubstrings(
            in: NSRange(location: 0, length: cell.length), options: [.byWords, .substringNotRequired]
        ) { _, range, _, _ in
            widest = max(widest, cell.attributedSubstring(from: range).size().width)
        }
        return widest
    }

    private func layout(width: CGFloat) -> (columns: [CGFloat], heights: [CGFloat]) {
        if let measured, measured.width == width { return (measured.columns, measured.heights) }
        let inset = Self.padding.width * 2
        let natural = (0..<table.columnCount).map { column in
            rows.map { ceil($0[column].size().width) + inset + 1 }.max() ?? inset
        }
        let words = (0..<table.columnCount).map { column in
            rows.map { ceil(Self.longestWord(in: $0[column])) + inset + 1 }.max() ?? inset
        }
        let columns = FormattedTable.columnWidths(natural: natural, longestWord: words, total: width)
        let heights = rows.map { row in
            let tallest = zip(row, columns).map { cell, column in
                ceil(cell.boundingRect(
                    with: CGSize(width: max(1, column - inset), height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
                ).height)
            }.max() ?? 0
            return tallest + Self.padding.height * 2
        }
        measured = (width, columns, heights)
        return (columns, heights)
    }

    func height(of row: Int, width: CGFloat) -> CGFloat {
        row == Self.delimiterRow ? 1 : layout(width: width).heights[row]
    }

    func column(at x: CGFloat, width: CGFloat) -> Int {
        var edge: CGFloat = 0
        let columns = layout(width: width).columns
        for (index, column) in columns.enumerated() {
            edge += column
            if x < edge { return index }
        }
        return columns.count - 1
    }

    /// Draws one row, and the grid lines under it and beside its cells.
    func draw(row: Int, in rect: CGRect, color: InlineColor, context: CGContext) {
        let columns = layout(width: rect.width).columns
        let line = color.withAlphaComponent(0.2).cgColor
        let frame = CGRect(x: rect.minX, y: rect.minY, width: columns.reduce(0, +), height: rect.height)
        context.setFillColor(line)
        guard row != Self.delimiterRow else { return context.fill(frame) }
        if row == 0 {
            context.setFillColor(color.withAlphaComponent(0.06).cgColor)
            context.fill(frame)
            context.setFillColor(line)
            context.fill(CGRect(x: frame.minX, y: frame.minY, width: frame.width + 1, height: 1))
        }
        if row > 0 || rows.count == 1 {
            context.fill(CGRect(x: frame.minX, y: frame.maxY - 1, width: frame.width + 1, height: 1))
        }
        var x = frame.minX
        for (index, column) in columns.enumerated() {
            context.setFillColor(line)
            context.fill(CGRect(x: x, y: frame.minY, width: 1, height: frame.height))
            rows[row][index].draw(
                with: CGRect(
                    x: x + Self.padding.width, y: frame.minY + Self.padding.height,
                    width: max(1, column - Self.padding.width * 2), height: frame.height - Self.padding.height * 2
                ),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
            )
            x += column
        }
        context.setFillColor(line)
        context.fill(CGRect(x: x, y: frame.minY, width: 1, height: frame.height))
    }
}

/// Draws quote bars, code backgrounds, rules and tables. The text behind them stays Markdown.
final class InlineLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        #if os(macOS)
        let current = NSGraphicsContext.current?.cgContext
        #else
        let current = UIGraphicsGetCurrentContext()
        #endif
        guard let context = current else { return super.drawBackground(forGlyphRange: glyphsToShow, at: origin) }
        context.saveGState()
        draw(glyphsToShow, at: origin, tables: false, in: context)
        context.restoreGState()
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        // Over the selection, which would hide the cells' text.
        context.saveGState()
        draw(glyphsToShow, at: origin, tables: true, in: context)
        context.restoreGState()
    }

    private func draw(_ glyphs: NSRange, at origin: CGPoint, tables: Bool, in context: CGContext) {
        guard let storage = textStorage, glyphs.length > 0 else { return }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.inlineDecoration, in: characters) { value, visible, _ in
            guard let decoration = value as? InlineDecoration else { return }
            if case .table(let look) = decoration.kind {
                if tables { draw(look, rows: visible, color: decoration.color, at: origin, in: context) }
                return
            }
            guard !tables else { return }
            var whole = visible
            _ = storage.attribute(
                .inlineDecoration, at: visible.location, longestEffectiveRange: &whole,
                in: NSRange(location: 0, length: storage.length)
            )
            guard var rect = frame(of: whole)?.offsetBy(dx: origin.x, dy: origin.y) else { return }
            switch decoration.kind {
            case .quote(let depth):
                context.setFillColor(decoration.color.withAlphaComponent(0.3).cgColor)
                for level in 0..<depth {
                    let x = rect.minX + CGFloat(level) * InlineDecoration.quoteIndent
                    context.fill(CGRect(x: x, y: rect.minY, width: 3, height: rect.height))
                }
            case .code(let bottomInset):
                rect.size.height -= bottomInset
                let box = CGRect(
                    x: rect.minX, y: rect.minY.rounded(), width: rect.width, height: max(12, rect.height.rounded())
                )
                context.addPath(CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil))
                context.setFillColor(decoration.color.withAlphaComponent(0.06).cgColor)
                context.fillPath()
            case .rule:
                context.setFillColor(decoration.color.withAlphaComponent(0.25).cgColor)
                context.fill(CGRect(x: rect.minX, y: rect.midY.rounded(), width: rect.width, height: 1))
            case .table:
                break
            }
        }
    }

    private func draw(
        _ look: InlineTableLook, rows: NSRange, color: InlineColor, at origin: CGPoint, in context: CGContext
    ) {
        textStorage?.enumerateAttribute(.inlineTableRow, in: rows) { value, range, _ in
            guard let row = value as? Int, let rect = frame(of: range) else { return }
            look.draw(row: row, in: rect.offsetBy(dx: origin.x, dy: origin.y), color: color, context: context)
        }
    }

    /// The lines of some text, as wide as the page.
    private func frame(of characters: NSRange) -> CGRect? {
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        guard glyphs.length > 0, let container = textContainers.first else { return nil }
        let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let last = lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
        return CGRect(
            x: container.lineFragmentPadding, y: first.minY,
            width: container.size.width - 2 * container.lineFragmentPadding, height: last.maxY - first.minY
        )
    }

    /// Where the cursor goes for a click on a drawn table: the end of the cell's text.
    func tableOffset(at point: CGPoint) -> Int? {
        guard let storage = textStorage, let container = textContainers.first, numberOfGlyphs > 0 else { return nil }
        // The hidden text has next to no width, so the nearest character is often the line break.
        var lineGlyphs = NSRange()
        _ = lineFragmentRect(forGlyphAt: glyphIndex(for: point, in: container), effectiveRange: &lineGlyphs)
        let index = characterIndexForGlyph(at: lineGlyphs.location)
        guard index < storage.length,
              let decoration = storage.attribute(.inlineDecoration, at: index, effectiveRange: nil) as? InlineDecoration,
              case .table(let look) = decoration.kind,
              let row = storage.attribute(.inlineTableRow, at: index, effectiveRange: nil) as? Int,
              let line = frame(of: NSRange(location: index, length: 1)),
              point.y >= line.minY, point.y <= line.maxY else { return nil }
        let cells = look.table.rows[max(0, row)].cells
        let column = look.column(at: point.x - line.minX, width: line.width)
        var whole = NSRange()
        _ = storage.attribute(
            .inlineDecoration, at: index, longestEffectiveRange: &whole, in: NSRange(location: 0, length: storage.length)
        )
        return cells[min(column, cells.count - 1)].end - look.table.range.location + whole.location
    }
}
