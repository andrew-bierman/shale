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
            return toggleLinePrefix("- ", in: source, selection: clamped)
        case .numberedList:
            return toggleNumberedList(in: source, selection: clamped)
        case .taskList:
            return toggleLinePrefix("- [ ] ", in: source, selection: clamped)
        }
    }

    /// If `selection` is non-empty and `pastedText` is an `http`/`https` URL, wraps the selection as `[text](url)`.
    public static func pasteURL(_ pastedText: String, into source: String, selection: NSRange) -> MarkdownEdit? {
        let clamped = clamp(selection, in: source)
        guard clamped.length > 0 else { return nil }
        let trimmed = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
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

    private static func toggleInlineDelimiter(_ delimiter: String, in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let dLen = delimiter.utf16.count
        let selectedText = ns.substring(with: selection)

        // Case 1: Selection itself starts and ends with the delimiter.
        if selection.length >= dLen * 2,
           selectedText.hasPrefix(delimiter),
           selectedText.hasSuffix(delimiter) {
            let innerStart = delimiter.endIndex
            let innerEnd = selectedText.index(selectedText.endIndex, offsetBy: -delimiter.count)
            let inner = String(selectedText[innerStart..<innerEnd])
            return MarkdownEdit(range: selection, replacement: inner, caret: selection.location + inner.utf16.count)
        }

        // Case 2: Delimiters sit immediately outside the selection.
        if selection.location >= dLen && NSMaxRange(selection) + dLen <= ns.length {
            let beforeRange = NSRange(location: selection.location - dLen, length: dLen)
            let afterRange = NSRange(location: NSMaxRange(selection), length: dLen)
            if ns.substring(with: beforeRange) == delimiter && ns.substring(with: afterRange) == delimiter {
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
        let hadTrailingNewline = block.hasSuffix("\n")
        if hadTrailingNewline { block.removeLast() }
        let replacement = "```\n\(block)\n```" + (hadTrailingNewline ? "\n" : "")
        return MarkdownEdit(
            range: lineRange,
            replacement: replacement,
            caret: lineRange.location + 4 + block.utf16.count
        )
    }

    private static func toggleHeading(level: Int, in source: String, selection: NSRange) -> MarkdownEdit {
        let clampedLevel = max(0, min(6, level))
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)

        let targetPrefix = clampedLevel > 0 ? String(repeating: "#", count: clampedLevel) + " " : ""
        let updated = lines.map { item -> String in
            let body = stripHeadingPrefix(item.content)
            if clampedLevel == 0 {
                return body + item.newline
            }
            if item.content.hasPrefix(targetPrefix) {
                return body + item.newline
            }
            return targetPrefix + body + item.newline
        }.joined()

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    private static func toggleLinePrefix(_ prefix: String, in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)
        let allPrefixed = lines.allSatisfy { $0.content.hasPrefix(prefix) }

        let updated = lines.map { item -> String in
            if allPrefixed {
                return String(item.content.dropFirst(prefix.count)) + item.newline
            }
            if item.content.hasPrefix(prefix) {
                return item.content + item.newline
            }
            return prefix + item.content + item.newline
        }.joined()

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    private static func toggleNumberedList(in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let lineRange = ns.lineRange(for: selection)
        let raw = ns.substring(with: lineRange)
        let lines = splitPreservingNewlines(raw)
        let allNumbered = lines.allSatisfy { numberedPrefixLength($0.content) > 0 }

        let updated = lines.enumerated().map { index, item -> String in
            let existing = numberedPrefixLength(item.content)
            if allNumbered {
                return String(item.content.dropFirst(existing)) + item.newline
            }
            let body = existing > 0 ? String(item.content.dropFirst(existing)) : item.content
            return "\(index + 1). \(body)\(item.newline)"
        }.joined()

        return MarkdownEdit(
            range: lineRange,
            replacement: updated,
            caret: lineRange.location + updated.utf16.count - (lines.last?.newline.utf16.count ?? 0)
        )
    }

    private static func stripHeadingPrefix(_ line: String) -> String {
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
        return String(line[idx...])
    }

    private static func numberedPrefixLength(_ line: String) -> Int {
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

    private static func splitPreservingNewlines(_ text: String) -> [(content: String, newline: String)] {
        var result: [(String, String)] = []
        var start = text.startIndex
        for idx in text.indices where text[idx] == "\n" {
            result.append((String(text[start..<idx]), "\n"))
            start = text.index(after: idx)
        }
        if start < text.endIndex || result.isEmpty {
            result.append((String(text[start...]), ""))
        }
        return result
    }
}
