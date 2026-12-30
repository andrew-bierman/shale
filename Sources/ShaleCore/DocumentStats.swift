import Foundation

/// Live word, character, and line counts for a Markdown document, plus rich CJK-aware document analytics.
public struct DocumentStats: Equatable, Sendable {
    /// Default adult prose reading speed in words per minute.
    public static let defaultReadingWordsPerMinute = 200
    /// Default spoken presentation speed in words per minute.
    public static let defaultSpeakingWordsPerMinute = 130

    private static let maxCachedSourceUTF8Bytes = 1_048_576

    private final class SnapshotCacheKey: NSObject {
        let source: String
        let readingWPM: Int
        let speakingWPM: Int
        private let cachedHash: Int

        init(source: String, readingWPM: Int, speakingWPM: Int) {
            self.source = source
            self.readingWPM = readingWPM
            self.speakingWPM = speakingWPM

            var hasher = Hasher()
            hasher.combine(readingWPM)
            hasher.combine(speakingWPM)
            let utf16 = source.utf16
            let count = utf16.count
            hasher.combine(count)
            var sampled = 0
            for unit in utf16 {
                hasher.combine(unit)
                sampled += 1
                if sampled == 64 { break }
            }
            if count > 64 {
                for unit in utf16.suffix(min(64, count - 64)) {
                    hasher.combine(unit)
                }
            }
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? SnapshotCacheKey else { return false }
            if self === other { return true }
            return cachedHash == other.cachedHash
                && readingWPM == other.readingWPM
                && speakingWPM == other.speakingWPM
                && source.utf16.count == other.source.utf16.count
                && source.utf16.elementsEqual(other.source.utf16)
        }
    }

    private final class SnapshotBox: NSObject {
        let snapshot: Snapshot
        init(_ snapshot: Snapshot) {
            self.snapshot = snapshot
        }
    }

    private final class SnapshotCacheHolder: @unchecked Sendable {
        let cache: NSCache<SnapshotCacheKey, SnapshotBox> = {
            let cache = NSCache<SnapshotCacheKey, SnapshotBox>()
            cache.countLimit = 32
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
    }

    private static let snapshotCache = SnapshotCacheHolder()

    /// Comprehensive, immutable document analytics snapshot.
    public struct Snapshot: Equatable, Hashable, Sendable {
        /// CJK-aware total word count (`proseWords + codeWords`).
        public let words: Int
        /// Whitespace-delimited word count (matches `DocumentStats.compute(_:).words`).
        public let whitespaceWords: Int
        /// CJK-aware word count for prose only (excluding fenced code blocks and block HTML comments).
        public let proseWords: Int
        /// CJK-aware word count inside fenced code blocks.
        public let codeWords: Int
        /// Total extended grapheme cluster count (`source.count`).
        public let characters: Int
        /// Total non-whitespace grapheme cluster count.
        public let charactersWithoutWhitespace: Int
        /// Count of CJK script characters (Han ideographs, Hiragana, Katakana, and Hangul).
        public let cjkCharacters: Int
        /// Total line count (`0` for empty text, otherwise `1 + newline count`).
        public let lines: Int
        /// Estimated reading time in seconds derived from `proseWords`.
        public let readingTimeSeconds: Int
        /// Estimated speaking time in seconds derived from `proseWords`.
        public let speakingTimeSeconds: Int
        /// Number of checked GFM task list items outside code fences and HTML comments.
        public let completedTasks: Int
        /// Total number of GFM task list items outside code fences and HTML comments.
        public let totalTasks: Int
        /// Number of ATX headings outside code fences and HTML comments.
        public let headings: Int
        /// Number of Markdown links (inline, reference, autolinks, and wiki links) outside code and HTML comments.
        public let links: Int
        /// Number of Markdown images (inline, reference, and wiki embeds) outside code and HTML comments.
        public let images: Int
        /// Number of fenced code blocks outside HTML comments.
        public let codeBlocks: Int

        public init(
            words: Int = 0,
            whitespaceWords: Int = 0,
            proseWords: Int = 0,
            codeWords: Int = 0,
            characters: Int = 0,
            charactersWithoutWhitespace: Int = 0,
            cjkCharacters: Int = 0,
            lines: Int = 0,
            readingTimeSeconds: Int = 0,
            speakingTimeSeconds: Int = 0,
            completedTasks: Int = 0,
            totalTasks: Int = 0,
            headings: Int = 0,
            links: Int = 0,
            images: Int = 0,
            codeBlocks: Int = 0
        ) {
            self.words = words
            self.whitespaceWords = whitespaceWords
            self.proseWords = proseWords
            self.codeWords = codeWords
            self.characters = characters
            self.charactersWithoutWhitespace = charactersWithoutWhitespace
            self.cjkCharacters = cjkCharacters
            self.lines = lines
            self.readingTimeSeconds = readingTimeSeconds
            self.speakingTimeSeconds = speakingTimeSeconds
            self.completedTasks = completedTasks
            self.totalTasks = totalTasks
            self.headings = headings
            self.links = links
            self.images = images
            self.codeBlocks = codeBlocks
        }

        /// Lightweight basic counts matching `DocumentStats.compute(_:)`.
        public var basic: DocumentStats {
            DocumentStats(words: whitespaceWords, characters: characters, lines: lines)
        }

        /// Remaining unchecked tasks (`max(0, totalTasks - completedTasks)`).
        public var remainingTasks: Int {
            max(0, totalTasks - completedTasks)
        }

        /// Completion ratio in `0.0...1.0`, or `nil` when the document contains no task list items.
        public var taskCompletionRatio: Double? {
            guard totalTasks > 0 else { return nil }
            return Double(completedTasks) / Double(totalTasks)
        }

        /// Reading time rounded up to whole minutes (`0` when `readingTimeSeconds == 0`).
        public var readingTimeMinutes: Int {
            readingTimeSeconds == 0 ? 0 : (readingTimeSeconds + 59) / 60
        }

        /// Speaking time rounded up to whole minutes (`0` when `speakingTimeSeconds == 0`).
        public var speakingTimeMinutes: Int {
            speakingTimeSeconds == 0 ? 0 : (speakingTimeSeconds + 59) / 60
        }

        /// Reading time as a `Duration`.
        public var readingDuration: Duration {
            .seconds(readingTimeSeconds)
        }

        /// Speaking time as a `Duration`.
        public var speakingDuration: Duration {
            .seconds(speakingTimeSeconds)
        }

        /// Computes a full analytics snapshot for `source`.
        public static func compute(
            _ source: String,
            readingWordsPerMinute: Int = DocumentStats.defaultReadingWordsPerMinute,
            speakingWordsPerMinute: Int = DocumentStats.defaultSpeakingWordsPerMinute
        ) -> Snapshot {
            DocumentStats.snapshot(
                source,
                readingWordsPerMinute: readingWordsPerMinute,
                speakingWordsPerMinute: speakingWordsPerMinute
            )
        }
    }

    public let words: Int
    public let characters: Int
    public let lines: Int

    public init(words: Int, characters: Int, lines: Int) {
        self.words = words
        self.characters = characters
        self.lines = lines
    }

    public static func compute(_ source: String) -> DocumentStats {
        guard !source.isEmpty else {
            return DocumentStats(words: 0, characters: 0, lines: 0)
        }
        if let ascii = source.utf8.withContiguousStorageIfAvailable({ scanASCIIBasicCounts($0) }) ?? nil {
            return DocumentStats(words: ascii.words, characters: ascii.characters, lines: ascii.lines)
        }
        var words = 0
        var inWord = false
        var lines = 1
        var characters = 0
        for ch in source {
            characters += 1
            if ch.isNewline {
                lines += 1
                inWord = false
            } else if ch.isWhitespace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return DocumentStats(words: words, characters: characters, lines: lines)
    }

    private struct ASCIIBasicCounts {
        let words: Int
        let characters: Int
        let nonWhitespaceCharacters: Int
        let lines: Int
    }

    /// Single-pass contiguous UTF-8 scanner matching Swift `Character` grapheme/newline/whitespace
    /// semantics on pure ASCII (`0x00...0x7F`), treating `\r\n` as a single newline grapheme cluster.
    private static func scanASCIIBasicCounts(_ buf: UnsafeBufferPointer<UInt8>) -> ASCIIBasicCounts? {
        for i in 0..<buf.count where buf[i] >= 0x80 {
            return nil
        }
        var words = 0
        var inWord = false
        var lines = 1
        var characters = 0
        var nonWhitespace = 0
        var i = 0
        while i < buf.count {
            let b = buf[i]
            characters += 1
            if b == 0x0D {
                lines += 1
                inWord = false
                if i + 1 < buf.count, buf[i + 1] == 0x0A {
                    i += 2
                    continue
                }
            } else if b == 0x0A || b == 0x0B || b == 0x0C {
                lines += 1
                inWord = false
            } else if b == 0x09 || b == 0x20 {
                inWord = false
            } else {
                nonWhitespace += 1
                if !inWord {
                    inWord = true
                    words += 1
                }
            }
            i += 1
        }
        return ASCIIBasicCounts(
            words: words,
            characters: characters,
            nonWhitespaceCharacters: nonWhitespace,
            lines: lines
        )
    }

    /// Computes a full CJK-aware analytics snapshot including prose/code split, reading & speaking
    /// times, task progress, and structural Markdown element counts.
    public static func snapshot(
        _ source: String,
        readingWordsPerMinute: Int = defaultReadingWordsPerMinute,
        speakingWordsPerMinute: Int = defaultSpeakingWordsPerMinute
    ) -> Snapshot {
        guard !source.isEmpty else {
            return Snapshot()
        }

        let effectiveReadingWPM = max(1, readingWordsPerMinute)
        let effectiveSpeakingWPM = max(1, speakingWordsPerMinute)
        let utf8ByteCount = source.utf8.count
        let cacheKey: SnapshotCacheKey? = utf8ByteCount <= maxCachedSourceUTF8Bytes
            ? SnapshotCacheKey(
                source: source,
                readingWPM: effectiveReadingWPM,
                speakingWPM: effectiveSpeakingWPM
            )
            : nil
        if let cacheKey, let cached = snapshotCache.cache.object(forKey: cacheKey) {
            return cached.snapshot
        }

        // Single pass over ASCII bytes (when pure ASCII) or grapheme clusters for exact consistency
        // with `DocumentStats.compute(_:)` without a duplicate `source.count` traversal.
        var whitespaceWords = 0
        var lines = 1
        var totalCharacters = 0
        var charactersWithoutWhitespace = 0
        var cjkCharacters = 0

        if let ascii = source.utf8.withContiguousStorageIfAvailable({ scanASCIIBasicCounts($0) }) ?? nil {
            whitespaceWords = ascii.words
            lines = ascii.lines
            totalCharacters = ascii.characters
            charactersWithoutWhitespace = ascii.nonWhitespaceCharacters
        } else {
            var inWhitespaceWord = false
            for ch in source {
                totalCharacters += 1
                if ch.isNewline {
                    lines += 1
                    inWhitespaceWord = false
                } else if ch.isWhitespace {
                    inWhitespaceWord = false
                } else {
                    charactersWithoutWhitespace += 1
                    if !inWhitespaceWord {
                        inWhitespaceWord = true
                        whitespaceWords += 1
                    }
                    if isCJKCharacter(ch) {
                        cjkCharacters += 1
                    }
                }
            }
        }

        // Line-based Markdown structural pass separating prose from fenced code blocks and comments.
        let normalizedLines = TitleExtractor.normalizedLines(source)
        var activeFence: Character?
        var activeFenceLength = 0
        var comment = HTMLCommentBlock()
        var proseWords = 0
        var codeWords = 0
        var codeBlocks = 0
        var proseLines: [Substring] = []
        proseLines.reserveCapacity(normalizedLines.count)

        for line in normalizedLines {
            if activeFence == nil, comment.consume(line) {
                continue
            }

            if let fence = TitleExtractor.parseFence(line) {
                if let current = activeFence {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        activeFence = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFence = fence.char
                    activeFenceLength = fence.length
                    codeBlocks += 1
                }
                continue
            }

            if activeFence != nil {
                codeWords += countWordsCJK(line)
            } else {
                proseLines.append(line)
                proseWords += countWordsCJK(stripTaskListPrefix(line))
            }
        }

        let utf8 = source.utf8
        let tasks = utf8.contains(UInt8(ascii: "[")) ? TaskListEditor.parse(source) : []
        var completedTasks = 0
        for task in tasks where task.isChecked {
            completedTasks += 1
        }

        let mayContainHeading = utf8.contains(UInt8(ascii: "#"))
            || utf8.contains(UInt8(ascii: "="))
            || utf8.contains(UInt8(ascii: "-"))
        let headings = mayContainHeading ? OutlineParser.parse(source).count : 0
        let (links, images) = countLinksAndImages(in: proseLines)

        let readingTimeSeconds = estimatedSeconds(forWords: proseWords, wordsPerMinute: effectiveReadingWPM)
        let speakingTimeSeconds = estimatedSeconds(forWords: proseWords, wordsPerMinute: effectiveSpeakingWPM)

        let computed = Snapshot(
            words: proseWords + codeWords,
            whitespaceWords: whitespaceWords,
            proseWords: proseWords,
            codeWords: codeWords,
            characters: totalCharacters,
            charactersWithoutWhitespace: charactersWithoutWhitespace,
            cjkCharacters: cjkCharacters,
            lines: lines,
            readingTimeSeconds: readingTimeSeconds,
            speakingTimeSeconds: speakingTimeSeconds,
            completedTasks: completedTasks,
            totalTasks: tasks.count,
            headings: headings,
            links: links,
            images: images,
            codeBlocks: codeBlocks
        )
        if let cacheKey {
            snapshotCache.cache.setObject(SnapshotBox(computed), forKey: cacheKey, cost: utf8ByteCount)
        }
        return computed
    }

    /// Counts words with CJK awareness: each Han ideograph and Japanese Kana character counts as
    /// one word alongside whitespace-delimited non-CJK alphanumeric words.
    public static func cjkAwareWordCount(_ text: String) -> Int {
        countWordsCJK(text[...])
    }

    /// Estimates reading or speaking duration in whole seconds (rounded up, `0` for `<= 0` words).
    public static func estimatedSeconds(forWords words: Int, wordsPerMinute: Int) -> Int {
        guard words > 0 else { return 0 }
        let rate = max(1, wordsPerMinute)
        let (product, overflow) = words.multipliedReportingOverflow(by: 60)
        if overflow || product > Int.max - (rate - 1) {
            return Int((Double(words) * 60.0 / Double(rate)).rounded(.up))
        }
        return (product + rate - 1) / rate
    }

    // MARK: - CJK-Aware Word & Character Classification

    private static func countWordsCJK(_ text: Substring) -> Int {
        if let asciiWords = text.utf8.withContiguousStorageIfAvailable({ buf -> Int? in
            for i in 0..<buf.count where buf[i] >= 0x80 {
                return nil
            }
            var words = 0
            var inWord = false
            var hasAlnum = false
            for i in 0..<buf.count {
                let b = buf[i]
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    if inWord && hasAlnum { words += 1 }
                    inWord = false
                    hasAlnum = false
                } else {
                    inWord = true
                    if (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z")) ||
                       (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z")) ||
                       (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9")) {
                        hasAlnum = true
                    }
                }
            }
            if inWord && hasAlnum { words += 1 }
            return words
        }) ?? nil {
            return asciiWords
        }

        var words = 0
        var inWord = false
        var currentRunHasWordChar = false

        @inline(__always)
        func flushWord() {
            if inWord && currentRunHasWordChar {
                words += 1
            }
            inWord = false
            currentRunHasWordChar = false
        }

        for ch in text {
            if ch.isWhitespace || ch.isNewline {
                flushWord()
                continue
            }

            let firstScalar = ch.unicodeScalars.first?.value ?? 0
            if isCJKIdeographScalar(firstScalar) || isKanaScalar(firstScalar) {
                flushWord()
                words += 1
                continue
            }

            if isCJKPunctuationScalar(firstScalar) {
                flushWord()
                continue
            }

            inWord = true
            if ch.isLetter || ch.isNumber {
                currentRunHasWordChar = true
            }
        }

        flushWord()
        return words
    }

    private static func isCJKCharacter(_ ch: Character) -> Bool {
        guard let value = ch.unicodeScalars.first?.value else { return false }
        return isCJKIdeographScalar(value) || isKanaScalar(value) || isHangulScalar(value)
    }

    private static func isCJKIdeographScalar(_ value: UInt32) -> Bool {
        switch value {
        case 0x3005...0x3007,   // Ideographic iteration/closing/zero marks (々, 〆, 〇)
             0x3400...0x4DBF,   // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0x20000...0x2A6DF, // CJK Unified Ideographs Extension B
             0x2A700...0x2B73F, // CJK Unified Ideographs Extension C
             0x2B740...0x2B81F, // CJK Unified Ideographs Extension D
             0x2B820...0x2CEAF, // CJK Unified Ideographs Extension E
             0x2CEB0...0x2EBEF, // CJK Unified Ideographs Extension F
             0x2F800...0x2FA1F, // CJK Compatibility Ideographs Supplement
             0x30000...0x3134F, // CJK Unified Ideographs Extension G
             0x31350...0x323AF: // CJK Unified Ideographs Extension H
            return true
        default:
            return false
        }
    }

    private static func isKanaScalar(_ value: UInt32) -> Bool {
        switch value {
        case 0x3041...0x3096, // Hiragana letters
             0x309D...0x309F, // Hiragana iteration marks & digraph
             0x30A1...0x30FA, // Katakana letters
             0x30FC...0x30FF, // Katakana prolonged sound & iteration marks
             0x31F0...0x31FF, // Katakana Phonetic Extensions
             0xFF66...0xFF9D: // Halfwidth Katakana letters
            return true
        default:
            return false
        }
    }

    private static func isHangulScalar(_ value: UInt32) -> Bool {
        switch value {
        case 0x1100...0x11FF, // Hangul Jamo
             0x3130...0x318F, // Hangul Compatibility Jamo
             0xA960...0xA97F, // Hangul Jamo Extended-A
             0xAC00...0xD7AF, // Hangul Syllables
             0xD7B0...0xD7FF: // Hangul Jamo Extended-B
            return true
        default:
            return false
        }
    }

    private static func isCJKPunctuationScalar(_ value: UInt32) -> Bool {
        switch value {
        case 0x3000...0x303F, // CJK Symbols and Punctuation (excluding 0x3005...0x3007 checked earlier)
             0x30FB,          // Katakana middle dot (・)
             0xFF01...0xFF0F, // Fullwidth ASCII punctuation
             0xFF1A...0xFF20, // Fullwidth punctuation
             0xFF3B...0xFF40, // Fullwidth brackets & accents
             0xFF5B...0xFF65: // Fullwidth braces & halfwidth punctuation
            return true
        default:
            return false
        }
    }

    private static func stripTaskListPrefix(_ line: Substring) -> Substring {
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex else { return line }
        let marker = line[idx]
        guard marker == "-" || marker == "*" || marker == "+" else { return line }
        idx = line.index(after: idx)
        guard idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") else { return line }
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex && line[idx] == "[" else { return line }
        let stateIdx = line.index(after: idx)
        guard stateIdx < line.endIndex else { return line }
        let stateChar = line[stateIdx]
        guard stateChar == " " || stateChar == "x" || stateChar == "X" else { return line }
        let closeIdx = line.index(after: stateIdx)
        guard closeIdx < line.endIndex && line[closeIdx] == "]" else { return line }
        let afterClose = line.index(after: closeIdx)
        guard afterClose < line.endIndex && (line[afterClose] == " " || line[afterClose] == "\t") else {
            return line
        }
        return line[afterClose...]
    }

    // MARK: - Link & Image Scanner

    private static func countLinksAndImages(in proseLines: [Substring]) -> (links: Int, images: Int) {
        var referenceDefinitions: Set<String> = []
        var definitionLineIndices: Set<Int> = []

        var lineIdx = 0
        while lineIdx < proseLines.count {
            if let def = parseReferenceDefinitionHeader(proseLines[lineIdx]) {
                if def.hasDestination {
                    referenceDefinitions.insert(def.label)
                    definitionLineIndices.insert(lineIdx)
                } else if lineIdx + 1 < proseLines.count {
                    let nextTrimmed = proseLines[lineIdx + 1].trimmingCharacters(in: .whitespaces)
                    if !nextTrimmed.isEmpty && !nextTrimmed.hasPrefix("[") && !nextTrimmed.hasPrefix("#") {
                        referenceDefinitions.insert(def.label)
                        definitionLineIndices.insert(lineIdx)
                        definitionLineIndices.insert(lineIdx + 1)
                        lineIdx += 2
                        continue
                    }
                }
            }
            lineIdx += 1
        }

        var totalLinks = 0
        var totalImages = 0

        for (index, line) in proseLines.enumerated() where !definitionLineIndices.contains(index) {
            let lineUTF8 = line.utf8
            guard lineUTF8.contains(UInt8(ascii: "[")) || lineUTF8.contains(UInt8(ascii: "<")) else {
                continue
            }
            let lineText = String(line)
            let counts = scanInlineLinksAndImages(in: lineText, referenceDefinitions: referenceDefinitions)
            totalLinks += counts.links
            totalImages += counts.images
        }

        return (totalLinks, totalImages)
    }

    private static func parseReferenceDefinitionHeader(
        _ line: Substring
    ) -> (label: String, hasDestination: Bool)? {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return nil }
        let trimmed = line.dropFirst(indent.count)
        guard trimmed.first == "[" else { return nil }

        let labelStart = trimmed.index(after: trimmed.startIndex)
        var idx = labelStart
        var foundClose = false
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch == "\\" {
                let next = trimmed.index(after: idx)
                guard next < trimmed.endIndex else { return nil }
                idx = trimmed.index(after: next)
                continue
            }
            if ch == "[" {
                return nil
            }
            if ch == "]" {
                foundClose = true
                break
            }
            idx = trimmed.index(after: idx)
        }
        guard foundClose else { return nil }

        let label = normalizeReferenceLabel(trimmed[labelStart..<idx])
        guard !label.isEmpty else { return nil }

        let colonIdx = trimmed.index(after: idx)
        guard colonIdx < trimmed.endIndex, trimmed[colonIdx] == ":" else { return nil }

        let afterColon = trimmed.index(after: colonIdx)
        let dest = trimmed[afterColon...].trimmingCharacters(in: .whitespaces)
        return (label, !dest.isEmpty)
    }

    private static func normalizeReferenceLabel(_ raw: Substring) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }

    private static func scanInlineLinksAndImages(
        in text: String,
        referenceDefinitions: Set<String>
    ) -> (links: Int, images: Int) {
        let codeSpans = text.markdownCodeSpans()

        func isInsideCodeSpan(_ position: String.Index) -> Bool {
            var low = 0
            var high = codeSpans.count
            while low < high {
                let mid = low + (high - low) / 2
                if codeSpans[mid].upperBound <= position {
                    low = mid + 1
                } else if codeSpans[mid].lowerBound > position {
                    high = mid
                } else {
                    return true
                }
            }
            return false
        }

        // Precompute matching closing `)` for every unescaped `(` outside code spans in O(n).
        var parenStack: [String.Index] = []
        var matchingParen: [String.Index: String.Index] = [:]
        var parenScan = text.startIndex
        while parenScan < text.endIndex {
            if !isInsideCodeSpan(parenScan) {
                let ch = text[parenScan]
                if ch == "(" && !text.isMarkdownEscaped(at: parenScan) {
                    parenStack.append(parenScan)
                } else if ch == ")" && !text.isMarkdownEscaped(at: parenScan) {
                    if let open = parenStack.popLast() {
                        matchingParen[open] = parenScan
                    }
                }
            }
            parenScan = text.index(after: parenScan)
        }

        var links = 0
        var images = 0
        var bracketStack: [(openIndex: String.Index, isImage: Bool)] = []
        var index = text.startIndex

        while index < text.endIndex {
            if isInsideCodeSpan(index) {
                index = text.index(after: index)
                continue
            }

            let ch = text[index]

            // Image opener: `![[embed]]` or `![alt](dest)` / `![alt][ref]`
            if ch == "!" && !text.isMarkdownEscaped(at: index) {
                let next = text.index(after: index)
                if next < text.endIndex && text[next] == "[" && !isInsideCodeSpan(next) {
                    let afterBracket = text.index(after: next)
                    if afterBracket < text.endIndex && text[afterBracket] == "[" && !isInsideCodeSpan(afterBracket) {
                        if let wikiEnd = matchWikiLinkEnd(in: text, from: next, isInsideCodeSpan: isInsideCodeSpan) {
                            images += 1
                            index = wikiEnd
                            continue
                        }
                    }
                    bracketStack.append((openIndex: next, isImage: true))
                    index = afterBracket
                    continue
                }
                index = next
                continue
            }

            // Wiki link `[[target]]` or regular `[` opener
            if ch == "[" && !text.isMarkdownEscaped(at: index) {
                let next = text.index(after: index)
                if next < text.endIndex && text[next] == "[" && !isInsideCodeSpan(next) {
                    if let wikiEnd = matchWikiLinkEnd(in: text, from: index, isInsideCodeSpan: isInsideCodeSpan) {
                        links += 1
                        index = wikiEnd
                        continue
                    }
                }
                bracketStack.append((openIndex: index, isImage: false))
                index = next
                continue
            }

            // Closing `]` — match inline `(dest)`, reference `[ref]`/`[]`, or shortcut `[ref]`
            if ch == "]" && !text.isMarkdownEscaped(at: index) {
                guard let opener = bracketStack.popLast() else {
                    index = text.index(after: index)
                    continue
                }

                let afterClose = text.index(after: index)

                // Inline link/image: `[label](dest)` or `![alt](dest)`
                if afterClose < text.endIndex && text[afterClose] == "(" && !isInsideCodeSpan(afterClose),
                   let destEnd = matchInlineDestinationEnd(
                       in: text,
                       from: afterClose,
                       matchingParen: matchingParen
                   ) {
                    if opener.isImage {
                        images += 1
                    } else {
                        links += 1
                    }
                    index = destEnd
                    continue
                }

                // Full or collapsed reference: `[label][ref]` or `[label][]`
                if !referenceDefinitions.isEmpty,
                   afterClose < text.endIndex && text[afterClose] == "[" && !isInsideCodeSpan(afterClose),
                   let (refLabel, refEnd) = matchReferenceBracket(
                       in: text,
                       from: afterClose,
                       isInsideCodeSpan: isInsideCodeSpan
                   ) {
                    let key: String
                    if refLabel.isEmpty {
                        let labelStart = text.index(after: opener.openIndex)
                        key = normalizeReferenceLabel(text[labelStart..<index])
                    } else {
                        key = normalizeReferenceLabel(refLabel)
                    }
                    if !key.isEmpty && referenceDefinitions.contains(key) {
                        if opener.isImage {
                            images += 1
                        } else {
                            links += 1
                        }
                        index = refEnd
                        continue
                    }
                }

                // Shortcut reference: `[label]`
                if !referenceDefinitions.isEmpty {
                    let followedByBracket = afterClose < text.endIndex && text[afterClose] == "["
                    if !followedByBracket {
                        let labelStart = text.index(after: opener.openIndex)
                        let key = normalizeReferenceLabel(text[labelStart..<index])
                        if !key.isEmpty && referenceDefinitions.contains(key) {
                            if opener.isImage {
                                images += 1
                            } else {
                                links += 1
                            }
                            index = afterClose
                            continue
                        }
                    }
                }

                index = afterClose
                continue
            }

            // Autolink: `<https://...>` or `<user@example.com>`
            if ch == "<" && !text.isMarkdownEscaped(at: index) {
                if let autolinkEnd = matchAutolinkEnd(in: text, from: index, isInsideCodeSpan: isInsideCodeSpan) {
                    links += 1
                    index = autolinkEnd
                    continue
                }
            }

            index = text.index(after: index)
        }

        return (links, images)
    }

    private static func matchWikiLinkEnd(
        in text: String,
        from openBracket: String.Index,
        isInsideCodeSpan: (String.Index) -> Bool
    ) -> String.Index? {
        let secondOpen = text.index(after: openBracket)
        guard secondOpen < text.endIndex, text[secondOpen] == "[" else { return nil }
        let payloadStart = text.index(after: secondOpen)
        var idx = payloadStart
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "[" || ch == "]" || ch.isNewline {
                break
            }
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex, text[idx] == "]", !isInsideCodeSpan(idx) else { return nil }
        let secondClose = text.index(after: idx)
        guard secondClose < text.endIndex, text[secondClose] == "]", !isInsideCodeSpan(secondClose) else {
            return nil
        }
        let target = text[payloadStart..<idx].trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }
        return text.index(after: secondClose)
    }

    private static func matchInlineDestinationEnd(
        in text: String,
        from openParen: String.Index,
        matchingParen: [String.Index: String.Index]
    ) -> String.Index? {
        var idx = text.index(after: openParen)
        while idx < text.endIndex && (text[idx] == " " || text[idx] == "\t") {
            idx = text.index(after: idx)
        }
        // Handle CommonMark angle-bracketed destinations `(<url with spaces or )>)`.
        if idx < text.endIndex && text[idx] == "<" {
            var cursor = text.index(after: idx)
            var foundAngleClose = false
            while cursor < text.endIndex {
                let ch = text[cursor]
                if ch == "\\" {
                    let next = text.index(after: cursor)
                    guard next < text.endIndex else { return nil }
                    cursor = text.index(after: next)
                    continue
                }
                if ch == "<" || ch.isNewline {
                    return nil
                }
                if ch == ">" {
                    foundAngleClose = true
                    cursor = text.index(after: cursor)
                    break
                }
                cursor = text.index(after: cursor)
            }
            guard foundAngleClose else { return nil }
            while cursor < text.endIndex && (text[cursor] == " " || text[cursor] == "\t") {
                cursor = text.index(after: cursor)
            }
            if cursor < text.endIndex && (text[cursor] == "\"" || text[cursor] == "'") {
                let quote = text[cursor]
                cursor = text.index(after: cursor)
                var closedQuote = false
                while cursor < text.endIndex {
                    let ch = text[cursor]
                    if ch == "\\" {
                        let next = text.index(after: cursor)
                        guard next < text.endIndex else { return nil }
                        cursor = text.index(after: next)
                        continue
                    }
                    if ch == quote {
                        closedQuote = true
                        cursor = text.index(after: cursor)
                        break
                    }
                    cursor = text.index(after: cursor)
                }
                guard closedQuote else { return nil }
                while cursor < text.endIndex && (text[cursor] == " " || text[cursor] == "\t") {
                    cursor = text.index(after: cursor)
                }
            }
            guard cursor < text.endIndex && text[cursor] == ")" else { return nil }
            return text.index(after: cursor)
        }

        guard let closeParen = matchingParen[openParen] else { return nil }
        return text.index(after: closeParen)
    }

    private static func matchReferenceBracket(
        in text: String,
        from openBracket: String.Index,
        isInsideCodeSpan: (String.Index) -> Bool
    ) -> (label: Substring, endIndex: String.Index)? {
        let start = text.index(after: openBracket)
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\\" {
                let next = text.index(after: idx)
                guard next < text.endIndex else { return nil }
                idx = text.index(after: next)
                continue
            }
            if ch == "[" || ch.isNewline {
                return nil
            }
            if ch == "]" {
                guard !isInsideCodeSpan(idx) else { return nil }
                return (text[start..<idx], text.index(after: idx))
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func matchAutolinkEnd(
        in text: String,
        from openAngle: String.Index,
        isInsideCodeSpan: (String.Index) -> Bool
    ) -> String.Index? {
        let start = text.index(after: openAngle)
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == ">" {
                guard !isInsideCodeSpan(idx) else { return nil }
                let inner = text[start..<idx]
                if isValidURIAutolink(inner) || isValidEmailAutolink(inner) {
                    return text.index(after: idx)
                }
                return nil
            }
            if ch == "<" || ch.isWhitespace || ch.isNewline
                || ch.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
                return nil
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func isValidURIAutolink(_ inner: Substring) -> Bool {
        guard let colonIdx = inner.firstIndex(of: ":") else { return false }
        let scheme = inner[..<colonIdx]
        let rest = inner[inner.index(after: colonIdx)...]
        guard !rest.isEmpty else { return false }
        let schemeScalars = scheme.unicodeScalars
        guard (2...32).contains(schemeScalars.count), let first = schemeScalars.first else {
            return false
        }
        guard isASCIILetter(first.value) else { return false }
        for scalar in schemeScalars {
            let v = scalar.value
            let valid = isASCIILetter(v) || isASCIIDigit(v) || v == 0x2B || v == 0x2D || v == 0x2E
            guard valid else { return false }
        }
        return true
    }

    private static func isValidEmailAutolink(_ inner: Substring) -> Bool {
        guard let atIdx = inner.firstIndex(of: "@") else { return false }
        let local = inner[..<atIdx]
        let domain = inner[inner.index(after: atIdx)...]
        guard !local.isEmpty, !domain.isEmpty, !domain.contains("@") else { return false }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        return labels.allSatisfy { label in
            guard !label.isEmpty, label.first != "-", label.last != "-" else { return false }
            return label.unicodeScalars.allSatisfy { scalar in
                let v = scalar.value
                return isASCIILetter(v) || isASCIIDigit(v) || v == 0x2D
            }
        }
    }

    private static func isASCIILetter(_ value: UInt32) -> Bool {
        (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value)
    }

    private static func isASCIIDigit(_ value: UInt32) -> Bool {
        (0x30...0x39).contains(value)
    }
}
