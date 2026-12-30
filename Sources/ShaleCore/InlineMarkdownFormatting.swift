import Foundation

/// Formatting actions supported by the inline Markdown editor and Format menu.
public enum MarkdownFormatAction: Hashable, CaseIterable, Sendable {
    case bold
    case italic
    case strikethrough
    case inlineCode
    case codeBlock
    case blockquote
    case link
    case heading(Int)
    case bulletList
    case numberedList
    case taskList

    public static let allCases: [MarkdownFormatAction] = [
        .bold, .italic, .strikethrough, .inlineCode, .codeBlock,
        .blockquote, .link, .heading(0), .heading(1), .heading(2), .heading(3),
        .bulletList, .numberedList, .taskList,
    ]
}

/// Computes non-destructive `MarkdownEdit` transformations for inline formatting and URL pastes.
public enum MarkdownFormatter {
    public static func apply(_ action: MarkdownFormatAction, to source: String, selection: NSRange) -> MarkdownEdit {
        let clamped = clamp(selection, in: source)
        switch action {
        case .bold:
            return toggleInlineDelimiter("**", in: source, selection: clamped)
        case .italic:
            return toggleInlineDelimiter("*", in: source, selection: clamped)
        case .strikethrough:
            return toggleInlineDelimiter("~~", in: source, selection: clamped)
        case .inlineCode:
            return toggleInlineDelimiter("`", in: source, selection: clamped)
        case .link:
            return insertLink(in: source, selection: clamped)
        case .codeBlock:
            return wrapCodeBlock(in: source, selection: clamped)
        case .heading(let level):
            return toggleHeading(level: level, in: source, selection: clamped)
        case .blockquote:
            return toggleLinePrefix("> ", in: source, selection: clamped)
        case .bulletList:
            return toggleLinePrefix("- ", in: source, selection: clamped, replacesListMarker: true)
        case .numberedList:
            return toggleNumberedList(in: source, selection: clamped)
        case .taskList:
            return toggleTaskList(in: source, selection: clamped)
        }
    }

    /// If `selection` is non-empty and `pastedText` is an `http`/`https` URL, wraps the selection as `[text](url)`.
    public static func pasteURL(_ pastedText: String, into source: String, selection: NSRange) -> MarkdownEdit? {
        let clamped = clamp(selection, in: source)
        guard clamped.length > 0 else { return nil }
        let trimmed = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Newer Foundation percent-encodes instead of rejecting, so multi-word or multi-line pastes must be refused here.
        guard !trimmed.isEmpty,
              !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        let selected = (source as NSString).substring(with: clamped)
        let replacement = "[\(selected)](\(trimmed))"
        return MarkdownEdit(
            range: clamped,
            replacement: replacement,
            caret: clamped.location + replacement.utf16.count
        )
    }

    private static func clamp(_ range: NSRange, in source: String) -> NSRange {
        let total = source.utf16.count
        let loc = max(0, min(range.location, total))
        let len = max(0, min(range.length, total - loc))
        return NSRange(location: loc, length: len)
    }

    private static func toggleInlineDelimiter(_ delimiter: String, in source: String, selection rawSelection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let dLen = delimiter.utf16.count
        // Surrounding whitespace and line breaks stay outside the delimiters.
        let selection = trimmingWhitespace(rawSelection, in: ns)
        let selectedText = ns.substring(with: selection)
        // A lone `*` is italic only when its whole delimiter run is odd (`**bold**` is not italic).
        let emphasisUnit: unichar? = delimiter == "*" ? 42 : nil

        // Case 1: Selection itself starts and ends with the delimiter.
        if selection.length >= dLen * 2,
           selectedText.hasPrefix(delimiter),
           selectedText.hasSuffix(delimiter),
           isToggleableRun(in: ns, opening: selection.location, closing: NSMaxRange(selection) - 1, unit: emphasisUnit, isCaret: false) {
            let innerStart = selectedText.index(selectedText.startIndex, offsetBy: delimiter.count)
            let innerEnd = selectedText.index(selectedText.endIndex, offsetBy: -delimiter.count)
            let inner = String(selectedText[innerStart..<innerEnd])
            return MarkdownEdit(range: selection, replacement: inner, caret: selection.location + inner.utf16.count)
        }

        // Case 2: Delimiters sit immediately outside the selection.
        if selection.location >= dLen && NSMaxRange(selection) + dLen <= ns.length {
            let beforeRange = NSRange(location: selection.location - dLen, length: dLen)
            let afterRange = NSRange(location: NSMaxRange(selection), length: dLen)
            if ns.substring(with: beforeRange) == delimiter && ns.substring(with: afterRange) == delimiter,
               isToggleableRun(
                   in: ns,
                   opening: beforeRange.location,
                   closing: afterRange.location,
                   unit: emphasisUnit,
                   isCaret: selection.length == 0
               ) {
                let outerRange = NSRange(location: beforeRange.location, length: selection.length + dLen * 2)
                return MarkdownEdit(range: outerRange, replacement: selectedText, caret: beforeRange.location + selectedText.utf16.count)
            }
        }

        // Case 3: Wrap selection (or empty caret).
        let replacement = delimiter + selectedText + delimiter
        return MarkdownEdit(
            range: selection,
            replacement: replacement,
            caret: selection.location + dLen + selectedText.utf16.count
        )
    }

    /// Shrinks a non-empty selection past its leading and trailing whitespace or line breaks.
    /// Empty and whitespace-only selections are returned unchanged.
    private static func trimmingWhitespace(_ selection: NSRange, in ns: NSString) -> NSRange {
        guard selection.length > 0 else { return selection }
        let text = ns.substring(with: selection)
        let body = text.drop(while: { $0.isWhitespace })
        guard !body.isEmpty else { return selection }
        let leadingLength = text.utf16.count - body.utf16.count
        let trailingCount = body.reversed().prefix(while: { $0.isWhitespace }).count
        let core = body.dropLast(trailingCount)
        return NSRange(location: selection.location + leadingLength, length: core.utf16.count)
    }

    /// For single-character emphasis, the delimiters at UTF-16 offsets `opening` and `closing`
    /// only toggle off when each sits in an odd-length run (`*a*`, `***a***`), so the `**`
    /// of bold text is never mistaken for italic. Other delimiters always toggle.
    private static func isToggleableRun(
        in ns: NSString,
        opening: Int,
        closing: Int,
        unit: unichar?,
        isCaret: Bool
    ) -> Bool {
        guard let unit else { return true }
        // A collapsed caret between delimiters (`*|*`) splits one run; count each side on its own.
        if isCaret {
            var before = 0
            while opening - before >= 0, ns.character(at: opening - before) == unit { before += 1 }
            var after = 0
            while closing + after < ns.length, ns.character(at: closing + after) == unit { after += 1 }
            return before % 2 == 1 && after % 2 == 1
        }
        return runLength(in: ns, containing: opening, unit: unit) % 2 == 1
            && runLength(in: ns, containing: closing, unit: unit) % 2 == 1
    }

    private static func runLength(in ns: NSString, containing index: Int, unit: unichar) -> Int {
        guard index >= 0, index < ns.length, ns.character(at: index) == unit else { return 0 }
        var lower = index
        while lower > 0, ns.character(at: lower - 1) == unit { lower -= 1 }
        var upper = index + 1
        while upper < ns.length, ns.character(at: upper) == unit { upper += 1 }
        return upper - lower
    }

    private static func insertLink(in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let selected = ns.substring(with: selection)
        let replacement = "[\(selected)](url)"
        // Place caret at the end of the `url` placeholder (or select it via location).
        let urlEnd = selection.location + 1 + selected.utf16.count + 2 + 3
        return MarkdownEdit(range: selection, replacement: replacement, caret: urlEnd)
    }

    private static func wrapCodeBlock(in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        var block = ns.substring(with: lineRange)
        // `\r\n` is a single Character, so the terminator is matched as a Character rather than with `hasSuffix("\n")`.
        var terminator = ""
        if let last = block.last, isLineTerminator(last) {
            terminator = String(last)
            block.removeLast()
        }
        let newline: String
        if terminator.isEmpty {
            newline = containsCRLF(source) ? "\r\n" : "\n"
        } else {
            newline = terminator
        }
        let replacement = "```\(newline)\(block)\(newline)```\(terminator)"
        return MarkdownEdit(
            range: lineRange,
            replacement: replacement,
            caret: lineRange.location + 3 + newline.utf16.count + block.utf16.count
        )
    }

    private static func containsCRLF(_ source: String) -> Bool {
        var sawCR = false
        for byte in source.utf8 {
            if byte == 0x0A && sawCR { return true }
            sawCR = byte == 0x0D
        }
        return false
    }

    private static func toggleHeading(level: Int, in source: String, selection: NSRange) -> MarkdownEdit {
        let clampedLevel = max(0, min(6, level))
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)

        let targetPrefix = clampedLevel > 0 ? String(repeating: "#", count: clampedLevel) + " " : ""
        let skipsBlankLines = lines.contains { !isBlank($0.content) }
        var updated = ""
        updated.reserveCapacity(raw.utf8.count + lines.count * (clampedLevel + 2))
        for item in lines {
            if skipsBlankLines && isBlank(item.content) {
                updated.append(contentsOf: item.content)
                updated.append(contentsOf: item.newline)
                continue
            }
            let body = stripHeadingPrefix(item.content)
            if clampedLevel != 0 && !item.content.hasPrefix(targetPrefix) {
                updated.append(targetPrefix)
            }
            updated.append(contentsOf: body)
            updated.append(contentsOf: item.newline)
        }

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    private static func toggleLinePrefix(
        _ prefix: String,
        in source: String,
        selection: NSRange,
        replacesListMarker: Bool = false
    ) -> MarkdownEdit {
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)
        // Blank lines inside a multi-line list selection are left alone; a lone blank line still gets
        // the marker, and blockquotes keep prefixing blank lines so the quote stays one block.
        let skipsBlankLines = replacesListMarker && lines.contains { !isBlank($0.content) }
        let allPrefixed = lines.allSatisfy {
            (skipsBlankLines && isBlank($0.content))
                || hasMarker(prefix, on: $0.content, asListMarker: replacesListMarker)
        }

        var updated = ""
        updated.reserveCapacity(raw.utf8.count + lines.count * prefix.utf8.count)
        for item in lines {
            if skipsBlankLines && isBlank(item.content) {
                updated.append(contentsOf: item.content)
                updated.append(contentsOf: item.newline)
                continue
            }
            if allPrefixed {
                updated.append(contentsOf: item.content.dropFirst(prefix.count))
                updated.append(contentsOf: item.newline)
                continue
            }
            if hasMarker(prefix, on: item.content, asListMarker: replacesListMarker) {
                updated.append(contentsOf: item.content)
                updated.append(contentsOf: item.newline)
                continue
            }
            // Swap an existing list marker instead of stacking a second one (`- Item` -> `- [ ] Item`).
            let existing = replacesListMarker ? listMarkerLength(item.content) : 0
            updated.append(prefix)
            updated.append(contentsOf: item.content.dropFirst(existing))
            updated.append(contentsOf: item.newline)
        }

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    private static func toggleTaskList(in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)
        // As with the other lists, blank lines inside a multi-line selection are left alone.
        let skipsBlankLines = lines.contains { !isBlank($0.content) }
        let allTasks = lines.allSatisfy {
            (skipsBlankLines && isBlank($0.content)) || taskPrefixLength($0.content) > 0
        }

        var updated = ""
        updated.reserveCapacity(raw.utf8.count + lines.count * 6)
        for item in lines {
            if skipsBlankLines && isBlank(item.content) {
                updated.append(contentsOf: item.content)
                updated.append(contentsOf: item.newline)
                continue
            }
            let existing = taskPrefixLength(item.content)
            if allTasks {
                updated.append(contentsOf: item.content.dropFirst(existing))
                updated.append(contentsOf: item.newline)
                continue
            }
            if existing > 0 {
                updated.append(contentsOf: item.content)
                updated.append(contentsOf: item.newline)
                continue
            }
            // A bullet or number becomes a task instead of gaining a second marker (`- [ ] - Item`).
            updated.append("- [ ] ")
            updated.append(contentsOf: item.content.dropFirst(listMarkerLength(item.content)))
            updated.append(contentsOf: item.newline)
        }

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    /// Length in Characters of an unchecked or checked task marker at the start of `line`, or 0.
    private static func taskPrefixLength(_ line: Substring) -> Int {
        let utf8 = line.utf8
        guard utf8.count >= 6 else { return 0 }
        var i = utf8.startIndex
        let b0 = utf8[i]
        guard b0 == 0x2D || b0 == 0x2A || b0 == 0x2B else { return 0 } // '-', '*', '+'
        utf8.formIndex(after: &i)
        guard utf8[i] == 0x20 else { return 0 } // ' '
        utf8.formIndex(after: &i)
        guard utf8[i] == 0x5B else { return 0 } // '['
        utf8.formIndex(after: &i)
        let b3 = utf8[i]
        guard b3 == 0x20 || b3 == 0x78 || b3 == 0x58 else { return 0 } // ' ', 'x', 'X'
        utf8.formIndex(after: &i)
        guard utf8[i] == 0x5D else { return 0 } // ']'
        utf8.formIndex(after: &i)
        guard utf8[i] == 0x20 else { return 0 } // ' '
        utf8.formIndex(after: &i)
        if i == utf8.endIndex || utf8[i] < 0x80 {
            return 6
        }
        return i.samePosition(in: line.base) != nil ? 6 : 0
    }

    private static func toggleNumberedList(in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)
        let skipsBlankLines = lines.contains { !isBlank($0.content) }
        let allNumbered = lines.allSatisfy {
            (skipsBlankLines && isBlank($0.content)) || numberedPrefixLength($0.content) > 0
        }

        var ordinal = 0
        var updated = ""
        updated.reserveCapacity(raw.utf8.count + lines.count * 4)
        for item in lines {
            if skipsBlankLines && isBlank(item.content) {
                updated.append(contentsOf: item.content)
                updated.append(contentsOf: item.newline)
                continue
            }
            if allNumbered {
                updated.append(contentsOf: item.content.dropFirst(numberedPrefixLength(item.content)))
                updated.append(contentsOf: item.newline)
                continue
            }
            ordinal += 1
            updated.append("\(ordinal). ")
            updated.append(contentsOf: item.content.dropFirst(listMarkerLength(item.content)))
            updated.append(contentsOf: item.newline)
        }

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    private static func hasMarker(_ prefix: String, on line: Substring, asListMarker: Bool) -> Bool {
        guard line.hasPrefix(prefix) else { return false }
        // `- ` also begins `- [ ] task`; that line carries a task marker, not a bullet.
        return !asListMarker || listMarkerLength(line) == prefix.count
    }

    private static func isBlank(_ line: Substring) -> Bool {
        line.utf8.allSatisfy { $0 == 0x20 || $0 == 0x09 }
    }

    /// Character count of a task, bullet, or ordered list marker at the start of `line` (0 when absent).
    private static func listMarkerLength(_ line: Substring) -> Int {
        let taskLen = taskPrefixLength(line)
        if taskLen > 0 { return taskLen }
        let utf8 = line.utf8
        if utf8.count >= 2 {
            var i = utf8.startIndex
            let b0 = utf8[i]
            if b0 == 0x2D || b0 == 0x2A || b0 == 0x2B {
                utf8.formIndex(after: &i)
                if utf8[i] == 0x20 {
                    utf8.formIndex(after: &i)
                    if i == utf8.endIndex || utf8[i] < 0x80 || i.samePosition(in: line.base) != nil {
                        return 2
                    }
                }
            }
        }
        return numberedPrefixLength(line)
    }

    private static func stripHeadingPrefix(_ line: Substring) -> Substring {
        var idx = line.startIndex
        var hashes = 0
        while idx < line.endIndex, line[idx] == "#", hashes < 6 {
            hashes += 1
            idx = line.index(after: idx)
        }
        guard hashes > 0, idx < line.endIndex, line[idx] == " " || line[idx] == "\t" else {
            return line
        }
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
        return line[idx...]
    }

    private static func numberedPrefixLength(_ line: Substring) -> Int {
        var idx = line.startIndex
        var digits = 0
        while idx < line.endIndex, line[idx].isASCII && line[idx].isNumber {
            digits += 1
            idx = line.index(after: idx)
        }
        guard digits > 0, idx < line.endIndex, line[idx] == "." || line[idx] == ")" else { return 0 }
        idx = line.index(after: idx)
        guard idx < line.endIndex, line[idx] == " " || line[idx] == "\t" else { return 0 }
        idx = line.index(after: idx)
        return line.distance(from: line.startIndex, to: idx)
    }

    private static func splitPreservingNewlines(_ text: String) -> [(content: Substring, newline: Substring)] {
        var result: [(Substring, Substring)] = []
        var start = text.startIndex
        var idx = text.startIndex
        while idx < text.endIndex {
            if isLineTerminator(text[idx]) {
                let next = text.index(after: idx)
                result.append((text[start..<idx], text[idx..<next]))
                start = next
                idx = next
            } else {
                idx = text.index(after: idx)
            }
        }
        if start < text.endIndex || result.isEmpty {
            result.append((text[start...], text[text.endIndex..<text.endIndex]))
        }
        return result
    }

    /// The terminators `NSString.lineRange(for:)` recognises; `\r\n` is one Character in Swift.
    private static func isLineTerminator(_ character: Character) -> Bool {
        switch character {
        case "\n", "\r\n", "\r", "\u{85}", "\u{2028}", "\u{2029}":
            return true
        default:
            return false
        }
    }
}
