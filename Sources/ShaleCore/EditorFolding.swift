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
            if activeFence == nil, comment.consume(lineText) { continue }

            var leadingSpaces = 0
            var hasLeadingTab = false
            var trimIdx = lineText.startIndex
            while trimIdx < lineText.endIndex {
                let ch = lineText[trimIdx]
                if ch == " " {
                    leadingSpaces += 1
                    trimIdx = lineText.index(after: trimIdx)
                } else if ch == "\t" {
                    hasLeadingTab = true
                    trimIdx = lineText.index(after: trimIdx)
                } else {
                    break
                }
            }
            let trimmedLeading = lineText[trimIdx...]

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
                    let lang = trimWhitespaceAndNewlines(fence.info)
                    fenceLanguage = lang.isEmpty ? nil : String(lang)
                    continue
                }
            }

            if activeFence != nil {
                continue
            }

            // Four columns of indentation make an indented code block, not a heading.
            let isIndentedCode = hasLeadingTab || leadingSpaces > 3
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
        guard utf16Offset >= 0 else { return nil }
        var best: FoldableRegion?
        for candidate in regions(in: markdown) {
            let start = candidate.headerRange.location
            if start > utf16Offset { break }
            let end = NSMaxRange(candidate.bodyRange)
            guard utf16Offset <= end else { continue }
            if let current = best {
                if isPreferredRegion(candidate, over: current) {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best
    }

    private static func isPreferredRegion(_ lhs: FoldableRegion, over rhs: FoldableRegion) -> Bool {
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

    /// Moves folded header lines (1-based) along with their text after an edit.
    ///
    /// Lines before the edit keep their number and lines after it shift by the change in line count.
    /// A header on an edited line stays folded when no line was added or removed, and is otherwise
    /// dropped, because it can no longer be told apart.
    public static func remapStartLines(_ folded: Set<Int>, from old: String, to new: String) -> Set<Int> {
        guard !folded.isEmpty else { return folded }
        if old.utf8.elementsEqual(new.utf8) { return folded }
        if isPureLF(old), isPureLF(new),
           let fast = remapStartLinesPureLF(folded, from: old, to: new) {
            return fast
        }
        return remapStartLinesWithLineInfos(folded, from: old, to: new)
    }

    static func remapStartLinesWithLineInfos(_ folded: Set<Int>, from old: String, to new: String) -> Set<Int> {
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
        return applyRemap(folded, oldCount: oldLines.count, newCount: newLines.count, prefix: prefix, suffix: suffix)
    }

    private static func remapStartLinesPureLF(_ folded: Set<Int>, from old: String, to new: String) -> Set<Int>? {
        if old.isEmpty || new.isEmpty {
            let oldCount = pureLFLineCount(in: old)
            let newCount = pureLFLineCount(in: new)
            return applyRemap(folded, oldCount: oldCount, newCount: newCount, prefix: 0, suffix: 0)
        }
        return old.utf8.withContiguousStorageIfAvailable { oldBuf in
            new.utf8.withContiguousStorageIfAvailable { newBuf in
                remapStartLinesContiguousLF(folded, oldBuf: oldBuf, newBuf: newBuf)
            }
        } ?? nil
    }

    private static func pureLFLineCount(in text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let utf8 = text.utf8
        var count = 1
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            let next = utf8.index(after: idx)
            if utf8[idx] == 0x0A, next < end {
                count += 1
            }
            idx = next
        }
        return count
    }

    private static func remapStartLinesContiguousLF(
        _ folded: Set<Int>,
        oldBuf: UnsafeBufferPointer<UInt8>,
        newBuf: UnsafeBufferPointer<UInt8>
    ) -> Set<Int> {
        let oldEnd = oldBuf[oldBuf.count - 1] == 0x0A ? oldBuf.count - 1 : oldBuf.count
        let newEnd = newBuf[newBuf.count - 1] == 0x0A ? newBuf.count - 1 : newBuf.count

        var oldPos = 0
        var newPos = 0
        var hasOldLine = true
        var hasNewLine = true
        var prefix = 0

        while hasOldLine && hasNewLine {
            var oEnd = oldPos
            while oEnd < oldEnd, oldBuf[oEnd] != 0x0A { oEnd += 1 }
            var nEnd = newPos
            while nEnd < newEnd, newBuf[nEnd] != 0x0A { nEnd += 1 }

            let len = oEnd - oldPos
            guard len == nEnd - newPos,
                  bytesEqual(oldBuf, oldPos, newBuf, newPos, count: len) else {
                break
            }
            prefix += 1
            if oEnd < oldEnd {
                oldPos = oEnd + 1
            } else {
                hasOldLine = false
            }
            if nEnd < newEnd {
                newPos = nEnd + 1
            } else {
                hasNewLine = false
            }
        }

        let oldCount = prefix + (hasOldLine ? 1 + countLF(in: oldBuf, from: oldPos, to: oldEnd) : 0)
        let newCount = prefix + (hasNewLine ? 1 + countLF(in: newBuf, from: newPos, to: newEnd) : 0)
        let maxSuffix = min(oldCount, newCount) - prefix

        var suffix = 0
        var oldBackEnd = oldEnd
        var newBackEnd = newEnd
        while suffix < maxSuffix {
            var oStart = oldBackEnd
            while oStart > oldPos, oldBuf[oStart - 1] != 0x0A { oStart -= 1 }
            var nStart = newBackEnd
            while nStart > newPos, newBuf[nStart - 1] != 0x0A { nStart -= 1 }

            let len = oldBackEnd - oStart
            guard len == newBackEnd - nStart,
                  bytesEqual(oldBuf, oStart, newBuf, nStart, count: len) else {
                break
            }
            suffix += 1
            oldBackEnd = oStart - 1
            newBackEnd = nStart - 1
        }

        return applyRemap(folded, oldCount: oldCount, newCount: newCount, prefix: prefix, suffix: suffix)
    }

    private static func bytesEqual(
        _ lhs: UnsafeBufferPointer<UInt8>,
        _ lhsOffset: Int,
        _ rhs: UnsafeBufferPointer<UInt8>,
        _ rhsOffset: Int,
        count: Int
    ) -> Bool {
        if count == 0 { return true }
        guard let lhsBase = lhs.baseAddress, let rhsBase = rhs.baseAddress else { return false }
        return memcmp(lhsBase + lhsOffset, rhsBase + rhsOffset, count) == 0
    }

    private static func countLF(in buf: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> Int {
        var count = 0
        var idx = start
        while idx < end {
            if buf[idx] == 0x0A { count += 1 }
            idx += 1
        }
        return count
    }

    private static func applyRemap(
        _ folded: Set<Int>,
        oldCount: Int,
        newCount: Int,
        prefix: Int,
        suffix: Int
    ) -> Set<Int> {
        let shift = newCount - oldCount
        var remapped = Set<Int>(minimumCapacity: folded.count)
        for line in folded {
            if line <= prefix {
                remapped.insert(line)
            } else if line > oldCount - suffix {
                remapped.insert(line + shift)
            } else if shift == 0 {
                remapped.insert(line)
            }
        }
        return remapped
    }

    /// True when `\n` (`0x0A`) is the sole `NSString.lineRange` separator present in `text`.
    private static func isPureLF(_ text: String) -> Bool {
        let utf8 = text.utf8
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            let b = utf8[idx]
            if b == 0x0D || b == 0x0B || b == 0x0C {
                return false
            }
            if b == 0xC2 {
                let next = utf8.index(after: idx)
                if next < end, utf8[next] == 0x85 { return false }
            } else if b == 0xE2 {
                let n1 = utf8.index(after: idx)
                if n1 < end, utf8[n1] == 0x80 {
                    let n2 = utf8.index(after: n1)
                    if n2 < end, utf8[n2] == 0xA8 || utf8[n2] == 0xA9 { return false }
                }
            }
            idx = utf8.index(after: idx)
        }
        return true
    }

    private struct LineInfo {
        let text: Substring
        let range: NSRange
    }

    private static func utf16LineInfos(in markdown: String) -> [LineInfo] {
        guard !markdown.isEmpty else { return [] }
        if isPureLF(markdown) {
            let bytes = markdown.utf8
            var result: [LineInfo] = []
            var lineStart = bytes.startIndex
            var cursor = lineStart
            var utf16Location = 0
            var lineUTF16Length = 0
            while cursor < bytes.endIndex {
                let b = bytes[cursor]
                if b == 0x0A {
                    result.append(
                        LineInfo(
                            text: markdown[lineStart..<cursor],
                            range: NSRange(location: utf16Location, length: lineUTF16Length)
                        )
                    )
                    utf16Location += lineUTF16Length + 1
                    lineUTF16Length = 0
                    cursor = bytes.index(after: cursor)
                    lineStart = cursor
                } else {
                    if (b & 0xC0) != 0x80 {
                        lineUTF16Length += (b >= 0xF0) ? 2 : 1
                    }
                    cursor = bytes.index(after: cursor)
                }
            }
            if lineStart < bytes.endIndex {
                result.append(
                    LineInfo(
                        text: markdown[lineStart..<bytes.endIndex],
                        range: NSRange(location: utf16Location, length: lineUTF16Length)
                    )
                )
            }
            return result
        }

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
            let slice: Substring
            if let swiftRange = Range(contentRange, in: markdown) {
                slice = markdown[swiftRange]
            } else {
                slice = Substring(ns.substring(with: contentRange))
            }
            result.append(LineInfo(text: slice, range: contentRange))
            location = NSMaxRange(lineRange)
        }
        return result
    }

    private static func isHorizontalWhitespaceOnly(_ slice: Substring) -> Bool {
        for scalar in slice.unicodeScalars {
            if scalar == " " || scalar == "\t" { continue }
            if scalar.value < 0x80 || !CharacterSet.whitespaces.contains(scalar) {
                return false
            }
        }
        return true
    }

    private static func trimWhitespaceAndNewlines(_ slice: Substring) -> Substring {
        var start = slice.startIndex
        var end = slice.endIndex
        while start < end, slice[start].isWhitespace || slice[start].isNewline {
            start = slice.index(after: start)
        }
        while end > start {
            let prev = slice.index(before: end)
            if slice[prev].isWhitespace || slice[prev].isNewline {
                end = prev
            } else {
                break
            }
        }
        return slice[start..<end]
    }

    private static func makeHeadingRegion(
        lines: [LineInfo],
        startIndex: Int,
        rawEndIndex: Int,
        level: Int
    ) -> FoldableRegion? {
        var endIndex = rawEndIndex
        while endIndex > startIndex && isHorizontalWhitespaceOnly(lines[endIndex].text) {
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
        let info: Substring
        let isClosing: Bool
    }

    private static func parseFence(_ trimmedLeading: Substring) -> FenceInfo? {
        guard let first = trimmedLeading.first, first == "`" || first == "~" else { return nil }
        let count = trimmedLeading.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let rest = trimmedLeading.dropFirst(count)
        // A backtick fence cannot carry backticks in its info string; that line is inline code.
        if first == "`" && rest.utf8.contains(UInt8(ascii: "`")) { return nil }
        let isClosing = rest.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
        return FenceInfo(char: first, length: count, info: rest, isClosing: isClosing)
    }
}
