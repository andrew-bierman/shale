import Foundation

/// Formatting actions supported by the inline Markdown editor and Format menu.
public enum MarkdownFormatAction: Hashable, CaseIterable, Sendable {
    case bold
    case italic
    case strikethrough
    case highlight
    case inlineCode
    case inlineMath
    case displayMath
    case codeBlock
    case blockquote
    case link
    case clearFormatting
    case heading(Int)
    case bulletList
    case numberedList
    case taskList

    public static let allCases: [MarkdownFormatAction] = [
        .bold, .italic, .strikethrough, .highlight,
        .inlineCode, .inlineMath, .displayMath, .codeBlock,
        .blockquote, .link, .clearFormatting,
        .heading(0), .heading(1), .heading(2), .heading(3),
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
        case .highlight:
            return toggleInlineDelimiter("==", in: source, selection: clamped)
        case .inlineCode:
            return toggleInlineDelimiter("`", in: source, selection: clamped)
        case .inlineMath:
            return toggleInlineDelimiter("$", in: source, selection: clamped)
        case .displayMath:
            return toggleDisplayMath(in: source, selection: clamped)
        case .link:
            return insertLink(in: source, selection: clamped)
        case .clearFormatting:
            return clearFormatting(in: source, selection: clamped)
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

    /// Wraps or unwraps `selection` as a Markdown link `[label](destination)`, preserving UTF-16 character boundaries.
    ///
    /// When `selection` is already wrapped in `[label](...)` (either inside the selection or immediately enclosing it),
    /// unwraps back to `label`. Otherwise wraps the trimmed selection with `destination` (defaulting to `"url"`).
    public static func wrapLink(
        in source: String,
        selection rawSelection: NSRange,
        destination: String? = nil
    ) -> MarkdownEdit {
        let clamped = clamp(rawSelection, in: source)
        return toggleOrWrapLink(in: source, selection: clamped, explicitDestination: destination)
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

    /// Clamps an arbitrary `NSRange` into `[0, source.utf16.count]` and snaps any mid-surrogate
    /// or mid-grapheme-cluster UTF-16 offset (such as inside emoji, combining marks, or `\r\n`)
    /// to composed character boundaries so `MarkdownEdit.applying(to:)` always succeeds.
    private static func clamp(_ range: NSRange, in source: String) -> NSRange {
        let total = source.utf16.count
        let rawLoc: Int
        if range.location == NSNotFound {
            rawLoc = total
        } else {
            rawLoc = max(0, min(range.location, total))
        }
        let rawLen = max(0, min(range.length, total - rawLoc))
        let candidate = NSRange(location: rawLoc, length: rawLen)
        if source.editorRange(candidate) != nil {
            return candidate
        }
        let snappedStart = snapStartUTF16(rawLoc, in: source)
        let snappedEnd = snapEndUTF16(rawLoc + rawLen, minStart: snappedStart, in: source)
        return NSRange(location: snappedStart, length: max(0, snappedEnd - snappedStart))
    }

    private static func snapStartUTF16(_ offset: Int, in source: String) -> Int {
        let total = source.utf16.count
        guard offset > 0, offset < total else { return max(0, min(offset, total)) }
        let ns = source as NSString
        var scalarAligned = offset
        // Step back out of a UTF-16 low surrogate or the `\n` half of `\r\n`.
        let unit = ns.character(at: scalarAligned)
        let prev = ns.character(at: scalarAligned - 1)
        if ((0xDC00...0xDFFF).contains(unit) && (0xD800...0xDBFF).contains(prev))
            || (unit == 0x0A && prev == 0x0D) {
            scalarAligned -= 1
        }
        guard scalarAligned > 0 else { return 0 }
        let idx = String.Index(utf16Offset: scalarAligned, in: source)
        let seq = source.rangeOfComposedCharacterSequence(at: idx)
        return seq.lowerBound.utf16Offset(in: source)
    }

    private static func snapEndUTF16(_ offset: Int, minStart: Int, in source: String) -> Int {
        let total = source.utf16.count
        guard offset > minStart else { return minStart }
        guard offset < total else { return total }
        let ns = source as NSString
        var scalarAligned = offset
        let unit = ns.character(at: scalarAligned)
        let prev = ns.character(at: scalarAligned - 1)
        if ((0xDC00...0xDFFF).contains(unit) && (0xD800...0xDBFF).contains(prev))
            || (unit == 0x0A && prev == 0x0D) {
            scalarAligned += 1
        }
        guard scalarAligned < total else { return total }
        let idx = String.Index(utf16Offset: scalarAligned, in: source)
        let seq = source.rangeOfComposedCharacterSequence(at: idx)
        let lower = seq.lowerBound.utf16Offset(in: source)
        return lower == scalarAligned ? scalarAligned : seq.upperBound.utf16Offset(in: source)
    }

    private static func toggleInlineDelimiter(_ delimiter: String, in source: String, selection rawSelection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let dLen = delimiter.utf16.count
        // Surrounding whitespace and line breaks stay outside the delimiters.
        let selection = trimmingWhitespace(rawSelection, in: ns)
        let selectedText = ns.substring(with: selection)
        // A lone `*` is italic only when its whole delimiter run is odd (`**bold**` is not italic);
        // similarly, a lone `$` is inline math only when its delimiter run is odd (`$$math$$` is display math).
        let emphasisUnit: unichar?
        switch delimiter {
        case "*": emphasisUnit = 42
        case "$": emphasisUnit = 36
        default: emphasisUnit = nil
        }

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

    private static func toggleDisplayMath(in source: String, selection: NSRange) -> MarkdownEdit {
        let ns = source as NSString
        let trimmed = trimmingWhitespace(selection, in: ns)
        if trimmed.length >= 4 {
            let selected = ns.substring(with: trimmed)
            if selected.hasPrefix("$$"), selected.hasSuffix("$$") {
                var inner = Substring(selected.dropFirst(2).dropLast(2))
                if let first = inner.first, isLineTerminator(first) {
                    inner = inner.dropFirst()
                }
                if let last = inner.last, isLineTerminator(last) {
                    inner = inner.dropLast()
                }
                let unwrapped = String(inner)
                return MarkdownEdit(
                    range: trimmed,
                    replacement: unwrapped,
                    caret: trimmed.location + unwrapped.utf16.count
                )
            }
        }

        let lineRange = ns.lineRange(for: selection)
        var block = ns.substring(with: lineRange)
        var terminator = ""
        if let last = block.last, isLineTerminator(last) {
            terminator = String(last)
            block.removeLast()
        }

        // Unwrap when the current line(s) are already an inline or fenced `$$...$$` display math block.
        let lines = splitPreservingNewlines(block)
        if lines.count >= 2,
           lines.first?.content.trimmingCharacters(in: .whitespaces) == "$$",
           lines.last?.content.trimmingCharacters(in: .whitespaces) == "$$" {
            var inner = ""
            for idx in 1..<(lines.count - 1) {
                inner.append(contentsOf: lines[idx].content)
                if idx < lines.count - 2 {
                    inner.append(contentsOf: lines[idx].newline)
                }
            }
            let replacement = inner + terminator
            return MarkdownEdit(
                range: lineRange,
                replacement: replacement,
                caret: lineRange.location + inner.utf16.count
            )
        }

        let newline: String
        if terminator.isEmpty {
            newline = containsCRLF(source) ? "\r\n" : "\n"
        } else {
            newline = terminator
        }
        let replacement = "$$\(newline)\(block)\(newline)$$\(terminator)"
        return MarkdownEdit(
            range: lineRange,
            replacement: replacement,
            caret: lineRange.location + 2 + newline.utf16.count + block.utf16.count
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

    /// For single-character emphasis or inline math, the delimiters at UTF-16 offsets `opening`
    /// and `closing` only toggle off when each sits in an odd-length run (`*a*`, `***a***`, `$x$`),
    /// so `**` of bold text is never mistaken for italic and `$$` of display math is never mistaken
    /// for inline math. Other delimiters always toggle.
    private static func isToggleableRun(
        in ns: NSString,
        opening: Int,
        closing: Int,
        unit: unichar?,
        isCaret: Bool
    ) -> Bool {
        guard let unit else { return true }
        // A collapsed caret between delimiters (`*|*` or `$|$`) splits one run; count each side on its own.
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
        toggleOrWrapLink(in: source, selection: selection, explicitDestination: nil)
    }

    private static func toggleOrWrapLink(
        in source: String,
        selection rawSelection: NSRange,
        explicitDestination: String?
    ) -> MarkdownEdit {
        let ns = source as NSString
        let selection = rawSelection.length > 0 ? trimmingWhitespace(rawSelection, in: ns) : rawSelection
        let selected = ns.substring(with: selection)

        // Case 1: Selection itself is a single `[label](dest)` link (and not an image `![alt](src)`).
        let precededByBang = selection.location > 0 && ns.character(at: selection.location - 1) == 33 // '!'
        if !precededByBang, explicitDestination == nil, let label = extractSingleMarkdownLinkLabel(from: selected) {
            return MarkdownEdit(
                range: selection,
                replacement: label,
                caret: selection.location + label.utf16.count
            )
        }

        // Case 2: Selection sits on `label` immediately inside `[label](dest)`.
        if explicitDestination == nil,
           selection.location >= 1,
           ns.character(at: selection.location - 1) == 91, // '['
           !(selection.location >= 2 && ns.character(at: selection.location - 2) == 33), // not '!['
           let closeParenEnd = matchClosingLinkDestination(in: source, afterLabelUTF16End: NSMaxRange(selection)) {
            let fullRange = NSRange(location: selection.location - 1, length: closeParenEnd - (selection.location - 1))
            if source.editorRange(fullRange) != nil {
                return MarkdownEdit(
                    range: fullRange,
                    replacement: selected,
                    caret: fullRange.location + selected.utf16.count
                )
            }
        }

        let cleanDestination = explicitDestination?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetURL = (cleanDestination?.isEmpty == false) ? cleanDestination! : "url"
        let replacement = "[\(selected)](\(targetURL))"

        // When an explicit destination URL was supplied on an empty caret (`[](https://...)`),
        // place the caret inside `[]` so typing enters the link text; otherwise place it at the end of `targetURL`.
        let caret: Int
        if selected.isEmpty, cleanDestination?.isEmpty == false {
            caret = selection.location + 1
        } else {
            caret = selection.location + 1 + selected.utf16.count + 2 + targetURL.utf16.count
        }
        return MarkdownEdit(range: selection, replacement: replacement, caret: caret)
    }

    /// If `text` is a single complete `[label](destination)` span with balanced brackets/parens and no line breaks, returns `label`.
    private static func extractSingleMarkdownLinkLabel(from text: String) -> String? {
        guard text.hasPrefix("["), text.hasSuffix(")"),
              !text.contains(where: { isLineTerminator($0) }) else {
            return nil
        }
        var idx = text.index(after: text.startIndex)
        var bracketDepth = 1
        var closeBracket: String.Index?
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\\" {
                idx = text.index(after: idx)
                if idx < text.endIndex { idx = text.index(after: idx) }
                continue
            }
            if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    closeBracket = idx
                    break
                }
            }
            idx = text.index(after: idx)
        }
        guard let closeBracket else { return nil }
        let afterClose = text.index(after: closeBracket)
        guard afterClose < text.endIndex, text[afterClose] == "(" else { return nil }
        var pIdx = text.index(after: afterClose)
        var parenDepth = 1
        while pIdx < text.endIndex {
            let ch = text[pIdx]
            if ch == "\\" {
                pIdx = text.index(after: pIdx)
                if pIdx < text.endIndex { pIdx = text.index(after: pIdx) }
                continue
            }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    return text.index(after: pIdx) == text.endIndex
                        ? String(text[text.index(after: text.startIndex)..<closeBracket])
                        : nil
                }
            }
            pIdx = text.index(after: pIdx)
        }
        return nil
    }

    /// Matches `](destination)` immediately starting at UTF-16 offset `afterLabelUTF16End`, returning the UTF-16 end offset after `)`.
    private static func matchClosingLinkDestination(in source: String, afterLabelUTF16End utf16Offset: Int) -> Int? {
        guard let startRange = source.editorRange(NSRange(location: utf16Offset, length: 0)) else {
            return nil
        }
        let start = startRange.lowerBound
        guard start < source.endIndex, source[start] == "]" else { return nil }
        let openParen = source.index(after: start)
        guard openParen < source.endIndex, source[openParen] == "(" else { return nil }
        var idx = source.index(after: openParen)
        var parenDepth = 1
        while idx < source.endIndex {
            let ch = source[idx]
            if isLineTerminator(ch) { return nil }
            if ch == "\\" {
                idx = source.index(after: idx)
                if idx < source.endIndex { idx = source.index(after: idx) }
                continue
            }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    let end = source.index(after: idx)
                    return NSRange(start..<end, in: source).upperBound
                }
            }
            idx = source.index(after: idx)
        }
        return nil
    }

    private static func clearFormatting(in source: String, selection: NSRange) -> MarkdownEdit {
        guard !source.isEmpty else {
            return MarkdownEdit(range: NSRange(location: 0, length: 0), replacement: "", caret: 0)
        }
        let ns = source as NSString

        let targetRange: NSRange
        let stripLinePrefixes: Bool
        if selection.length == 0 {
            let fullLine = ns.lineRange(for: selection)
            var lineText = ns.substring(with: fullLine)
            var terminatorLen = 0
            if let last = lineText.last, isLineTerminator(last) {
                terminatorLen = String(last).utf16.count
                lineText.removeLast()
            }
            targetRange = clamp(NSRange(location: fullLine.location, length: fullLine.length - terminatorLen), in: source)
            stripLinePrefixes = true
        } else {
            let expanded = expandAroundAdjacentInlineMarkers(selection, in: source)
            let lineStart = ns.lineRange(for: NSRange(location: expanded.location, length: 0)).location
            targetRange = expanded
            stripLinePrefixes = (expanded.location == lineStart) || ns.substring(with: expanded).contains(where: isLineTerminator)
        }

        let slice = ns.substring(with: targetRange)
        let lines = splitPreservingNewlines(slice)
        var cleaned = ""
        cleaned.reserveCapacity(slice.utf8.count)
        for item in lines {
            var lineBody = item.content
            if stripLinePrefixes {
                lineBody = stripAllBlockPrefixes(lineBody)
            }
            cleaned.append(stripInlineMarkdown(String(lineBody)))
            cleaned.append(contentsOf: item.newline)
        }

        return MarkdownEdit(
            range: targetRange,
            replacement: cleaned,
            caret: targetRange.location + cleaned.utf16.count
        )
    }

    /// Expands a non-empty selection to consume immediately enclosing inline delimiters (`**...|...**`, `==...==`, `[...](url)`, etc.).
    private static func expandAroundAdjacentInlineMarkers(_ selection: NSRange, in source: String) -> NSRange {
        let ns = source as NSString
        // Check if immediately inside `[selection](dest)` or `![selection](dest)`.
        if selection.location >= 1,
           ns.character(at: selection.location - 1) == 91, // '['
           let closeEnd = matchClosingLinkDestination(in: source, afterLabelUTF16End: NSMaxRange(selection)) {
            let start = (selection.location >= 2 && ns.character(at: selection.location - 2) == 33)
                ? selection.location - 2
                : selection.location - 1
            let candidate = NSRange(location: start, length: closeEnd - start)
            if source.editorRange(candidate) != nil {
                return candidate
            }
        }

        var current = selection
        let delimiters = ["***", "___", "**", "__", "~~", "==", "$$", "*", "_", "`", "$"]
        var didExpand = true
        while didExpand {
            didExpand = false
            for delim in delimiters {
                let dLen = delim.utf16.count
                guard current.location >= dLen, NSMaxRange(current) + dLen <= ns.length else { continue }
                let before = NSRange(location: current.location - dLen, length: dLen)
                let after = NSRange(location: NSMaxRange(current), length: dLen)
                if ns.substring(with: before) == delim, ns.substring(with: after) == delim {
                    let candidate = NSRange(location: before.location, length: current.length + dLen * 2)
                    if source.editorRange(candidate) != nil {
                        current = candidate
                        didExpand = true
                        break
                    }
                }
            }
        }
        return current
    }

    private static func stripAllBlockPrefixes(_ line: Substring) -> Substring {
        var rest = line
        // Strip leading blockquote markers (`> ` or `>`).
        while true {
            let trimmedSpaces = rest.drop(while: { $0 == " " || $0 == "\t" })
            guard trimmedSpaces.first == ">" else { break }
            var afterQuote = trimmedSpaces.dropFirst()
            if afterQuote.first == " " || afterQuote.first == "\t" {
                afterQuote = afterQuote.dropFirst()
            }
            rest = afterQuote
        }
        let headingStripped = stripHeadingPrefix(rest)
        if headingStripped.count != rest.count {
            return headingStripped
        }
        let indent = rest.prefix(while: { $0 == " " || $0 == "\t" })
        let afterIndent = rest.dropFirst(indent.count)
        let markerLen = listMarkerLength(afterIndent)
        if markerLen > 0 {
            return indent + afterIndent.dropFirst(markerLen)
        }
        return rest
    }

    /// Strips inline Markdown links, WikiLinks, code spans, math, highlights, strikethrough, and emphasis while preserving UTF-16 scalars.
    private static func stripInlineMarkdown(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        var current = input
        // Iteratively peel nested constructs (e.g. `[**bold**](url)` -> `**bold**` -> `bold`) up to a small fixed depth.
        for _ in 0..<4 {
            let next = stripInlinePass(current)
            if next == current { break }
            current = next
        }
        return current
    }

    private static func stripInlinePass(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        var idx = text.startIndex
        let end = text.endIndex

        while idx < end {
            let ch = text[idx]

            // Backslash escape of ASCII punctuation (`\*` -> `*`).
            if ch == "\\" {
                let next = text.index(after: idx)
                if next < end, text[next].isASCII, text[next].isPunctuation || text[next].isSymbol {
                    out.append(text[next])
                    idx = text.index(after: next)
                    continue
                }
            }

            // WikiLink `[[target|alias]]` -> `alias`, `[[target]]` -> `target`.
            if text[idx...].hasPrefix("[[") {
                let bodyStart = text.index(idx, offsetBy: 2)
                if let closeRange = text[bodyStart...].range(of: "]]") {
                    let inner = text[bodyStart..<closeRange.lowerBound]
                    if !inner.isEmpty {
                        if let pipe = inner.firstIndex(of: "|") {
                            let alias = inner[inner.index(after: pipe)...]
                            out.append(contentsOf: alias.isEmpty ? inner[..<pipe] : alias)
                        } else {
                            out.append(contentsOf: inner)
                        }
                        idx = closeRange.upperBound
                        continue
                    }
                }
            }

            // Image `![alt](src)` or Link `[label](dest)`.
            if ch == "!" || ch == "[" {
                let bracketStart: String.Index
                if ch == "!" {
                    let afterBang = text.index(after: idx)
                    bracketStart = (afterBang < end && text[afterBang] == "[") ? afterBang : end
                } else {
                    bracketStart = idx
                }
                if bracketStart < end,
                   let parsed = parseLeadingMarkdownLink(in: text, fromBracket: bracketStart) {
                    out.append(parsed.label)
                    idx = parsed.end
                    continue
                }
            }

            // Code span `` `...` `` (matching exact backtick run length).
            if ch == "`" {
                var runEnd = idx
                while runEnd < end, text[runEnd] == "`" {
                    runEnd = text.index(after: runEnd)
                }
                let ticks = String(text[idx..<runEnd])
                if let closeRange = findMatchingTicks(ticks, in: text, from: runEnd) {
                    let inner = text[runEnd..<closeRange.lowerBound]
                    out.append(contentsOf: inner)
                    idx = closeRange.upperBound
                    continue
                }
            }

            // Paired symmetrical inline delimiters (longest first).
            var matchedDelimiter = false
            for delim in ["***", "___", "**", "__", "~~", "==", "$$", "*", "_", "$"] {
                guard text[idx...].hasPrefix(delim) else { continue }
                // Intraword `_` / `__` (`snake_case_name`) must stay literal.
                if delim.first == "_", idx > text.startIndex {
                    let prev = text[text.index(before: idx)]
                    if prev.isLetter || prev.isNumber { continue }
                }
                let bodyStart = text.index(idx, offsetBy: delim.count)
                guard bodyStart < end,
                      let closeRange = findClosingDelimiter(delim, in: text, from: bodyStart) else {
                    continue
                }
                let inner = text[bodyStart..<closeRange.lowerBound]
                guard !inner.isEmpty else { continue }
                if (delim == "*" || delim == "_" || delim == "$"),
                   inner.first?.isWhitespace == true || inner.last?.isWhitespace == true {
                    continue
                }
                out.append(contentsOf: inner)
                idx = closeRange.upperBound
                matchedDelimiter = true
                break
            }
            if matchedDelimiter { continue }

            out.append(ch)
            idx = text.index(after: idx)
        }
        return out
    }

    private static func parseLeadingMarkdownLink(
        in text: String,
        fromBracket bracketStart: String.Index
    ) -> (label: String, end: String.Index)? {
        var idx = text.index(after: bracketStart)
        var depth = 1
        var closeBracket: String.Index?
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\\" {
                idx = text.index(after: idx)
                if idx < text.endIndex { idx = text.index(after: idx) }
                continue
            }
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    closeBracket = idx
                    break
                }
            }
            idx = text.index(after: idx)
        }
        guard let closeBracket else { return nil }
        let openParen = text.index(after: closeBracket)
        guard openParen < text.endIndex, text[openParen] == "(" else { return nil }
        var pIdx = text.index(after: openParen)
        var pDepth = 1
        while pIdx < text.endIndex {
            let ch = text[pIdx]
            if ch == "\\" {
                pIdx = text.index(after: pIdx)
                if pIdx < text.endIndex { pIdx = text.index(after: pIdx) }
                continue
            }
            if ch == "(" {
                pDepth += 1
            } else if ch == ")" {
                pDepth -= 1
                if pDepth == 0 {
                    let label = String(text[text.index(after: bracketStart)..<closeBracket])
                    return (label, text.index(after: pIdx))
                }
            }
            pIdx = text.index(after: pIdx)
        }
        return nil
    }

    private static func findMatchingTicks(_ ticks: String, in text: String, from start: String.Index) -> Range<String.Index>? {
        var cursor = start
        while cursor < text.endIndex {
            guard text[cursor] == "`" else {
                cursor = text.index(after: cursor)
                continue
            }
            var runEnd = cursor
            while runEnd < text.endIndex, text[runEnd] == "`" {
                runEnd = text.index(after: runEnd)
            }
            if text.distance(from: cursor, to: runEnd) == ticks.count {
                return cursor..<runEnd
            }
            cursor = runEnd
        }
        return nil
    }

    private static func findClosingDelimiter(_ delim: String, in text: String, from start: String.Index) -> Range<String.Index>? {
        let unit = delim.first!
        var cursor = start
        while cursor < text.endIndex {
            if text[cursor] == "\\" {
                cursor = text.index(after: cursor)
                if cursor < text.endIndex { cursor = text.index(after: cursor) }
                continue
            }
            if text[cursor...].hasPrefix(delim) {
                let closeEnd = text.index(cursor, offsetBy: delim.count)
                // Ensure we don't split a longer run of the same character (e.g. matching `*` against `**`).
                if closeEnd < text.endIndex, text[closeEnd] == unit {
                    while cursor < text.endIndex, text[cursor] == unit {
                        cursor = text.index(after: cursor)
                    }
                    continue
                }
                if delim.first == "_", closeEnd < text.endIndex {
                    let next = text[closeEnd]
                    if next.isLetter || next.isNumber {
                        cursor = closeEnd
                        continue
                    }
                }
                return cursor..<closeEnd
            }
            cursor = text.index(after: cursor)
        }
        return nil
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
