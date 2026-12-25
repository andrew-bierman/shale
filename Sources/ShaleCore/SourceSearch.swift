import Foundation

/// Searches an immutable snapshot of the document's raw Markdown.
public enum SourceSearch: Sendable {
    public struct Query: Equatable, Sendable {
        public let text: String
        public let caseSensitive: Bool
        public let regularExpression: Bool

        public init(_ text: String, caseSensitive: Bool = false, regularExpression: Bool = false) {
            self.text = text
            self.caseSensitive = caseSensitive
            self.regularExpression = regularExpression
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.caseSensitive == rhs.caseSensitive
                && lhs.regularExpression == rhs.regularExpression
                && lhs.text.utf16.elementsEqual(rhs.text.utf16)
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

    public enum ReplacementMode: Sendable {
        case template
        case literal
    }

    /// A single editor transaction, expressed in UTF-16 coordinates of the searched snapshot.
    public struct Edit: Sendable {
        public let range: NSRange
        public let replacement: String
    }

    public struct Result: Sendable {
        public let status: Status
        public let ranges: [NSRange]
        public let hasZeroWidthMatches: Bool
        public var canReplace: Bool { !ranges.isEmpty && !hasZeroWidthMatches }

        private let source: String
        private let regex: NSRegularExpression?
        private let captureRanges: [[NSRange]]

        fileprivate init(
            status: Status, source: String, regex: NSRegularExpression? = nil,
            matches: [NSTextCheckingResult] = []
        ) {
            self.status = status
            self.source = source
            self.regex = regex
            self.ranges = matches.map(\.range)
            self.hasZeroWidthMatches = ranges.contains { $0.length == 0 }
            // Keep the snapshot Sendable by copying Foundation's match objects into values.
            self.captureRanges = regex == nil ? [] : matches.map { match in
                (0..<match.numberOfRanges).map { match.range(at: $0) }
            }
        }

        /// Call before applying an edit to a live document to check its exact contents.
        /// The editor also owns revision and composition checks.
        public func matchesSource(_ currentSource: String) -> Bool {
            source.utf16.elementsEqual(currentSource.utf16)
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

        private func makeEdit(
            for selected: Range<Int>, replacement: String, mode: ReplacementMode
        ) -> Edit? {
            guard canReplace, let first = selected.first, let last = selected.last else { return nil }
            let location = ranges[first].location
            let span = NSRange(location: location, length: NSMaxRange(ranges[last]) - location)
            let snapshot = source as NSString
            let original = snapshot.substring(with: span)
            let template = mode == .literal ? NSRegularExpression.escapedTemplate(for: replacement) : replacement

            // Append forward: replacing in place shifts the tail once per match, which is
            // quadratic for a replace-all with thousands of matches.
            let updated = NSMutableString()
            var cursor = location
            for index in selected {
                let matchRange = ranges[index]
                guard matchRange.location >= cursor else { return nil }
                updated.append(snapshot.substring(
                    with: NSRange(location: cursor, length: matchRange.location - cursor)
                ))
                let text: String
                if let regex {
                    var captures = captureRanges[index]
                    let count = captures.count
                    let match = NSTextCheckingResult.regularExpressionCheckingResult(
                        ranges: &captures, count: count, regularExpression: regex
                    )
                    text = regex.replacementString(for: match, in: source, offset: 0, template: template)
                } else {
                    text = replacement
                }
                updated.append(text)
                cursor = NSMaxRange(matchRange)
            }

            let output = updated as String
            guard !original.utf16.elementsEqual(output.utf16) else { return nil }
            return Edit(range: span, replacement: output)
        }
    }

    /// The longest a single scan may run before it is abandoned with `.timedOut`.
    public static let defaultTimeout: Duration = .seconds(2)

    /// - Parameter timeout: Wall-clock budget for the scan. A pattern that backtracks
    ///   catastrophically is abandoned with `.timedOut` instead of running forever.
    public static func search(
        _ source: String, for query: Query, timeout: Duration = SourceSearch.defaultTimeout
    ) -> Result {
        guard !query.text.isEmpty else { return Result(status: .emptyQuery, source: source) }

        let pattern = query.regularExpression ? query.text : NSRegularExpression.escapedPattern(for: query.text)
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: query.caseSensitive ? [] : [.caseInsensitive])
        } catch {
            return Result(status: .invalidPattern(message: error.localizedDescription), source: source)
        }

        let text = source as NSString
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var matches: [NSTextCheckingResult] = []
        var timedOut = false
        // `stop` is only honoured when the block runs, so `.reportProgress` asks for
        // periodic calls (with a nil match) while a single long match is in flight.
        regex.enumerateMatches(
            in: source, options: [.reportProgress], range: NSRange(location: 0, length: text.length)
        ) { match, _, stop in
            if let match { matches.append(match) }
            if clock.now >= deadline {
                timedOut = true
                stop.pointee = true
            }
        }
        guard !timedOut else { return Result(status: .timedOut, source: source) }
        guard matches.allSatisfy({ isSafe($0.range, in: text) }) else {
            return Result(status: .unsafeMatchRange, source: source)
        }

        return Result(status: .valid, source: source, regex: query.regularExpression ? regex : nil, matches: matches)
    }

    /// TextKit accepts scalar boundaries inside a grapheme, but splitting a surrogate pair
    /// would leave invalid UTF-16.
    private static func isSafe(_ range: NSRange, in text: NSString) -> Bool {
        guard range.location >= 0, range.location <= text.length,
              range.length >= 0, range.length <= text.length - range.location else { return false }
        return isScalarBoundary(range.location, in: text) && isScalarBoundary(NSMaxRange(range), in: text)
    }

    private static func isScalarBoundary(_ offset: Int, in text: NSString) -> Bool {
        offset == text.length || !(0xDC00...0xDFFF).contains(text.character(at: offset))
    }
}
