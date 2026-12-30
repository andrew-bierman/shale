import Foundation

/// A foldable heading section, fenced code block, callout, or frontmatter block in raw Markdown.
public struct FoldableRegion: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case heading(level: Int)
        case codeFence(language: String?)
        case callout(kind: AlertKind)
        case frontmatter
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

/// Portable serialized representation of folded 1-based start lines.
public struct FoldStateSnapshot: Codable, Equatable, Sendable {
    public let version: Int
    public let startLines: [Int]

    public init(version: Int = 1, startLines: [Int]) {
        self.version = version
        self.startLines = Array(Set(startLines.filter { $0 > 0 })).sorted()
    }
}

/// Computes non-destructive heading, code-block, callout, and frontmatter fold regions for Markdown source.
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

    /// Fast zero-allocation UTF-8 prefilter: foldable regions only start with
    /// `#`, `` ` ``, `~`, `>`, or a leading `---` YAML frontmatter delimiter.
    private static func containsFoldableStarter(_ markdown: String) -> Bool {
        if markdown.hasPrefix("---") || markdown.hasPrefix("\u{FEFF}---") {
            return true
        }
        for byte in markdown.utf8 {
            if byte == 0x23 || byte == 0x60 || byte == 0x7E || byte == 0x3E {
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

        var idx = 0
        if let frontmatterEnd = parseFrontmatterEndIndex(in: lines) {
            regions.append(
                FoldableRegion(
                    kind: .frontmatter,
                    startLine: 1,
                    endLine: frontmatterEnd + 1,
                    headerRange: lines[0].range,
                    bodyRange: makeBodyRange(lines: lines, headerIndex: 0, endIndex: frontmatterEnd)
                )
            )
            idx = frontmatterEnd + 1
        }

        while idx < lines.count {
            let lineText = lines[idx].text
            if activeFence == nil, comment.consume(lineText) {
                idx += 1
                continue
            }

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
                    idx += 1
                    continue
                } else {
                    activeFence = fence.char
                    activeFenceLength = fence.length
                    fenceStartIndex = idx
                    let lang = trimWhitespaceAndNewlines(fence.info)
                    fenceLanguage = lang.isEmpty ? nil : String(lang)
                    idx += 1
                    continue
                }
            }

            if activeFence != nil {
                idx += 1
                continue
            }

            // Four columns of indentation make an indented code block, not a heading or callout.
            let isIndentedCode = hasLeadingTab || leadingSpaces > 3
            if !isIndentedCode, let alertKind = parseCalloutKind(trimmedLeading) {
                var calloutEnd = idx
                while calloutEnd + 1 < lines.count, isBlockquoteLine(lines[calloutEnd + 1].text) {
                    calloutEnd += 1
                }
                if calloutEnd > idx {
                    regions.append(
                        FoldableRegion(
                            kind: .callout(kind: alertKind),
                            startLine: idx + 1,
                            endLine: calloutEnd + 1,
                            headerRange: lines[idx].range,
                            bodyRange: makeBodyRange(lines: lines, headerIndex: idx, endIndex: calloutEnd)
                        )
                    )
                }
                idx = calloutEnd + 1
                continue
            }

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
            idx += 1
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

    /// Returns the innermost foldable region containing `utf16Offset`, preferring leaf blocks
    /// (code fences, callouts, frontmatter) over enclosing headings.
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

    /// Returns all foldable regions enclosing `utf16Offset`, ordered from outermost to innermost.
    public static func regions(containing utf16Offset: Int, in markdown: String) -> [FoldableRegion] {
        guard utf16Offset >= 0 else { return [] }
        var matches: [FoldableRegion] = []
        for candidate in regions(in: markdown) {
            let start = candidate.headerRange.location
            if start > utf16Offset { break }
            let end = NSMaxRange(candidate.bodyRange)
            if utf16Offset <= end {
                matches.append(candidate)
            }
        }
        return matches.sorted { lhs, rhs in
            if lhs.startLine != rhs.startLine { return lhs.startLine < rhs.startLine }
            return lhs.bodyRange.length > rhs.bodyRange.length
        }
    }

    /// Returns 1-based start lines for all foldable headings at `level` (1...6).
    public static func headingStartLines(in markdown: String, atLevel level: Int) -> Set<Int> {
        guard (1...6).contains(level) else { return [] }
        var result: Set<Int> = []
        for region in regions(in: markdown) {
            if case .heading(let regionLevel) = region.kind, regionLevel == level {
                result.insert(region.startLine)
            }
        }
        return result
    }

    /// Returns 1-based start lines for all foldable headings with `level >= minLevel`.
    public static func headingStartLines(in markdown: String, minLevel: Int) -> Set<Int> {
        let clamped = max(1, min(6, minLevel))
        var result: Set<Int> = []
        for region in regions(in: markdown) {
            if case .heading(let regionLevel) = region.kind, regionLevel >= clamped {
                result.insert(region.startLine)
            }
        }
        return result
    }

    /// Returns 1-based start lines for all foldable fenced code blocks.
    public static func codeFenceStartLines(in markdown: String) -> Set<Int> {
        var result: Set<Int> = []
        for region in regions(in: markdown) {
            if case .codeFence = region.kind {
                result.insert(region.startLine)
            }
        }
        return result
    }

    /// Returns 1-based start lines for all foldable GitHub callouts.
    public static func calloutStartLines(in markdown: String) -> Set<Int> {
        var result: Set<Int> = []
        for region in regions(in: markdown) {
            if case .callout = region.kind {
                result.insert(region.startLine)
            }
        }
        return result
    }

    /// Returns the 1-based start line (`1`) of foldable YAML frontmatter when present.
    public static func frontmatterStartLine(in markdown: String) -> Int? {
        regions(in: markdown).first(where: { $0.kind == .frontmatter })?.startLine
    }

    /// Folds all headings at `level` (1...6), preserving existing folds.
    public static func foldHeadingLevel(_ level: Int, in markdown: String, folded: Set<Int>) -> Set<Int> {
        folded.union(headingStartLines(in: markdown, atLevel: level))
    }

    /// Unfolds all headings at `level` (1...6), preserving other folds.
    public static func unfoldHeadingLevel(_ level: Int, in markdown: String, folded: Set<Int>) -> Set<Int> {
        folded.subtracting(headingStartLines(in: markdown, atLevel: level))
    }

    /// Folds all headings at or deeper than `minLevel` (1...6).
    public static func foldHeadings(minLevel: Int, in markdown: String, folded: Set<Int>) -> Set<Int> {
        folded.union(headingStartLines(in: markdown, minLevel: minLevel))
    }

    /// Unfolds all headings at or deeper than `minLevel` (1...6).
    public static func unfoldHeadings(minLevel: Int, in markdown: String, folded: Set<Int>) -> Set<Int> {
        folded.subtracting(headingStartLines(in: markdown, minLevel: minLevel))
    }

    /// Toggles the innermost foldable region enclosing `utf16Offset`.
    public static func toggleFold(at utf16Offset: Int, in markdown: String, folded: Set<Int>) -> Set<Int> {
        guard let region = region(containing: utf16Offset, in: markdown) else { return folded }
        var updated = folded
        if updated.contains(region.startLine) {
            updated.remove(region.startLine)
        } else {
            updated.insert(region.startLine)
        }
        return updated
    }

    /// Returns the 1-based start lines of every foldable region in `markdown`.
    public static func foldAll(in markdown: String) -> Set<Int> {
        Set(regions(in: markdown).map(\.startLine))
    }

    /// True when `utf16Offset` lies inside the collapsed body of any currently folded region.
    ///
    /// A cursor sitting at the end of a folded header line (`NSMaxRange(headerRange)`) remains visible.
    public static func isOffsetFolded(_ utf16Offset: Int, in markdown: String, folded: Set<Int>) -> Bool {
        guard utf16Offset > 0, !folded.isEmpty else { return false }
        for region in regions(in: markdown) {
            if region.bodyRange.location >= utf16Offset { break }
            guard folded.contains(region.startLine), region.bodyRange.length > 0 else { continue }
            if utf16Offset > region.bodyRange.location && utf16Offset <= NSMaxRange(region.bodyRange) {
                return true
            }
        }
        return false
    }

    /// True when `range` intersects (or, for an empty caret, sits inside) any currently folded body.
    public static func isRangeFolded(_ range: NSRange, in markdown: String, folded: Set<Int>) -> Bool {
        guard !folded.isEmpty else { return false }
        if range.length == 0 {
            return isOffsetFolded(range.location, in: markdown, folded: folded)
        }
        return regions(in: markdown).contains { region in
            folded.contains(region.startLine) && NSIntersectionRange(region.bodyRange, range).length > 0
        }
    }

    /// Returns the UTF-16 body ranges of every currently folded region in `markdown`.
    public static func foldedBodyRanges(in markdown: String, folded: Set<Int>) -> [NSRange] {
        guard !folded.isEmpty else { return [] }
        return regions(in: markdown).compactMap { region in
            folded.contains(region.startLine) ? region.bodyRange : nil
        }
    }

    /// Snaps `utf16Offset` to the end of the outermost enclosing folded header if it falls inside a hidden body.
    public static func visibleOffset(for utf16Offset: Int, in markdown: String, folded: Set<Int>) -> Int {
        let clamped = max(0, utf16Offset)
        guard !folded.isEmpty else { return clamped }
        for region in regions(in: markdown) {
            if region.bodyRange.location >= clamped { break }
            guard folded.contains(region.startLine), region.bodyRange.length > 0 else { continue }
            if clamped > region.bodyRange.location && clamped <= NSMaxRange(region.bodyRange) {
                return NSMaxRange(region.headerRange)
            }
        }
        return clamped
    }

    /// Serializes folded 1-based start lines into a deterministic comma-separated string (`"1,5,12"`).
    public static func serializeFoldedLines(_ folded: Set<Int>) -> String {
        folded.filter { $0 > 0 }.sorted().map(String.init).joined(separator: ",")
    }

    /// Parses serialized folded start lines and optionally prunes entries that no longer match a foldable region.
    public static func deserializeFoldedLines(_ encoded: String, validIn markdown: String? = nil) -> Set<Int> {
        guard !encoded.isEmpty else { return [] }
        var parsed: Set<Int> = []
        for token in encoded.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            if let line = Int(token), line > 0 {
                parsed.insert(line)
            }
        }
        if let markdown {
            let valid = Set(regions(in: markdown).map(\.startLine))
            parsed.formIntersection(valid)
        }
        return parsed
    }

    /// Encodes active valid fold lines for `markdown` as a portable JSON `FoldStateSnapshot`.
    public static func encodeFoldState(_ folded: Set<Int>, for markdown: String) -> Data {
        let valid = Set(regions(in: markdown).map(\.startLine))
        let snapshot = FoldStateSnapshot(startLines: Array(folded.intersection(valid)))
        return (try? JSONEncoder().encode(snapshot)) ?? Data()
    }

    /// Decodes a JSON `FoldStateSnapshot` and prunes any line numbers not valid in `markdown`.
    public static func decodeFoldState(_ data: Data, for markdown: String) -> Set<Int> {
        guard !data.isEmpty,
              let snapshot = try? JSONDecoder().decode(FoldStateSnapshot.self, from: data) else {
            return []
        }
        let valid = Set(regions(in: markdown).map(\.startLine))
        return Set(snapshot.startLines).intersection(valid)
    }

    /// Remaps folded 1-based start lines for an incremental UTF-16 range edit without building the full edited document.
    public static func remapStartLines(
        _ folded: Set<Int>,
        in old: String,
        editing editedRange: NSRange,
        replacement: String
    ) -> Set<Int> {
        guard !folded.isEmpty else { return folded }
        if editedRange.length == 0 && replacement.isEmpty { return folded }

        let oldLength = (old as NSString).length
        let start = max(0, min(editedRange.location, oldLength))
        let end = max(start, min(NSMaxRange(editedRange), oldLength))

        let lines = utf16LineInfos(in: old)
        guard !lines.isEmpty else { return [] }

        let editStartLineIdx = lineIndex(forUTF16Offset: start, in: lines)
        let editEndLineIdx = lineIndex(forUTF16Offset: end, in: lines)

        let deletedNewlines = countLineBreaks(in: (old as NSString).substring(with: NSRange(location: start, length: end - start)))
        let insertedNewlines = countLineBreaks(in: replacement)
        let shift = insertedNewlines - deletedNewlines

        let startsAtLineStart = start == lines[editStartLineIdx].range.location
        let endsAtLineStart = editEndLineIdx < lines.count && end == lines[editEndLineIdx].range.location
        let purePrefixInsert = start == end && startsAtLineStart && replacementEndsWithLineBreak(replacement)
        let pureWholeLineDelete = replacement.isEmpty && startsAtLineStart && endsAtLineStart && end > start

        var remapped = Set<Int>(minimumCapacity: folded.count)
        for line in folded {
            let lineIdx = line - 1
            if lineIdx < editStartLineIdx {
                remapped.insert(line)
            } else if purePrefixInsert && lineIdx >= editStartLineIdx {
                remapped.insert(line + shift)
            } else if pureWholeLineDelete && lineIdx >= editEndLineIdx {
                remapped.insert(line + shift)
            } else if lineIdx > editEndLineIdx {
                remapped.insert(line + shift)
            } else if shift == 0 && lineIdx == editStartLineIdx && lineIdx == editEndLineIdx {
                remapped.insert(line)
            }
        }
        return remapped
    }

    private static func lineIndex(forUTF16Offset offset: Int, in lines: [LineInfo]) -> Int {
        var low = 0
        var high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].range.location <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    private static func countLineBreaks(in text: String) -> Int {
        var count = 0
        var iterator = text.unicodeScalars.makeIterator()
        var pendingCR = false
        while let scalar = iterator.next() {
            if pendingCR {
                pendingCR = false
                if scalar == "\n" { continue }
            }
            switch scalar.value {
            case 0x0A, 0x0B, 0x0C, 0x85, 0x2028, 0x2029:
                count += 1
            case 0x0D:
                count += 1
                pendingCR = true
            default:
                break
            }
        }
        return count
    }

    private static func replacementEndsWithLineBreak(_ text: String) -> Bool {
        guard let last = text.unicodeScalars.last else { return false }
        switch last.value {
        case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029:
            return true
        default:
            return false
        }
    }

    private static func regionPriority(_ kind: FoldableRegion.Kind) -> Int {
        switch kind {
        case .heading: return 1
        case .codeFence, .callout, .frontmatter: return 2
        }
    }

    private static func isPreferredRegion(_ lhs: FoldableRegion, over rhs: FoldableRegion) -> Bool {
        let lhsPriority = regionPriority(lhs.kind)
        let rhsPriority = regionPriority(rhs.kind)
        if lhsPriority != rhsPriority {
            return lhsPriority > rhsPriority
        }
        if lhs.bodyRange.length != rhs.bodyRange.length {
            return lhs.bodyRange.length < rhs.bodyRange.length
        }
        return lhs.startLine > rhs.startLine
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

    private static func parseFrontmatterEndIndex(in lines: [LineInfo]) -> Int? {
        guard lines.count >= 2 else { return nil }
        var first = lines[0].text
        if first.hasPrefix("\u{FEFF}") {
            first = first.dropFirst()
        }
        guard isFrontmatterFence(first, allowDots: false) else { return nil }
        for i in 1..<lines.count {
            if isFrontmatterFence(lines[i].text, allowDots: true) {
                return i
            }
        }
        return nil
    }

    private static func isFrontmatterFence(_ line: Substring, allowDots: Bool) -> Bool {
        let rest: Substring
        if line.hasPrefix("---") {
            rest = line.dropFirst(3)
        } else if allowDots && line.hasPrefix("...") {
            rest = line.dropFirst(3)
        } else {
            return false
        }
        return rest.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
    }

    private static func parseCalloutKind(_ trimmedLeading: Substring) -> AlertKind? {
        guard trimmedLeading.first == ">" else { return nil }
        var rest = trimmedLeading.dropFirst()
        while let ch = rest.first, ch == " " || ch == "\t" {
            rest = rest.dropFirst()
        }
        guard rest.hasPrefix("[!") else { return nil }
        let afterOpen = rest.dropFirst(2)
        guard let closeIdx = afterOpen.firstIndex(of: "]") else { return nil }
        let trailing = afterOpen[afterOpen.index(after: closeIdx)...]
        guard trailing.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\r" }) else { return nil }
        let tag = afterOpen[..<closeIdx]
        guard tag.count >= 3 && tag.count <= 9 else { return nil }
        return AlertKind(rawValue: String(tag).uppercased())
    }

    private static func isBlockquoteLine(_ lineText: Substring) -> Bool {
        var spaces = 0
        var idx = lineText.startIndex
        while idx < lineText.endIndex {
            let ch = lineText[idx]
            if ch == " " {
                spaces += 1
                if spaces > 3 { return false }
                idx = lineText.index(after: idx)
            } else {
                return ch == ">"
            }
        }
        return false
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
