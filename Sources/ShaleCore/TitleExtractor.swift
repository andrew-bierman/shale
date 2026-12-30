import Foundation

/// Resolves a clean document title from YAML frontmatter, the first heading, or the filename.
public enum TitleExtractor {
    /// Describes the resolved title and where it was extracted from.
    public struct ResolvedTitle: Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            case frontmatter
            case atxHeading(level: Int)
            case setextHeading(level: Int)
            case filename
            case untitled
        }

        public let title: String
        public let source: Source

        public init(title: String, source: Source) {
            self.title = title
            self.source = source
        }
    }

    /// Returns the document title from YAML frontmatter `title:`, falling back to the first level-1
    /// heading (ATX `#` or Setext `===`), the filename stem, or `"Untitled"`.
    public static func extractTitle(from markdown: String, fileURL: URL? = nil) -> String {
        resolveTitle(from: markdown, fileURL: fileURL, fallbackToAnyHeading: false).title
    }

    /// Resolves the document title along with its source.
    ///
    /// Precedence:
    /// 1. Top-level YAML frontmatter `title:` (quoted or unquoted).
    /// 2. First level-1 heading (ATX `#` or Setext `===`) outside frontmatter, code fences, and HTML comments.
    /// 3. When `fallbackToAnyHeading` is `true`, the first ATX or Setext heading of any level.
    /// 4. Non-empty filename stem from `fileURL`.
    /// 5. `"Untitled"`.
    public static func resolveTitle(
        from markdown: String,
        fileURL: URL? = nil,
        fallbackToAnyHeading: Bool = false
    ) -> ResolvedTitle {
        let lines = normalizedLines(markdown)
        var bodyStartIndex = 0

        if let frontmatter = frontmatterRange(in: lines) {
            bodyStartIndex = frontmatter.bodyStartIndex
            if let frontmatterTitle = parseFrontmatterTitle(from: frontmatter.content) {
                return ResolvedTitle(title: frontmatterTitle, source: .frontmatter)
            }
        }

        if let heading = firstHeading(in: lines[bodyStartIndex...], fallbackToAnyHeading: fallbackToAnyHeading) {
            return heading
        }

        if let fileURL {
            let stem = fileURL.deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stem.isEmpty {
                return ResolvedTitle(title: stem, source: .filename)
            }
        }

        return ResolvedTitle(title: "Untitled", source: .untitled)
    }

    /// Extracts the top-level `title:` value from leading YAML frontmatter, if present and non-empty.
    public static func extractFrontmatterTitle(from markdown: String) -> String? {
        let lines = normalizedLines(markdown)
        guard let frontmatter = frontmatterRange(in: lines) else { return nil }
        return parseFrontmatterTitle(from: frontmatter.content)
    }

    // MARK: - Shared Frontmatter & Line Helpers

    /// Splits Markdown into lines, stripping an initial UTF-8 BOM and stray trailing CRs.
    static func normalizedLines(_ markdown: String) -> [Substring] {
        let raw = MarkdownSourceLine.split(markdown)
        return raw.enumerated().map { index, sourceLine in
            var content = sourceLine.content
            if index == 0, content.unicodeScalars.first == "\u{FEFF}" {
                content = content[content.unicodeScalars.index(after: content.startIndex)...]
            }
            return content.hasSuffix("\r") ? content.dropLast() : content
        }
    }

    /// Locates a valid leading YAML frontmatter block (`---` closed by `---` or `...`).
    static func frontmatterRange(in lines: [Substring]) -> (content: ArraySlice<Substring>, bodyStartIndex: Int)? {
        guard lines.count >= 2, isFrontmatterOpening(lines[0]) else {
            return nil
        }
        for index in 1..<lines.count {
            if isFrontmatterClosing(lines[index]) {
                return (content: lines[1..<index], bodyStartIndex: index + 1)
            }
        }
        return nil
    }

    private static func isFrontmatterOpening(_ line: Substring) -> Bool {
        guard line.hasPrefix("---") else { return false }
        return line.dropFirst(3).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isFrontmatterClosing(_ line: Substring) -> Bool {
        guard line.hasPrefix("---") || line.hasPrefix("...") else { return false }
        return line.dropFirst(3).allSatisfy { $0 == " " || $0 == "\t" }
    }

    // MARK: - YAML Frontmatter Title Parsing

    private static func parseFrontmatterTitle(from lines: ArraySlice<Substring>) -> String? {
        var idx = lines.startIndex
        while idx < lines.endIndex {
            let line = lines[idx]
            idx = lines.index(after: idx)

            // Only top-level YAML mapping keys (zero leading indentation).
            guard let first = line.first, !first.isWhitespace, first != "#" else {
                continue
            }
            guard let colonIndex = line.firstIndex(of: ":") else {
                continue
            }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces)
            guard key.lowercased() == "title" else {
                continue
            }

            let afterColon = line.index(after: colonIndex)
            if afterColon < line.endIndex && line[afterColon] != " " && line[afterColon] != "\t" {
                continue
            }

            let rawValue = line[afterColon...].trimmingCharacters(in: .whitespaces)
            guard !rawValue.isEmpty else {
                return nil
            }

            if isYAMLBlockScalarHeader(rawValue) {
                var blockLines: [String] = []
                while idx < lines.endIndex {
                    let next = lines[idx]
                    if next.allSatisfy({ $0 == " " || $0 == "\t" }) {
                        idx = lines.index(after: idx)
                        continue
                    }
                    guard next.first == " " || next.first == "\t" else {
                        break
                    }
                    blockLines.append(next.trimmingCharacters(in: .whitespaces))
                    idx = lines.index(after: idx)
                }
                let joined = blockLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                return joined.isEmpty ? nil : joined
            }

            return parseYAMLScalar(rawValue)
        }
        return nil
    }

    private static func isYAMLBlockScalarHeader(_ value: String) -> Bool {
        guard let first = value.first, first == "|" || first == ">" else { return false }
        var rest = value.dropFirst()
        if let commentIdx = rest.firstIndex(of: "#") {
            let before = rest[..<commentIdx]
            if before.isEmpty || before.last?.isWhitespace == true {
                rest = before
            }
        }
        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        return trimmed.count <= 2 && trimmed.allSatisfy { $0 == "+" || $0 == "-" || "123456789".contains($0) }
    }

    private static func parseYAMLScalar(_ raw: String) -> String? {
        guard let first = raw.first else { return nil }

        if first == "\"" {
            return parseDoubleQuotedYAMLString(raw)
        }
        if first == "'" {
            return parseSingleQuotedYAMLString(raw)
        }
        if first == "#" {
            return nil
        }

        // Unquoted plain scalar: strip inline YAML comment preceded by whitespace.
        var end = raw.endIndex
        var idx = raw.startIndex
        while idx < raw.endIndex {
            if raw[idx] == "#", idx > raw.startIndex, raw[raw.index(before: idx)].isWhitespace {
                end = idx
                break
            }
            idx = raw.index(after: idx)
        }
        let trimmed = raw[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed == "~" || trimmed.lowercased() == "null" {
            return nil
        }
        return trimmed
    }

    private static func parseDoubleQuotedYAMLString(_ raw: String) -> String? {
        var result = ""
        var index = raw.index(after: raw.startIndex)
        var closed = false

        while index < raw.endIndex {
            let ch = raw[index]
            if ch == "\\" {
                let next = raw.index(after: index)
                guard next < raw.endIndex else { return nil }
                let escaped = raw[next]
                switch escaped {
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                case "/": result.append("/")
                case "n", "r": result.append(" ")
                case "t": result.append("\t")
                default: result.append(escaped)
                }
                index = raw.index(after: next)
                continue
            }
            if ch == "\"" {
                closed = true
                index = raw.index(after: index)
                break
            }
            result.append(ch)
            index = raw.index(after: index)
        }

        guard closed else { return nil }
        let trailing = raw[index...].trimmingCharacters(in: .whitespaces)
        guard trailing.isEmpty || trailing.hasPrefix("#") else { return nil }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseSingleQuotedYAMLString(_ raw: String) -> String? {
        var result = ""
        var index = raw.index(after: raw.startIndex)
        var closed = false

        while index < raw.endIndex {
            let ch = raw[index]
            if ch == "'" {
                let next = raw.index(after: index)
                if next < raw.endIndex && raw[next] == "'" {
                    result.append("'")
                    index = raw.index(after: next)
                    continue
                }
                closed = true
                index = next
                break
            }
            result.append(ch)
            index = raw.index(after: index)
        }

        guard closed else { return nil }
        let trailing = raw[index...].trimmingCharacters(in: .whitespaces)
        guard trailing.isEmpty || trailing.hasPrefix("#") else { return nil }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - ATX & Setext Heading Extraction

    private static func firstHeading(
        in lines: ArraySlice<Substring>,
        fallbackToAnyHeading: Bool
    ) -> ResolvedTitle? {
        var activeFence: Character?
        var activeFenceLength = 0
        var comment = HTMLCommentBlock()
        var paragraphLines: [String] = []
        var firstNonH1: ResolvedTitle?

        for line in lines {
            if activeFence == nil, comment.consume(line) {
                paragraphLines.removeAll()
                continue
            }

            if let fence = parseFence(line) {
                paragraphLines.removeAll()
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

            if let atx = parseATXHeading(line) {
                paragraphLines.removeAll()
                guard !atx.title.isEmpty else {
                    continue
                }
                let resolved = ResolvedTitle(title: plainText(atx.title), source: .atxHeading(level: atx.level))
                if atx.level == 1 {
                    return resolved
                }
                if firstNonH1 == nil {
                    firstNonH1 = resolved
                }
                continue
            }

            if !paragraphLines.isEmpty, let setextLevel = parseSetextUnderline(line) {
                let rawTitle = paragraphLines.joined(separator: " ")
                paragraphLines.removeAll()
                let resolved = ResolvedTitle(
                    title: plainText(rawTitle),
                    source: .setextHeading(level: setextLevel)
                )
                if setextLevel == 1 {
                    return resolved
                }
                if firstNonH1 == nil {
                    firstNonH1 = resolved
                }
                continue
            }

            if isSetextParagraphCandidate(line) {
                paragraphLines.append(line.trimmingCharacters(in: .whitespaces))
            } else {
                paragraphLines.removeAll()
            }
        }

        return fallbackToAnyHeading ? firstNonH1 : nil
    }

    static func parseATXHeading(_ line: Substring) -> (level: Int, title: String)? {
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

        guard (1...6).contains(level) else { return nil }
        if idx < line.endIndex && line[idx] != " " && line[idx] != "\t" {
            return nil
        }

        var content = String(line[idx...]).trimmingCharacters(in: .whitespaces)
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
        return (level, title)
    }

    private static func parseSetextUnderline(_ line: Substring) -> Int? {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return nil }
        let rest = line.dropFirst(indent.count)
        guard let marker = rest.first, marker == "=" || marker == "-" else { return nil }
        let run = rest.prefix { $0 == marker }
        guard !run.isEmpty else { return nil }
        let trailing = rest.dropFirst(run.count)
        guard trailing.allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
        return marker == "=" ? 1 : 2
    }

    private static func isSetextParagraphCandidate(_ line: Substring) -> Bool {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return false }
        let trimmed = line.dropFirst(indent.count)
        guard let first = trimmed.first, first != "\t" else { return false }
        if trimmed.allSatisfy({ $0 == " " || $0 == "\t" }) { return false }
        if first == ">" { return false }
        if isThematicBreak(trimmed) { return false }
        if isListMarker(trimmed) { return false }
        return true
    }

    private static func isThematicBreak(_ trimmed: Substring) -> Bool {
        guard let marker = trimmed.first, marker == "-" || marker == "*" || marker == "_" else {
            return false
        }
        var count = 0
        for ch in trimmed {
            if ch == marker {
                count += 1
            } else if ch != " " && ch != "\t" {
                return false
            }
        }
        return count >= 3
    }

    private static func isListMarker(_ trimmed: Substring) -> Bool {
        guard let first = trimmed.first else { return false }
        if first == "-" || first == "*" || first == "+" {
            let next = trimmed.dropFirst()
            return next.isEmpty || next.first == " " || next.first == "\t"
        }
        if first.isASCII && first.isNumber {
            var digits = 0
            var idx = trimmed.startIndex
            while idx < trimmed.endIndex, trimmed[idx].isASCII, trimmed[idx].isNumber, digits < 10 {
                digits += 1
                idx = trimmed.index(after: idx)
            }
            guard (1...9).contains(digits), idx < trimmed.endIndex else { return false }
            let delimiter = trimmed[idx]
            guard delimiter == "." || delimiter == ")" else { return false }
            let after = trimmed.index(after: idx)
            return after == trimmed.endIndex || trimmed[after] == " " || trimmed[after] == "\t"
        }
        return false
    }

    static func parseFence(_ line: Substring) -> (char: Character, length: Int, isClosing: Bool)? {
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
        guard count >= 3 else { return nil }
        let rest = trimmed[idx...].trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") {
            return nil
        }
        return (first, count, rest.isEmpty)
    }

    /// Drops inline Markdown syntax (`**bold**`, `[text](url)`, `` `code` ``) so the title reads as rendered.
    private static func plainText(_ title: String) -> String {
        // Titles without inline syntax characters are returned untouched.
        guard title.contains(where: { "*_`[]\\&~".contains($0) }),
              let rendered = try? AttributedString(
            markdown: title,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return title
        }
        let plain = String(rendered.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? title : plain
    }
}
