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
        // Zero-bridging byte precheck: plain text without fence, math, or inline opener bytes
        // never needs NSCache locking, NSString bridging, or fixed-point iteration.
        guard mayRequireAnyRepair(markdown) else { return markdown }

        let byteCount = markdown.utf8.count
        let cacheKey: NSString? = byteCount <= maxCachedBytes ? (markdown as NSString) : nil
        if let cacheKey, let cached = sharedCache.cache.object(forKey: cacheKey) {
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
        if let cacheKey {
            sharedCache.cache.setObject(CachedRepair(result), forKey: cacheKey, cost: byteCount)
        }
        return result
    }

    private static func mayRequireAnyRepair(_ markdown: String) -> Bool {
        if let hit = markdown.utf8.withContiguousStorageIfAvailable({ buf -> Bool in
            var prevDollar = false
            for i in 0..<buf.count {
                let b = buf[i]
                if b == UInt8(ascii: "`") ||
                   b == UInt8(ascii: "~") ||
                   b == UInt8(ascii: "*") ||
                   b == UInt8(ascii: "_") ||
                   b == UInt8(ascii: "[") {
                    return true
                }
                if b == UInt8(ascii: "$") {
                    if prevDollar { return true }
                    prevDollar = true
                } else {
                    prevDollar = false
                }
            }
            return false
        }) {
            return hit
        }
        var prevDollar = false
        for b in markdown.utf8 {
            if b == UInt8(ascii: "`") ||
               b == UInt8(ascii: "~") ||
               b == UInt8(ascii: "*") ||
               b == UInt8(ascii: "_") ||
               b == UInt8(ascii: "[") {
                return true
            }
            if b == UInt8(ascii: "$") {
                if prevDollar { return true }
                prevDollar = true
            } else {
                prevDollar = false
            }
        }
        return false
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

    /// Iterates LF-delimited lines as zero-copy `Substring` slices over UTF-8 without `[String]` allocation.
    private static func forEachLine(in markdown: String, _ body: (Substring) -> Void) {
        let bytes = markdown.utf8
        var lineStart = bytes.startIndex
        var cursor = lineStart
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                // Slice via `unicodeScalars` so a `\r` immediately before `\n` is preserved cleanly.
                body(Substring(markdown.unicodeScalars[lineStart..<cursor]))
                lineStart = bytes.index(after: cursor)
            }
            cursor = bytes.index(after: cursor)
        }
        body(Substring(markdown.unicodeScalars[lineStart..<bytes.endIndex]))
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

    private static func countASCIIUnescapedDollarPairs(_ bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        for i in 0..<bytes.count where bytes[i] >= 0x80 {
            return nil
        }
        var pairs = 0
        var idx = 0
        var openCodeBackticks: Int?
        while idx < bytes.count {
            let b = bytes[idx]
            if let openRun = openCodeBackticks {
                if b == UInt8(ascii: "`") {
                    let run = backtickRunLengthASCII(in: bytes, at: idx)
                    if run == openRun {
                        openCodeBackticks = nil
                    }
                    idx += run
                } else {
                    idx += 1
                }
                continue
            }
            if b == UInt8(ascii: "\\") {
                idx += 2
                continue
            }
            if b == UInt8(ascii: "`") {
                let run = backtickRunLengthASCII(in: bytes, at: idx)
                openCodeBackticks = run
                idx += run
                continue
            }
            if b == UInt8(ascii: "$") {
                var run = 0
                while idx + run < bytes.count, bytes[idx + run] == UInt8(ascii: "$") {
                    run += 1
                }
                if run == 2 {
                    pairs += 1
                }
                idx += run
                continue
            }
            idx += 1
        }
        return pairs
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

            if let asciiPairs = line.utf8.withContiguousStorageIfAvailable({ countASCIIUnescapedDollarPairs($0) }) ?? nil {
                dollarPairCount += asciiPairs
                return
            }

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

    static func repairTrailingLineInlineSyntax(_ markdown: String) -> String {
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
        var isPureSingleByteASCII = true
        for byte in trailingContent.utf8 {
            if byte >= 0x80 || byte == 0x0D {
                isPureSingleByteASCII = false
            }
            if byte == UInt8(ascii: "`") ||
               byte == UInt8(ascii: "*") ||
               byte == UInt8(ascii: "_") ||
               byte == UInt8(ascii: "~") ||
               byte == UInt8(ascii: "[") {
                hasInlineOpener = true
            }
        }
        guard hasInlineOpener else { return markdown }

        if isPureSingleByteASCII,
           let suffix = trailingContent.utf8.withContiguousStorageIfAvailable({ repairTrailingInlineASCIISuffix($0) }) {
            guard !suffix.isEmpty else { return markdown }
            if hasTrailingCR {
                return String(markdown.dropLast()) + suffix + "\r"
            }
            return markdown + suffix
        }

        return repairTrailingInlineCharacters(markdown, trailingContent: trailingContent, hasTrailingCR: hasTrailingCR)
    }

    static func repairTrailingLineInlineCharacterFallback(_ markdown: String) -> String {
        let scalars = markdown.unicodeScalars
        let lastNewline = scalars.lastIndex(of: "\n")
        let lastLineStart = lastNewline.map { scalars.index(after: $0) } ?? markdown.startIndex
        let rawLastLine = markdown[lastLineStart...]
        let hasTrailingCR = rawLastLine.utf8.last == UInt8(ascii: "\r")
        let lastLineSlice = hasTrailingCR ? rawLastLine.dropLast() : rawLastLine
        guard !lastLineSlice.isEmpty, parseFence(lastLineSlice) == nil else { return markdown }
        let scanStart = skipLeadingBlockPrefix(in: lastLineSlice)
        let trailingContent = lastLineSlice[scanStart...]
        guard !trailingContent.isEmpty else { return markdown }
        return repairTrailingInlineCharacters(markdown, trailingContent: trailingContent, hasTrailingCR: hasTrailingCR)
    }

    private static func repairTrailingInlineCharacters(
        _ markdown: String,
        trailingContent: Substring,
        hasTrailingCR: Bool
    ) -> String {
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
                    stack.removeSubrange(matchIdx...)
                } else if let last = stack.last, token.count > last.token.count, token.hasPrefix(last.token) {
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

    private enum InlineASCIIDelimiter: Equatable {
        case star1, star2, star3
        case tilde2
        case under1, under2, under3

        var length: Int {
            switch self {
            case .star1, .under1: 1
            case .star2, .tilde2, .under2: 2
            case .star3, .under3: 3
            }
        }

        var isUnderscore: Bool {
            switch self {
            case .under1, .under2, .under3: true
            default: false
            }
        }

        var literal: String {
            switch self {
            case .star1: "*"
            case .star2: "**"
            case .star3: "***"
            case .tilde2: "~~"
            case .under1: "_"
            case .under2: "__"
            case .under3: "___"
            }
        }

        func hasPrefix(_ shorter: InlineASCIIDelimiter) -> Bool {
            switch (self, shorter) {
            case (.star2, .star1), (.star3, .star1), (.star3, .star2),
                 (.under2, .under1), (.under3, .under1), (.under3, .under2):
                true
            default:
                false
            }
        }
    }

    private static func isASCIIWhitespaceByte(_ byte: UInt8) -> Bool {
        byte == 0x20 || (byte >= 0x09 && byte <= 0x0D)
    }

    private static func isASCIILetterOrNumberByte(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z")) ||
        (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) ||
        (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
    }

    private static func backtickRunLengthASCII(in bytes: UnsafeBufferPointer<UInt8>, at idx: Int) -> Int {
        var run = 0
        while idx + run < bytes.count, bytes[idx + run] == UInt8(ascii: "`") {
            run += 1
        }
        return run
    }

    private static func matchDelimiterASCII(
        in bytes: UnsafeBufferPointer<UInt8>,
        at idx: Int
    ) -> InlineASCIIDelimiter? {
        let b = bytes[idx]
        if b == UInt8(ascii: "*") {
            if idx + 2 < bytes.count, bytes[idx + 1] == UInt8(ascii: "*"), bytes[idx + 2] == UInt8(ascii: "*") {
                return .star3
            }
            if idx + 1 < bytes.count, bytes[idx + 1] == UInt8(ascii: "*") {
                return .star2
            }
            return .star1
        }
        if b == UInt8(ascii: "~"), idx + 1 < bytes.count, bytes[idx + 1] == UInt8(ascii: "~") {
            return .tilde2
        }
        if b == UInt8(ascii: "_") {
            if idx + 2 < bytes.count, bytes[idx + 1] == UInt8(ascii: "_"), bytes[idx + 2] == UInt8(ascii: "_") {
                return .under3
            }
            if idx + 1 < bytes.count, bytes[idx + 1] == UInt8(ascii: "_") {
                return .under2
            }
            return .under1
        }
        return nil
    }

    private static func repairTrailingInlineASCIISuffix(_ bytes: UnsafeBufferPointer<UInt8>) -> String {
        var openCodeBackticks: Int?
        var stack: [(token: InlineASCIIDelimiter, hasNonWhitespaceContent: Bool)] = []
        var openLinkParenDepth = 0
        var sawBracketOpen = false

        var idx = 0
        let count = bytes.count
        while idx < count {
            let b = bytes[idx]

            if let openRun = openCodeBackticks {
                if b == UInt8(ascii: "`") {
                    let run = backtickRunLengthASCII(in: bytes, at: idx)
                    if run == openRun {
                        openCodeBackticks = nil
                    }
                    idx += run
                } else {
                    idx += 1
                }
                continue
            }

            if b == UInt8(ascii: "\\") {
                if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += 2
                continue
            }

            if b == UInt8(ascii: "`") {
                let run = backtickRunLengthASCII(in: bytes, at: idx)
                openCodeBackticks = run
                if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += run
                continue
            }

            if b == UInt8(ascii: "[") {
                sawBracketOpen = true
            } else if b == UInt8(ascii: "]") {
                if sawBracketOpen, idx + 1 < count, bytes[idx + 1] == UInt8(ascii: "(") {
                    openLinkParenDepth += 1
                    sawBracketOpen = false
                    idx += 2
                    continue
                }
                sawBracketOpen = false
            } else if b == UInt8(ascii: "("), openLinkParenDepth > 0 {
                openLinkParenDepth += 1
            } else if b == UInt8(ascii: ")"), openLinkParenDepth > 0 {
                openLinkParenDepth -= 1
            }

            if openLinkParenDepth == 0, let token = matchDelimiterASCII(in: bytes, at: idx) {
                let prevByte: UInt8? = idx > 0 ? bytes[idx - 1] : nil
                let nextIdx = idx + token.length
                let nextByte: UInt8? = nextIdx < count ? bytes[nextIdx] : nil

                if let matchIdx = stack.lastIndex(where: { $0.token == token }) {
                    stack.removeSubrange(matchIdx...)
                } else if let last = stack.last, token.length > last.token.length, token.hasPrefix(last.token) {
                    stack.removeLast()
                    idx += last.token.length
                    continue
                } else if let nextByte,
                          !isASCIIWhitespaceByte(nextByte),
                          !(token.isUnderscore && (prevByte.map(isASCIILetterOrNumberByte) ?? false)) {
                    stack.append((token: token, hasNonWhitespaceContent: false))
                } else if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += token.length
                continue
            }

            if !isASCIIWhitespaceByte(b) {
                for sIdx in stack.indices {
                    stack[sIdx].hasNonWhitespaceContent = true
                }
            }
            idx += 1
        }

        var suffix = ""
        if let openRun = openCodeBackticks {
            if count > 0, bytes[count - 1] == UInt8(ascii: "`") {
                suffix += " "
            }
            suffix += String(repeating: "`", count: openRun)
        }
        if openLinkParenDepth > 0 {
            suffix += String(repeating: ")", count: openLinkParenDepth)
        }
        for item in stack.reversed() where item.hasNonWhitespaceContent {
            suffix += item.token.literal
        }
        return suffix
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
                return .init("___")
            }
            if idx + 1 < chars.count, chars[idx + 1] == "_" {
                return .init("__")
            }
            return .init("_")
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

    /// Pure-UTF8 fence scanner avoiding `Character` decoding across every line of fenced documents.
    private static func parseFence(_ line: Substring) -> FenceInfo? {
        let bytes = line.utf8
        var cursor = bytes.startIndex
        var leadingSpaces = 0
        while cursor < bytes.endIndex, bytes[cursor] == 0x20 {
            leadingSpaces += 1
            if leadingSpaces > 3 { return nil }
            cursor = bytes.index(after: cursor)
        }
        guard cursor < bytes.endIndex else { return nil }
        let firstByte = bytes[cursor]
        guard firstByte == UInt8(ascii: "`") || firstByte == UInt8(ascii: "~") else { return nil }
        var count = 0
        while cursor < bytes.endIndex, bytes[cursor] == firstByte {
            count += 1
            cursor = bytes.index(after: cursor)
        }
        guard count >= 3 else { return nil }
        var isClosing = true
        while cursor < bytes.endIndex {
            let b = bytes[cursor]
            if firstByte == UInt8(ascii: "`"), b == UInt8(ascii: "`") {
                return nil
            }
            if b != 0x20 && b != 0x09 && b != 0x0D {
                isClosing = false
            }
            cursor = bytes.index(after: cursor)
        }
        return FenceInfo(char: firstByte == UInt8(ascii: "`") ? "`" : "~", length: count, isClosing: isClosing)
    }
}
