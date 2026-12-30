import Foundation

/// Render-time preprocessor (inspired by Streamdown's Remend) that temporarily closes
/// unterminated Markdown syntax in streaming or in-progress text without mutating source files.
public enum MarkdownStreamRepair {
    /// Upper bound on repair passes; real inputs settle after one or two.
    private static let maxRepairPasses = 6
    private static let maxCachedBytes = 2 * 1024 * 1024

    private final class CachedRepair: NSObject {
        let value: String
        init(_ value: String) {
            self.value = value
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedRepair> = {
            let cache = NSCache<NSString, CachedRepair>()
            cache.countLimit = 64
            cache.totalCostLimit = 8 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    public static func repair(_ markdown: String) -> String {
        guard !markdown.isEmpty else { return markdown }

        let byteCount = markdown.utf8.count
        let canCache = byteCount <= maxCachedBytes
        let cacheKey = markdown as NSString
        if canCache, let cached = sharedCache.cache.object(forKey: cacheKey) {
            return cached.value
        }

        // A closer appended by one pass can change how the text re-parses (closing a fence exposes
        // an unclosed `$$`, a closer lands behind a trailing backslash escape). Run to a fixed
        // point so `repair(repair(x)) == repair(x)`; if the passes never settle, leave the text alone.
        var current = markdown
        var settled: String?
        for _ in 0..<maxRepairPasses {
            let next = repairOnce(current)
            if next == current {
                settled = current
                break
            }
            current = next
        }
        let result = settled ?? markdown
        if canCache {
            sharedCache.cache.setObject(CachedRepair(result), forKey: cacheKey, cost: byteCount)
        }
        return result
    }

    private static func repairOnce(_ markdown: String) -> String {
        if let closedFence = closeTrailingCodeFenceIfNeeded(markdown) {
            return closedFence
        }

        if let closedMath = closeTrailingDisplayMathIfNeeded(markdown) {
            return closedMath
        }

        return repairTrailingLineInlineSyntax(markdown)
    }

    /// Iterates LF-delimited lines as zero-copy `Substring` slices without allocating a `[String]` array.
    private static func forEachLine(in markdown: String, _ body: (Substring) -> Void) {
        let scalars = markdown.unicodeScalars
        var lineStart = scalars.startIndex
        var cursor = lineStart
        while cursor < scalars.endIndex {
            if scalars[cursor] == "\n" {
                body(markdown[lineStart..<cursor])
                lineStart = scalars.index(after: cursor)
            }
            cursor = scalars.index(after: cursor)
        }
        body(markdown[lineStart..<scalars.endIndex])
    }

    private static func closeTrailingCodeFenceIfNeeded(_ markdown: String) -> String? {
        guard markdown.utf8.contains(where: { $0 == UInt8(ascii: "`") || $0 == UInt8(ascii: "~") }) else {
            return nil
        }
        var activeFence: Character?
        var activeFenceLength = 0

        forEachLine(in: markdown) { line in
            if let fence = parseFence(line) {
                if let current = activeFence {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        activeFence = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFence = fence.char
                    activeFenceLength = fence.length
                }
            }
        }

        guard let fenceChar = activeFence else { return nil }
        let closing = String(repeating: fenceChar, count: activeFenceLength)
        return markdown + (endsWithLineFeed(markdown) ? closing : "\n" + closing)
    }

    private static func containsDoubleDollar(_ bytes: some Sequence<UInt8>) -> Bool {
        var previousWasDollar = false
        for byte in bytes {
            if byte == UInt8(ascii: "$") {
                if previousWasDollar {
                    return true
                }
                previousWasDollar = true
            } else {
                previousWasDollar = false
            }
        }
        return false
    }

    private static func closeTrailingDisplayMathIfNeeded(_ markdown: String) -> String? {
        guard containsDoubleDollar(markdown.utf8) else {
            return nil
        }
        var activeFence: Character?
        var activeFenceLength = 0
        var dollarPairCount = 0

        forEachLine(in: markdown) { line in
            if let fence = parseFence(line) {
                if let current = activeFence {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        activeFence = nil
                        activeFenceLength = 0
                    }
                    return
                } else {
                    activeFence = fence.char
                    activeFenceLength = fence.length
                    return
                }
            }
            guard activeFence == nil, containsDoubleDollar(line.utf8) else { return }

            let chars = Array(line)
            var idx = 0
            var openCodeBackticks: Int?
            while idx < chars.count {
                if let openRun = openCodeBackticks {
                    if chars[idx] == "`" {
                        let run = backtickRunLength(in: chars, at: idx)
                        if run == openRun {
                            openCodeBackticks = nil
                        }
                        idx += run
                    } else {
                        idx += 1
                    }
                    continue
                }
                if chars[idx] == "\\" {
                    idx += 2
                    continue
                }
                if chars[idx] == "`" {
                    let run = backtickRunLength(in: chars, at: idx)
                    openCodeBackticks = run
                    idx += run
                    continue
                }
                if chars[idx] == "$" {
                    // Only a run of exactly two dollars delimits display math (`$$$` is prose).
                    var run = 0
                    while idx + run < chars.count, chars[idx + run] == "$" {
                        run += 1
                    }
                    if run == 2 {
                        dollarPairCount += 1
                    }
                    idx += run
                    continue
                }
                idx += 1
            }
        }

        guard dollarPairCount % 2 == 1 else { return nil }
        return markdown + (endsWithLineFeed(markdown) ? "$$" : "\n$$")
    }

    private static func repairTrailingLineInlineSyntax(_ markdown: String) -> String {
        // Search scalars, not Characters: "\r\n" is a single Character that never equals "\n",
        // so a Character search would treat a whole CRLF document as one line.
        let scalars = markdown.unicodeScalars
        let lastNewline = scalars.lastIndex(of: "\n")
        let lastLineStart = lastNewline.map { scalars.index(after: $0) } ?? markdown.startIndex
        let rawLastLine = markdown[lastLineStart...]
        let hasTrailingCR = rawLastLine.utf8.last == UInt8(ascii: "\r")
        let lastLineSlice = hasTrailingCR ? rawLastLine.dropLast() : rawLastLine
        guard !lastLineSlice.isEmpty else { return markdown }
        if parseFence(lastLineSlice) != nil {
            return markdown
        }

        let scanStart = skipLeadingBlockPrefix(in: lastLineSlice)
        let trailingContent = lastLineSlice[scanStart...]
        guard !trailingContent.isEmpty else { return markdown }

        // Fast path: without an inline opener byte, no delimiter stack/code/link repair can trigger.
        var hasInlineOpener = false
        for byte in trailingContent.utf8 {
            if byte == UInt8(ascii: "`") ||
               byte == UInt8(ascii: "*") ||
               byte == UInt8(ascii: "_") ||
               byte == UInt8(ascii: "~") ||
               byte == UInt8(ascii: "[") {
                hasInlineOpener = true
                break
            }
        }
        guard hasInlineOpener else { return markdown }

        let chars = Array(trailingContent)

        var openCodeBackticks: Int?
        var stack: [(token: String, hasNonWhitespaceContent: Bool)] = []
        var openLinkParenDepth = 0
        var sawBracketOpen = false

        var idx = 0
        while idx < chars.count {
            let ch = chars[idx]

            if let openRun = openCodeBackticks {
                if ch == "`" {
                    let run = backtickRunLength(in: chars, at: idx)
                    if run == openRun {
                        openCodeBackticks = nil
                    }
                    idx += run
                } else {
                    idx += 1
                }
                continue
            }

            if ch == "\\" {
                if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += 2
                continue
            }

            if ch == "`" {
                let run = backtickRunLength(in: chars, at: idx)
                openCodeBackticks = run
                if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += run
                continue
            }

            if ch == "[" {
                sawBracketOpen = true
            } else if ch == "]" {
                if sawBracketOpen, idx + 1 < chars.count, chars[idx + 1] == "(" {
                    openLinkParenDepth += 1
                    sawBracketOpen = false
                    idx += 2
                    continue
                }
                sawBracketOpen = false
            } else if ch == "(", openLinkParenDepth > 0 {
                openLinkParenDepth += 1
            } else if ch == ")", openLinkParenDepth > 0 {
                openLinkParenDepth -= 1
            }

            // Inside a link destination `*`, `_` and `~~` are URL text, not emphasis.
            if openLinkParenDepth == 0, let token = matchDelimiter(in: chars, at: idx) {
                let prevChar: Character? = idx > 0 ? chars[idx - 1] : nil
                let nextIndex = idx + token.count
                let nextChar: Character? = nextIndex < chars.count ? chars[nextIndex] : nil

                if let matchIdx = stack.lastIndex(where: { $0.token == token }) {
                    // Close matching delimiter if not immediately adjacent to opener
                    stack.removeSubrange(matchIdx...)
                } else if let last = stack.last, token.count > last.token.count, token.hasPrefix(last.token) {
                    // A run like `***` can close an inner `*` followed by an outer `**`
                    stack.removeLast()
                    idx += last.token.count
                    continue
                } else if isValidOpener(token: token, prevChar: prevChar, nextChar: nextChar) {
                    stack.append((token: token, hasNonWhitespaceContent: false))
                } else if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += token.count
                continue
            }

            if !ch.isWhitespace {
                for sIdx in stack.indices {
                    stack[sIdx].hasNonWhitespaceContent = true
                }
            }
            idx += 1
        }

        var suffix = ""
        if let openRun = openCodeBackticks {
            // A closer glued onto trailing backticks (a bare opener, or a shorter/longer run inside
            // the span) would merge into one longer run and close nothing; separate it with a space.
            if chars.last == "`" {
                suffix += " "
            }
            suffix += String(repeating: "`", count: openRun)
        }
        if openLinkParenDepth > 0 {
            suffix += String(repeating: ")", count: openLinkParenDepth)
        }
        for item in stack.reversed() where item.hasNonWhitespaceContent {
            suffix += item.token
        }

        guard !suffix.isEmpty else { return markdown }
        if hasTrailingCR {
            return String(markdown.dropLast()) + suffix + "\r"
        }
        return markdown + suffix
    }

    /// Byte-level check: `String.hasSuffix("\n")` compares Characters and misses a trailing "\r\n".
    private static func endsWithLineFeed(_ markdown: String) -> Bool {
        markdown.utf8.last == UInt8(ascii: "\n")
    }

    private static func backtickRunLength(in chars: [Character], at idx: Int) -> Int {
        var run = 0
        while idx + run < chars.count, chars[idx + run] == "`" {
            run += 1
        }
        return run
    }

    private static func skipLeadingBlockPrefix(in line: Substring) -> Substring.Index {
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }
        // Blockquote prefix
        while idx < line.endIndex && line[idx] == ">" {
            idx = line.index(after: idx)
            if idx < line.endIndex && line[idx] == " " {
                idx = line.index(after: idx)
            }
        }
        // ATX heading prefix
        if idx < line.endIndex && line[idx] == "#" {
            var h = idx
            var count = 0
            while h < line.endIndex && line[h] == "#" && count < 6 {
                h = line.index(after: h)
                count += 1
            }
            if h < line.endIndex && (line[h] == " " || line[h] == "\t") {
                return line.index(after: h)
            }
        }
        // Unordered list bullet prefix (-, *, +)
        if idx < line.endIndex && (line[idx] == "-" || line[idx] == "*" || line[idx] == "+") {
            let next = line.index(after: idx)
            if next < line.endIndex && (line[next] == " " || line[next] == "\t") {
                idx = line.index(after: next)
                return skipTaskListCheckbox(in: line, from: idx)
            }
        }
        // Ordered list marker prefix (1. , 1) )
        var d = idx
        var digitCount = 0
        while d < line.endIndex && line[d].isASCII && line[d].isNumber && digitCount < 9 {
            d = line.index(after: d)
            digitCount += 1
        }
        if digitCount > 0 && d < line.endIndex && (line[d] == "." || line[d] == ")") {
            let afterMarker = line.index(after: d)
            if afterMarker < line.endIndex && (line[afterMarker] == " " || line[afterMarker] == "\t") {
                idx = line.index(after: afterMarker)
                return skipTaskListCheckbox(in: line, from: idx)
            }
        }
        return idx
    }

    private static func skipTaskListCheckbox(in line: Substring, from idx: Substring.Index) -> Substring.Index {
        guard idx < line.endIndex, line[idx] == "[" else { return idx }
        let stateIdx = line.index(after: idx)
        guard stateIdx < line.endIndex,
              line[stateIdx] == " " || line[stateIdx] == "x" || line[stateIdx] == "X" else { return idx }
        let closeIdx = line.index(after: stateIdx)
        guard closeIdx < line.endIndex, line[closeIdx] == "]" else { return idx }
        let spaceIdx = line.index(after: closeIdx)
        guard spaceIdx < line.endIndex, line[spaceIdx] == " " || line[spaceIdx] == "\t" else { return idx }
        return line.index(after: spaceIdx)
    }

    private static func matchDelimiter(in chars: [Character], at idx: Int) -> String? {
        let ch = chars[idx]
        if ch == "*" {
            if idx + 2 < chars.count, chars[idx + 1] == "*", chars[idx + 2] == "*" {
                return "***"
            }
            if idx + 1 < chars.count, chars[idx + 1] == "*" {
                return "**"
            }
            return "*"
        }
        if ch == "~", idx + 1 < chars.count, chars[idx + 1] == "~" {
            return "~~"
        }
        if ch == "_" {
            if idx + 2 < chars.count, chars[idx + 1] == "_", chars[idx + 2] == "_" {
                return "___"
            }
            if idx + 1 < chars.count, chars[idx + 1] == "_" {
                return "__"
            }
            return "_"
        }
        return nil
    }

    private static func isValidOpener(token: String, prevChar: Character?, nextChar: Character?) -> Bool {
        guard let nextChar, !nextChar.isWhitespace else { return false }
        if token == "_" || token == "__" || token == "___" {
            if let prevChar, prevChar.isLetter || prevChar.isNumber {
                return false
            }
        }
        return true
    }

    private struct FenceInfo {
        let char: Character
        let length: Int
        let isClosing: Bool
    }

    private static func parseFence(_ line: Substring) -> FenceInfo? {
        var idx = line.startIndex
        var leadingSpaces = 0
        while idx < line.endIndex, line[idx] == " " {
            leadingSpaces += 1
            if leadingSpaces > 3 { return nil }
            idx = line.index(after: idx)
        }
        let trimmedLeading = line[idx...]
        guard let first = trimmedLeading.first, first == "`" || first == "~" else { return nil }
        let count = trimmedLeading.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let rest = trimmedLeading.dropFirst(count)
        if first == "`", rest.contains("`") {
            return nil
        }
        let isClosing = rest.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
        return FenceInfo(char: first, length: count, isClosing: isClosing)
    }
}
