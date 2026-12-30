import Foundation

/// Platform-neutral Core Spotlight searchable metadata record for a Markdown document.
public struct SpotlightDocumentRecord: Codable, Hashable, Sendable, Identifiable {
    public static let defaultDomainIdentifier = "com.andrewbierman.shale.documents"

    public let id: String
    public let domainIdentifier: String
    public let filePath: String?
    public let title: String
    public let snippet: String
    public let headings: [String]
    public let headingSlugs: [String]
    public let tags: [String]
    public let keywords: [String]
    public let wordCount: Int
    public let lineCount: Int
    public let byteCount: Int
    public let contentHash: String
    public let modifiedAt: Date?

    public init(
        id: String,
        domainIdentifier: String = SpotlightDocumentRecord.defaultDomainIdentifier,
        filePath: String?,
        title: String,
        snippet: String,
        headings: [String],
        headingSlugs: [String],
        tags: [String],
        keywords: [String],
        wordCount: Int,
        lineCount: Int,
        byteCount: Int,
        contentHash: String,
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.domainIdentifier = domainIdentifier
        self.filePath = filePath
        self.title = title
        self.snippet = snippet
        self.headings = headings
        self.headingSlugs = headingSlugs
        self.tags = tags
        self.keywords = keywords
        self.wordCount = wordCount
        self.lineCount = lineCount
        self.byteCount = byteCount
        self.contentHash = contentHash
        self.modifiedAt = modifiedAt
    }

    /// Returns `true` when the document has not been indexed yet or its content/identity changed.
    public func needsReindex(comparedTo previous: SpotlightDocumentRecord?) -> Bool {
        guard let previous else { return true }
        return previous.contentHash != contentHash
            || previous.title != title
            || previous.filePath != filePath
            || previous.domainIdentifier != domainIdentifier
    }

    /// Fast hash-only check for incremental Spotlight indexers that persist only `(id, contentHash)`.
    public func needsReindex(previousHash: String?) -> Bool {
        previousHash != contentHash
    }
}

/// Incremental Core Spotlight synchronization batch computed between two index snapshots.
public struct SpotlightIndexDiff: Equatable, Hashable, Sendable {
    public let upsert: [SpotlightDocumentRecord]
    public let deleteIDs: [String]
    public let unchangedCount: Int

    public init(
        upsert: [SpotlightDocumentRecord],
        deleteIDs: [String],
        unchangedCount: Int
    ) {
        self.upsert = upsert
        self.deleteIDs = deleteIDs
        self.unchangedCount = unchangedCount
    }

    public var isEmpty: Bool {
        upsert.isEmpty && deleteIDs.isEmpty
    }

    /// Computes minimal upserts and deletions to transition Spotlight from `previous` to `current`.
    public static func compute(
        previous: [SpotlightDocumentRecord],
        current: [SpotlightDocumentRecord]
    ) -> SpotlightIndexDiff {
        var previousByID: [String: SpotlightDocumentRecord] = [:]
        previousByID.reserveCapacity(previous.count)
        for record in previous {
            previousByID[record.id] = record
        }

        var currentIDs: Set<String> = []
        currentIDs.reserveCapacity(current.count)
        var upsert: [SpotlightDocumentRecord] = []
        var unchangedCount = 0

        for record in current {
            currentIDs.insert(record.id)
            if record.needsReindex(comparedTo: previousByID[record.id]) {
                upsert.append(record)
            } else {
                unchangedCount += 1
            }
        }

        let deleteIDs = previousByID.keys
            .filter { !currentIDs.contains($0) }
            .sorted()

        return SpotlightIndexDiff(
            upsert: upsert,
            deleteIDs: deleteIDs,
            unchangedCount: unchangedCount
        )
    }
}

/// Pure-Swift builder that extracts searchable Spotlight metadata, tags, snippets, and stable content hashes.
public enum SpotlightDocumentIndexBuilder: Sendable {
    public static let defaultSnippetLimit = 240

    private static let fnvOffsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
    private static let fnvPrime: UInt64 = 0x0000_0100_0000_01b3

    /// Builds a `SpotlightDocumentRecord` ready for Core Spotlight indexing.
    public static func build(
        id: String? = nil,
        markdown: String,
        fileURL: URL? = nil,
        modifiedAt: Date? = nil,
        domainIdentifier: String = SpotlightDocumentRecord.defaultDomainIdentifier,
        snippetLimit: Int = defaultSnippetLimit
    ) -> SpotlightDocumentRecord {
        let normalizedPath = fileURL?.standardizedFileURL.path
        let hash = contentHash(for: markdown)
        let resolvedID: String
        if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedID = id
        } else if let normalizedPath, !normalizedPath.isEmpty {
            resolvedID = normalizedPath
        } else {
            resolvedID = "shale-doc-\(hash)"
        }

        let title = TitleExtractor.extractTitle(from: markdown, fileURL: fileURL)
        let outline = OutlineParser.parse(markdown)
        let headings = outline.map(\.title)
        let headingSlugs = outline.map(\.slug)
        let tags = extractTags(from: markdown)
        let snippet = extractSnippet(from: markdown, fallbackTitle: title, maxLength: snippetLimit)
        let stats = DocumentStats.compute(markdown)

        let keywords = buildKeywords(
            tags: tags,
            headings: headings,
            fileURL: fileURL
        )

        return SpotlightDocumentRecord(
            id: resolvedID,
            domainIdentifier: domainIdentifier,
            filePath: normalizedPath,
            title: title,
            snippet: snippet,
            headings: headings,
            headingSlugs: headingSlugs,
            tags: tags,
            keywords: keywords,
            wordCount: stats.words,
            lineCount: stats.lines,
            byteCount: markdown.utf8.count,
            contentHash: hash,
            modifiedAt: modifiedAt
        )
    }

    /// Deterministic 64-bit FNV-1a lowercase hex digest of `markdown`'s exact UTF-8 bytes.
    public static func contentHash(for markdown: String) -> String {
        var hash = fnvOffsetBasis
        for byte in markdown.utf8 {
            hash ^= UInt64(byte)
            hash &*= fnvPrime
        }
        return hexString(for: hash)
    }

    /// Extracts unique lowercase `#tags` while skipping fenced code, inline code, HTML comments,
    /// Markdown headings, and URL fragments.
    public static func extractTags(from markdown: String) -> [String] {
        let lines = nonCodeProseLines(from: markdown, skipHeadings: true)
        var seen: Set<String> = []
        var result: [String] = []

        for line in lines {
            let cleaned = stripInlineCodeAndLinkDestinations(line)
            extractTags(fromLine: cleaned, seen: &seen, into: &result)
        }

        return result
    }

    /// Produces a compact plain-text Spotlight preview snippet, omitting front matter, code blocks,
    /// and Markdown syntax decoration.
    public static func extractSnippet(
        from markdown: String,
        fallbackTitle: String? = nil,
        maxLength: Int = defaultSnippetLimit
    ) -> String {
        let limit = max(1, maxLength)
        let proseLines = nonCodeProseLines(from: markdown, skipHeadings: true)

        var collected = ""
        for rawLine in proseLines {
            let plain = plainLineForSnippet(rawLine)
            guard !plain.isEmpty else { continue }
            if !collected.isEmpty {
                collected.append(" ")
            }
            collected.append(plain)
            if collected.count > limit + 32 {
                break
            }
        }

        if collected.isEmpty {
            let fallback = (fallbackTitle ?? TitleExtractor.extractTitle(from: markdown))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return truncateOnWordBoundary(fallback, maxLength: limit)
        }

        return truncateOnWordBoundary(collected, maxLength: limit)
    }

    // MARK: - Line Filtering

    private static func nonCodeProseLines(
        from markdown: String,
        skipHeadings: Bool
    ) -> [Substring] {
        let sourceLines = MarkdownSourceLine.split(markdown)
        var index = 0

        // Skip optional leading YAML front matter (`---` ... `---` or `...`).
        if !sourceLines.isEmpty {
            let first = stripLeadingBOM(sourceLines[0].content)
            if first.trimmingCharacters(in: .whitespaces) == "---" {
                var closingIndex: Int?
                for candidate in 1..<sourceLines.count {
                    let trimmed = sourceLines[candidate].content.trimmingCharacters(in: .whitespaces)
                    if trimmed == "---" || trimmed == "..." {
                        closingIndex = candidate
                        break
                    }
                }
                if let closingIndex {
                    index = closingIndex + 1
                }
            }
        }

        var result: [Substring] = []
        var activeFenceChar: Character?
        var activeFenceLength = 0
        var htmlComments = HTMLCommentBlock()

        while index < sourceLines.count {
            let raw = index == 0 ? stripLeadingBOM(sourceLines[index].content) : sourceLines[index].content
            index += 1

            if let fence = parseFence(raw) {
                if let current = activeFenceChar {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        activeFenceChar = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceLength = fence.length
                }
                continue
            }

            if activeFenceChar != nil {
                continue
            }

            if htmlComments.consume(raw) {
                continue
            }

            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }

            if skipHeadings && isATXHeading(raw) {
                continue
            }

            if isThematicBreak(trimmed) {
                continue
            }

            result.append(raw)
        }

        return result
    }

    private static func stripLeadingBOM(_ line: Substring) -> Substring {
        guard line.unicodeScalars.first == "\u{FEFF}" else { return line }
        return line[line.unicodeScalars.index(after: line.startIndex)...]
    }

    private static func parseFence(_ line: Substring) -> (char: Character, length: Int, isClosing: Bool)? {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return nil }
        let trimmed = line.dropFirst(indent.count)
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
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

    private static func isATXHeading(_ line: Substring) -> Bool {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return false }
        let trimmed = line.dropFirst(indent.count)
        var hashes = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && trimmed[idx] == "#" && hashes < 7 {
            hashes += 1
            idx = trimmed.index(after: idx)
        }
        guard (1...6).contains(hashes) else { return false }
        return idx == trimmed.endIndex || trimmed[idx] == " " || trimmed[idx] == "\t"
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let stripped = trimmed.filter { $0 != " " && $0 != "\t" }
        guard stripped.count >= 3, let first = stripped.first,
              first == "-" || first == "*" || first == "_" else {
            return false
        }
        return stripped.allSatisfy { $0 == first }
    }

    // MARK: - Tag Extraction

    private static func stripInlineCodeAndLinkDestinations(_ line: Substring) -> String {
        var output = ""
        output.reserveCapacity(line.count)
        var idx = line.startIndex

        while idx < line.endIndex {
            let ch = line[idx]

            // Skip inline code spans (`...` or ``...``).
            if ch == "`" {
                var tickEnd = idx
                var tickCount = 0
                while tickEnd < line.endIndex && line[tickEnd] == "`" {
                    tickCount += 1
                    tickEnd = line.index(after: tickEnd)
                }
                if let closingRange = findClosingBackticks(in: line, from: tickEnd, count: tickCount) {
                    output.append(" ")
                    idx = closingRange.upperBound
                    continue
                }
                output.append(contentsOf: line[idx..<tickEnd])
                idx = tickEnd
                continue
            }

            // Replace Markdown link destination `](url)` with a space so `#anchor` fragments aren't tags.
            if ch == "]",
               let next = line.index(idx, offsetBy: 1, limitedBy: line.endIndex),
               next < line.endIndex,
               line[next] == "(" {
                var cursor = line.index(after: next)
                var depth = 1
                while cursor < line.endIndex && depth > 0 {
                    if line[cursor] == "(" { depth += 1 }
                    else if line[cursor] == ")" { depth -= 1 }
                    cursor = line.index(after: cursor)
                }
                if depth == 0 {
                    output.append(" ")
                    idx = cursor
                    continue
                }
            }

            output.append(ch)
            idx = line.index(after: idx)
        }

        return output
    }

    private static func findClosingBackticks(
        in line: Substring,
        from start: Substring.Index,
        count: Int
    ) -> Range<Substring.Index>? {
        var idx = start
        while idx < line.endIndex {
            if line[idx] == "`" {
                let runStart = idx
                var runLength = 0
                while idx < line.endIndex && line[idx] == "`" {
                    runLength += 1
                    idx = line.index(after: idx)
                }
                if runLength == count {
                    return runStart..<idx
                }
            } else {
                idx = line.index(after: idx)
            }
        }
        return nil
    }

    private static func extractTags(
        fromLine line: String,
        seen: inout Set<String>,
        into result: inout [String]
    ) {
        var idx = line.startIndex
        while idx < line.endIndex {
            guard line[idx] == "#" else {
                idx = line.index(after: idx)
                continue
            }

            // Require boundary before `#` to avoid matching URL fragments or mid-word `#`.
            if idx > line.startIndex {
                let prev = line[line.index(before: idx)]
                if !isTagLeadingBoundary(prev) {
                    idx = line.index(after: idx)
                    continue
                }
            }

            let tagStart = line.index(after: idx)
            guard tagStart < line.endIndex, line[tagStart].isLetter else {
                idx = tagStart
                continue
            }

            var tagEnd = line.index(after: tagStart)
            while tagEnd < line.endIndex && isTagBodyCharacter(line[tagEnd]) {
                tagEnd = line.index(after: tagEnd)
            }

            // Trim any trailing separator (`-`, `_`, `/`) so `#swift/` normalizes cleanly to `swift`.
            var trimmedEnd = tagEnd
            while trimmedEnd > tagStart {
                let last = line[line.index(before: trimmedEnd)]
                if last == "/" || last == "-" || last == "_" {
                    trimmedEnd = line.index(before: trimmedEnd)
                } else {
                    break
                }
            }

            if trimmedEnd > tagStart {
                let normalized = line[tagStart..<trimmedEnd].lowercased()
                if seen.insert(normalized).inserted {
                    result.append(normalized)
                }
            }

            idx = tagEnd
        }
    }

    private static func isTagLeadingBoundary(_ ch: Character) -> Bool {
        ch.isWhitespace || ch == "(" || ch == "[" || ch == "{" || ch == "," || ch == ";" || ch == ":"
    }

    private static func isTagBodyCharacter(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "/"
    }

    // MARK: - Snippet Formatting

    private static func plainLineForSnippet(_ rawLine: Substring) -> String {
        var line = rawLine.trimmingCharacters(in: .whitespaces)

        // Strip leading blockquote markers (`> `).
        while line.hasPrefix(">") {
            line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        // Strip bullet list markers (`- `, `* `, `+ `) and task list checkboxes (`[ ] `, `[x] `).
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[ ] ") || line.hasPrefix("[x] ") || line.hasPrefix("[X] ") {
                line = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
        } else if let orderedRest = stripOrderedListMarker(line) {
            line = orderedRest
        }

        guard !line.isEmpty else { return "" }

        // Collapse Markdown links `[label](dest)` and images `![alt](dest)` to their visible text.
        line = flattenMarkdownLinks(line)

        // Strip inline emphasis, strikethrough, and inline code delimiters.
        var stripped = ""
        stripped.reserveCapacity(line.count)
        var previousWasSpace = false
        for ch in line {
            if ch == "*" || ch == "_" || ch == "`" || ch == "~" {
                continue
            }
            if ch.isWhitespace {
                if !previousWasSpace {
                    stripped.append(" ")
                    previousWasSpace = true
                }
            } else {
                stripped.append(ch)
                previousWasSpace = false
            }
        }

        return stripped.trimmingCharacters(in: .whitespaces)
    }

    private static func stripOrderedListMarker(_ line: String) -> String? {
        var idx = line.startIndex
        var digits = 0
        while idx < line.endIndex && line[idx].isASCII && line[idx].isNumber && digits < 9 {
            digits += 1
            idx = line.index(after: idx)
        }
        guard digits > 0, idx < line.endIndex, line[idx] == "." || line[idx] == ")" else {
            return nil
        }
        let afterPunct = line.index(after: idx)
        guard afterPunct < line.endIndex, line[afterPunct] == " " || line[afterPunct] == "\t" else {
            return nil
        }
        return line[afterPunct...].trimmingCharacters(in: .whitespaces)
    }

    private static func flattenMarkdownLinks(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var idx = text.startIndex

        while idx < text.endIndex {
            let isImage = text[idx] == "!"
            let bracketStart: String.Index
            if isImage {
                let next = text.index(after: idx)
                if next < text.endIndex && text[next] == "[" {
                    bracketStart = next
                } else {
                    output.append(text[idx])
                    idx = next
                    continue
                }
            } else if text[idx] == "[" {
                bracketStart = idx
            } else {
                output.append(text[idx])
                idx = text.index(after: idx)
                continue
            }

            let labelStart = text.index(after: bracketStart)
            if let closeBracket = text[labelStart...].firstIndex(of: "]") {
                let afterBracket = text.index(after: closeBracket)
                if afterBracket < text.endIndex && text[afterBracket] == "(" {
                    var cursor = text.index(after: afterBracket)
                    var depth = 1
                    while cursor < text.endIndex && depth > 0 {
                        if text[cursor] == "(" { depth += 1 }
                        else if text[cursor] == ")" { depth -= 1 }
                        cursor = text.index(after: cursor)
                    }
                    if depth == 0 {
                        output.append(contentsOf: text[labelStart..<closeBracket])
                        idx = cursor
                        continue
                    }
                }
            }

            output.append(text[idx])
            idx = text.index(after: idx)
        }

        return output
    }

    private static func truncateOnWordBoundary(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        guard maxLength > 1 else { return "…" }

        let targetLength = maxLength - 1
        let cutoff = text.index(text.startIndex, offsetBy: targetLength)
        let prefix = text[..<cutoff]
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            let wordTrimmed = prefix[..<lastSpace].trimmingCharacters(in: .whitespaces)
            if !wordTrimmed.isEmpty {
                return "\(wordTrimmed)…"
            }
        }
        return "\(prefix.trimmingCharacters(in: .whitespaces))…"
    }

    // MARK: - Keywords & Hashing

    private static func buildKeywords(
        tags: [String],
        headings: [String],
        fileURL: URL?
    ) -> [String] {
        var seen: Set<String> = []
        var keywords: [String] = []

        func appendUnique(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                keywords.append(trimmed)
            }
        }

        for tag in tags {
            appendUnique(tag)
        }
        for heading in headings {
            appendUnique(heading)
        }
        if let stem = fileURL?.deletingPathExtension().lastPathComponent {
            appendUnique(stem)
        }

        return keywords
    }

    private static func hexString(for value: UInt64) -> String {
        let digits: [UInt8] = Array("0123456789abcdef".utf8)
        var bytes = [UInt8](repeating: 0, count: 16)
        var remaining = value
        for offset in stride(from: 15, through: 0, by: -1) {
            bytes[offset] = digits[Int(remaining & 0x0F)]
            remaining >>= 4
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
