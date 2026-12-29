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
        let tasksByLine = hasOpenBracket
            ? Dictionary(uniqueKeysWithValues: TaskListEditor.parse(markdown).map { ($0.lineNumber, $0) })
            : [:]
        let alertsByStartLine = (hasOpenBracket && markdown.utf8.contains(UInt8(ascii: ">")))
            ? Dictionary(uniqueKeysWithValues: AlertParser.parse(markdown).map { ($0.startLine, $0) })
            : [:]
        let lines = markdown.components(separatedBy: "\n")

        let computed: [PreviewSection]
        if headings.isEmpty {
            let segs = segmentLines(
                lines[...],
                startLineNumber: 1,
                tasksByLine: tasksByLine,
                alertsByStartLine: alertsByStartLine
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
                    tasksByLine: tasksByLine,
                    alertsByStartLine: alertsByStartLine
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
                let headingLine = start < end ? lines[start] : nil
                let bodyStart = min(start + 1, end)
                let segs = segmentLines(
                    lines[bodyStart..<end],
                    startLineNumber: bodyStart + 1,
                    tasksByLine: tasksByLine,
                    alertsByStartLine: alertsByStartLine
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

    private static func segmentLines(
        _ lines: ArraySlice<String>,
        startLineNumber: Int,
        tasksByLine: [Int: TaskListItem],
        alertsByStartLine: [Int: GitHubAlert]
    ) -> [PreviewSegment] {
        var segments: [PreviewSegment] = []
        var markdownBuffer: [String] = []
        var taskBuffer: [PreviewTaskRow] = []

        var activeFence: Character?
        var activeFenceLength = 0
        var isMermaidFence = false
        var mermaidBody: [String] = []
        var mermaidRaw: [String] = []

        func flushMarkdown() {
            guard !markdownBuffer.isEmpty else { return }
            let joined = markdownBuffer.joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.markdown(joined))
            }
            markdownBuffer.removeAll()
        }

        func flushTasks() {
            guard !taskBuffer.isEmpty else { return }
            segments.append(.taskList(taskBuffer))
            taskBuffer.removeAll()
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
            let trimmedLeading = line.drop(while: { $0 == " " || $0 == "\t" })

            if let fence = parseFence(trimmedLeading) {
                if let current = activeFence {
                    if isMermaidFence {
                        mermaidRaw.append(line)
                        if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                            segments.append(.mermaid(
                                body: mermaidBody.joined(separator: "\n"),
                                source: mermaidRaw.joined(separator: "\n")
                            ))
                            activeFence = nil
                            activeFenceLength = 0
                            isMermaidFence = false
                            mermaidBody.removeAll()
                            mermaidRaw.removeAll()
                        } else {
                            mermaidBody.append(line)
                        }
                        offset += 1
                        continue
                    } else {
                        markdownBuffer.append(line)
                        if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                            activeFence = nil
                            activeFenceLength = 0
                        }
                        offset += 1
                        continue
                    }
                } else {
                    // Split on any whitespace so a CRLF line's trailing "\r" is not part of the language.
                    let language = fence.info.split(whereSeparator: \.isWhitespace).first?.lowercased()
                    if language == "mermaid" {
                        flushMarkdown()
                        flushTasks()
                        activeFence = fence.char
                        activeFenceLength = fence.length
                        isMermaidFence = true
                        mermaidBody.removeAll()
                        mermaidRaw = [line]
                        offset += 1
                        continue
                    } else {
                        flushTasks()
                        activeFence = fence.char
                        activeFenceLength = fence.length
                        markdownBuffer.append(line)
                        offset += 1
                        continue
                    }
                }
            }

            if activeFence != nil {
                if isMermaidFence {
                    mermaidBody.append(line)
                    mermaidRaw.append(line)
                } else {
                    markdownBuffer.append(line)
                }
                offset += 1
                continue
            }

            if let alert = alertsByStartLine[lineNumber] {
                flushMarkdown()
                flushTasks()
                segments.append(.alert(alert))
                let consumed = max(1, alert.endLine - alert.startLine + 1)
                offset += consumed
                continue
            }

            if let task = tasksByLine[lineNumber] {
                flushMarkdown()
                let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" })
                    .reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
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
                markdownBuffer.append(line)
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
        let char: Character
        let length: Int
        let info: String
        let isClosing: Bool
    }

    private static func parseFence(_ trimmedLeading: Substring) -> FenceInfo? {
        guard let first = trimmedLeading.first, first == "`" || first == "~" else { return nil }
        let count = trimmedLeading.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let rest = trimmedLeading.dropFirst(count)
        // A backtick fence's info string cannot contain backticks; that line is inline code.
        if first == "`" && rest.contains("`") { return nil }
        let isClosing = rest.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
        return FenceInfo(char: first, length: count, info: String(rest), isClosing: isClosing)
    }
}
