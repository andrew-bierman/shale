import Foundation

/// A foldable heading section or fenced code block in raw Markdown.
public struct FoldableRegion: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case codeFence(language: String?)
    }

    public var id: String { "line-\(startLine)" }
    public let kind: Kind
    /// 1-based line number of the opening heading or fence.
    public let startLine: Int
    /// 1-based inclusive ending line number of the folded body.
    public let endLine: Int
    /// UTF-16 range of the opening header line.
    public let headerRange: NSRange
    /// UTF-16 range of the foldable body (including its leading newline up to the end of `endLine`).
    public let bodyRange: NSRange

    public var lineCount: Int { max(0, endLine - startLine) }

    public init(
        kind: Kind,
        startLine: Int,
        endLine: Int,
        headerRange: NSRange,
        bodyRange: NSRange
    ) {
        self.kind = kind
        self.startLine = startLine
        self.endLine = endLine
        self.headerRange = headerRange
        self.bodyRange = bodyRange
    }
}

/// Computes non-destructive heading and fenced code-block fold regions for Markdown source.
public enum EditorFolding {
    private final class CachedRegions: NSObject {
        let regions: [FoldableRegion]
        init(_ regions: [FoldableRegion]) {
            self.regions = regions
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedRegions> = {
            let cache = NSCache<NSString, CachedRegions>()
            cache.countLimit = 64
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    /// Fast zero-allocation UTF-8 prefilter: foldable regions only start with `#`, `` ` ``, or `~`.
    private static func containsFoldableStarter(_ markdown: String) -> Bool {
        for byte in markdown.utf8 {
            if byte == 0x23 || byte == 0x60 || byte == 0x7E {
                return true
            }
        }
        return false
    }

    public static func regions(in markdown: String) -> [FoldableRegion] {
        guard !markdown.isEmpty, containsFoldableStarter(markdown) else { return [] }
        let key = markdown as NSString
        if let cached = sharedCache.cache.object(forKey: key) {
            return cached.regions
        }
        let computed = computeRegions(in: markdown)
        sharedCache.cache.setObject(CachedRegions(computed), forKey: key, cost: markdown.utf8.count)
        return computed
    }

    private static func computeRegions(in markdown: String) -> [FoldableRegion] {
        let lines = utf16LineInfos(in: markdown)
        guard !lines.isEmpty else { return [] }

        var regions: [FoldableRegion] = []
        var openHeadings: [(level: Int, lineIndex: Int)] = []

        var activeFence: Character?
        var activeFenceLength = 0
        var fenceStartIndex = 0
        var fenceLanguage: String?
        var comment = HTMLCommentBlock()

        for idx in lines.indices {
            let lineText = lines[idx].text
            if activeFence == nil, comment.consume(lineText[...]) { continue }
            let trimmedLeading = lineText.drop(while: { $0 == " " || $0 == "\t" })

            if let fence = parseFence(trimmedLeading) {
                if let current = activeFence {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        if idx > fenceStartIndex {
                            let headerRange = lines[fenceStartIndex].range
                            let bodyRange = makeBodyRange(
                                lines: lines,
                                headerIndex: fenceStartIndex,
                                endIndex: idx
                            )
                            regions.append(
                                FoldableRegion(
                                    kind: .codeFence(language: fenceLanguage),
                                    startLine: fenceStartIndex + 1,
                                    endLine: idx + 1,
                                    headerRange: headerRange,
                                    bodyRange: bodyRange
                                )
                            )
                        }
                        activeFence = nil
                        activeFenceLength = 0
                        fenceLanguage = nil
                    }
                    continue
                } else {
                    activeFence = fence.char
                    activeFenceLength = fence.length
                    fenceStartIndex = idx
                    let lang = fence.info.trimmingCharacters(in: .whitespacesAndNewlines)
                    fenceLanguage = lang.isEmpty ? nil : lang
                    continue
                }
            }

            if activeFence != nil {
                continue
            }

            // Four columns of indentation make an indented code block, not a heading.
            let indentation = lineText.count - trimmedLeading.count
            let isIndentedCode = indentation > 3 || lineText.prefix(indentation).contains("\t")
            if !isIndentedCode, let level = parseATXHeadingLevel(trimmedLeading) {
                while let top = openHeadings.last, top.level >= level {
                    openHeadings.removeLast()
                    if let region = makeHeadingRegion(
                        lines: lines,
                        startIndex: top.lineIndex,
                        rawEndIndex: idx - 1,
                        level: top.level
                    ) {
                        regions.append(region)
                    }
                }
                openHeadings.append((level: level, lineIndex: idx))
            }
        }

        let lastIndex = lines.count - 1
        while let top = openHeadings.popLast() {
            if let region = makeHeadingRegion(
                lines: lines,
                startIndex: top.lineIndex,
                rawEndIndex: lastIndex,
                level: top.level
            ) {
                regions.append(region)
            }
        }

        return regions.sorted { $0.startLine < $1.startLine }
    }

    /// Returns the innermost foldable region containing `utf16Offset`, preferring code fences over enclosing headings.
    public static func region(containing utf16Offset: Int, in markdown: String) -> FoldableRegion? {
        let candidates = regions(in: markdown).filter { region in
            let start = region.headerRange.location
            let end = NSMaxRange(region.bodyRange)
            return utf16Offset >= start && utf16Offset <= end
        }
        return candidates.min { lhs, rhs in
            switch (lhs.kind, rhs.kind) {
            case (.codeFence, .heading): return true
            case (.heading, .codeFence): return false
            default:
                if lhs.bodyRange.length != rhs.bodyRange.length {
                    return lhs.bodyRange.length < rhs.bodyRange.length
                }
                return lhs.startLine > rhs.startLine
            }
        }
    }

    /// Moves folded header lines (1-based) along with their text after an edit.
    ///
    /// Lines before the edit keep their number and lines after it shift by the change in line count.
    /// A header on an edited line stays folded when no line was added or removed, and is otherwise
    /// dropped, because it can no longer be told apart.
    public static func remapStartLines(_ folded: Set<Int>, from old: String, to new: String) -> Set<Int> {
        guard !folded.isEmpty else { return folded }
        if old.utf8.elementsEqual(new.utf8) { return folded }
        let oldLines = utf16LineInfos(in: old)
        let newLines = utf16LineInfos(in: new)
        let shared = min(oldLines.count, newLines.count)
        var prefix = 0
        while prefix < shared, oldLines[prefix].text == newLines[prefix].text { prefix += 1 }
        var suffix = 0
        while suffix < shared - prefix,
              oldLines[oldLines.count - 1 - suffix].text == newLines[newLines.count - 1 - suffix].text {
            suffix += 1
        }
        let shift = newLines.count - oldLines.count
        return Set(folded.compactMap { line -> Int? in
            if line <= prefix { return line }
            if line > oldLines.count - suffix { return line + shift }
            return shift == 0 ? line : nil
        })
    }

    private struct LineInfo {
        let text: String
        let range: NSRange
        let endWithNewline: Int
    }

    private static func utf16LineInfos(in markdown: String) -> [LineInfo] {
        let ns = markdown as NSString
        var result: [LineInfo] = []
        var location = 0
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            var contentEnd = NSMaxRange(lineRange)
            while contentEnd > lineRange.location {
                let ch = ns.character(at: contentEnd - 1)
                if ch == 10 || ch == 13 {
                    contentEnd -= 1
                } else {
                    break
                }
            }
            let contentRange = NSRange(location: lineRange.location, length: contentEnd - lineRange.location)
            result.append(
                LineInfo(
                    text: ns.substring(with: contentRange),
                    range: contentRange,
                    endWithNewline: NSMaxRange(lineRange)
                )
            )
            location = NSMaxRange(lineRange)
        }
        return result
    }

    private static func makeHeadingRegion(
        lines: [LineInfo],
        startIndex: Int,
        rawEndIndex: Int,
        level: Int
    ) -> FoldableRegion? {
        var endIndex = rawEndIndex
        while endIndex > startIndex && lines[endIndex].text.trimmingCharacters(in: .whitespaces).isEmpty {
            endIndex -= 1
        }
        guard endIndex > startIndex else { return nil }
        let headerRange = lines[startIndex].range
        let bodyRange = makeBodyRange(lines: lines, headerIndex: startIndex, endIndex: endIndex)
        return FoldableRegion(
            kind: .heading(level: level),
            startLine: startIndex + 1,
            endLine: endIndex + 1,
            headerRange: headerRange,
            bodyRange: bodyRange
        )
    }

    private static func makeBodyRange(lines: [LineInfo], headerIndex: Int, endIndex: Int) -> NSRange {
        let bodyStart = NSMaxRange(lines[headerIndex].range)
        let bodyEnd = NSMaxRange(lines[endIndex].range)
        return NSRange(location: bodyStart, length: max(0, bodyEnd - bodyStart))
    }

    private static func parseATXHeadingLevel(_ trimmedLeading: Substring) -> Int? {
        let hashes = trimmedLeading.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmedLeading.dropFirst(hashes)
        guard let firstAfter = rest.first, firstAfter == " " || firstAfter == "\t" else { return nil }
        return hashes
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
        // A backtick fence cannot carry backticks in its info string; that line is inline code.
        if first == "`" && rest.contains("`") { return nil }
        let isClosing = rest.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
        return FenceInfo(char: first, length: count, info: String(rest), isClosing: isClosing)
    }
}
