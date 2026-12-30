import Foundation

/// Describes a single chunk produced by `MarkdownChunker`, including 1-based line bounds
/// and a deterministic 64-bit FNV-1a content digest for incremental re-chunking.
public struct MarkdownChunk: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let text: String
    public let startLine: Int
    public let endLine: Int
    public let contentHash: String

    public init(text: String, startLine: Int, endLine: Int, contentHash: String) {
        self.id = "\(startLine)-\(contentHash)"
        self.text = text
        self.startLine = startLine
        self.endLine = endLine
        self.contentHash = contentHash
    }
}

/// Result of incrementally re-chunking an updated Markdown document against a previous chunk snapshot.
public struct MarkdownChunkDiff: Equatable, Sendable {
    public let chunks: [MarkdownChunk]
    /// Number of leading chunks whose content is byte-identical to the previous snapshot.
    public let unchangedPrefixCount: Int
    /// Number of trailing chunks whose content is byte-identical to the previous snapshot.
    public let unchangedSuffixCount: Int

    public init(
        chunks: [MarkdownChunk],
        unchangedPrefixCount: Int,
        unchangedSuffixCount: Int
    ) {
        self.chunks = chunks
        self.unchangedPrefixCount = unchangedPrefixCount
        self.unchangedSuffixCount = unchangedSuffixCount
    }

    /// Total number of unchanged prefix and suffix chunks that callers can reuse without re-rendering.
    public var reusedCount: Int {
        unchangedPrefixCount + unchangedSuffixCount
    }

    /// Index range inside `chunks` that must be re-rendered.
    public var changedRange: Range<Int> {
        unchangedPrefixCount..<(chunks.count - unchangedSuffixCount)
    }

    /// Whether the entire chunk sequence is byte-identical to the previous snapshot.
    public var isUnchanged: Bool {
        changedRange.isEmpty
    }
}

/// Splits long Markdown so that no single view has to lay all of it out at once.
///
/// A split never falls inside a fenced code block, display math block, or a table. Documents that
/// define reference links or footnotes stay whole, because a later piece could not see the definition.
public enum MarkdownChunker {
    private static let maxCachedBytes = 2 * 1024 * 1024
    private static let fnvOffsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
    private static let fnvPrime: UInt64 = 0x0000_0100_0000_01b3

    private final class ChunkCacheKey: NSObject {
        let source: String
        let maxLines: Int
        private let cachedHash: Int

        init(source: String, maxLines: Int) {
            self.source = source
            self.maxLines = maxLines
            var hasher = Hasher()
            hasher.combine(source)
            hasher.combine(maxLines)
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? ChunkCacheKey else { return false }
            if self === other { return true }
            return cachedHash == other.cachedHash
                && maxLines == other.maxLines
                && source == other.source
        }
    }

    private final class CachedChunks: NSObject {
        let chunks: [String]
        init(_ chunks: [String]) {
            self.chunks = chunks
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<ChunkCacheKey, CachedChunks> = {
            let cache = NSCache<ChunkCacheKey, CachedChunks>()
            cache.countLimit = 32
            cache.totalCostLimit = 8 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    public static func chunks(for source: String, maxLines: Int = 200) -> [String] {
        guard maxLines > 0 else { return [source] }

        // Single UTF-8 pre-scan counts lines and detects reference/footnote definitions (`[id]:`)
        // without allocating `[Substring]` arrays or bridging to `NSString`.
        let preScan = scanLinesAndDefinitions(in: source)
        guard preScan.lineCount > maxLines else { return [source] }

        let byteCount = source.utf8.count
        let cacheKey = byteCount <= maxCachedBytes ? ChunkCacheKey(source: source, maxLines: maxLines) : nil
        if let cacheKey, let cached = sharedCache.cache.object(forKey: cacheKey) {
            return cached.chunks
        }

        if preScan.hasDefinition {
            if let cacheKey {
                sharedCache.cache.setObject(CachedChunks([source]), forKey: cacheKey, cost: byteCount)
            }
            return [source]
        }

        // Stream scalar lines directly and slice contiguous chunk ranges out of `source.unicodeScalars`
        // (preserving `\r` before `\n` on CRLF inputs without intermediate `[Substring]` buffers or `.joined`).
        let chunks = computeRawChunks(in: source, lineCount: preScan.lineCount, maxLines: maxLines).map(\.text)
        if let cacheKey {
            sharedCache.cache.setObject(CachedChunks(chunks), forKey: cacheKey, cost: byteCount)
        }
        return chunks
    }

    /// Returns structured chunk descriptors with 1-based line ranges and deterministic content hashes.
    public static func chunkDescriptors(for source: String, maxLines: Int = 200) -> [MarkdownChunk] {
        guard maxLines > 0 else {
            let lineCount = scanLinesAndDefinitions(in: source).lineCount
            return [makeDescriptor(text: source, startLine: 1, endLine: max(1, lineCount))]
        }
        let preScan = scanLinesAndDefinitions(in: source)
        guard preScan.lineCount > maxLines, !preScan.hasDefinition else {
            return [makeDescriptor(text: source, startLine: 1, endLine: max(1, preScan.lineCount))]
        }
        return computeRawChunks(in: source, lineCount: preScan.lineCount, maxLines: maxLines).map { raw in
            makeDescriptor(text: raw.text, startLine: raw.startLine, endLine: raw.endLine)
        }
    }

    /// Incrementally re-chunks `updatedSource`, reporting unchanged prefix/suffix chunk counts and
    /// the minimal `changedRange` that needs layout invalidation.
    public static func rechunk(
        previous: [MarkdownChunk],
        updatedSource: String,
        maxLines: Int = 200
    ) -> MarkdownChunkDiff {
        let updated = chunkDescriptors(for: updatedSource, maxLines: maxLines)
        guard !previous.isEmpty, !updated.isEmpty else {
            return MarkdownChunkDiff(
                chunks: updated,
                unchangedPrefixCount: 0,
                unchangedSuffixCount: 0
            )
        }

        let maxPrefix = min(previous.count, updated.count)
        var prefixCount = 0
        while prefixCount < maxPrefix,
              previous[prefixCount].contentHash == updated[prefixCount].contentHash,
              ExternalFileSyncPolicy.sameBytes(previous[prefixCount].text, updated[prefixCount].text) {
            prefixCount += 1
        }

        let remainingPrev = previous.count - prefixCount
        let remainingUpdated = updated.count - prefixCount
        let maxSuffix = min(remainingPrev, remainingUpdated)
        var suffixCount = 0
        while suffixCount < maxSuffix {
            let prevChunk = previous[previous.count - 1 - suffixCount]
            let nextChunk = updated[updated.count - 1 - suffixCount]
            if prevChunk.contentHash == nextChunk.contentHash,
               ExternalFileSyncPolicy.sameBytes(prevChunk.text, nextChunk.text) {
                suffixCount += 1
            } else {
                break
            }
        }

        return MarkdownChunkDiff(
            chunks: updated,
            unchangedPrefixCount: prefixCount,
            unchangedSuffixCount: suffixCount
        )
    }

    private static func makeDescriptor(text: String, startLine: Int, endLine: Int) -> MarkdownChunk {
        MarkdownChunk(
            text: text,
            startLine: startLine,
            endLine: endLine,
            contentHash: contentHash(for: text)
        )
    }

    private static func contentHash(for text: String) -> String {
        var hash = fnvOffsetBasis
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= fnvPrime
        }
        let digits: [UInt8] = Array("0123456789abcdef".utf8)
        var bytes = [UInt8](repeating: 0, count: 16)
        var remaining = hash
        for offset in stride(from: 15, through: 0, by: -1) {
            bytes[offset] = digits[Int(remaining & 0x0F)]
            remaining >>= 4
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func computeRawChunks(
        in source: String,
        lineCount: Int,
        maxLines: Int
    ) -> [(text: String, startLine: Int, endLine: Int)] {
        let scalars = source.unicodeScalars
        let bytes = source.utf8
        var chunks: [(text: String, startLine: Int, endLine: Int)] = []
        chunks.reserveCapacity(lineCount / max(1, maxLines / 2) + 1)

        var chunkStart = scalars.startIndex
        var chunkStartLine = 1
        var lineStart = scalars.startIndex
        var cursor = bytes.startIndex
        var currentLineNumber = 0
        var currentCount = 0
        var fence: Fence?
        var inDisplayMath = false

        func processLine(endingAt lineEnd: String.Index, nextLineStart: String.Index?) {
            let line = Substring(scalars[lineStart..<lineEnd])
            currentLineNumber += 1
            currentCount += 1

            if let open = fence {
                let at = start(of: line)
                // A quoted fence ends with its quote, and one on a list line with its list item. Any
                // other indented four or more may be text in an indented code block, so it also ends
                // where the text moves back out.
                let outside = open.listColumn.map { at.indent < $0 } ?? (open.indent >= 4 && at.indent < open.indent - 3)
                let movedOut = outside && !isAllWhitespace(at.body)
                if at.quotes >= open.quotes, !movedOut {
                    // It closes on the same character, at least as long, with nothing after it, and
                    // is neither quoted deeper nor indented much further than the opener.
                    let deepest = open.listColumn.map { $0 + 3 } ?? max(3, open.indent)
                    if at.quotes == open.quotes, at.indent <= deepest,
                       let run = fenceRun(at.body), run.char == open.char, run.length >= open.length,
                       isAllWhitespace(at.body.drop(while: { $0 == open.char })) {
                        fence = nil
                    }
                    return
                }
                fence = nil
            }
            if let opened = openedFence(line) {
                fence = opened
                return
            }
            if isDisplayMathDelimiter(line) {
                inDisplayMath.toggle()
                return
            }
            if inDisplayMath {
                return
            }
            let isBlank = isAllWhitespace(line)
            let isFull = currentCount >= maxLines && !isTableLine(line)
            if isFull || (isBlank && currentCount >= maxLines / 2) {
                chunks.append((
                    text: String(scalars[chunkStart..<lineEnd]),
                    startLine: chunkStartLine,
                    endLine: currentLineNumber
                ))
                currentCount = 0
                chunkStartLine = currentLineNumber + 1
                if let nextLineStart {
                    chunkStart = nextLineStart
                } else {
                    chunkStart = lineEnd
                }
            }
        }

        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                let nextStart = bytes.index(after: cursor)
                processLine(endingAt: cursor, nextLineStart: nextStart)
                lineStart = nextStart
                cursor = nextStart
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        processLine(endingAt: bytes.endIndex, nextLineStart: nil)

        if currentCount > 0 {
            chunks.append((
                text: String(scalars[chunkStart..<scalars.endIndex]),
                startLine: chunkStartLine,
                endLine: currentLineNumber
            ))
        }
        return chunks
    }

    private static func isTableLine(_ line: Substring) -> Bool {
        line.utf8.contains(UInt8(ascii: "|"))
    }

    private static func isDisplayMathDelimiter(_ line: Substring) -> Bool {
        let at = start(of: line)
        guard at.indent < 4, at.body.hasPrefix("$$") else { return false }
        let rest = at.body.dropFirst(2)
        // Single-line `$$x^2$$` is self-contained and does not open a multi-line math block.
        return isAllWhitespace(rest)
    }

    private static func scanLinesAndDefinitions(in source: String) -> (lineCount: Int, hasDefinition: Bool) {
        if let fast = source.utf8.withContiguousStorageIfAvailable({ buf -> (Int, Bool) in
            var lineCount = 1
            var hasDefinition = false
            var atLeadingSpaces = true
            var lineStartsWithBracket = false
            var prevWasCloseBracket = false

            for i in 0..<buf.count {
                let b = buf[i]
                if b == 0x0A {
                    lineCount += 1
                    atLeadingSpaces = true
                    lineStartsWithBracket = false
                    prevWasCloseBracket = false
                } else if atLeadingSpaces {
                    if b == 0x20 {
                        continue
                    }
                    atLeadingSpaces = false
                    if b == UInt8(ascii: "[") {
                        lineStartsWithBracket = true
                    }
                } else if lineStartsWithBracket && !hasDefinition {
                    if prevWasCloseBracket && b == UInt8(ascii: ":") {
                        hasDefinition = true
                    }
                    prevWasCloseBracket = (b == UInt8(ascii: "]"))
                }
            }
            return (lineCount, hasDefinition)
        }) {
            return fast
        }

        var lineCount = 1
        var hasDefinition = false
        var atLeadingSpaces = true
        var lineStartsWithBracket = false
        var prevWasCloseBracket = false
        for b in source.utf8 {
            if b == 0x0A {
                lineCount += 1
                atLeadingSpaces = true
                lineStartsWithBracket = false
                prevWasCloseBracket = false
            } else if atLeadingSpaces {
                if b == 0x20 { continue }
                atLeadingSpaces = false
                if b == UInt8(ascii: "[") {
                    lineStartsWithBracket = true
                }
            } else if lineStartsWithBracket && !hasDefinition {
                if prevWasCloseBracket && b == UInt8(ascii: ":") {
                    hasDefinition = true
                }
                prevWasCloseBracket = (b == UInt8(ascii: "]"))
            }
        }
        return (lineCount, hasDefinition)
    }

    private static func isAllWhitespace(_ slice: Substring) -> Bool {
        for byte in slice.utf8 {
            if byte >= 0x80 {
                return slice.allSatisfy(\.isWhitespace)
            }
            if byte != 0x20 && !(byte >= 0x09 && byte <= 0x0D) {
                return false
            }
        }
        return true
    }

    private struct Fence {
        let char: Character
        let length: Int
        let indent: Int
        let quotes: Int
        /// Where the list item's text starts, for a fence opened on the list line itself.
        let listColumn: Int?
    }

    /// A line's quote markers, how far the text after them is indented, and that text.
    private static func start(of line: Substring) -> (quotes: Int, indent: Int, body: Substring) {
        var body = line
        var quotes = 0
        while case let rest = body.drop(while: { $0 == " " }), rest.first == ">" {
            body = rest.dropFirst()
            if body.first == " " { body = body.dropFirst() }
            quotes += 1
        }
        var indent = 0
        while let character = body.first, character == " " || character == "\t" {
            indent += character == "\t" ? 4 : 1
            body = body.dropFirst()
        }
        return (quotes, indent, body)
    }

    /// The fence this line opens, which may follow a list marker.
    private static func openedFence(_ line: Substring) -> Fence? {
        let at = start(of: line)
        var body = at.body
        var listColumn: Int?
        let number = body.prefix(while: \.isNumber)
        let marker = body.dropFirst(number.count)
        if let mark = marker.first, (number.isEmpty ? "-*+" : ".)").contains(mark), marker.dropFirst().first == " " {
            let text = marker.dropFirst().drop(while: { $0 == " " })
            listColumn = at.indent + body.count - text.count
            body = text
        }
        return fenceRun(body).map {
            Fence(
                char: $0.char,
                length: $0.length,
                indent: listColumn ?? at.indent,
                quotes: at.quotes,
                listColumn: listColumn
            )
        }
    }

    /// The run of backticks or tildes that opens or closes a fenced code block.
    private static func fenceRun(_ body: Substring) -> (char: Character, length: Int)? {
        guard let firstByte = body.utf8.first,
              firstByte == UInt8(ascii: "`") || firstByte == UInt8(ascii: "~") else { return nil }
        let bytes = body.utf8
        var cursor = bytes.startIndex
        var length = 0
        while cursor < bytes.endIndex, bytes[cursor] == firstByte {
            length += 1
            cursor = bytes.index(after: cursor)
        }
        // Backticks again on the same line make it inline code, not a fence.
        guard length >= 3 else { return nil }
        if firstByte == UInt8(ascii: "`"), bytes[cursor...].contains(UInt8(ascii: "`")) {
            return nil
        }
        return (firstByte == UInt8(ascii: "`") ? "`" : "~", length)
    }
}
