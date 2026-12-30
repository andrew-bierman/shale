import Foundation

/// Splits long Markdown so that no single view has to lay all of it out at once.
///
/// A split never falls inside a fenced code block or a table. Documents that define reference
/// links or footnotes stay whole, because a later piece could not see the definition.
public enum MarkdownChunker {
    private static let maxCachedBytes = 2 * 1024 * 1024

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
        let scalars = source.unicodeScalars
        let bytes = source.utf8
        var chunks: [String] = []
        chunks.reserveCapacity(preScan.lineCount / max(1, maxLines / 2) + 1)

        var chunkStart = scalars.startIndex
        var lineStart = scalars.startIndex
        var cursor = bytes.startIndex
        var currentCount = 0
        var fence: Fence?

        func processLine(endingAt lineEnd: String.Index, nextLineStart: String.Index?) {
            let line = Substring(scalars[lineStart..<lineEnd])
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
            let isBlank = isAllWhitespace(line)
            let isFull = currentCount >= maxLines && !line.utf8.contains(UInt8(ascii: "|"))
            if isFull || (isBlank && currentCount >= maxLines / 2) {
                chunks.append(String(scalars[chunkStart..<lineEnd]))
                currentCount = 0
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
            chunks.append(String(scalars[chunkStart..<scalars.endIndex]))
        }
        if let cacheKey {
            sharedCache.cache.setObject(CachedChunks(chunks), forKey: cacheKey, cost: byteCount)
        }
        return chunks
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
