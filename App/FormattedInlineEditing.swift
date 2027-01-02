import ShaleCore
#if os(macOS)
import AppKit
typealias InlineFont = NSFont
typealias InlineColor = NSColor
#else
import UIKit
typealias InlineFont = UIFont
typealias InlineColor = UIColor
#endif

extension NSAttributedString.Key {
    /// A character to draw in place of the one in the text, such as `•` for a list's `-`.
    static let inlineDisplayGlyph = NSAttributedString.Key("shale.inlineDisplayGlyph")
}

/// Draws list bullets and checkboxes, and makes room for tables. The text itself stays Markdown.
final class InlineGlyphDelegate: NSObject, NSLayoutManagerDelegate {
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: InlineFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = layoutManager.textStorage else { return 0 }
        var replaced: [CGGlyph]?
        for index in 0..<glyphRange.length where characterIndexes[index] < storage.length {
            guard let shown = storage.attribute(.inlineDisplayGlyph, at: characterIndexes[index], effectiveRange: nil) as? String
            else { continue }
            var characters = Array(shown.utf16)
            var found = [CGGlyph](repeating: 0, count: characters.count)
            guard CTFontGetGlyphsForCharacters(font as CTFont, &characters, &found, characters.count) else { continue }
            if replaced == nil { replaced = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length)) }
            replaced?[index] = found[0]
        }
        guard let replaced else { return 0 }
        layoutManager.setGlyphs(
            replaced, properties: properties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange
        )
        return glyphRange.length
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<CGRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        let index = layoutManager.characterIndexForGlyph(at: glyphRange.location)
        guard let storage = layoutManager.textStorage, index < storage.length,
              let row = storage.attribute(.inlineTableRow, at: index, effectiveRange: nil) as? Int,
              let decoration = storage.attribute(.inlineDecoration, at: index, effectiveRange: nil) as? InlineDecoration,
              case .table(let look) = decoration.kind else { return false }
        let height = look.height(of: row, width: textContainer.size.width - 2 * textContainer.lineFragmentPadding)
        lineFragmentRect.pointee.size.height = height
        lineFragmentUsedRect.pointee.size.height = height
        baselineOffset.pointee = height / 2
        return true
    }
}

extension String {
    /// `==` also holds for an é written in two different ways, whose lengths differ.
    func isSameText(as other: String) -> Bool { self == other && utf16.count == other.utf16.count }
}

/// What the inline editor needs to remember to edit text whose Markdown symbols are hidden.
/// Shared by the Mac and iOS text views.
@MainActor
final class FormattedInlineEditing {
    let glyphs = InlineGlyphDelegate()
    /// Styles switched on or off with no text selected, for what is typed next.
    private var typingStyles: (styles: Set<InlineTextStyle>, offset: Int)?
    private var cached: FormattedDocument?
    /// Drawn tables by their text, so that typing elsewhere does not measure them again.
    private var tables: [String: InlineTableLook] = [:]
    private var tableStyle: (options: InlineEditorOptions, palette: EditorPalette)?

    func document(for source: String) -> FormattedDocument {
        if let cached, cached.source.isSameText(as: source) { return cached }
        let document = FormattedDocument(source)
        cached = document
        return document
    }

    func typingStyles(at selection: NSRange) -> Set<InlineTextStyle>? {
        guard let typingStyles, selection == NSRange(location: typingStyles.offset, length: 0) else { return nil }
        return typingStyles.styles
    }

    func setTypingStyles(_ styles: Set<InlineTextStyle>?, at offset: Int) {
        typingStyles = styles.map { ($0, offset) }
    }

    // MARK: Checking edits
    //
    // Edits are checked before they are made. What the text should be is kept here as well, so that
    // a change that got in another way is noticed afterwards and put right.

    private var checked: String?
    /// The styles switched on where an input method started to compose text.
    private var composing: (styles: Set<InlineTextStyle>, offset: Int)?

    func startComposing(at selection: NSRange) {
        composing = typingStyles(at: selection).map { ($0, selection.location) }
    }

    func accept(_ source: String) { checked = source }

    /// An edit the system was told it may make.
    func allow(_ range: NSRange, replacement: String, in source: String) {
        checked = (source as NSString).replacingCharacters(in: range, with: replacement)
        // Kept by offset, which this edit may move.
        typingStyles = nil
    }

    /// The edit that puts right a change nobody asked about.
    func repair(_ source: String) -> FormattedEditing.Result? {
        defer { composing = nil }
        guard let checked, !checked.utf16.elementsEqual(source.utf16) else { return nil }
        return FormattedEditing.repair(from: checked, to: source, typing: composing)
    }

    /// The latest deletions, as they were and as Markdown that stands on its own. AppKit has one
    /// store of deleted text for every window, so this is shared too.
    private static var deletions: [(raw: String, markdown: String)] = []

    func noteDeletion(of range: NSRange, in source: String) {
        guard range.length > 0 else { return }
        Self.deletions.append((
            (source as NSString).substring(with: range), FormattedEditing.markdown(in: range, of: document(for: source))
        ))
        if Self.deletions.count > 50 { Self.deletions.removeFirst() }
    }

    /// Deleted text as Markdown that stands on its own. AppKit joins deletions made in a row.
    func killed(_ raw: String) -> String {
        var rest = raw[...], markdown = ""
        while !rest.isEmpty {
            // The latest of two that read the same.
            guard let next = Self.deletions.reversed().filter({ rest.hasPrefix($0.raw) }).max(by: { $0.raw.count < $1.raw.count })
            else { return raw }
            markdown += next.markdown
            rest = rest.dropFirst(next.raw.count)
        }
        return markdown
    }

    /// Whether the cursor moved without going in or out of a block that shows its plain text.
    func opensSameBlock(_ old: NSRange, _ new: NSRange, in source: String) -> Bool {
        let document = document(for: source)
        return document.openBlock(at: old) == document.openBlock(at: new)
    }

    /// Hides the symbols, and draws bullets, checkboxes and blocks, over the usual styling.
    /// `cursor` is the selection while the editor has the keyboard. A table or rule around it shows
    /// its plain text.
    func style(
        _ storage: NSTextStorage, source: String, cursor: NSRange?, options: InlineEditorOptions, palette: EditorPalette
    ) {
        let document = document(for: source)
        styleCode(document, in: storage, options: options, palette: palette)
        let hidden: [NSAttributedString.Key: Any] = [
            .font: InlineFont.systemFont(ofSize: 0.01), .foregroundColor: InlineColor.clear,
        ]
        for range in document.hiddenRanges where NSMaxRange(range) <= storage.length {
            storage.addAttributes(hidden, range: range)
        }
        for range in document.bulletRanges where NSMaxRange(range) <= storage.length {
            storage.addAttributes([
                .inlineDisplayGlyph: "•",
                .font: InlineFont.systemFont(ofSize: options.fontSize, weight: .black),
                .foregroundColor: palette.text.withAlphaComponent(0.75),
            ], range: range)
        }
        for box in document.checkboxes where NSMaxRange(box.range) <= storage.length {
            storage.addAttributes(hidden, range: box.range)
            storage.addAttributes([
                .font: Self.checkboxFont(size: options.fontSize + 2),
                .foregroundColor: box.isChecked ? palette.accent : palette.text.withAlphaComponent(0.6),
                .inlineDisplayGlyph: box.isChecked ? "\u{2611}" : "\u{2610}",
            ], range: NSRange(location: box.range.location, length: 1))
        }
        styleCodeEdges(document, in: storage, cursor: cursor, options: options, palette: palette)
        for quote in document.quotes where NSMaxRange(quote.range) <= storage.length {
            let indent = CGFloat(quote.depth) * InlineDecoration.quoteIndent
            storage.addAttribute(.inlineDecoration, value: InlineDecoration(.quote(depth: quote.depth), color: palette.text), range: quote.range)
            setParagraph(in: storage, range: quote.range) {
                $0.firstLineHeadIndent = indent
                $0.headIndent = indent
            }
        }
        for rule in document.rules where NSMaxRange(rule) <= storage.length {
            if let cursor, cursor.location >= rule.location, NSMaxRange(cursor) <= NSMaxRange(rule) { continue }
            // Too small to see, as selected text is drawn in a color of its own.
            storage.addAttributes(hidden, range: rule)
            storage.addAttribute(.inlineDecoration, value: InlineDecoration(.rule, color: palette.text), range: rule)
            setParagraph(in: storage, range: rule) {
                $0.minimumLineHeight = Self.lineHeight(.systemFont(ofSize: options.fontSize))
            }
        }
        styleTables(document, in: storage, cursor: cursor, hidden: hidden, options: options, palette: palette)
        // A line with nothing but hidden symbols would be too short to show the cursor.
        for line in document.emptyFormattedLines where NSMaxRange(line.range) <= storage.length {
            let font = InlineFont.systemFont(
                ofSize: Self.headingSize(level: line.headingLevel, base: options.fontSize), weight: .regular
            )
            let current = storage.attribute(.paragraphStyle, at: line.range.location, effectiveRange: nil) as? NSParagraphStyle
            let paragraph = (current?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            paragraph.minimumLineHeight = (font.ascender - font.descender + font.leading).rounded(.up)
            storage.addAttribute(.paragraphStyle, value: paragraph, range: line.range)
        }
    }

    private func setParagraph(in storage: NSTextStorage, range: NSRange, _ change: (NSMutableParagraphStyle) -> Void) {
        guard range.length > 0 else { return }
        let current = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        let paragraph = (current?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        change(paragraph)
        storage.addAttribute(.paragraphStyle, value: paragraph, range: range)
    }

    private static func lineHeight(_ font: InlineFont) -> CGFloat {
        (font.ascender - font.descender + font.leading).rounded(.up)
    }

    /// One background and indent for the whole block, empty lines included.
    private func styleCode(
        _ document: FormattedDocument, in storage: NSTextStorage, options: InlineEditorOptions, palette: EditorPalette
    ) {
        for block in document.codeBlocks where NSMaxRange(block.range) <= storage.length {
            if let font = storage.attribute(.font, at: block.range.location, effectiveRange: nil) {
                storage.addAttribute(.font, value: font, range: block.range)
            }
            storage.removeAttribute(.backgroundColor, range: block.range)
            let endsText = block.closing != nil && NSMaxRange(block.range) == storage.length
            let inset = endsText ? Self.lineHeight(.systemFont(ofSize: options.fontSize)) : 0
            storage.addAttribute(
                .inlineDecoration, value: InlineDecoration(.code(bottomInset: inset), color: palette.text), range: block.range
            )
            setParagraph(in: storage, range: block.range) {
                $0.firstLineHeadIndent = InlineDecoration.codeIndent
                $0.headIndent = InlineDecoration.codeIndent
                $0.tailIndent = -InlineDecoration.codeIndent
            }
        }
    }

    /// The opening fence's line holds the language. The closing one is the space under the code.
    private func styleCodeEdges(
        _ document: FormattedDocument, in storage: NSTextStorage, cursor: NSRange?,
        options: InlineEditorOptions, palette: EditorPalette
    ) {
        let label = InlineFont.systemFont(ofSize: max(10, options.fontSize * 0.75), weight: .medium)
        for block in document.codeBlocks where NSMaxRange(block.range) <= storage.length {
            storage.addAttributes(
                [.font: label, .foregroundColor: palette.text.withAlphaComponent(0.55)], range: block.language
            )
            // With no language to show, the line is only the space over the code, until the cursor
            // is there to type one.
            let hasCursor = cursor.map { $0.location >= block.opening.location && NSMaxRange($0) <= NSMaxRange(block.opening) }
            let isSpace = block.language.length == 0 && hasCursor != true
            setParagraph(in: storage, range: block.opening) {
                $0.minimumLineHeight = isSpace ? 8 : Self.lineHeight(label) + 6
                if isSpace { $0.maximumLineHeight = 8 }
                $0.lineSpacing = isSpace ? 0 : 2
            }
            guard let closing = block.closing else { continue }
            let endsText = NSMaxRange(closing) == storage.length
            setParagraph(in: storage, range: closing) {
                // At the end of the text the cursor can be here, on what looks like the next line.
                $0.minimumLineHeight = 8 + (endsText ? Self.lineHeight(.systemFont(ofSize: options.fontSize)) : 0)
                $0.maximumLineHeight = $0.minimumLineHeight
                $0.lineSpacing = 0
            }
        }
    }

    private func styleTables(
        _ document: FormattedDocument, in storage: NSTextStorage, cursor: NSRange?,
        hidden: [NSAttributedString.Key: Any], options: InlineEditorOptions, palette: EditorPalette
    ) {
        if tableStyle?.options != options || tableStyle?.palette != palette { tables = [:] }
        tableStyle = (options, palette)
        var used: [String: InlineTableLook] = [:]
        for table in document.tables where NSMaxRange(table.range) <= storage.length {
            let source = (document.source as NSString).substring(with: table.range)
            let look = tables[source] ?? InlineTableLook(table, fontSize: options.fontSize, palette: palette)
            used[source] = look
            if let cursor, table.contains(cursor) { continue }
            storage.addAttributes(hidden, range: table.range)
            storage.removeAttribute(.backgroundColor, range: table.range)
            storage.addAttribute(
                .inlineDecoration, value: InlineDecoration(.table(look), color: palette.text), range: table.range
            )
            setParagraph(in: storage, range: table.range) {
                $0.lineSpacing = 0
                $0.lineBreakMode = .byClipping
            }
            storage.addAttribute(.inlineTableRow, value: InlineTableLook.delimiterRow, range: table.delimiter)
            for (index, row) in table.rows.enumerated() {
                storage.addAttribute(.inlineTableRow, value: index, range: row.range)
            }
        }
        tables = used
    }

    static func headingSize(level: Int, base: CGFloat) -> CGFloat {
        switch level {
        case 1: base + 9
        case 2: base + 5
        case 3: base + 2
        default: base
        }
    }

    private static func checkboxFont(size: CGFloat) -> InlineFont {
        InlineFont(name: "AppleSymbols", size: size + 3) ?? InlineFont.systemFont(ofSize: size)
    }

    /// The font and color for text being composed beside a hidden symbol, which would hide it too.
    func typingAttributes(in storage: NSTextStorage, at offset: Int, base: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        func isVisible(_ index: Int) -> Bool {
            guard index >= 0, index < storage.length,
                  let font = storage.attribute(.font, at: index, effectiveRange: nil) as? InlineFont else { return false }
            return font.pointSize > 1 && storage.attribute(.inlineDisplayGlyph, at: index, effectiveRange: nil) == nil
        }
        let text = storage.string as NSString
        let line = text.lineRange(for: NSRange(location: min(offset, text.length), length: 0))
        var index = offset - 1
        while index >= line.location, !isVisible(index) { index -= 1 }
        if index < line.location {
            index = offset
            while index < NSMaxRange(line), !isVisible(index) { index += 1 }
            guard index < NSMaxRange(line) else { return base }
        }
        return storage.attributes(at: index, effectiveRange: nil)
    }
}

extension InlineTextStyle {
    /// The style a format command switches, or nil for commands that do something else.
    init?(_ action: MarkdownFormatAction) {
        switch action {
        case .bold: self = .bold
        case .italic: self = .italic
        case .strikethrough: self = .strikethrough
        case .inlineCode: self = .code
        default: return nil
        }
    }
}
