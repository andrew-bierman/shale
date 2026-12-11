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
    /// Lists all task list items outside fenced code blocks.
    public static func parse(_ markdown: String) -> [TaskListItem] {
        var items: [TaskListItem] = []
        var activeFence: Character?
        var activeFenceLength = 0

        let lines = splitLines(markdown)
        for (lineIndex, lineInfo) in lines.enumerated() {
            let trimmed = lineInfo.content.drop(while: { $0 == " " || $0 == "\t" })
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

            if let match = matchTaskLine(lineInfo.content) {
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
        let lines = splitLines(markdown)
        let arrayIndex = lineNumber - 1
        guard arrayIndex >= 0 && arrayIndex < lines.count else {
            return markdown
        }

        var target = lines[arrayIndex]
        guard let match = matchTaskLine(target.content) else {
            return markdown
        }

        let replacement = match.isChecked ? " " : "x"
        target.content.replaceSubrange(match.stateRange, with: replacement)

        var rebuilt = ""
        rebuilt.reserveCapacity(markdown.count)
        for (idx, line) in lines.enumerated() {
            if idx == arrayIndex {
                rebuilt.append(target.content)
                rebuilt.append(target.lineEnding)
            } else {
                rebuilt.append(line.content)
                rebuilt.append(line.lineEnding)
            }
        }
        return rebuilt
    }

    private struct LineSlice {
        var content: String
        var lineEnding: String
    }

    private static func splitLines(_ text: String) -> [LineSlice] {
        var result: [LineSlice] = []
        var currentStart = text.startIndex
        var idx = text.startIndex

        while idx < text.endIndex {
            if text[idx] == "\r" {
                let next = text.index(after: idx)
                if next < text.endIndex && text[next] == "\n" {
                    result.append(LineSlice(content: String(text[currentStart..<idx]), lineEnding: "\r\n"))
                    idx = text.index(after: next)
                    currentStart = idx
                    continue
                }
            } else if text[idx] == "\n" {
                result.append(LineSlice(content: String(text[currentStart..<idx]), lineEnding: "\n"))
                idx = text.index(after: idx)
                currentStart = idx
                continue
            }
            idx = text.index(after: idx)
        }

        if currentStart < text.endIndex || text.isEmpty {
            result.append(LineSlice(content: String(text[currentStart..<text.endIndex]), lineEnding: ""))
        } else if text.hasSuffix("\n") || text.hasSuffix("\r\n") {
            result.append(LineSlice(content: "", lineEnding: ""))
        }

        return result
    }

    private struct TaskMatch {
        let isChecked: Bool
        let stateRange: Range<String.Index>
        let text: String
    }

    private static func matchTaskLine(_ line: String) -> TaskMatch? {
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
