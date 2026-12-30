import Foundation

/// Options controlling how `SourceSearch` matches patterns and navigates results.
public struct SourceSearchOptions: Hashable, Sendable {
    public var caseSensitive: Bool
    public var wholeWord: Bool
    public var regularExpression: Bool
    public var wrapAround: Bool

    public static let `default` = Self()

    public init(
        caseSensitive: Bool = false,
        wholeWord: Bool = false,
        regularExpression: Bool = false,
        wrapAround: Bool = true
    ) {
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
        self.regularExpression = regularExpression
        self.wrapAround = wrapAround
    }
}

/// Searches an immutable snapshot of the document's raw Markdown.
public enum SourceSearch: Sendable {
    public typealias Options = SourceSearchOptions

    public struct Query: Hashable, Sendable {
        public let text: String
        public let options: SourceSearchOptions

        public var caseSensitive: Bool { options.caseSensitive }
        public var wholeWord: Bool { options.wholeWord }
        public var regularExpression: Bool { options.regularExpression }
        public var wrapAround: Bool { options.wrapAround }

        public init(_ text: String, options: SourceSearchOptions) {
            self.text = text
            self.options = options
        }

        public init(
            _ text: String,
            caseSensitive: Bool = false,
            regularExpression: Bool = false,
            wholeWord: Bool = false,
            wrapAround: Bool = true
        ) {
            self.text = text
            self.options = SourceSearchOptions(
                caseSensitive: caseSensitive,
                wholeWord: wholeWord,
                regularExpression: regularExpression,
                wrapAround: wrapAround
            )
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.options == rhs.options
                && lhs.text.utf16.elementsEqual(rhs.text.utf16)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(options)
            // Hash UTF-16 code units so canonically equivalent strings with different
            // encodings ("é" vs "e\u{301}") preserve `Hashable` consistency with `==`.
            hasher.combine(text.utf16.count)
            for unit in text.utf16 {
                hasher.combine(unit)
            }
        }
    }

    public enum Status: Equatable, Sendable {
        case emptyQuery
        case valid
        case invalidPattern(message: String)
        case unsafeMatchRange
        /// The scan was abandoned at its deadline; no matches are reported.
        case timedOut
    }

    /// Structured diagnostic describing why a regular expression pattern failed to compile.
    public struct PatternDiagnostic: Error, Equatable, Hashable, Sendable {
        public enum Kind: Equatable, Hashable, Sendable {
            case unmatchedGroup
            case unmatchedBracket
            case invalidQuantifier
            case invalidEscape
            case invalidLookbehind
            case syntaxError
        }

        public let pattern: String
        public let kind: Kind
        public let message: String
        /// Approximate 0-based UTF-16 offset in `pattern` where the error was detected, if known.
        public let utf16Offset: Int?

        public init(pattern: String, kind: Kind, message: String, utf16Offset: Int? = nil) {
            self.pattern = pattern
            self.kind = kind
            self.message = message
            self.utf16Offset = utf16Offset
        }
    }

    /// Typed error explaining why a search or pattern validation did not succeed.
    public enum SearchError: Error, Equatable, Hashable, Sendable {
        case emptyQuery
        case invalidPattern(PatternDiagnostic)
        case invalidScope(requested: NSRange, sourceUTF16Length: Int)
        case unsafeMatchRange
        case timedOut
    }

    public enum ReplacementMode: Equatable, Hashable, Sendable {
        case template
        case literal
    }

    public enum NavigationDirection: Equatable, Hashable, Sendable {
        case forward
        case backward
    }

    /// A single editor transaction, expressed in UTF-16 coordinates of the searched snapshot.
    public struct Edit: Equatable, Hashable, Sendable {
        public let range: NSRange
        public let replacement: String

        public init(range: NSRange, replacement: String) {
            self.range = range
            self.replacement = replacement
        }

        /// Applies this edit to `source` when `range` lies on safe UTF-16 scalar boundaries.
        public func applying(to source: String) -> String? {
            let text = source as NSString
            guard SourceSearch.isSafe(range, in: text) else { return nil }
            return text.replacingCharacters(in: range, with: replacement)
        }
    }

    /// Context preview for a single match, suitable for jump-to-match UI.
    public struct MatchSnippet: Identifiable, Equatable, Hashable, Sendable {
        /// 0-based index of this match inside `SourceSearch.Result.ranges`.
        public let matchIndex: Int
        /// UTF-16 range of the match in the searched document snapshot.
        public let range: NSRange
        /// 1-based line number where the match begins.
        public let line: Int
        /// 1-based column where the match begins, measured in extended grapheme clusters.
        public let column: Int
        /// 1-based UTF-16 column offset within the starting line.
        public let utf16Column: Int
        /// Line excerpt immediately preceding the match.
        public let prefix: String
        /// Exact matched substring from the snapshot.
        public let match: String
        /// Line excerpt immediately following the match.
        public let suffix: String
        /// Whether `prefix` was truncated from the start of the line.
        public let isPrefixTruncated: Bool
        /// Whether `suffix` was truncated before the end of the line.
        public let isSuffixTruncated: Bool

        public var id: Int { matchIndex }

        /// Rendered single preview string combining ellipsis markers, `prefix`, `match`, and `suffix`.
        public var previewText: String {
            (isPrefixTruncated ? "…" : "") + prefix + match + suffix + (isSuffixTruncated ? "…" : "")
        }

        public init(
            matchIndex: Int,
            range: NSRange,
            line: Int,
            column: Int,
            utf16Column: Int,
            prefix: String,
            match: String,
            suffix: String,
            isPrefixTruncated: Bool = false,
            isSuffixTruncated: Bool = false
        ) {
            self.matchIndex = matchIndex
            self.range = range
            self.line = line
            self.column = column
            self.utf16Column = utf16Column
            self.prefix = prefix
            self.match = match
            self.suffix = suffix
            self.isPrefixTruncated = isPrefixTruncated
            self.isSuffixTruncated = isSuffixTruncated
        }
    }

    public struct Result: Sendable {
        public let status: Status
        public let error: SearchError?
        public let query: Query
        public let scope: NSRange
        public let ranges: [NSRange]
        public let hasZeroWidthMatches: Bool
        public var canReplace: Bool { !ranges.isEmpty && !hasZeroWidthMatches }
        public var count: Int { ranges.count }
        public var isEmpty: Bool { ranges.isEmpty }

        public var patternDiagnostic: PatternDiagnostic? {
            guard case let .invalidPattern(diagnostic) = error else { return nil }
            return diagnostic
        }

        private let source: String
        private let regex: NSRegularExpression?
        private let storedCaptureRanges: [[NSRange]]

        fileprivate init(
            status: Status,
            error: SearchError? = nil,
            query: Query,
            source: String,
            scope: NSRange,
            literalRanges: [NSRange]
        ) {
            self.status = status
            self.error = error
            self.query = query
            self.source = source
            self.scope = scope
            self.regex = nil
            self.ranges = literalRanges
            self.hasZeroWidthMatches = false
            self.storedCaptureRanges = []
        }

        fileprivate init(
            status: Status,
            error: SearchError? = nil,
            query: Query,
            source: String,
            scope: NSRange,
            regex: NSRegularExpression? = nil,
            matches: [NSTextCheckingResult] = []
        ) {
            self.status = status
            self.error = error
            self.query = query
            self.source = source
            self.scope = scope
            self.regex = regex
            self.ranges = matches.map(\.range)
            self.hasZeroWidthMatches = ranges.contains { $0.length == 0 }
            // Keep the snapshot Sendable by copying Foundation's match objects into values.
            // Capture-free regexes only ever need `$0` (already stored in `ranges`).
            if let regex, regex.numberOfCaptureGroups > 0 {
                self.storedCaptureRanges = matches.map { match in
                    (0..<match.numberOfRanges).map { match.range(at: $0) }
                }
            } else {
                self.storedCaptureRanges = []
            }
        }

        /// Call before applying an edit to a live document to check its exact contents.
        /// The editor also owns revision and composition checks.
        public func matchesSource(_ currentSource: String) -> Bool {
            source.utf16.elementsEqual(currentSource.utf16)
        }

        /// Returns capture group UTF-16 ranges for the match at `index`, where element `0`
        /// is the full match range (`$0`) and subsequent elements are capture groups (`$1`, `$2`, ...).
        /// Unmatched optional groups have `location == NSNotFound`.
        public func captureRanges(forMatchAt index: Int) -> [NSRange] {
            guard ranges.indices.contains(index) else { return [] }
            if !storedCaptureRanges.isEmpty {
                return storedCaptureRanges[index]
            }
            return [ranges[index]]
        }

        /// Returns captured substrings for the match at `index`, with `nil` for unmatched
        /// optional capture groups.
        public func captureStrings(forMatchAt index: Int) -> [String?] {
            let groupRanges = captureRanges(forMatchAt: index)
            guard !groupRanges.isEmpty else { return [] }
            let snapshot = source as NSString
            return groupRanges.map { groupRange in
                guard groupRange.location != NSNotFound else { return nil }
                return snapshot.substring(with: groupRange)
            }
        }

        /// Computes the expanded replacement text for a single match without producing an edit.
        public func replacementPreview(
            forMatchAt index: Int,
            with replacement: String,
            mode: ReplacementMode = .template
        ) -> String? {
            guard ranges.indices.contains(index) else { return nil }
            if mode == .literal || regex == nil {
                return replacement
            }
            return expandedReplacement(forMatchAt: index, replacement: replacement, template: replacement)
        }

        public func replaceMatch(
            at index: Int, with replacement: String, mode: ReplacementMode = .template
        ) -> Edit? {
            guard ranges.indices.contains(index) else { return nil }
            return makeEdit(for: index..<(index + 1), replacement: replacement, mode: mode)
        }

        public func replaceAll(
            with replacement: String, mode: ReplacementMode = .template
        ) -> Edit? {
            makeEdit(for: ranges.indices, replacement: replacement, mode: mode)
        }

        /// Replaces every match fully contained within `range` (expressed in UTF-16 coordinates).
        public func replaceAll(
            in range: NSRange,
            with replacement: String,
            mode: ReplacementMode = .template
        ) -> Edit? {
            let selected = matchIndices(in: range)
            guard !selected.isEmpty else { return nil }
            return makeEdit(for: selected, replacement: replacement, mode: mode)
        }

        /// Replaces every match fully contained within `range`.
        public func replaceAll(
            in range: Range<String.Index>,
            with replacement: String,
            mode: ReplacementMode = .template
        ) -> Edit? {
            guard let nsRange = SourceSearch.validatedNSRange(for: range, in: source) else {
                return nil
            }
            return replaceAll(in: nsRange, with: replacement, mode: mode)
        }

        /// Returns the contiguous range of indices into `ranges` for matches fully contained in `range`.
        public func matchIndices(in range: NSRange) -> Range<Int> {
            guard !ranges.isEmpty else { return 0..<0 }
            let text = source as NSString
            guard SourceSearch.isSafe(range, in: text) else { return 0..<0 }
            let scopeStart = range.location
            let scopeEnd = NSMaxRange(range)

            var low = 0
            var high = ranges.count
            while low < high {
                let mid = low + (high - low) / 2
                if ranges[mid].location < scopeStart {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            let firstIncluded = low

            // Matches are sorted and non-overlapping, so NSMaxRange is non-decreasing.
            low = firstIncluded
            high = ranges.count
            while low < high {
                let mid = low + (high - low) / 2
                if NSMaxRange(ranges[mid]) <= scopeEnd {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            return firstIncluded..<low
        }

        /// Returns the contiguous range of indices into `ranges` for matches fully contained in `range`.
        public func matchIndices(in range: Range<String.Index>) -> Range<Int> {
            guard let nsRange = SourceSearch.validatedNSRange(for: range, in: source) else {
                return 0..<0
            }
            return matchIndices(in: nsRange)
        }

        /// Steps forward or backward from `index`, honoring `wrapAround` (defaults to `query.wrapAround`).
        public func adjacentMatchIndex(
            from index: Int,
            direction: NavigationDirection,
            wrapAround: Bool? = nil
        ) -> Int? {
            guard !ranges.isEmpty else { return nil }
            let shouldWrap = wrapAround ?? query.wrapAround
            switch direction {
            case .forward:
                if index < 0 { return 0 }
                if index + 1 < ranges.count { return index + 1 }
                return shouldWrap ? 0 : nil
            case .backward:
                if index >= ranges.count { return ranges.count - 1 }
                if index > 0 { return index - 1 }
                return shouldWrap ? (ranges.count - 1) : nil
            }
        }

        /// Finds the first match at or after `utf16Offset`, wrapping to index `0` if enabled.
        public func firstMatchIndex(atOrAfter utf16Offset: Int, wrapAround: Bool? = nil) -> Int? {
            guard !ranges.isEmpty else { return nil }
            var low = 0
            var high = ranges.count
            while low < high {
                let mid = low + (high - low) / 2
                if ranges[mid].location < utf16Offset {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            if low < ranges.count { return low }
            return (wrapAround ?? query.wrapAround) ? 0 : nil
        }

        /// Finds the first match strictly after `utf16Offset`, wrapping to index `0` if enabled.
        public func nextMatchIndex(after utf16Offset: Int, wrapAround: Bool? = nil) -> Int? {
            guard !ranges.isEmpty else { return nil }
            var low = 0
            var high = ranges.count
            while low < high {
                let mid = low + (high - low) / 2
                if ranges[mid].location <= utf16Offset {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            if low < ranges.count { return low }
            return (wrapAround ?? query.wrapAround) ? 0 : nil
        }

        /// Finds the last match strictly before `utf16Offset`, wrapping to the final match if enabled.
        public func previousMatchIndex(before utf16Offset: Int, wrapAround: Bool? = nil) -> Int? {
            guard !ranges.isEmpty else { return nil }
            var low = 0
            var high = ranges.count
            while low < high {
                let mid = low + (high - low) / 2
                if ranges[mid].location < utf16Offset {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            if low > 0 { return low - 1 }
            return (wrapAround ?? query.wrapAround) ? (ranges.count - 1) : nil
        }

        /// Builds a context preview snippet for the match at `index`.
        public func snippet(
            forMatchAt index: Int,
            contextCharacters: Int = SourceSearch.defaultSnippetContextCharacters
        ) -> MatchSnippet? {
            guard ranges.indices.contains(index) else { return nil }
            let nsSource = source as NSString
            let matchRange = ranges[index]
            let startInfo = SourceSearch.lineInfo(forUTF16Offset: matchRange.location, in: nsSource)
            let matchEnd = NSMaxRange(matchRange)
            let endSpan: LineSpan
            if matchRange.length == 0 || matchEnd <= startInfo.span.contentEndUTF16 {
                endSpan = startInfo.span
            } else {
                endSpan = SourceSearch.lineInfo(forUTF16Offset: matchEnd, in: nsSource).span
            }
            return buildSnippet(
                matchIndex: index,
                matchRange: matchRange,
                lineNumber: startInfo.lineNumber,
                startLine: startInfo.span,
                endLine: endSpan,
                nsSource: nsSource,
                contextCharacters: contextCharacters
            )
        }

        /// Builds context preview snippets for all matches in document order.
        public func snippets(
            contextCharacters: Int = SourceSearch.defaultSnippetContextCharacters
        ) -> [MatchSnippet] {
            guard !ranges.isEmpty else { return [] }
            let nsSource = source as NSString
            let lineIndex = LineIndex(nsSource: nsSource)
            return ranges.indices.map { index in
                makeSnippet(at: index, nsSource: nsSource, lineIndex: lineIndex, contextCharacters: contextCharacters)
            }
        }

        /// Builds context preview snippets for all matches fully contained in `range`.
        public func snippets(
            in range: NSRange,
            contextCharacters: Int = SourceSearch.defaultSnippetContextCharacters
        ) -> [MatchSnippet] {
            let selected = matchIndices(in: range)
            guard !selected.isEmpty else { return [] }
            let nsSource = source as NSString
            let lineIndex = LineIndex(nsSource: nsSource)
            return selected.map { index in
                makeSnippet(at: index, nsSource: nsSource, lineIndex: lineIndex, contextCharacters: contextCharacters)
            }
        }

        /// Builds context preview snippets for all matches fully contained in `range`.
        public func snippets(
            in range: Range<String.Index>,
            contextCharacters: Int = SourceSearch.defaultSnippetContextCharacters
        ) -> [MatchSnippet] {
            guard let nsRange = SourceSearch.validatedNSRange(for: range, in: source) else {
                return []
            }
            return snippets(in: nsRange, contextCharacters: contextCharacters)
        }

        private func makeSnippet(
            at index: Int,
            nsSource: NSString,
            lineIndex: LineIndex,
            contextCharacters: Int
        ) -> MatchSnippet {
            let matchRange = ranges[index]
            let startLineIdx = lineIndex.lineIndex(forUTF16Offset: matchRange.location)
            let startLine = lineIndex.lines[startLineIdx]
            let matchEnd = NSMaxRange(matchRange)
            let endLineIdx: Int
            if matchRange.length == 0 || matchEnd <= startLine.contentEndUTF16 {
                endLineIdx = startLineIdx
            } else {
                endLineIdx = lineIndex.lineIndex(forUTF16Offset: matchEnd)
            }
            return buildSnippet(
                matchIndex: index,
                matchRange: matchRange,
                lineNumber: startLineIdx + 1,
                startLine: startLine,
                endLine: lineIndex.lines[endLineIdx],
                nsSource: nsSource,
                contextCharacters: contextCharacters
            )
        }

        private func buildSnippet(
            matchIndex: Int,
            matchRange: NSRange,
            lineNumber: Int,
            startLine: LineSpan,
            endLine: LineSpan,
            nsSource: NSString,
            contextCharacters: Int
        ) -> MatchSnippet {
            let budget = max(0, contextCharacters)

            let prefixEnd = min(matchRange.location, startLine.contentEndUTF16)
            let prefixLength = max(0, prefixEnd - startLine.startUTF16)
            let fullPrefix = nsSource.substring(
                with: NSRange(location: startLine.startUTF16, length: prefixLength)
            )

            let matchText = nsSource.substring(with: matchRange)

            let matchEnd = NSMaxRange(matchRange)
            let suffixLength = max(0, endLine.contentEndUTF16 - matchEnd)
            let fullSuffix = nsSource.substring(
                with: NSRange(location: matchEnd, length: suffixLength)
            )

            let fullPrefixCount = fullPrefix.count
            let column = fullPrefixCount + 1
            let utf16Column = (matchRange.location - startLine.startUTF16) + 1

            let isPrefixTruncated = fullPrefixCount > budget
            let prefix = isPrefixTruncated ? String(fullPrefix.suffix(budget)) : fullPrefix

            let fullSuffixCount = fullSuffix.count
            let isSuffixTruncated = fullSuffixCount > budget
            let suffix = isSuffixTruncated ? String(fullSuffix.prefix(budget)) : fullSuffix

            return MatchSnippet(
                matchIndex: matchIndex,
                range: matchRange,
                line: lineNumber,
                column: column,
                utf16Column: utf16Column,
                prefix: prefix,
                match: matchText,
                suffix: suffix,
                isPrefixTruncated: isPrefixTruncated,
                isSuffixTruncated: isSuffixTruncated
            )
        }

        private func expandedReplacement(
            forMatchAt index: Int,
            replacement: String,
            template: String
        ) -> String {
            guard let regex else { return replacement }
            if !storedCaptureRanges.isEmpty {
                var captures = storedCaptureRanges[index]
                let count = captures.count
                let match = NSTextCheckingResult.regularExpressionCheckingResult(
                    ranges: &captures, count: count, regularExpression: regex
                )
                return regex.replacementString(for: match, in: source, offset: 0, template: template)
            }
            var fullMatch = ranges[index]
            let match = NSTextCheckingResult.regularExpressionCheckingResult(
                ranges: &fullMatch, count: 1, regularExpression: regex
            )
            return regex.replacementString(for: match, in: source, offset: 0, template: template)
        }

        private func makeEdit(
            for selected: Range<Int>, replacement: String, mode: ReplacementMode
        ) -> Edit? {
            guard canReplace, let first = selected.first, let last = selected.last else { return nil }
            let location = ranges[first].location
            let span = NSRange(location: location, length: NSMaxRange(ranges[last]) - location)
            let snapshot = source as NSString
            let original = snapshot.substring(with: span)
            let isLiteralReplacement = mode == .literal || regex == nil

            // Append forward: replacing in place shifts the tail once per match, which is
            // quadratic for a replace-all with thousands of matches.
            let updated = NSMutableString()
            var cursor = location
            for index in selected {
                let matchRange = ranges[index]
                guard matchRange.location >= cursor else { return nil }
                if matchRange.location > cursor {
                    updated.append(snapshot.substring(
                        with: NSRange(location: cursor, length: matchRange.location - cursor)
                    ))
                }
                if isLiteralReplacement {
                    updated.append(replacement)
                } else {
                    updated.append(expandedReplacement(
                        forMatchAt: index, replacement: replacement, template: replacement
                    ))
                }
                cursor = NSMaxRange(matchRange)
            }

            let output = updated as String
            guard !original.utf16.elementsEqual(output.utf16) else { return nil }
            return Edit(range: span, replacement: output)
        }
    }

    /// The longest a single scan may run before it is abandoned with `.timedOut`.
    public static let defaultTimeout: Duration = .seconds(2)

    /// Default character budget on each side of a match in `MatchSnippet`.
    public static let defaultSnippetContextCharacters: Int = 40

    private static let maxCachedPatternUTF16Length = 4_096
    private static let wordCharacterClass = #"[\p{L}\p{M}\p{Nd}\p{Pc}]"#

    private final class RegexCacheKey: NSObject {
        let pattern: String
        let optionsRawValue: NSRegularExpression.Options.RawValue
        private let cachedHash: Int

        init(pattern: String, options: NSRegularExpression.Options) {
            self.pattern = pattern
            self.optionsRawValue = options.rawValue
            var hasher = Hasher()
            hasher.combine(options.rawValue)
            hasher.combine(pattern.utf16.count)
            for unit in pattern.utf16 {
                hasher.combine(unit)
            }
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? RegexCacheKey else { return false }
            if self === other { return true }
            return cachedHash == other.cachedHash
                && optionsRawValue == other.optionsRawValue
                && pattern.utf16.elementsEqual(other.pattern.utf16)
        }
    }

    private final class RegexCacheBox: @unchecked Sendable {
        let cache: NSCache<RegexCacheKey, NSRegularExpression> = {
            let cache = NSCache<RegexCacheKey, NSRegularExpression>()
            cache.countLimit = 64
            cache.totalCostLimit = 256 * 1024
            return cache
        }()
    }

    private static let regexCache = RegexCacheBox()

    internal static func clearRegexCache() {
        regexCache.cache.removeAllObjects()
    }

    /// Validates a search pattern without scanning a document, returning a structured diagnostic on failure.
    public static func validatePattern(
        _ pattern: String,
        options: SourceSearchOptions = SourceSearchOptions(regularExpression: true)
    ) -> Swift.Result<Void, SearchError> {
        guard !pattern.isEmpty else { return .failure(.emptyQuery) }
        guard options.regularExpression else { return .success(()) }
        let regexOptions: NSRegularExpression.Options = options.caseSensitive ? [] : [.caseInsensitive]
        do {
            _ = try cachedRegex(pattern: pattern, options: regexOptions)
            return .success(())
        } catch {
            return .failure(.invalidPattern(diagnoseInvalidPattern(pattern, foundationError: error)))
        }
    }

    /// - Parameter timeout: Wall-clock budget for the scan. A pattern that backtracks
    ///   catastrophically is abandoned with `.timedOut` instead of running forever.
    public static func search(
        _ source: String,
        for query: Query,
        timeout: Duration = SourceSearch.defaultTimeout
    ) -> Result {
        performSearch(source, for: query, requestedScope: nil, timeout: timeout)
    }

    /// Searches only within `range` (expressed in UTF-16 coordinates of `source`).
    public static func search(
        _ source: String,
        for query: Query,
        in range: NSRange,
        timeout: Duration = SourceSearch.defaultTimeout
    ) -> Result {
        performSearch(source, for: query, requestedScope: range, timeout: timeout)
    }

    /// Searches only within `range` of `source`.
    public static func search(
        _ source: String,
        for query: Query,
        in range: Range<String.Index>,
        timeout: Duration = SourceSearch.defaultTimeout
    ) -> Result {
        let text = source as NSString
        guard range.lowerBound >= source.startIndex,
              range.upperBound <= source.endIndex,
              range.lowerBound <= range.upperBound else {
            let invalid = NSRange(location: NSNotFound, length: 0)
            return Result(
                status: .unsafeMatchRange,
                error: .invalidScope(requested: invalid, sourceUTF16Length: text.length),
                query: query,
                source: source,
                scope: NSRange(location: 0, length: 0)
            )
        }
        return performSearch(source, for: query, requestedScope: NSRange(range, in: source), timeout: timeout)
    }

    /// Searches `source` for `text` using explicit `SourceSearchOptions`, optionally scoped to `range`.
    public static func search(
        _ source: String,
        for text: String,
        options: SourceSearchOptions,
        in range: NSRange? = nil,
        timeout: Duration = SourceSearch.defaultTimeout
    ) -> Result {
        performSearch(source, for: Query(text, options: options), requestedScope: range, timeout: timeout)
    }

    /// Searches `source` for `text` using explicit `SourceSearchOptions`, scoped to `range`.
    public static func search(
        _ source: String,
        for text: String,
        options: SourceSearchOptions,
        in range: Range<String.Index>,
        timeout: Duration = SourceSearch.defaultTimeout
    ) -> Result {
        search(source, for: Query(text, options: options), in: range, timeout: timeout)
    }

    private struct CompiledPattern {
        let regex: NSRegularExpression
        let needsWholeWordPostFilter: Bool
    }

    private static func performSearch(
        _ source: String,
        for query: Query,
        requestedScope: NSRange?,
        timeout: Duration
    ) -> Result {
        let text = source as NSString
        let fullRange = NSRange(location: 0, length: text.length)

        guard !query.text.isEmpty else {
            let scope = requestedScope.flatMap { isSafe($0, in: text) ? $0 : nil } ?? fullRange
            return Result(status: .emptyQuery, error: .emptyQuery, query: query, source: source, scope: scope)
        }

        let searchRange: NSRange
        if let requestedScope {
            guard isSafe(requestedScope, in: text) else {
                return Result(
                    status: .unsafeMatchRange,
                    error: .invalidScope(requested: requestedScope, sourceUTF16Length: text.length),
                    query: query,
                    source: source,
                    scope: NSRange(location: 0, length: 0)
                )
            }
            searchRange = requestedScope
        } else {
            searchRange = fullRange
        }

        guard timeout > .zero else {
            return Result(status: .timedOut, error: .timedOut, query: query, source: source, scope: searchRange)
        }

        // Fast path for literal searches where both document and query are pure 7-bit ASCII:
        // UTF-8 byte offsets map 1:1 to UTF-16 code units, avoiding ICU NSRegularExpression
        // compilation and per-match NSTextCheckingResult heap allocations.
        if !query.regularExpression,
           let asciiResult = performPureASCIILiteralSearch(
               source,
               for: query,
               in: searchRange,
               timeout: timeout
           ) {
            return asciiResult
        }

        let compiled: CompiledPattern
        switch compilePattern(for: query) {
        case let .success(pattern):
            compiled = pattern
        case let .failure(diagnostic):
            return Result(
                status: .invalidPattern(message: diagnostic.message),
                error: .invalidPattern(diagnostic),
                query: query,
                source: source,
                scope: searchRange
            )
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var matches: [NSTextCheckingResult] = []
        var timedOut = false
        var callbackCount = 0
        let isScoped = searchRange.location != 0 || searchRange.length != text.length
        // For selection-scoped scans, keep bounds transparent and non-anchoring so lookarounds,
        // whole-word boundaries, and line anchors reflect the true surrounding document.
        let matchingOptions: NSRegularExpression.MatchingOptions = isScoped
            ? [.reportProgress, .withTransparentBounds, .withoutAnchoringBounds]
            : [.reportProgress]

        // `stop` is only honoured when the block runs, so `.reportProgress` asks for
        // periodic calls (with a nil match) while a single long match is in flight.
        // Sample `clock.now` every 64 callbacks to avoid per-match clock syscalls on dense scans.
        compiled.regex.enumerateMatches(
            in: source, options: matchingOptions, range: searchRange
        ) { match, _, stop in
            if let match {
                if !compiled.needsWholeWordPostFilter || isWholeWordMatch(match.range, in: text) {
                    matches.append(match)
                }
            }
            callbackCount &+= 1
            if (callbackCount & 63) == 0, clock.now >= deadline {
                timedOut = true
                stop.pointee = true
            }
        }
        if !timedOut, clock.now >= deadline {
            timedOut = true
        }
        guard !timedOut else {
            return Result(status: .timedOut, error: .timedOut, query: query, source: source, scope: searchRange)
        }
        let hasCaptureGroups = compiled.regex.numberOfCaptureGroups > 0
        let rangesAreSafe: Bool
        if hasCaptureGroups {
            rangesAreSafe = matches.allSatisfy { match in
                (0..<match.numberOfRanges).allSatisfy { groupIndex in
                    let groupRange = match.range(at: groupIndex)
                    return groupRange.location == NSNotFound || isSafe(groupRange, in: text)
                }
            }
        } else {
            rangesAreSafe = matches.allSatisfy { isSafe($0.range, in: text) }
        }
        guard rangesAreSafe else {
            return Result(
                status: .unsafeMatchRange,
                error: .unsafeMatchRange,
                query: query,
                source: source,
                scope: searchRange
            )
        }

        return Result(
            status: .valid,
            error: nil,
            query: query,
            source: source,
            scope: searchRange,
            regex: query.regularExpression ? compiled.regex : nil,
            matches: matches
        )
    }

    private enum ASCIIScanOutcome {
        case matched([NSRange])
        case timedOut
    }

    private static func performPureASCIILiteralSearch(
        _ source: String,
        for query: Query,
        in searchRange: NSRange,
        timeout: Duration
    ) -> Result? {
        guard let needleBytes = query.text.utf8.withContiguousStorageIfAvailable({ buf -> [UInt8]? in
            for b in buf where b >= 0x80 { return nil }
            return Array(buf)
        }) ?? pureASCIIBytes(of: query.text),
              !needleBytes.isEmpty else {
            return nil
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        let scanOutcome: ASCIIScanOutcome? = source.utf8.withContiguousStorageIfAvailable { haystack in
            for b in haystack where b >= 0x80 { return nil }
            return scanPureASCIILiteral(
                haystack: haystack,
                needle: needleBytes,
                query: query,
                searchRange: searchRange,
                clock: clock,
                deadline: deadline
            )
        } ?? nil

        guard let outcome = scanOutcome else { return nil }
        switch outcome {
        case .matched(let ranges):
            if clock.now >= deadline {
                return Result(status: .timedOut, error: .timedOut, query: query, source: source, scope: searchRange)
            }
            return Result(
                status: .valid,
                error: nil,
                query: query,
                source: source,
                scope: searchRange,
                literalRanges: ranges
            )
        case .timedOut:
            return Result(status: .timedOut, error: .timedOut, query: query, source: source, scope: searchRange)
        }
    }

    private static func pureASCIIBytes(of text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for b in text.utf8 {
            if b >= 0x80 { return nil }
            bytes.append(b)
        }
        return bytes
    }

    private static func scanPureASCIILiteral(
        haystack: UnsafeBufferPointer<UInt8>,
        needle: [UInt8],
        query: Query,
        searchRange: NSRange,
        clock: ContinuousClock,
        deadline: ContinuousClock.Instant
    ) -> ASCIIScanOutcome {
        let nLen = needle.count
        let scopeStart = searchRange.location
        let scopeEnd = min(haystack.count, NSMaxRange(searchRange))
        guard scopeEnd - scopeStart >= nLen else {
            return .matched([])
        }

        let caseSensitive = query.caseSensitive
        let wholeWord = query.wholeWord
        let lastStart = scopeEnd - nLen
        var ranges: [NSRange] = []
        var pos = scopeStart
        var probes = 0

        if caseSensitive {
            let firstByte = needle[0]
            while pos <= lastStart {
                probes &+= 1
                if (probes & 16_383) == 0, clock.now >= deadline {
                    return .timedOut
                }
                if haystack[pos] == firstByte {
                    var k = 1
                    while k < nLen, haystack[pos + k] == needle[k] {
                        k += 1
                    }
                    if k == nLen {
                        let matchEnd = pos + nLen
                        if !wholeWord || isPureASCIIWholeWord(in: haystack, start: pos, end: matchEnd) {
                            ranges.append(NSRange(location: pos, length: nLen))
                            pos = matchEnd
                            continue
                        }
                    }
                }
                pos += 1
            }
        } else {
            let loweredNeedle = needle.map(asciiLowerByte)
            let firstLower = loweredNeedle[0]
            while pos <= lastStart {
                probes &+= 1
                if (probes & 16_383) == 0, clock.now >= deadline {
                    return .timedOut
                }
                if asciiLowerByte(haystack[pos]) == firstLower {
                    var k = 1
                    while k < nLen, asciiLowerByte(haystack[pos + k]) == loweredNeedle[k] {
                        k += 1
                    }
                    if k == nLen {
                        let matchEnd = pos + nLen
                        if !wholeWord || isPureASCIIWholeWord(in: haystack, start: pos, end: matchEnd) {
                            ranges.append(NSRange(location: pos, length: nLen))
                            pos = matchEnd
                            continue
                        }
                    }
                }
                pos += 1
            }
        }

        return .matched(ranges)
    }

    private static func asciiLowerByte(_ b: UInt8) -> UInt8 {
        (b >= 0x41 && b <= 0x5A) ? (b + 0x20) : b
    }

    private static func isPureASCIIWordByte(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A)
            || (b >= 0x61 && b <= 0x7A)
            || (b >= 0x30 && b <= 0x39)
            || b == 0x5F
    }

    private static func isPureASCIIWholeWord(
        in haystack: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> Bool {
        if start > 0, isPureASCIIWordByte(haystack[start - 1]) {
            return false
        }
        if end < haystack.count, isPureASCIIWordByte(haystack[end]) {
            return false
        }
        return true
    }

    private static func compilePattern(for query: Query) -> Swift.Result<CompiledPattern, PatternDiagnostic> {
        let regexOptions: NSRegularExpression.Options = query.caseSensitive ? [] : [.caseInsensitive]

        if !query.regularExpression {
            let escaped = NSRegularExpression.escapedPattern(for: query.text)
            let effectivePattern = query.wholeWord ? wholeWordWrappedPattern(escaped) : escaped
            do {
                let regex = try cachedRegex(pattern: effectivePattern, options: regexOptions)
                return .success(CompiledPattern(regex: regex, needsWholeWordPostFilter: false))
            } catch {
                return .failure(diagnoseInvalidPattern(query.text, foundationError: error))
            }
        }

        let rawRegex: NSRegularExpression
        do {
            rawRegex = try cachedRegex(pattern: query.text, options: regexOptions)
        } catch {
            return .failure(diagnoseInvalidPattern(query.text, foundationError: error))
        }

        guard query.wholeWord else {
            return .success(CompiledPattern(regex: rawRegex, needsWholeWordPostFilter: false))
        }

        // Prefer regex-level lookaround boundaries so alternations backtrack properly;
        // fall back to post-filtering if a valid pattern uses e.g. `(?x)` trailing `#` comments.
        if let wrappedRegex = try? cachedRegex(
            pattern: wholeWordWrappedPattern(query.text),
            options: regexOptions
        ) {
            return .success(CompiledPattern(regex: wrappedRegex, needsWholeWordPostFilter: false))
        }
        return .success(CompiledPattern(regex: rawRegex, needsWholeWordPostFilter: true))
    }

    private static func wholeWordWrappedPattern(_ pattern: String) -> String {
        "(?<!\(wordCharacterClass))(?:\(pattern))(?!\(wordCharacterClass))"
    }

    private static func cachedRegex(
        pattern: String,
        options: NSRegularExpression.Options
    ) throws -> NSRegularExpression {
        let utf16Count = pattern.utf16.count
        let cacheKey = utf16Count <= maxCachedPatternUTF16Length
            ? RegexCacheKey(pattern: pattern, options: options)
            : nil
        if let cacheKey, let cached = regexCache.cache.object(forKey: cacheKey) {
            return cached
        }
        let compiled = try NSRegularExpression(pattern: pattern, options: options)
        if let cacheKey {
            regexCache.cache.setObject(compiled, forKey: cacheKey, cost: max(1, utf16Count * 2))
        }
        return compiled
    }

    private static func isWholeWordMatch(_ range: NSRange, in text: NSString) -> Bool {
        guard isSafe(range, in: text) else { return false }
        if let before = scalar(beforeUTF16Offset: range.location, in: text), isWordScalar(before) {
            return false
        }
        if let after = scalar(atUTF16Offset: NSMaxRange(range), in: text), isWordScalar(after) {
            return false
        }
        return true
    }

    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark,
             .decimalNumber,
             .connectorPunctuation:
            return true
        default:
            return false
        }
    }

    private static func scalar(atUTF16Offset offset: Int, in text: NSString) -> Unicode.Scalar? {
        guard offset >= 0, offset < text.length else { return nil }
        let first = UInt32(text.character(at: offset))
        if (0xD800...0xDBFF).contains(first) {
            guard offset + 1 < text.length else { return nil }
            let second = UInt32(text.character(at: offset + 1))
            guard (0xDC00...0xDFFF).contains(second) else { return nil }
            return Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00))
        }
        return Unicode.Scalar(first)
    }

    private static func scalar(beforeUTF16Offset offset: Int, in text: NSString) -> Unicode.Scalar? {
        guard offset > 0, offset <= text.length else { return nil }
        let last = UInt32(text.character(at: offset - 1))
        if (0xDC00...0xDFFF).contains(last) {
            guard offset >= 2 else { return nil }
            let first = UInt32(text.character(at: offset - 2))
            guard (0xD800...0xDBFF).contains(first) else { return nil }
            return Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + (last - 0xDC00))
        }
        return Unicode.Scalar(last)
    }

    private enum BraceQuantifierParse {
        case valid(endIndex: Int)
        case reversedBounds(min: Int, max: Int)
        case unclosedOrMalformed
    }

    private static func parseQuantifierBrace(
        scalars: [Unicode.Scalar],
        startIndex: Int
    ) -> BraceQuantifierParse? {
        var i = startIndex + 1
        guard i < scalars.count, scalars[i].value >= 0x30, scalars[i].value <= 0x39 else {
            return nil
        }
        var minDigits = ""
        while i < scalars.count, scalars[i].value >= 0x30, scalars[i].value <= 0x39 {
            minDigits.unicodeScalars.append(scalars[i])
            i += 1
        }
        guard let minValue = Int(minDigits), i < scalars.count else {
            return .unclosedOrMalformed
        }
        if scalars[i] == "}" {
            return .valid(endIndex: i)
        }
        guard scalars[i] == "," else {
            return .unclosedOrMalformed
        }
        i += 1
        guard i < scalars.count else {
            return .unclosedOrMalformed
        }
        if scalars[i] == "}" {
            return .valid(endIndex: i)
        }
        var maxDigits = ""
        while i < scalars.count, scalars[i].value >= 0x30, scalars[i].value <= 0x39 {
            maxDigits.unicodeScalars.append(scalars[i])
            i += 1
        }
        guard !maxDigits.isEmpty, i < scalars.count, scalars[i] == "}",
              let maxValue = Int(maxDigits) else {
            return .unclosedOrMalformed
        }
        if minValue > maxValue {
            return .reversedBounds(min: minValue, max: maxValue)
        }
        return .valid(endIndex: i)
    }

    private static func diagnoseInvalidPattern(
        _ pattern: String,
        foundationError: Error
    ) -> PatternDiagnostic {
        enum CharClassState {
            case none
            case afterOpen
            case afterCaret
            case body
        }

        enum GroupHeaderState {
            case none
            case afterOpenParen
            case afterQuestion
            case afterLess
        }

        var charClassState: CharClassState = .none
        var charClassStartOffset: Int?
        var groupHeaderState: GroupHeaderState = .none
        var groupStack: [Int] = []
        var escaped = false
        var canApplyQuantifier = false
        var justSawQuantifier = false
        var firstLookbehindOffset: Int?
        var firstPropertyEscapeOffset: Int?

        let scalars = Array(pattern.unicodeScalars)
        var offsets: [Int] = []
        offsets.reserveCapacity(scalars.count)
        var runningOffset = 0
        for scalar in scalars {
            offsets.append(runningOffset)
            runningOffset += scalar.utf16.count
        }

        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let offset = offsets[index]

            if escaped {
                escaped = false
                if (scalar == "p" || scalar == "P"),
                   index + 1 < scalars.count, scalars[index + 1] == "{",
                   firstPropertyEscapeOffset == nil, index > 0 {
                    firstPropertyEscapeOffset = offsets[index - 1]
                }
                if charClassState == .afterOpen || charClassState == .afterCaret {
                    charClassState = .body
                } else if charClassState == .none {
                    canApplyQuantifier = true
                    justSawQuantifier = false
                    groupHeaderState = .none
                }
                index += 1
                continue
            }

            if scalar == "\\" {
                escaped = true
                if index + 1 == scalars.count {
                    return PatternDiagnostic(
                        pattern: pattern,
                        kind: .invalidEscape,
                        message: "Trailing escape backslash '\\' at offset \(offset)",
                        utf16Offset: offset
                    )
                }
                index += 1
                continue
            }

            if charClassState != .none {
                switch charClassState {
                case .afterOpen:
                    charClassState = scalar == "^" ? .afterCaret : .body
                case .afterCaret:
                    charClassState = .body
                case .body:
                    if scalar == "]" {
                        charClassState = .none
                        charClassStartOffset = nil
                        canApplyQuantifier = true
                        justSawQuantifier = false
                    }
                case .none:
                    break
                }
                index += 1
                continue
            }

            switch scalar {
            case "[":
                charClassState = .afterOpen
                charClassStartOffset = offset
                groupHeaderState = .none
                justSawQuantifier = false
            case "(":
                groupStack.append(offset)
                groupHeaderState = .afterOpenParen
                canApplyQuantifier = false
                justSawQuantifier = false
            case ")":
                guard !groupStack.isEmpty else {
                    return PatternDiagnostic(
                        pattern: pattern,
                        kind: .unmatchedGroup,
                        message: "Unmatched closing parenthesis ')' at offset \(offset)",
                        utf16Offset: offset
                    )
                }
                groupStack.removeLast()
                groupHeaderState = .none
                canApplyQuantifier = true
                justSawQuantifier = false
            case "|":
                groupHeaderState = .none
                canApplyQuantifier = false
                justSawQuantifier = false
            case "?", "*", "+":
                if groupHeaderState == .afterOpenParen && scalar == "?" {
                    groupHeaderState = .afterQuestion
                    canApplyQuantifier = false
                    justSawQuantifier = false
                } else if justSawQuantifier && (scalar == "?" || scalar == "+") {
                    groupHeaderState = .none
                    canApplyQuantifier = false
                    justSawQuantifier = false
                } else if !canApplyQuantifier {
                    return PatternDiagnostic(
                        pattern: pattern,
                        kind: .invalidQuantifier,
                        message: "Nothing to repeat before '\(scalar)' at offset \(offset)",
                        utf16Offset: offset
                    )
                } else {
                    groupHeaderState = .none
                    canApplyQuantifier = false
                    justSawQuantifier = true
                }
            case "{":
                groupHeaderState = .none
                if let braceResult = parseQuantifierBrace(scalars: scalars, startIndex: index) {
                    switch braceResult {
                    case let .valid(endIndex):
                        if !canApplyQuantifier {
                            return PatternDiagnostic(
                                pattern: pattern,
                                kind: .invalidQuantifier,
                                message: "Nothing to repeat before '{' at offset \(offset)",
                                utf16Offset: offset
                            )
                        }
                        canApplyQuantifier = false
                        justSawQuantifier = true
                        index = endIndex + 1
                        continue
                    case let .reversedBounds(minCount, maxCount):
                        return PatternDiagnostic(
                            pattern: pattern,
                            kind: .invalidQuantifier,
                            message: "Quantifier minimum \(minCount) exceeds maximum \(maxCount) at offset \(offset)",
                            utf16Offset: offset
                        )
                    case .unclosedOrMalformed:
                        return PatternDiagnostic(
                            pattern: pattern,
                            kind: .invalidQuantifier,
                            message: "Invalid quantifier brace '{' at offset \(offset)",
                            utf16Offset: offset
                        )
                    }
                } else {
                    canApplyQuantifier = true
                    justSawQuantifier = false
                }
            case ":", "=", "!":
                if groupHeaderState == .afterQuestion {
                    groupHeaderState = .none
                    canApplyQuantifier = false
                    justSawQuantifier = false
                } else if groupHeaderState == .afterLess && (scalar == "=" || scalar == "!") {
                    if firstLookbehindOffset == nil {
                        firstLookbehindOffset = groupStack.last ?? offset
                    }
                    groupHeaderState = .none
                    canApplyQuantifier = false
                    justSawQuantifier = false
                } else {
                    groupHeaderState = .none
                    canApplyQuantifier = true
                    justSawQuantifier = false
                }
            case "<":
                if groupHeaderState == .afterQuestion {
                    groupHeaderState = .afterLess
                    canApplyQuantifier = false
                    justSawQuantifier = false
                } else {
                    groupHeaderState = .none
                    canApplyQuantifier = true
                    justSawQuantifier = false
                }
            case "^", "$":
                groupHeaderState = .none
                canApplyQuantifier = false
                justSawQuantifier = false
            default:
                groupHeaderState = .none
                canApplyQuantifier = true
                justSawQuantifier = false
            }

            index += 1
        }

        if charClassState != .none {
            let start = charClassStartOffset ?? 0
            return PatternDiagnostic(
                pattern: pattern,
                kind: .unmatchedBracket,
                message: "Unclosed character class '[' at offset \(start)",
                utf16Offset: start
            )
        }

        if let unclosedGroup = groupStack.last {
            return PatternDiagnostic(
                pattern: pattern,
                kind: .unmatchedGroup,
                message: "Unclosed group '(' at offset \(unclosedGroup)",
                utf16Offset: unclosedGroup
            )
        }

        if let lookbehindOffset = firstLookbehindOffset {
            return PatternDiagnostic(
                pattern: pattern,
                kind: .invalidLookbehind,
                message: "Invalid lookbehind assertion at offset \(lookbehindOffset)",
                utf16Offset: lookbehindOffset
            )
        }

        if let propertyOffset = firstPropertyEscapeOffset {
            return PatternDiagnostic(
                pattern: pattern,
                kind: .invalidEscape,
                message: "Invalid Unicode property escape at offset \(propertyOffset)",
                utf16Offset: propertyOffset
            )
        }

        let rawMessage = foundationError.localizedDescription
        return PatternDiagnostic(
            pattern: pattern,
            kind: .syntaxError,
            message: rawMessage.isEmpty ? "Invalid regular expression" : rawMessage,
            utf16Offset: nil
        )
    }

    private struct LineSpan: Sendable {
        let startUTF16: Int
        let contentEndUTF16: Int
    }

    private struct LineIndex: Sendable {
        let lines: [LineSpan]

        init(nsSource: NSString) {
            let length = nsSource.length
            var spans: [LineSpan] = []
            var lineStart = 0
            var offset = 0

            while offset < length {
                let unit = nsSource.character(at: offset)
                if unit == 0x000A {
                    spans.append(LineSpan(startUTF16: lineStart, contentEndUTF16: offset))
                    offset += 1
                    lineStart = offset
                } else if unit == 0x000D {
                    spans.append(LineSpan(startUTF16: lineStart, contentEndUTF16: offset))
                    offset += 1
                    if offset < length && nsSource.character(at: offset) == 0x000A {
                        offset += 1
                    }
                    lineStart = offset
                } else {
                    offset += 1
                }
            }
            spans.append(LineSpan(startUTF16: lineStart, contentEndUTF16: length))
            self.lines = spans
        }

        func lineIndex(forUTF16Offset utf16Offset: Int) -> Int {
            var low = 0
            var high = lines.count - 1
            while low < high {
                let mid = low + (high - low + 1) / 2
                if lines[mid].startUTF16 <= utf16Offset {
                    low = mid
                } else {
                    high = mid - 1
                }
            }
            return low
        }
    }

    private static func lineInfo(
        forUTF16Offset target: Int,
        in nsSource: NSString
    ) -> (lineNumber: Int, span: LineSpan) {
        let length = nsSource.length
        let clamped = max(0, min(target, length))
        var lineNumber = 1
        var lineStart = 0
        var offset = 0

        while offset < clamped {
            let unit = nsSource.character(at: offset)
            if unit == 0x000A {
                lineNumber += 1
                offset += 1
                lineStart = offset
            } else if unit == 0x000D {
                if offset + 1 < length && nsSource.character(at: offset + 1) == 0x000A {
                    if offset + 1 == clamped {
                        return (lineNumber, LineSpan(startUTF16: lineStart, contentEndUTF16: offset))
                    }
                    lineNumber += 1
                    offset += 2
                    lineStart = offset
                } else {
                    lineNumber += 1
                    offset += 1
                    lineStart = offset
                }
            } else {
                offset += 1
            }
        }

        var contentEnd = clamped
        while contentEnd < length {
            let unit = nsSource.character(at: contentEnd)
            if unit == 0x000A || unit == 0x000D { break }
            contentEnd += 1
        }
        return (lineNumber, LineSpan(startUTF16: lineStart, contentEndUTF16: contentEnd))
    }

    fileprivate static func validatedNSRange(
        for range: Range<String.Index>,
        in source: String
    ) -> NSRange? {
        guard range.lowerBound >= source.startIndex,
              range.upperBound <= source.endIndex,
              range.lowerBound <= range.upperBound else {
            return nil
        }
        let nsRange = NSRange(range, in: source)
        return isSafe(nsRange, in: source as NSString) ? nsRange : nil
    }

    /// TextKit accepts scalar boundaries inside a grapheme, but splitting a surrogate pair
    /// would leave invalid UTF-16.
    fileprivate static func isSafe(_ range: NSRange, in text: NSString) -> Bool {
        guard range.location >= 0, range.location <= text.length,
              range.length >= 0, range.length <= text.length - range.location else { return false }
        return isScalarBoundary(range.location, in: text) && isScalarBoundary(NSMaxRange(range), in: text)
    }

    private static func isScalarBoundary(_ offset: Int, in text: NSString) -> Bool {
        guard offset >= 0, offset <= text.length else { return false }
        return offset == 0 || offset == text.length || !(0xDC00...0xDFFF).contains(text.character(at: offset))
    }
}
