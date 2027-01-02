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

/// Draws list bullets and checkboxes. The text itself stays Markdown.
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

    /// Hides the symbols, and draws bullets and checkboxes, over the usual styling.
    func style(_ storage: NSTextStorage, source: String, options: InlineEditorOptions, palette: EditorPalette) {
        let document = document(for: source)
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
