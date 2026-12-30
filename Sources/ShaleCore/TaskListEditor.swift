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

        let lines = splitLines(markdown)
        for (lineIndex, line) in lines.enumerated() {
            if activeFence == nil, comment.consume(line) { continue }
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
                continue
            }

            if activeFence != nil {
                continue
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
              let currentTask = uniqueTask(titled: task.text, in: current) else { return nil }

        // Verify that the whole row is part of an unchanged prefix or suffix.
        let originalLine = splitLines(original)[task.lineNumber - 1]
        let currentLine = splitLines(current)[currentTask.lineNumber - 1]
        let unchangedPrefix = original[..<originalLine.endIndex].utf8
            .elementsEqual(current[..<currentLine.endIndex].utf8)
        let unchangedSuffix = original[originalLine.startIndex...].utf8
            .elementsEqual(current[currentLine.startIndex...].utf8)
        guard unchangedPrefix || unchangedSuffix else { return nil }
        return taskStateRange(in: current, onLine: currentTask.lineNumber)
    }

    private static func uniqueTask(titled title: String, in markdown: String) -> TaskListItem? {
        let matches = parse(markdown).filter { $0.text == title }
        return matches.count == 1 ? matches.first : nil
    }

    private static func taskMatch(in markdown: String, onLine lineNumber: Int) -> TaskMatch? {
        guard lineNumber > 0 else { return nil }
        let lines = splitLines(markdown)
        guard lineNumber <= lines.count else { return nil }
        // A checkbox-shaped line inside fenced code or an HTML comment is not a task.
        guard parse(markdown).contains(where: { $0.lineNumber == lineNumber }) else { return nil }
        return matchTaskLine(lines[lineNumber - 1])
    }

    private static func splitLines(_ text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
    }

    private struct TaskMatch {
        let isChecked: Bool
        let stateRange: Range<String.Index>
        let text: String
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

        let text = String(line[afterBracket...]).trimmingCharacters(in: .whitespaces)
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
        let rest = trimmed[idx...].trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") {
            return nil
        }
        return (first, count, rest.isEmpty)
    }
}
