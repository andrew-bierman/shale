import Foundation

/// Render-time preprocessor (inspired by Streamdown's Remend) that temporarily closes
/// unterminated Markdown syntax in streaming or in-progress text without mutating source files.
public enum MarkdownStreamRepair {
    public static func repair(_ markdown: String) -> String {
        guard !markdown.isEmpty else { return markdown }

        if let closedFence = closeTrailingCodeFenceIfNeeded(markdown) {
            return closedFence
        }

        if let closedMath = closeTrailingDisplayMathIfNeeded(markdown) {
            return closedMath
        }

        return repairTrailingLineInlineSyntax(markdown)
    }

    private static func closeTrailingCodeFenceIfNeeded(_ markdown: String) -> String? {
        let lines = markdown.components(separatedBy: "\n")
        var activeFence: Character?
        var activeFenceLength = 0

        for line in lines {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let fence = parseFence(trimmed) {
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
        return markdown + (markdown.hasSuffix("\n") ? closing : "\n" + closing)
    }

    private static func closeTrailingDisplayMathIfNeeded(_ markdown: String) -> String? {
        let lines = markdown.components(separatedBy: "\n")
        var activeFence: Character?
        var activeFenceLength = 0
        var dollarPairCount = 0

        for line in lines {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let fence = parseFence(trimmed) {
                if let current = activeFence {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        activeFence = nil
                        activeFenceLength = 0
                    }
                    continue
                } else {
                    activeFence = fence.char
                    activeFenceLength = fence.length
                    continue
                }
            }
            if activeFence != nil { continue }

            let chars = Array(line)
            var idx = 0
            while idx < chars.count {
                if chars[idx] == "\\" {
                    idx += 2
                    continue
                }
                if chars[idx] == "$", idx + 1 < chars.count, chars[idx + 1] == "$" {
                    dollarPairCount += 1
                    idx += 2
                    continue
                }
                idx += 1
            }
        }

        guard dollarPairCount % 2 == 1 else { return nil }
        return markdown + (markdown.hasSuffix("\n") ? "$$" : "\n$$")
    }

    private static func repairTrailingLineInlineSyntax(_ markdown: String) -> String {
        let lastNewline = markdown.lastIndex(of: "\n")
        let lastLineStart = lastNewline.map { markdown.index(after: $0) } ?? markdown.startIndex
        let lastLine = String(markdown[lastLineStart...])
        guard !lastLine.isEmpty else { return markdown }
        if parseFence(lastLine.drop(while: { $0 == " " || $0 == "\t" })) != nil {
            return markdown
        }

        let scanStart = skipLeadingBlockPrefix(in: lastLine)
        let chars = Array(lastLine[scanStart...])
        guard !chars.isEmpty else { return markdown }

        var openCodeBackticks: Int?
        var stack: [(token: String, hasNonWhitespaceContent: Bool)] = []
        var openLinkParen = false
        var sawBracketOpen = false

        var idx = 0
        while idx < chars.count {
            let ch = chars[idx]

            if ch == "\\" {
                if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += 2
                continue
            }

            if ch == "`" {
                var run = 0
                while idx + run < chars.count, chars[idx + run] == "`" {
                    run += 1
                }
                if let openRun = openCodeBackticks {
                    if run == openRun {
                        openCodeBackticks = nil
                    }
                } else {
                    openCodeBackticks = run
                }
                if let last = stack.indices.last {
                    stack[last].hasNonWhitespaceContent = true
                }
                idx += run
                continue
            }

            if openCodeBackticks != nil {
                idx += 1
                continue
            }

            if ch == "[" {
                sawBracketOpen = true
            } else if ch == "]", sawBracketOpen, idx + 1 < chars.count, chars[idx + 1] == "(" {
                openLinkParen = true
                sawBracketOpen = false
                idx += 2
                continue
            } else if ch == ")", openLinkParen {
                openLinkParen = false
            }

            if let token = matchDelimiter(in: chars, at: idx) {
                let prevChar: Character? = idx > 0 ? chars[idx - 1] : nil
                let nextIndex = idx + token.count
                let nextChar: Character? = nextIndex < chars.count ? chars[nextIndex] : nil

                if let matchIdx = stack.lastIndex(where: { $0.token == token }) {
                    // Close matching delimiter if not immediately adjacent to opener
                    stack.removeSubrange(matchIdx...)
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
            suffix += String(repeating: "`", count: openRun)
        } else {
            if openLinkParen {
                suffix += ")"
            }
            for item in stack.reversed() where item.hasNonWhitespaceContent {
                suffix += item.token
            }
        }

        return suffix.isEmpty ? markdown : markdown + suffix
    }

    private static func skipLeadingBlockPrefix(in line: String) -> String.Index {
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
                return line.index(after: next)
            }
        }
        return idx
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
            return "_"
        }
        return nil
    }

    private static func isValidOpener(token: String, prevChar: Character?, nextChar: Character?) -> Bool {
        guard let nextChar, !nextChar.isWhitespace else { return false }
        if token == "_" {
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

    private static func parseFence(_ trimmedLeading: Substring) -> FenceInfo? {
        guard let first = trimmedLeading.first, first == "`" || first == "~" else { return nil }
        let count = trimmedLeading.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let rest = trimmedLeading.dropFirst(count)
        let isClosing = rest.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
        return FenceInfo(char: first, length: count, isClosing: isClosing)
    }
}
