import Foundation

/// Represents a GFM task list item in raw Markdown.
public struct TaskListItem: Identifiable, Hashable, Sendable {
    /// 0-based task index across the document.
    public let index: Int
    /// 1-based line number in the document.
    public let lineNumber: Int
    public let isChecked: Bool
    public let text: String

    public var id: Int { index }

    public init(index: Int, lineNumber: Int, isChecked: Bool, text: String) {
        self.index = index
        self.lineNumber = lineNumber
        self.isChecked = isChecked
        self.text = text
    }
}

/// Non-destructively inspects and toggles `- [ ]` / `- [x]` task list checkboxes in raw Markdown.
public enum TaskListEditor {
    private final class CachedTasks: NSObject {
        let items: [TaskListItem]
        init(_ items: [TaskListItem]) {
            self.items = items
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedTasks> = {
            let cache = NSCache<NSString, CachedTasks>()
            cache.countLimit = 64
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    /// Fast zero-allocation UTF-8 prefilter checking whether `[ ]`, `[x]`, or `[X]` appears anywhere.
    private static func containsTaskCheckbox(_ markdown: String) -> Bool {
        var state = 0 // 0 = idle, 1 = saw '[', 2 = saw state byte
        for byte in markdown.utf8 {
            switch state {
            case 0:
                if byte == 0x5B { state = 1 } // '['
            case 1:
                if byte == 0x20 || byte == 0x78 || byte == 0x58 { // ' ', 'x', 'X'
                    state = 2
                } else {
                    state = (byte == 0x5B) ? 1 : 0
                }
            default:
                if byte == 0x5D { return true } // ']'
                state = (byte == 0x5B) ? 1 : 0
            }
        }
        return false
    }

    /// Lists all task list items outside fenced code and HTML comment blocks.
    public static func parse(_ markdown: String) -> [TaskListItem] {
        guard !markdown.isEmpty, containsTaskCheckbox(markdown) else { return [] }
        let key = markdown as NSString
        if let cached = sharedCache.cache.object(forKey: key) {
            return cached.items
        }
        let items = parseUncached(markdown)
        sharedCache.cache.setObject(CachedTasks(items), forKey: key, cost: markdown.utf8.count)
        return items
    }

    private static func parseUncached(_ markdown: String) -> [TaskListItem] {
        var items: [TaskListItem] = []
        var activeFence: Character?
        var activeFenceLength = 0
        var comment = HTMLCommentBlock()

        forEachLine(in: markdown) { lineIndex, line in
            if activeFence == nil, comment.consume(line) { return }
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
                return
            }

            if activeFence != nil {
                return
            }

            if let match = matchTaskLine(line) {
                items.append(
                    TaskListItem(
                        index: items.count,
                        lineNumber: lineIndex + 1,
                        isChecked: match.isChecked,
                        text: match.text
                    )
                )
            }
        }

        return items
    }

    /// Toggles the task item at the 0-based `index`, preserving all surrounding formatting and line endings.
    public static func toggleTask(in markdown: String, at index: Int) -> String {
        guard index >= 0 else { return markdown }
        let items = parse(markdown)
        guard index < items.count else { return markdown }
        return toggleTask(in: markdown, onLine: items[index].lineNumber)
    }

    /// Toggles the task item on the 1-based `lineNumber`, preserving indentation, marker, and line endings.
    public static func toggleTask(in markdown: String, onLine lineNumber: Int) -> String {
        guard let match = taskMatch(in: markdown, onLine: lineNumber) else {
            return markdown
        }

        var result = markdown
        result.replaceSubrange(match.stateRange, with: match.isChecked ? " " : "x")
        return result
    }

    /// Returns the UTF-16 range of the checkbox state on a 1-based Markdown line.
    public static func taskStateRange(in markdown: String, onLine lineNumber: Int) -> NSRange? {
        guard let match = taskMatch(in: markdown, onLine: lineNumber) else { return nil }
        return NSRange(match.stateRange, in: markdown)
    }

    /// Resolves a preview click after the native editor may have committed new text.
    public static func taskStateRange(
        for task: TaskListItem, renderedIn original: String, current: String
    ) -> NSRange? {
        if original.utf8.elementsEqual(current.utf8) {
            return taskStateRange(in: current, onLine: task.lineNumber)
        }

        guard uniqueTask(titled: task.text, in: original) == task,
              let currentTask = uniqueTask(titled: task.text, in: current),
              let originalLine = lineSlice(in: original, onLine: task.lineNumber),
              let currentLine = lineSlice(in: current, onLine: currentTask.lineNumber) else { return nil }

        // Verify that the whole row is part of an unchanged prefix or suffix.
        let unchangedPrefix = original[..<originalLine.endIndex].utf8
            .elementsEqual(current[..<currentLine.endIndex].utf8)
        let unchangedSuffix = original[originalLine.startIndex...].utf8
            .elementsEqual(current[currentLine.startIndex...].utf8)
        guard unchangedPrefix || unchangedSuffix else { return nil }
        return taskStateRange(in: current, onLine: currentTask.lineNumber)
    }

    private static func uniqueTask(titled title: String, in markdown: String) -> TaskListItem? {
        var found: TaskListItem?
        for item in parse(markdown) where item.text == title {
            if found != nil { return nil }
            found = item
        }
        return found
    }

    private static func hasParsedTask(onLine lineNumber: Int, in items: [TaskListItem]) -> Bool {
        var low = 0
        var high = items.count
        while low < high {
            let mid = low + (high - low) / 2
            let midLine = items[mid].lineNumber
            if midLine == lineNumber {
                return true
            } else if midLine < lineNumber {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return false
    }

    private static func taskMatch(in markdown: String, onLine lineNumber: Int) -> TaskMatch? {
        guard lineNumber > 0 else { return nil }
        // A checkbox-shaped line inside fenced code or an HTML comment is not a task.
        guard hasParsedTask(onLine: lineNumber, in: parse(markdown)),
              let line = lineSlice(in: markdown, onLine: lineNumber) else { return nil }
        return matchTaskLine(line)
    }

    /// Streams LF and CRLF lines in-place without allocating a `[Substring]` array.
    private static func forEachLine(in text: String, _ body: (Int, Substring) -> Void) {
        let bytes = text.utf8
        var start = bytes.startIndex
        var cursor = start
        var lineIndex = 0
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                let end: String.Index
                if cursor > start {
                    let prev = bytes.index(before: cursor)
                    end = bytes[prev] == 0x0D ? prev : cursor
                } else {
                    end = cursor
                }
                body(lineIndex, text[start..<end])
                lineIndex += 1
                cursor = bytes.index(after: cursor)
                start = cursor
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        body(lineIndex, text[start..<bytes.endIndex])
    }

    /// Returns the 1-based LF/CRLF line slice without allocating an array of surrounding lines.
    private static func lineSlice(in text: String, onLine targetLine: Int) -> Substring? {
        guard targetLine > 0 else { return nil }
        let bytes = text.utf8
        var start = bytes.startIndex
        var cursor = start
        var currentLine = 1
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                if currentLine == targetLine {
                    let end: String.Index
                    if cursor > start {
                        let prev = bytes.index(before: cursor)
                        end = bytes[prev] == 0x0D ? prev : cursor
                    } else {
                        end = cursor
                    }
                    return text[start..<end]
                }
                currentLine += 1
                cursor = bytes.index(after: cursor)
                start = cursor
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        return currentLine == targetLine ? text[start..<bytes.endIndex] : nil
    }

    private struct TaskMatch {
        let isChecked: Bool
        let stateRange: Range<String.Index>
        let text: String
    }

    private static func trimHorizontalWhitespace(_ slice: Substring) -> Substring {
        var start = slice.startIndex
        var end = slice.endIndex
        while start < end {
            let scalar = slice[start].unicodeScalars.first!
            if scalar == " " || scalar == "\t" || (scalar.value >= 0x80 && CharacterSet.whitespaces.contains(scalar)) {
                start = slice.index(after: start)
            } else {
                break
            }
        }
        while end > start {
            let prev = slice.index(before: end)
            let scalar = slice[prev].unicodeScalars.last!
            if scalar == " " || scalar == "\t" || (scalar.value >= 0x80 && CharacterSet.whitespaces.contains(scalar)) {
                end = prev
            } else {
                break
            }
        }
        return slice[start..<end]
    }

    private static func matchTaskLine(_ line: Substring) -> TaskMatch? {
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }

        guard idx < line.endIndex else { return nil }
        let marker = line[idx]
        guard marker == "-" || marker == "*" || marker == "+" else {
            return nil
        }
        idx = line.index(after: idx)

        guard idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") else {
            return nil
        }
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }

        guard idx < line.endIndex && line[idx] == "[" else { return nil }
        let stateStart = line.index(after: idx)
        guard stateStart < line.endIndex else { return nil }
        let stateChar = line[stateStart]
        guard stateChar == " " || stateChar == "x" || stateChar == "X" else {
            return nil
        }
        let stateEnd = line.index(after: stateStart)
        guard stateEnd < line.endIndex && line[stateEnd] == "]" else {
            return nil
        }
        let afterBracket = line.index(after: stateEnd)
        guard afterBracket < line.endIndex && (line[afterBracket] == " " || line[afterBracket] == "\t") else {
            return nil
        }

        let text = String(trimHorizontalWhitespace(line[afterBracket...]))
        return TaskMatch(
            isChecked: stateChar == "x" || stateChar == "X",
            stateRange: stateStart..<stateEnd,
            text: text
        )
    }

    private static func parseFence(_ trimmed: Substring) -> (char: Character, length: Int, isClosing: Bool)? {
        guard let first = trimmed.first, first == "`" || first == "~" else {
            return nil
        }
        var count = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && trimmed[idx] == first {
            count += 1
            idx = trimmed.index(after: idx)
        }
        guard count >= 3 else { return nil }
        let rest = trimHorizontalWhitespace(trimmed[idx...])
        if first == "`" && rest.utf8.contains(UInt8(ascii: "`")) {
            return nil
        }
        return (first, count, rest.isEmpty)
    }
}
