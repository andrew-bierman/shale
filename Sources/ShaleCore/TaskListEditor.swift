import Foundation

/// Represents a GFM task list item in raw Markdown.
public struct TaskListItem: Identifiable, Hashable, Sendable {
    /// 0-based task index across the document.
    public let index: Int
    /// 1-based line number in the document.
    public let lineNumber: Int
    public let isChecked: Bool
    public let text: String
    /// Expanded leading indentation width in columns (space = 1, tab = 4-column tab stop).
    public let indentColumns: Int

    public var id: Int { index }

    /// Logical nesting depth assuming standard 2-space list indentation (`0` for top-level tasks).
    public var nestingDepth: Int { indentColumns / 2 }

    public init(index: Int, lineNumber: Int, isChecked: Bool, text: String, indentColumns: Int = 0) {
        self.index = index
        self.lineNumber = lineNumber
        self.isChecked = isChecked
        self.text = text
        self.indentColumns = max(0, indentColumns)
    }
}

/// Summary of checked vs. remaining task list items across a Markdown document.
public struct TaskListProgress: Equatable, Sendable {
    public let total: Int
    public let completed: Int

    public var remaining: Int { max(0, total - completed) }
    public var fractionCompleted: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    public init(total: Int, completed: Int) {
        self.total = max(0, total)
        self.completed = min(max(0, completed), max(0, total))
    }
}

/// Non-destructively inspects, toggles, batch-updates, nests, and archives `- [ ]` / `- [x]` task list checkboxes in raw Markdown.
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

    /// Computes aggregate task completion progress across the document.
    public static func progress(in markdown: String) -> TaskListProgress {
        let items = parse(markdown)
        let completed = items.reduce(0) { $0 + ($1.isChecked ? 1 : 0) }
        return TaskListProgress(total: items.count, completed: completed)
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
                        text: match.text,
                        indentColumns: match.indentColumns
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

    // MARK: - Batch Task Operations

    /// Sets every parsed task checkbox outside fenced code and HTML comments to `checked` in a single pass.
    public static func setAllTasks(in markdown: String, checked: Bool) -> String {
        let items = parse(markdown)
        guard !items.isEmpty else { return markdown }
        let targetLines = Set(items.filter { $0.isChecked != checked }.map(\.lineNumber))
        guard !targetLines.isEmpty else { return markdown }
        return rewriteTaskStates(in: markdown, statesByLine: Dictionary(uniqueKeysWithValues: targetLines.map { ($0, checked) }))
    }

    /// Sets task checkboxes on the specified 1-based `lineNumbers` (ignoring fenced code and HTML comments) to `checked`.
    public static func setTasks(in markdown: String, onLines lineNumbers: Set<Int>, checked: Bool) -> String {
        guard !lineNumbers.isEmpty else { return markdown }
        let items = parse(markdown)
        guard !items.isEmpty else { return markdown }
        var updates: [Int: Bool] = [:]
        for item in items where lineNumbers.contains(item.lineNumber) && item.isChecked != checked {
            updates[item.lineNumber] = checked
        }
        guard !updates.isEmpty else { return markdown }
        return rewriteTaskStates(in: markdown, statesByLine: updates)
    }

    /// Sets task checkboxes within the inclusive 1-based `lineRange` (ignoring fenced code and HTML comments) to `checked`.
    public static func setTasks(in markdown: String, inLineRange lineRange: ClosedRange<Int>, checked: Bool) -> String {
        let items = parse(markdown)
        guard !items.isEmpty else { return markdown }
        var updates: [Int: Bool] = [:]
        for item in items where lineRange.contains(item.lineNumber) && item.isChecked != checked {
            updates[item.lineNumber] = checked
        }
        guard !updates.isEmpty else { return markdown }
        return rewriteTaskStates(in: markdown, statesByLine: updates)
    }

    // MARK: - Subtask Hierarchy Operations

    /// Returns all descendant subtasks nested underneath the task at 0-based `parentIndex`, stopping at
    /// the next sibling/ancestor task or unindented section heading.
    public static func subtasks(ofParentAt parentIndex: Int, in markdown: String) -> [TaskListItem] {
        let items = parse(markdown)
        guard parentIndex >= 0, parentIndex < items.count else { return [] }
        let range = descendantIndexRange(ofParentAt: parentIndex, in: items, markdown: markdown)
        return Array(items[range])
    }

    /// Toggles the task at 0-based `index` and cascades its new checked/unchecked state to all descendant subtasks.
    public static func toggleTaskCascading(in markdown: String, at index: Int) -> String {
        let items = parse(markdown)
        guard index >= 0, index < items.count else { return markdown }
        let targetState = !items[index].isChecked
        let descRange = descendantIndexRange(ofParentAt: index, in: items, markdown: markdown)
        var updates: [Int: Bool] = [items[index].lineNumber: targetState]
        for childIdx in descRange where items[childIdx].isChecked != targetState {
            updates[items[childIdx].lineNumber] = targetState
        }
        return rewriteTaskStates(in: markdown, statesByLine: updates)
    }

    /// Toggles the task at 0-based `index`, cascades its new state to descendants, and synchronizes
    /// ancestor parent tasks so a parent is checked iff all of its descendants are checked.
    public static func toggleTaskSyncingHierarchy(in markdown: String, at index: Int) -> String {
        let items = parse(markdown)
        guard index >= 0, index < items.count else { return markdown }
        var simulatedStates = items.map(\.isChecked)
        let targetState = !simulatedStates[index]
        simulatedStates[index] = targetState

        let descRange = descendantIndexRange(ofParentAt: index, in: items, markdown: markdown)
        for childIdx in descRange {
            simulatedStates[childIdx] = targetState
        }

        // Walk earlier tasks in reverse so inner parents resolve before outer grandparents.
        if index > 0 {
            for candidateParent in stride(from: index - 1, through: 0, by: -1) {
                let candidateDescendants = descendantIndexRange(ofParentAt: candidateParent, in: items, markdown: markdown)
                guard candidateDescendants.contains(index) else { continue }
                let allChildrenChecked = candidateDescendants.allSatisfy { simulatedStates[$0] }
                simulatedStates[candidateParent] = allChildrenChecked
            }
        }

        var updates: [Int: Bool] = [:]
        for (idx, item) in items.enumerated() where simulatedStates[idx] != item.isChecked {
            updates[item.lineNumber] = simulatedStates[idx]
        }
        guard !updates.isEmpty else { return markdown }
        return rewriteTaskStates(in: markdown, statesByLine: updates)
    }

    /// Appends a new unchecked subtask indented underneath the task at 0-based `parentIndex`,
    /// preserving the parent's list marker (`-`, `*`, or `+`) and document LF/CRLF line endings.
    public static func addSubtask(
        _ title: String,
        underParentAt parentIndex: Int,
        in markdown: String,
        indentSpaces: Int = 2
    ) -> String {
        let cleanTitle = trimHorizontalWhitespace(title[...])
        guard !cleanTitle.isEmpty else { return markdown }
        let items = parse(markdown)
        guard parentIndex >= 0, parentIndex < items.count else { return markdown }

        let parent = items[parentIndex]
        let descRange = descendantIndexRange(ofParentAt: parentIndex, in: items, markdown: markdown)
        let insertAfterLine = descRange.isEmpty ? parent.lineNumber : items[descRange.upperBound - 1].lineNumber
        guard let parentLine = lineSlice(in: markdown, onLine: parent.lineNumber),
              let parentMatch = matchTaskLine(parentLine) else {
            return markdown
        }

        let extraIndent = String(repeating: " ", count: max(2, indentSpaces))
        let childLine = "\(parentMatch.leadingWhitespace)\(extraIndent)\(parentMatch.marker) [ ] \(cleanTitle)"
        let newline = containsCRLF(markdown) ? "\r\n" : "\n"

        var output = ""
        output.reserveCapacity(markdown.utf8.count + childLine.utf8.count + 2)
        let records = splitDocumentRecords(markdown)
        for (idx, record) in records.enumerated() {
            output.append(contentsOf: record.content)
            let lineNum = idx + 1
            if lineNum == insertAfterLine {
                if record.ending.isEmpty {
                    output.append(newline)
                    output.append(childLine)
                } else {
                    output.append(contentsOf: record.ending)
                    output.append(childLine)
                    output.append(contentsOf: record.ending)
                }
            } else {
                output.append(contentsOf: record.ending)
            }
        }
        return output
    }

    // MARK: - Archive Completed Tasks

    /// Moves completed root task blocks (whose subtasks, if any, are all completed) into `sectionHeading`
    /// at the bottom of the document, preserving indentation, fenced code blocks, HTML comments, and LF/CRLF line endings.
    ///
    /// Tasks already located inside `sectionHeading` remain untouched and are never duplicated.
    public static func archiveCompletedTasks(
        in markdown: String,
        sectionHeading: String = "## Completed"
    ) -> String {
        let items = parse(markdown)
        guard items.contains(where: \.isChecked) else { return markdown }

        let normalizedHeading = trimHorizontalWhitespace(sectionHeading[...])
        guard !normalizedHeading.isEmpty else { return markdown }

        let records = splitDocumentRecords(markdown)
        let headingLevel = atxHeadingLevel(of: normalizedHeading)

        // Locate an existing archive section outside fences/comments so we never re-archive items already inside it.
        var archiveStartLine: Int?
        var archiveEndLine = records.count
        do {
            var activeFence: Character?
            var activeFenceLength = 0
            var comment = HTMLCommentBlock()
            for (idx, record) in records.enumerated() {
                let line = record.content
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
                if activeFence != nil { continue }

                let lineNumber = idx + 1
                if archiveStartLine == nil {
                    if trimHorizontalWhitespace(line) == normalizedHeading {
                        archiveStartLine = lineNumber
                    }
                } else if let level = atxHeadingLevel(of: trimmed),
                          let targetLevel = headingLevel,
                          level <= targetLevel {
                    archiveEndLine = lineNumber - 1
                    break
                }
            }
        }

        // Identify completed top-level task subtrees outside the archive section.
        var archivedLineSet: Set<Int> = []
        var archivedLinesInOrder: [String] = []
        var cursor = 0
        while cursor < items.count {
            let item = items[cursor]
            let descRange = descendantIndexRange(ofParentAt: cursor, in: items, markdown: markdown)
            let nextCursor = descRange.isEmpty ? (cursor + 1) : descRange.upperBound

            let inArchiveSection: Bool
            if let start = archiveStartLine {
                inArchiveSection = (item.lineNumber >= start && item.lineNumber <= archiveEndLine)
            } else {
                inArchiveSection = false
            }

            if !inArchiveSection, item.isChecked {
                let allDescendantsChecked = descRange.allSatisfy { items[$0].isChecked }
                if allDescendantsChecked {
                    archivedLineSet.insert(item.lineNumber)
                    archivedLinesInOrder.append(String(records[item.lineNumber - 1].content))
                    for childIdx in descRange {
                        let childLine = items[childIdx].lineNumber
                        archivedLineSet.insert(childLine)
                        archivedLinesInOrder.append(String(records[childLine - 1].content))
                    }
                }
            }
            cursor = nextCursor
        }

        guard !archivedLinesInOrder.isEmpty else { return markdown }

        let newline = containsCRLF(markdown) ? "\r\n" : "\n"
        let hadTrailingNewline = !(records.last?.ending.isEmpty ?? true)

        if let existingStart = archiveStartLine {
            // Rebuild lines keeping remaining non-archived lines and inserting archived lines at the end of the existing archive section.
            var keptLines: [String] = []
            keptLines.reserveCapacity(records.count)

            // Trim trailing blank lines inside the existing archive section before appending new archived items.
            var insertBeforeOriginalLine = archiveEndLine + 1
            while insertBeforeOriginalLine - 1 > existingStart {
                let candidateLine = records[insertBeforeOriginalLine - 2].content
                if trimHorizontalWhitespace(candidateLine).isEmpty {
                    insertBeforeOriginalLine -= 1
                } else {
                    break
                }
            }

            var inserted = false
            var removedSinceLastKept = false
            for (idx, record) in records.enumerated() {
                let lineNumber = idx + 1
                if lineNumber == insertBeforeOriginalLine && !inserted {
                    keptLines.append(contentsOf: archivedLinesInOrder)
                    inserted = true
                    removedSinceLastKept = false
                }
                if archivedLineSet.contains(lineNumber) {
                    removedSinceLastKept = true
                    continue
                }
                // Drop a trailing empty phantom record produced by a trailing newline.
                if idx == records.count - 1 && record.content.isEmpty && record.ending.isEmpty && hadTrailingNewline {
                    continue
                }
                let isBlankLine = trimHorizontalWhitespace(record.content).isEmpty
                if isBlankLine, removedSinceLastKept, let prev = keptLines.last, trimHorizontalWhitespace(prev[...]).isEmpty {
                    continue
                }
                keptLines.append(String(record.content))
                removedSinceLastKept = false
            }
            if !inserted {
                keptLines.append(contentsOf: archivedLinesInOrder)
            }

            var joined = keptLines.joined(separator: newline)
            if hadTrailingNewline {
                joined.append(newline)
            }
            return joined
        } else {
            var keptLines: [String] = []
            keptLines.reserveCapacity(records.count + archivedLinesInOrder.count + 2)
            for (idx, record) in records.enumerated() {
                let lineNumber = idx + 1
                if archivedLineSet.contains(lineNumber) { continue }
                if idx == records.count - 1 && record.content.isEmpty && record.ending.isEmpty && hadTrailingNewline {
                    continue
                }
                keptLines.append(String(record.content))
            }
            while let last = keptLines.last, trimHorizontalWhitespace(last[...]).isEmpty {
                keptLines.removeLast()
            }
            if !keptLines.isEmpty {
                keptLines.append("")
            }
            keptLines.append(String(normalizedHeading))
            keptLines.append(contentsOf: archivedLinesInOrder)

            var joined = keptLines.joined(separator: newline)
            if hadTrailingNewline {
                joined.append(newline)
            }
            return joined
        }
    }

    // MARK: - Range & Structural Helpers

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

    private static func descendantIndexRange(
        ofParentAt parentIndex: Int,
        in items: [TaskListItem],
        markdown: String
    ) -> Range<Int> {
        let parent = items[parentIndex]
        var endIdx = parentIndex + 1
        var previousLine = parent.lineNumber
        while endIdx < items.count {
            let candidate = items[endIdx]
            guard candidate.indentColumns > parent.indentColumns else { break }
            // Stop if a non-indented ATX section heading separates the parent from a later indented list.
            if hasTopLevelSectionBreak(in: markdown, betweenLine: previousLine, andLine: candidate.lineNumber) {
                break
            }
            previousLine = candidate.lineNumber
            endIdx += 1
        }
        return (parentIndex + 1)..<endIdx
    }

    private static func hasTopLevelSectionBreak(
        in markdown: String,
        betweenLine startLine: Int,
        andLine endLine: Int
    ) -> Bool {
        guard endLine > startLine + 1 else { return false }
        var foundBreak = false
        var activeFence: Character?
        var activeFenceLength = 0
        forEachLine(in: markdown) { idx, line in
            let lineNum = idx + 1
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
            guard activeFence == nil, lineNum > startLine, lineNum < endLine else { return }
            if atxHeadingLevel(of: line) != nil {
                foundBreak = true
            }
        }
        return foundBreak
    }

    private static func atxHeadingLevel(of line: Substring) -> Int? {
        var cursor = line.startIndex
        var hashes = 0
        while cursor < line.endIndex, line[cursor] == "#", hashes < 7 {
            hashes += 1
            cursor = line.index(after: cursor)
        }
        guard (1...6).contains(hashes) else { return nil }
        if cursor == line.endIndex || line[cursor] == " " || line[cursor] == "\t" {
            return hashes
        }
        return nil
    }

    private static func rewriteTaskStates(in markdown: String, statesByLine: [Int: Bool]) -> String {
        guard !statesByLine.isEmpty else { return markdown }
        var output = ""
        output.reserveCapacity(markdown.utf8.count)
        let records = splitDocumentRecords(markdown)
        for (idx, record) in records.enumerated() {
            let lineNum = idx + 1
            if let desired = statesByLine[lineNum],
               let match = matchTaskLine(record.content) {
                output.append(contentsOf: markdown[record.content.startIndex..<match.stateRange.lowerBound])
                output.append(desired ? "x" : " ")
                output.append(contentsOf: markdown[match.stateRange.upperBound..<record.content.endIndex])
                output.append(contentsOf: record.ending)
            } else {
                output.append(contentsOf: record.content)
                output.append(contentsOf: record.ending)
            }
        }
        return output
    }

    private struct LineRecord {
        let content: Substring
        let ending: Substring
    }

    private static func splitDocumentRecords(_ text: String) -> [LineRecord] {
        var records: [LineRecord] = []
        let bytes = text.utf8
        var start = bytes.startIndex
        var cursor = start
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                let next = bytes.index(after: cursor)
                let contentEnd: String.Index
                if cursor > start {
                    let prev = bytes.index(before: cursor)
                    contentEnd = bytes[prev] == 0x0D ? prev : cursor
                } else {
                    contentEnd = cursor
                }
                records.append(LineRecord(content: text[start..<contentEnd], ending: text[contentEnd..<next]))
                cursor = next
                start = cursor
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        if start < bytes.endIndex || records.isEmpty {
            records.append(LineRecord(content: text[start..<bytes.endIndex], ending: text[bytes.endIndex..<bytes.endIndex]))
        }
        return records
    }

    private static func containsCRLF(_ source: String) -> Bool {
        var sawCR = false
        for byte in source.utf8 {
            if byte == 0x0A && sawCR { return true }
            sawCR = byte == 0x0D
        }
        return false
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
        let indentColumns: Int
        let leadingWhitespace: Substring
        let marker: Character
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
        var columns = 0
        while idx < line.endIndex {
            if line[idx] == " " {
                columns += 1
                idx = line.index(after: idx)
            } else if line[idx] == "\t" {
                columns = (columns / 4 + 1) * 4
                idx = line.index(after: idx)
            } else {
                break
            }
        }
        let leadingWhitespace = line[line.startIndex..<idx]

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
            text: text,
            indentColumns: columns,
            leadingWhitespace: leadingWhitespace,
            marker: marker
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
