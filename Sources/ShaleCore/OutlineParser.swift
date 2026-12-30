import Foundation

/// A single heading entry extracted for the Table of Contents outline sidebar.
public struct OutlineHeading: Identifiable, Hashable, Sendable {
    public let id: String
    public let level: Int
    public let title: String
    public let slug: String
    /// 1-based line number in the source Markdown document.
    public let lineNumber: Int

    public init(level: Int, title: String, slug: String, lineNumber: Int) {
        self.id = "\(lineNumber)-\(slug)"
        self.level = level
        self.title = title
        self.slug = slug
        self.lineNumber = lineNumber
    }
}

/// Parses ATX headings (`#` through `######`) into a flat outline list with GitHub-compatible slugs.
public enum OutlineParser {
    private final class CachedHeadings: NSObject {
        let headings: [OutlineHeading]
        init(_ headings: [OutlineHeading]) {
            self.headings = headings
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedHeadings> = {
            let cache = NSCache<NSString, CachedHeadings>()
            cache.countLimit = 64
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()
    private static let hyphenCharacterSet = CharacterSet(charactersIn: "-")

    /// Extracts headings from Markdown text, ignoring YAML front matter and lines inside fenced code blocks.
    public static func parse(_ markdown: String) -> [OutlineHeading] {
        let key = markdown as NSString
        if let cached = sharedCache.cache.object(forKey: key) {
            return cached.headings
        }
        let headings = parseUncached(markdown)
        sharedCache.cache.setObject(CachedHeadings(headings), forKey: key, cost: markdown.utf8.count)
        return headings
    }

    /// Resolves an exact line and slug against the current Markdown text.
    public static func resolve(lineNumber: Int, slug: String, in markdown: String) -> OutlineTarget? {
        guard lineNumber > 0,
              let heading = parse(markdown).first(where: {
                  $0.lineNumber == lineNumber && $0.slug == slug
              }),
              let sourceRange = utf16LineRange(lineNumber: lineNumber, in: markdown) else {
            return nil
        }
        return OutlineTarget(heading: heading, sourceRange: sourceRange)
    }

    private static func parseUncached(_ markdown: String) -> [OutlineHeading] {
        var headings: [OutlineHeading] = []
        var slugCounts: [String: Int] = [:]
        var activeFence: UInt8 = 0
        var activeFenceLength = 0
        var inHTMLComment = false
        // A `# comment` in YAML front matter is not a heading.
        let frontMatterLineCount = frontMatterLineCount(in: markdown)

        let bytes = markdown.utf8
        var start = bytes.startIndex
        var lineIndex = 0

        func processLine(_ rawContent: Substring, index: Int) {
            if index < frontMatterLineCount { return }
            var content = rawContent
            // A UTF-8 byte order mark is not part of the first line's Markdown.
            if index == 0, content.unicodeScalars.first == "\u{FEFF}" {
                content = content[content.unicodeScalars.index(after: content.startIndex)...]
            }
            let line: Substring
            if let lastByte = content.utf8.last, lastByte == 0x0D {
                line = content[..<content.utf8.index(before: content.utf8.endIndex)]
            } else {
                line = content
            }

            if inHTMLComment {
                // An HTML comment block ends on the first line containing `-->`.
                if containsHTMLCommentClose(line) {
                    inHTMLComment = false
                }
                return
            }
            if let fence = parseFence(line) {
                if activeFence != 0 {
                    if activeFence == fence.byte && fence.length >= activeFenceLength && fence.isClosing {
                        activeFence = 0
                        activeFenceLength = 0
                    }
                } else {
                    activeFence = fence.byte
                    activeFenceLength = fence.length
                }
                return
            }

            if activeFence != 0 {
                return
            }

            if opensHTMLComment(line) {
                inHTMLComment = !containsHTMLCommentClose(line)
                return
            }

            guard let parsed = parseATXHeading(line) else {
                return
            }

            let baseSlug = slugify(parsed.title)
            let count = slugCounts[baseSlug, default: 0]
            slugCounts[baseSlug] = count + 1
            let uniqueSlug = count == 0 ? baseSlug : "\(baseSlug)-\(count)"

            headings.append(
                OutlineHeading(
                    level: parsed.level,
                    title: parsed.title,
                    slug: uniqueSlug,
                    lineNumber: index + 1
                )
            )
        }

        // CRLF is one Swift Character, so find LF in UTF-8 without allocating a line array.
        var cursor = start
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                let end: String.Index
                if cursor > start {
                    let prev = bytes.index(before: cursor)
                    end = bytes[prev] == 0x0D ? prev : cursor
                } else {
                    end = cursor
                }
                processLine(markdown[start..<end], index: lineIndex)
                lineIndex += 1
                cursor = bytes.index(after: cursor)
                start = cursor
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        processLine(markdown[start...], index: lineIndex)

        return headings
    }

    /// The number of leading lines that are YAML front matter, or 0 when the document has none.
    private static func frontMatterLineCount(in markdown: String) -> Int {
        // Only a document that opens with `---` can have front matter, so every other one skips the split.
        var scalars = markdown.unicodeScalars[...]
        if scalars.first == "\u{FEFF}" { scalars = scalars.dropFirst() }
        guard scalars.starts(with: "---".unicodeScalars) else { return 0 }
        // Split on LF in UTF-8, as the parser below does: CRLF is one Swift Character.
        let lines = markdown.utf8.split(separator: 0x0A, omittingEmptySubsequences: false)
        return MarkdownFrontMatter.detect(in: lines.lazy.map { Substring($0) })?.lineCount ?? 0
    }

    /// Returns the heading's line in the original UTF-16 source coordinates.
    public static func sourceRange(for heading: OutlineHeading, in markdown: String) -> NSRange? {
        utf16LineRange(lineNumber: heading.lineNumber, in: markdown)
    }

    /// Walks directly to 1-based `lineNumber` in UTF-8 and returns its UTF-16 `NSRange` without splitting the document.
    private static func utf16LineRange(lineNumber: Int, in markdown: String) -> NSRange? {
        guard lineNumber > 0 else { return nil }
        let bytes = markdown.utf8
        var start = bytes.startIndex
        var currentLine = 1
        var cursor = start
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                if currentLine == lineNumber {
                    let end: String.Index
                    if cursor > start {
                        let prev = bytes.index(before: cursor)
                        end = bytes[prev] == 0x0D ? prev : cursor
                    } else {
                        end = cursor
                    }
                    return NSRange(start..<end, in: markdown)
                }
                currentLine += 1
                cursor = bytes.index(after: cursor)
                start = cursor
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        guard currentLine == lineNumber else { return nil }
        return NSRange(start..<bytes.endIndex, in: markdown)
    }

    /// Produces a GitHub-style anchor slug for a heading title.
    public static func slugify(_ title: String) -> String {
        let utf8 = title.utf8
        var isAllASCII = true
        for b in utf8 where b >= 0x80 {
            isAllASCII = false
            break
        }
        if isAllASCII {
            var out: [UInt8] = []
            out.reserveCapacity(utf8.count)
            for b in utf8 {
                if b >= 0x41 && b <= 0x5A {
                    out.append(b + 32)
                } else if (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == 0x5F {
                    out.append(b)
                } else if b == 0x20 || b == 0x2D {
                    out.append(0x2D)
                }
            }
            var first = 0
            var last = out.count
            while first < last && out[first] == 0x2D {
                first += 1
            }
            while last > first && out[last - 1] == 0x2D {
                last -= 1
            }
            if first == last {
                return ""
            }
            return String(decoding: out[first..<last], as: UTF8.self)
        }

        let lower = title.lowercased()
        var result = ""
        result.reserveCapacity(lower.utf8.count)
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
                result.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "-" {
                result.append("-")
            }
        }
        return result.trimmingCharacters(in: hyphenCharacterSet)
    }

    private static func trimmingHorizontalWhitespace(_ s: Substring) -> Substring {
        var start = s.startIndex
        var end = s.endIndex
        let scalars = s.unicodeScalars
        while start < end {
            let scalar = scalars[start]
            if scalar == " " || scalar == "\t" || (scalar.value >= 0x80 && CharacterSet.whitespaces.contains(scalar)) {
                start = scalars.index(after: start)
            } else {
                break
            }
        }
        while end > start {
            let prev = scalars.index(before: end)
            let scalar = scalars[prev]
            if scalar == " " || scalar == "\t" || (scalar.value >= 0x80 && CharacterSet.whitespaces.contains(scalar)) {
                end = prev
            } else {
                break
            }
        }
        return s[start..<end]
    }

    private static func parseATXHeading(_ line: Substring) -> (level: Int, title: String)? {
        let bytes = line.utf8
        // Fast reject: ATX headings can only begin with ` ` (up to 3) or `#`.
        guard let firstByte = bytes.first, firstByte == 0x23 || firstByte == 0x20 else {
            return nil
        }
        // Up to 3 leading spaces are allowed for ATX headings in CommonMark.
        var leadingSpaces = 0
        var idx = bytes.startIndex
        while idx < bytes.endIndex && bytes[idx] == 0x20 && leadingSpaces < 3 {
            leadingSpaces += 1
            idx = bytes.index(after: idx)
        }

        var level = 0
        while idx < bytes.endIndex && bytes[idx] == 0x23 && level < 7 {
            level += 1
            idx = bytes.index(after: idx)
        }

        guard (1...6).contains(level) else {
            return nil
        }

        // Must be followed by whitespace or end of line.
        if idx < bytes.endIndex && bytes[idx] != 0x20 && bytes[idx] != 0x09 {
            return nil
        }

        var content = trimmingHorizontalWhitespace(line[idx...])
        // Strip optional trailing closing `#` sequence preceded by whitespace.
        // Scanned by hand: a backtracking regex is quadratic on long whitespace runs.
        var hashStart = content.endIndex
        let contentBytes = content.utf8
        while hashStart > contentBytes.startIndex {
            let prev = contentBytes.index(before: hashStart)
            if contentBytes[prev] == 0x23 {
                hashStart = prev
            } else {
                break
            }
        }
        if hashStart == content.startIndex {
            content = content[content.startIndex..<content.startIndex]
        } else if hashStart < content.endIndex, content[content.index(before: hashStart)].isWhitespace {
            content = content[..<hashStart]
        }

        let titleSlice = trimmingHorizontalWhitespace(content)
        guard !titleSlice.isEmpty else {
            return nil
        }
        return (level, String(titleSlice))
    }

    /// An HTML comment block starts with `<!--` after at most 3 spaces of indentation.
    private static func opensHTMLComment(_ line: Substring) -> Bool {
        let bytes = line.utf8
        guard let first = bytes.first, first == 0x3C || first == 0x20 else {
            return false
        }
        var idx = bytes.startIndex
        var spaces = 0
        while idx < bytes.endIndex && bytes[idx] == 0x20 && spaces < 4 {
            spaces += 1
            idx = bytes.index(after: idx)
        }
        guard spaces < 4 else { return false }
        let rest = bytes[idx...]
        guard rest.count >= 4 else { return false }
        let i0 = rest.startIndex
        let i1 = rest.index(after: i0)
        let i2 = rest.index(after: i1)
        let i3 = rest.index(after: i2)
        return rest[i0] == 0x3C && rest[i1] == 0x21 && rest[i2] == 0x2D && rest[i3] == 0x2D
    }

    private static func containsHTMLCommentClose(_ line: Substring) -> Bool {
        let bytes = line.utf8
        guard bytes.count >= 3 else { return false }
        var idx = bytes.startIndex
        while idx < bytes.endIndex {
            if bytes[idx] == 0x2D {
                let n1 = bytes.index(after: idx)
                if n1 < bytes.endIndex, bytes[n1] == 0x2D {
                    let n2 = bytes.index(after: n1)
                    if n2 < bytes.endIndex, bytes[n2] == 0x3E {
                        return true
                    }
                }
            }
            idx = bytes.index(after: idx)
        }
        return false
    }

    private static func parseFence(_ line: Substring) -> (byte: UInt8, length: Int, isClosing: Bool)? {
        let bytes = line.utf8
        guard let firstByte = bytes.first, firstByte == 0x60 || firstByte == 0x7E || firstByte == 0x20 else {
            return nil
        }
        var idx = bytes.startIndex
        var spaces = 0
        while idx < bytes.endIndex && bytes[idx] == 0x20 && spaces < 4 {
            spaces += 1
            idx = bytes.index(after: idx)
        }
        guard spaces < 4, idx < bytes.endIndex else { return nil }
        let fenceByte = bytes[idx]
        guard fenceByte == 0x60 || fenceByte == 0x7E else {
            return nil
        }
        var count = 0
        while idx < bytes.endIndex && bytes[idx] == fenceByte {
            count += 1
            idx = bytes.index(after: idx)
        }
        guard count >= 3 else {
            return nil
        }
        let rest = trimmingHorizontalWhitespace(line[idx...])
        if fenceByte == 0x60 && rest.utf8.contains(0x60) {
            return nil
        }
        return (fenceByte, count, rest.isEmpty)
    }
}
