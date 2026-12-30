import Foundation

/// A single interactive GFM task list row extracted for inline SwiftUI preview rendering.
public struct PreviewTaskRow: Identifiable, Equatable, Sendable {
    public let index: Int
    public let lineNumber: Int
    public let isChecked: Bool
    public let text: String
    public let indentLevel: Int

    public var id: Int { index }

    public init(index: Int, lineNumber: Int, isChecked: Bool, text: String, indentLevel: Int) {
        self.index = index
        self.lineNumber = lineNumber
        self.isChecked = isChecked
        self.text = text
        self.indentLevel = indentLevel
    }
}

/// A contiguous segment within a heading section of a Markdown preview.
public enum PreviewSegment: Equatable, Sendable {
    case markdown(String)
    case taskList([PreviewTaskRow])
    case alert(GitHubAlert)
    case mermaid(body: String, source: String)
}

/// A heading-anchored section containing an optional collapsible heading and ordered preview segments.
public struct PreviewSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let anchorID: String
    public let heading: OutlineHeading?
    public let headingMarkdown: String?
    public let segments: [PreviewSegment]

    public init(
        id: String,
        anchorID: String,
        heading: OutlineHeading? = nil,
        headingMarkdown: String? = nil,
        segments: [PreviewSegment]
    ) {
        self.id = id
        self.anchorID = anchorID
        self.heading = heading
        self.headingMarkdown = headingMarkdown
        self.segments = segments
    }
}

/// Splits Markdown into heading-anchored sections and separates inline task lists, GitHub alerts,
/// and Mermaid diagrams so SwiftUI can render all elements natively in document order.
/// YAML front matter becomes a fenced `yaml` code block.
public enum PreviewSegmenter {
    private static let maxCachedBytes = 2 * 1024 * 1024

    private final class SectionCacheKey: NSObject {
        let markdown: String
        let headings: [OutlineHeading]
        private let cachedHash: Int

        init(markdown: String, headings: [OutlineHeading]) {
            self.markdown = markdown
            self.headings = headings
            var hasher = Hasher()
            hasher.combine(markdown)
            hasher.combine(headings)
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? SectionCacheKey else { return false }
            if self === other { return true }
            return cachedHash == other.cachedHash
                && headings == other.headings
                && markdown == other.markdown
        }
    }

    private final class CachedSections: NSObject {
        let sections: [PreviewSection]
        init(_ sections: [PreviewSection]) {
            self.sections = sections
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<SectionCacheKey, CachedSections> = {
            let cache = NSCache<SectionCacheKey, CachedSections>()
            cache.countLimit = 32
            cache.totalCostLimit = 8 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    public static func sections(markdown: String, headings: [OutlineHeading]) -> [PreviewSection] {
        let byteCount = markdown.utf8.count
        let cacheKey = byteCount <= maxCachedBytes ? SectionCacheKey(markdown: markdown, headings: headings) : nil
        if let cacheKey, let cached = sharedCache.cache.object(forKey: cacheKey) {
            return cached.sections
        }

        let hasOpenBracket = markdown.utf8.contains(UInt8(ascii: "["))
        let tasks = hasOpenBracket ? TaskListEditor.parse(markdown) : []
        let alerts = (hasOpenBracket && markdown.utf8.contains(UInt8(ascii: ">")))
            ? AlertParser.parse(markdown)
            : []
        let lines = splitNewlines(markdown)

        let computed: [PreviewSection]
        if headings.isEmpty {
            let segs = segmentLines(
                lines[...],
                startLineNumber: 1,
                tasks: tasks,
                alerts: alerts
            )
            computed = [PreviewSection(id: "root", anchorID: "root", segments: segs)]
        } else {
            let sorted = isSortedByLineNumber(headings)
                ? headings
                : headings.sorted { $0.lineNumber < $1.lineNumber }
            var result: [PreviewSection] = []
            result.reserveCapacity(sorted.count + 1)

            let firstLine = max(0, min(sorted[0].lineNumber - 1, lines.count))
            if firstLine > 0 {
                let segs = segmentLines(
                    lines[0..<firstLine],
                    startLineNumber: 1,
                    tasks: tasks,
                    alerts: alerts
                )
                if !segs.isEmpty {
                    result.append(PreviewSection(id: "preamble", anchorID: "preamble", segments: segs))
                }
            }

            for idx in sorted.indices {
                let heading = sorted[idx]
                let start = max(0, min(heading.lineNumber - 1, lines.count))
                let end = idx + 1 < sorted.count
                    ? max(start, min(sorted[idx + 1].lineNumber - 1, lines.count))
                    : lines.count
                let headingLine = start < end ? String(lines[start]) : nil
                let bodyStart = min(start + 1, end)
                let segs = segmentLines(
                    lines[bodyStart..<end],
                    startLineNumber: bodyStart + 1,
                    tasks: tasks,
                    alerts: alerts
                )
                result.append(
                    PreviewSection(
                        id: heading.id,
                        anchorID: heading.id,
                        heading: heading,
                        headingMarkdown: headingLine,
                        segments: segs
                    )
                )
            }
            computed = result
        }

        if let cacheKey {
            sharedCache.cache.setObject(CachedSections(computed), forKey: cacheKey, cost: byteCount)
        }
        return computed
    }

    private static func isSortedByLineNumber(_ headings: [OutlineHeading]) -> Bool {
        guard headings.count > 1 else { return true }
        for index in 1..<headings.count where headings[index - 1].lineNumber > headings[index].lineNumber {
            return false
        }
        return true
    }

    /// Splits on LF (`0x0A`) as zero-copy `Substring` slices, matching `components(separatedBy: "\n")`
    /// without `NSString` bridging or per-line `String` allocations.
    private static func splitNewlines(_ markdown: String) -> [Substring] {
        let utf8 = markdown.utf8
        var lines: [Substring] = []
        var start = utf8.startIndex
        var index = start
        while index < utf8.endIndex {
            if utf8[index] == 0x0A {
                lines.append(markdown[start..<index])
                start = utf8.index(after: index)
                index = start
            } else {
                index = utf8.index(after: index)
            }
        }
        lines.append(markdown[start..<utf8.endIndex])
        return lines
    }

    private static func firstTaskIndex(in tasks: [TaskListItem], atOrAfter lineNumber: Int) -> Int {
        var low = 0
        var high = tasks.count
        while low < high {
            let mid = low + (high - low) / 2
            if tasks[mid].lineNumber < lineNumber {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func firstAlertIndex(in alerts: [GitHubAlert], atOrAfter lineNumber: Int) -> Int {
        var low = 0
        var high = alerts.count
        while low < high {
            let mid = low + (high - low) / 2
            if alerts[mid].startLine < lineNumber {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func hasNonWhitespace(in line: Substring) -> Bool {
        for byte in line.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A {
                continue
            }
            if byte < 0x80 {
                return true
            }
            return line.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
        }
        return false
    }

    private static func segmentLines(
        _ lines: ArraySlice<Substring>,
        startLineNumber: Int,
        tasks: [TaskListItem],
        alerts: [GitHubAlert]
    ) -> [PreviewSegment] {
        var segments: [PreviewSegment] = []
        var markdownBuffer: [Substring] = []
        var markdownHasNonWhitespace = false
        var taskBuffer: [PreviewTaskRow] = []

        var activeFence: UInt8 = 0
        var activeFenceLength = 0
        var isMermaidFence = false
        var mermaidBody: [Substring] = []
        var mermaidRaw: [Substring] = []

        var taskIndex = tasks.isEmpty ? 0 : firstTaskIndex(in: tasks, atOrAfter: startLineNumber)
        var alertIndex = alerts.isEmpty ? 0 : firstAlertIndex(in: alerts, atOrAfter: startLineNumber)

        func appendMarkdownLine(_ line: Substring) {
            if !markdownHasNonWhitespace && hasNonWhitespace(in: line) {
                markdownHasNonWhitespace = true
            }
            markdownBuffer.append(line)
        }

        func flushMarkdown() {
            guard !markdownBuffer.isEmpty else { return }
            if markdownHasNonWhitespace {
                segments.append(.markdown(markdownBuffer.joined(separator: "\n")))
            }
            markdownBuffer.removeAll(keepingCapacity: true)
            markdownHasNonWhitespace = false
        }

        func flushTasks() {
            guard !taskBuffer.isEmpty else { return }
            segments.append(.taskList(taskBuffer))
            taskBuffer.removeAll(keepingCapacity: true)
        }

        let baseIndex = lines.startIndex
        let count = lines.count
        var offset = 0
        if startLineNumber == 1, let frontMatter = MarkdownFrontMatter.detect(in: lines.lazy.map { $0[...] }) {
            segments.append(.markdown(frontMatter.fencedMarkdown))
            offset = frontMatter.lineCount
        }
        while offset < count {
            let line = lines[baseIndex + offset]
            let lineNumber = startLineNumber + offset

            if let fence = parseFence(line) {
                if activeFence != 0 {
                    if isMermaidFence {
                        mermaidRaw.append(line)
                        if activeFence == fence.byte && fence.length >= activeFenceLength && fence.isClosing {
                            segments.append(.mermaid(
                                body: mermaidBody.joined(separator: "\n"),
                                source: mermaidRaw.joined(separator: "\n")
                            ))
                            activeFence = 0
                            activeFenceLength = 0
                            isMermaidFence = false
                            mermaidBody.removeAll(keepingCapacity: true)
                            mermaidRaw.removeAll(keepingCapacity: true)
                        } else {
                            mermaidBody.append(line)
                        }
                        offset += 1
                        continue
                    } else {
                        appendMarkdownLine(line)
                        if activeFence == fence.byte && fence.length >= activeFenceLength && fence.isClosing {
                            activeFence = 0
                            activeFenceLength = 0
                        }
                        offset += 1
                        continue
                    }
                } else {
                    if isMermaidInfo(fence.info) {
                        flushMarkdown()
                        flushTasks()
                        activeFence = fence.byte
                        activeFenceLength = fence.length
                        isMermaidFence = true
                        mermaidBody.removeAll(keepingCapacity: true)
                        mermaidRaw.removeAll(keepingCapacity: true)
                        mermaidRaw.append(line)
                        offset += 1
                        continue
                    } else {
                        flushTasks()
                        activeFence = fence.byte
                        activeFenceLength = fence.length
                        appendMarkdownLine(line)
                        offset += 1
                        continue
                    }
                }
            }

            if activeFence != 0 {
                if isMermaidFence {
                    mermaidBody.append(line)
                    mermaidRaw.append(line)
                } else {
                    appendMarkdownLine(line)
                }
                offset += 1
                continue
            }

            while alertIndex < alerts.count && alerts[alertIndex].startLine < lineNumber {
                alertIndex += 1
            }
            if alertIndex < alerts.count && alerts[alertIndex].startLine == lineNumber {
                let alert = alerts[alertIndex]
                alertIndex += 1
                flushMarkdown()
                flushTasks()
                segments.append(.alert(alert))
                let consumed = max(1, alert.endLine - alert.startLine + 1)
                offset += consumed
                continue
            }

            while taskIndex < tasks.count && tasks[taskIndex].lineNumber < lineNumber {
                taskIndex += 1
            }
            if taskIndex < tasks.count && tasks[taskIndex].lineNumber == lineNumber {
                let task = tasks[taskIndex]
                taskIndex += 1
                flushMarkdown()
                var leadingSpaces = 0
                for byte in line.utf8 {
                    if byte == 0x20 {
                        leadingSpaces += 1
                    } else if byte == 0x09 {
                        leadingSpaces += 2
                    } else {
                        break
                    }
                }
                let indent = min(6, max(0, leadingSpaces / 2))
                taskBuffer.append(
                    PreviewTaskRow(
                        index: task.index,
                        lineNumber: task.lineNumber,
                        isChecked: task.isChecked,
                        text: task.text,
                        indentLevel: indent
                    )
                )
            } else {
                flushTasks()
                appendMarkdownLine(line)
            }
            offset += 1
        }

        if isMermaidFence {
            segments.append(.mermaid(
                body: mermaidBody.joined(separator: "\n"),
                source: mermaidRaw.joined(separator: "\n")
            ))
        }
        flushMarkdown()
        flushTasks()
        return segments
    }

    private struct FenceInfo {
        let byte: UInt8
        let length: Int
        let info: Substring
        let isClosing: Bool
    }

    private static func parseFence(_ line: Substring) -> FenceInfo? {
        let utf8 = line.utf8
        var index = utf8.startIndex
        let end = utf8.endIndex
        while index < end {
            let b = utf8[index]
            if b == 0x20 || b == 0x09 {
                index = utf8.index(after: index)
            } else {
                break
            }
        }
        guard index < end else { return nil }
        let first = utf8[index]
        guard first == 0x60 || first == 0x7E else { return nil } // '`' or '~'

        var count = 0
        while index < end && utf8[index] == first {
            count += 1
            index = utf8.index(after: index)
        }
        guard count >= 3 else { return nil }

        var isClosing = true
        var scan = index
        while scan < end {
            let b = utf8[scan]
            // A backtick fence's info string cannot contain backticks; that line is inline code.
            if first == 0x60 && b == 0x60 {
                return nil
            }
            if b != 0x20 && b != 0x09 && b != 0x0D {
                isClosing = false
            }
            scan = utf8.index(after: scan)
        }
        return FenceInfo(byte: first, length: count, info: line[index..<end], isClosing: isClosing)
    }

    private static let mermaidBytes: [UInt8] = [0x6D, 0x65, 0x72, 0x6D, 0x61, 0x69, 0x64] // "mermaid"

    private static func isMermaidInfo(_ info: Substring) -> Bool {
        let utf8 = info.utf8
        var start = utf8.startIndex
        let end = utf8.endIndex
        while start < end {
            let b = utf8[start]
            if b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A {
                start = utf8.index(after: start)
            } else if b >= 0x80 {
                return info.split(whereSeparator: \.isWhitespace).first?.lowercased() == "mermaid"
            } else {
                break
            }
        }
        var cursor = start
        var matched = 0
        while cursor < end && matched < mermaidBytes.count {
            let b = utf8[cursor]
            let lower = (b >= 0x41 && b <= 0x5A) ? (b + 0x20) : b
            if lower != mermaidBytes[matched] {
                return false
            }
            matched += 1
            cursor = utf8.index(after: cursor)
        }
        guard matched == mermaidBytes.count else { return false }
        if cursor == end { return true }
        let trailing = utf8[cursor]
        if trailing == 0x20 || trailing == 0x09 || trailing == 0x0D || trailing == 0x0A {
            return true
        }
        if trailing < 0x80 {
            return false
        }
        return info.split(whereSeparator: \.isWhitespace).first?.lowercased() == "mermaid"
    }
}
