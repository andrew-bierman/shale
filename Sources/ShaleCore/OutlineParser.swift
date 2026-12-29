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

    /// Extracts headings from Markdown text, ignoring YAML front matter and lines inside fenced code blocks.
    public static func parse(_ markdown: String) -> [OutlineHeading] {
        let key = markdown as NSString
        if let cached = sharedCache.cache.object(forKey: key) {
            return cached.headings
        }
        let headings = parse(lines: MarkdownSourceLine.split(markdown))
        sharedCache.cache.setObject(CachedHeadings(headings), forKey: key, cost: markdown.utf8.count)
        return headings
    }

    /// Resolves an exact line and slug against the current Markdown text.
    public static func resolve(lineNumber: Int, slug: String, in markdown: String) -> OutlineTarget? {
        let lines = MarkdownSourceLine.split(markdown)
        guard lineNumber > 0, lineNumber <= lines.count,
              let heading = parse(lines: lines).first(where: {
                  $0.lineNumber == lineNumber && $0.slug == slug
              }) else { return nil }
        return OutlineTarget(heading: heading, sourceRange: lines[lineNumber - 1].utf16Range)
    }

    private static func parse(lines: [MarkdownSourceLine]) -> [OutlineHeading] {
        var headings: [OutlineHeading] = []
        var slugCounts: [String: Int] = [:]
        var activeFence: Character?
        var activeFenceLength = 0
        var inHTMLComment = false
        // A `# comment` in YAML front matter is not a heading.
        let frontMatterLineCount = MarkdownFrontMatter.detect(in: lines.lazy.map(\.content))?.lineCount ?? 0

        for (index, sourceLine) in lines.enumerated() {
            if index < frontMatterLineCount { continue }
            var content = sourceLine.content
            // A UTF-8 byte order mark is not part of the first line's Markdown.
            if index == 0, content.unicodeScalars.first == "\u{FEFF}" {
                content = content[content.unicodeScalars.index(after: content.startIndex)...]
            }
            let line = content.hasSuffix("\r") ? content.dropLast() : content
            if inHTMLComment {
                // An HTML comment block ends on the first line containing `-->`.
                if line.range(of: "-->") != nil {
                    inHTMLComment = false
                }
                continue
            }
            if let fence = parseFence(line) {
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

            if opensHTMLComment(line) {
                inHTMLComment = line.range(of: "-->") == nil
                continue
            }

            guard let parsed = parseATXHeading(line) else {
                continue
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

        return headings
    }

    /// Returns the heading's line in the original UTF-16 source coordinates.
    public static func sourceRange(for heading: OutlineHeading, in markdown: String) -> NSRange? {
        let lines = sourceLines(markdown)
        guard heading.lineNumber > 0, heading.lineNumber <= lines.count else { return nil }
        let line = lines[heading.lineNumber - 1]
        return NSRange(line.startIndex..<line.endIndex, in: markdown)
    }

    private static func sourceLines(_ markdown: String) -> [Substring] {
        markdown.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
    }

    /// Produces a GitHub-style anchor slug for a heading title.
    public static func slugify(_ title: String) -> String {
        let lower = title.lowercased()
        var result = ""
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
                result.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "-" {
                result.append("-")
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static func parseATXHeading(_ line: Substring) -> (level: Int, title: String)? {
        // Up to 3 leading spaces are allowed for ATX headings in CommonMark.
        var leadingSpaces = 0
        var idx = line.startIndex
        while idx < line.endIndex && line[idx] == " " && leadingSpaces < 3 {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }

        var level = 0
        while idx < line.endIndex && line[idx] == "#" && level < 7 {
            level += 1
            idx = line.index(after: idx)
        }

        guard (1...6).contains(level) else {
            return nil
        }

        // Must be followed by whitespace or end of line.
        if idx < line.endIndex && line[idx] != " " && line[idx] != "\t" {
            return nil
        }

        var content = String(line[idx...]).trimmingCharacters(in: .whitespaces)
        // Strip optional trailing closing `#` sequence preceded by whitespace.
        // Scanned by hand: a backtracking regex is quadratic on long whitespace runs.
        var hashStart = content.endIndex
        while hashStart > content.startIndex, content[content.index(before: hashStart)] == "#" {
            hashStart = content.index(before: hashStart)
        }
        if hashStart == content.startIndex {
            content = ""
        } else if hashStart < content.endIndex, content[content.index(before: hashStart)].isWhitespace {
            content = String(content[..<hashStart])
        }

        let title = content.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else {
            return nil
        }
        return (level, title)
    }

    /// An HTML comment block starts with `<!--` after at most 3 spaces of indentation.
    private static func opensHTMLComment(_ line: Substring) -> Bool {
        let indent = line.prefix { $0 == " " }
        return indent.count < 4 && line.dropFirst(indent.count).hasPrefix("<!--")
    }

    private static func parseFence(_ line: Substring) -> (char: Character, length: Int, isClosing: Bool)? {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return nil }
        let trimmed = line.dropFirst(indent.count)
        guard let first = trimmed.first, first == "`" || first == "~" else {
            return nil
        }
        var count = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && trimmed[idx] == first {
            count += 1
            idx = trimmed.index(after: idx)
        }
        guard count >= 3 else {
            return nil
        }
        let rest = trimmed[idx...].trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") {
            return nil
        }
        return (first, count, rest.isEmpty)
    }
}
