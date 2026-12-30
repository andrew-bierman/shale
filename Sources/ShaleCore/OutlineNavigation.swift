import Foundation

/// The same heading occurrence for Preview and the native editor.
public struct OutlineTarget: Equatable, Sendable {
    public let heading: OutlineHeading
    /// The line in the original text, in UTF-16 units, excluding its terminator.
    public let sourceRange: NSRange

    public init(heading: OutlineHeading, sourceRange: NSRange) {
        self.heading = heading
        self.sourceRange = sourceRange
    }
}

/// A structural diagnostic reported when validating a Markdown document's heading hierarchy.
public struct OutlineLintIssue: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        /// A heading increased its depth by more than one level (for example H1 → H3).
        case skippedHeadingLevel(from: Int, to: Int)
        /// More than one level-1 heading appears in the document.
        case multipleH1(firstLineNumber: Int)
        /// A heading has an empty or whitespace-only title (for example `#` or `## ##`).
        case emptyHeadingTitle
        /// A heading repeats an earlier heading's normalized title.
        case duplicateHeadingTitle(title: String, firstLineNumber: Int)
    }

    public enum Severity: String, Equatable, Hashable, Sendable {
        case warning
        case error
    }

    /// 1-based line number of the heading that triggered the diagnostic.
    public let lineNumber: Int
    /// Heading level (`1...6`).
    public let level: Int
    /// Heading title (empty string for `.emptyHeadingTitle`).
    public let title: String
    /// Categorized diagnostic detail.
    public let kind: Kind
    /// Severity level for UI presentation.
    public let severity: Severity

    public init(
        lineNumber: Int,
        level: Int,
        title: String,
        kind: Kind,
        severity: Severity = .warning
    ) {
        self.lineNumber = lineNumber
        self.level = level
        self.title = title
        self.kind = kind
        self.severity = severity
    }

    /// Human-readable diagnostic summary suitable for issue lists and accessibility announcements.
    public var message: String {
        switch kind {
        case let .skippedHeadingLevel(from, to):
            return "Skipped heading level from H\(from) to H\(to) (expected at most H\(from + 1))."
        case let .multipleH1(firstLineNumber):
            return "Multiple H1 headings found (first H1 is on line \(firstLineNumber))."
        case .emptyHeadingTitle:
            return "H\(level) heading has an empty title."
        case let .duplicateHeadingTitle(title, firstLineNumber):
            return "Duplicate heading title \"\(title)\" (first defined on line \(firstLineNumber))."
        }
    }
}

/// A document window's pending Outline navigation and independent pane delivery,
/// plus outline breadcrumb, sibling/parent navigation, and hierarchy lint utilities.
public struct OutlineNavigation: Sendable {
    public enum Pane: Hashable, Sendable {
        case preview
        case editor
    }

    public struct SourceVersion: Equatable, Sendable {
        public let documentID: UUID
        public let revision: UInt64

        /// Advance the revision on every source mutation, including undo.
        public init(documentID: UUID, revision: UInt64) {
            self.documentID = documentID
            self.revision = revision
        }
    }

    public struct Request: Equatable, Sendable {
        public let token: UUID
        public let heading: OutlineHeading
        public let source: SourceVersion
    }

    public private(set) var request: Request?
    private var consumedPanes: Set<Pane> = []

    public init() {}

    /// Every activation, including a repeat of the same row, replaces the pending request.
    public mutating func activate(_ heading: OutlineHeading, in source: SourceVersion) {
        request = Request(token: UUID(), heading: heading, source: source)
        consumedPanes.removeAll()
    }

    /// Call when the source revision or document identity changes.
    public mutating func sourceDidChange(to source: SourceVersion) {
        guard request?.source != source else { return }
        request = nil
        consumedPanes.removeAll()
    }

    /// Consume only the current request after the pane can reveal its resolved target.
    public mutating func consume(
        _ token: UUID,
        in pane: Pane,
        source: SourceVersion,
        markdown: String,
        whenReady: (OutlineTarget) -> Bool = { _ in true }
    ) -> OutlineTarget? {
        guard let request, request.token == token, request.source == source,
              !consumedPanes.contains(pane),
              let target = OutlineParser.resolve(
                  lineNumber: request.heading.lineNumber, slug: request.heading.slug, in: markdown
              ),
              whenReady(target) else { return nil }
        consumedPanes.insert(pane)
        return target
    }

    // MARK: - Cursor Breadcrumbs

    /// Returns the enclosing heading breadcrumb trail (for example `[H1, H2, H3]`) for a 1-based cursor line.
    public static func breadcrumbs(forLine lineNumber: Int, in headings: [OutlineHeading]) -> [OutlineHeading] {
        guard lineNumber > 0, !headings.isEmpty else { return [] }
        let ordered = orderedHeadings(headings)
        let upper = upperBoundIndex(forLine: lineNumber, in: ordered)
        guard upper > 0 else { return [] }
        var trail: [OutlineHeading] = []
        trail.reserveCapacity(min(6, upper))

        for index in 0..<upper {
            let heading = ordered[index]
            while let last = trail.last, last.level >= heading.level {
                trail.removeLast()
            }
            trail.append(heading)
        }

        return trail
    }

    /// Returns the enclosing heading breadcrumb trail for a 1-based cursor line in `markdown`.
    public static func breadcrumbs(forLine lineNumber: Int, in markdown: String) -> [OutlineHeading] {
        breadcrumbs(forLine: lineNumber, in: OutlineParser.parse(markdown))
    }

    /// Formats the cursor breadcrumb trail as a single display string, or `nil` if before the first heading.
    public static func breadcrumbPath(
        forLine lineNumber: Int,
        in headings: [OutlineHeading],
        separator: String = " › "
    ) -> String? {
        let trail = breadcrumbs(forLine: lineNumber, in: headings)
        guard !trail.isEmpty else { return nil }
        return trail.map(\.title).joined(separator: separator)
    }

    /// Formats the cursor breadcrumb trail for `markdown` as a single display string, or `nil` if none applies.
    public static func breadcrumbPath(
        forLine lineNumber: Int,
        in markdown: String,
        separator: String = " › "
    ) -> String? {
        breadcrumbPath(forLine: lineNumber, in: OutlineParser.parse(markdown), separator: separator)
    }

    /// Returns the deepest active heading enclosing the 1-based `lineNumber`.
    public static func activeHeading(forLine lineNumber: Int, in headings: [OutlineHeading]) -> OutlineHeading? {
        breadcrumbs(forLine: lineNumber, in: headings).last
    }

    /// Returns the deepest active heading enclosing the 1-based `lineNumber` in `markdown`.
    public static func activeHeading(forLine lineNumber: Int, in markdown: String) -> OutlineHeading? {
        activeHeading(forLine: lineNumber, in: OutlineParser.parse(markdown))
    }

    // MARK: - Parent, Sibling, and Adjacent Heading Navigation

    /// Returns the nearest enclosing parent heading (preceding heading with a strictly smaller level).
    public static func parentHeading(of heading: OutlineHeading, in headings: [OutlineHeading]) -> OutlineHeading? {
        let ordered = orderedHeadings(headings)
        guard let index = indexOfHeading(heading, in: ordered), index > 0 else { return nil }
        for candidateIndex in stride(from: index - 1, through: 0, by: -1) {
            if ordered[candidateIndex].level < heading.level {
                return ordered[candidateIndex]
            }
        }
        return nil
    }

    /// Returns the parent heading of the active section containing the 1-based `lineNumber`.
    public static func parentHeading(forLine lineNumber: Int, in headings: [OutlineHeading]) -> OutlineHeading? {
        let ordered = orderedHeadings(headings)
        guard let active = activeHeading(forLine: lineNumber, in: ordered) else { return nil }
        return parentHeading(of: active, in: ordered)
    }

    /// Returns the parent heading of the active section containing the 1-based `lineNumber` in `markdown`.
    public static func parentHeading(forLine lineNumber: Int, in markdown: String) -> OutlineHeading? {
        parentHeading(forLine: lineNumber, in: OutlineParser.parse(markdown))
    }

    /// Returns the next heading at the same level within the same parent section, skipping descendants.
    public static func nextSibling(of heading: OutlineHeading, in headings: [OutlineHeading]) -> OutlineHeading? {
        let ordered = orderedHeadings(headings)
        guard let index = indexOfHeading(heading, in: ordered), index + 1 < ordered.count else { return nil }
        for candidateIndex in (index + 1)..<ordered.count {
            let candidate = ordered[candidateIndex]
            if candidate.level < heading.level {
                return nil
            }
            if candidate.level == heading.level {
                return candidate
            }
        }
        return nil
    }

    /// Returns the next sibling heading of the active section containing the 1-based `lineNumber`.
    public static func nextSibling(forLine lineNumber: Int, in headings: [OutlineHeading]) -> OutlineHeading? {
        let ordered = orderedHeadings(headings)
        guard let active = activeHeading(forLine: lineNumber, in: ordered) else { return nil }
        return nextSibling(of: active, in: ordered)
    }

    /// Returns the next sibling heading of the active section containing the 1-based `lineNumber` in `markdown`.
    public static func nextSibling(forLine lineNumber: Int, in markdown: String) -> OutlineHeading? {
        nextSibling(forLine: lineNumber, in: OutlineParser.parse(markdown))
    }

    /// Returns the previous heading at the same level within the same parent section, skipping descendants.
    public static func previousSibling(of heading: OutlineHeading, in headings: [OutlineHeading]) -> OutlineHeading? {
        let ordered = orderedHeadings(headings)
        guard let index = indexOfHeading(heading, in: ordered), index > 0 else { return nil }
        for candidateIndex in stride(from: index - 1, through: 0, by: -1) {
            let candidate = ordered[candidateIndex]
            if candidate.level < heading.level {
                return nil
            }
            if candidate.level == heading.level {
                return candidate
            }
        }
        return nil
    }

    /// Returns the previous sibling heading of the active section containing the 1-based `lineNumber`.
    public static func previousSibling(forLine lineNumber: Int, in headings: [OutlineHeading]) -> OutlineHeading? {
        let ordered = orderedHeadings(headings)
        guard let active = activeHeading(forLine: lineNumber, in: ordered) else { return nil }
        return previousSibling(of: active, in: ordered)
    }

    /// Returns the previous sibling heading of the active section containing the 1-based `lineNumber` in `markdown`.
    public static func previousSibling(forLine lineNumber: Int, in markdown: String) -> OutlineHeading? {
        previousSibling(forLine: lineNumber, in: OutlineParser.parse(markdown))
    }

    /// Returns the next heading appearing strictly after the 1-based `lineNumber`.
    public static func nextHeading(afterLine lineNumber: Int, in headings: [OutlineHeading]) -> OutlineHeading? {
        guard !headings.isEmpty else { return nil }
        let ordered = orderedHeadings(headings)
        let index = upperBoundIndex(forLine: lineNumber, in: ordered)
        return index < ordered.count ? ordered[index] : nil
    }

    /// Returns the nearest heading appearing strictly before the 1-based `lineNumber`.
    public static func previousHeading(beforeLine lineNumber: Int, in headings: [OutlineHeading]) -> OutlineHeading? {
        guard !headings.isEmpty else { return nil }
        let ordered = orderedHeadings(headings)
        let index = lowerBoundIndex(forLine: lineNumber, in: ordered)
        return index > 0 ? ordered[index - 1] : nil
    }

    // MARK: - Outline Hierarchy Diagnostics

    /// Audits raw Markdown for heading hierarchy issues: skipped levels, multiple H1s,
    /// empty heading titles (including empty ATX lines omitted by `OutlineParser`), and duplicate titles.
    public static func lint(_ markdown: String) -> [OutlineLintIssue] {
        guard markdown.utf8.contains(UInt8(ascii: "#")) else { return [] }
        let lines = TitleExtractor.normalizedLines(markdown)
        let startIndex = TitleExtractor.frontmatterRange(in: lines)?.bodyStartIndex ?? 0
        var activeFence: Character?
        var activeFenceLength = 0
        var comment = HTMLCommentBlock()
        var entries: [LintHeading] = []

        for index in startIndex..<lines.count {
            let line = lines[index]
            if activeFence == nil, comment.consume(line) {
                continue
            }

            let leadingByte = line.utf8.drop(while: { $0 == UInt8(ascii: " ") }).first
            if activeFence == nil,
               leadingByte != UInt8(ascii: "#"),
               leadingByte != UInt8(ascii: "`"),
               leadingByte != UInt8(ascii: "~") {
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
                }
                continue
            }

            if activeFence != nil {
                continue
            }

            if let parsed = TitleExtractor.parseATXHeading(line) {
                entries.append(LintHeading(level: parsed.level, title: parsed.title, lineNumber: index + 1))
            }
        }

        return lintEntries(entries)
    }

    /// Audits a pre-parsed heading list for skipped levels, multiple H1s, empty titles, and duplicate titles.
    public static func lint(headings: [OutlineHeading]) -> [OutlineLintIssue] {
        let entries = orderedHeadings(headings).map { heading in
            LintHeading(level: heading.level, title: heading.title, lineNumber: heading.lineNumber)
        }
        return lintEntries(entries)
    }

    // MARK: - Private Helpers

    private struct LintHeading {
        let level: Int
        let title: String
        let lineNumber: Int
    }

    private static func orderedHeadings(_ headings: [OutlineHeading]) -> [OutlineHeading] {
        guard headings.count > 1 else { return headings }
        var isSorted = true
        for index in 1..<headings.count where headings[index].lineNumber < headings[index - 1].lineNumber {
            isSorted = false
            break
        }
        return isSorted ? headings : headings.sorted { $0.lineNumber < $1.lineNumber }
    }

    /// First index in `ordered` whose `lineNumber >= targetLine`.
    private static func lowerBoundIndex(forLine targetLine: Int, in ordered: [OutlineHeading]) -> Int {
        var low = 0
        var high = ordered.count
        while low < high {
            let mid = low + (high - low) / 2
            if ordered[mid].lineNumber < targetLine {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    /// First index in `ordered` whose `lineNumber > targetLine`.
    private static func upperBoundIndex(forLine targetLine: Int, in ordered: [OutlineHeading]) -> Int {
        var low = 0
        var high = ordered.count
        while low < high {
            let mid = low + (high - low) / 2
            if ordered[mid].lineNumber <= targetLine {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func indexOfHeading(_ heading: OutlineHeading, in ordered: [OutlineHeading]) -> Int? {
        var index = lowerBoundIndex(forLine: heading.lineNumber, in: ordered)
        while index < ordered.count, ordered[index].lineNumber == heading.lineNumber {
            if ordered[index] == heading {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func lintEntries(_ entries: [LintHeading]) -> [OutlineLintIssue] {
        var issues: [OutlineLintIssue] = []
        var previousLevel: Int?
        var firstH1Line: Int?
        var seenTitles: [String: Int] = [:]

        for entry in entries {
            let trimmedTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmedTitle.isEmpty {
                issues.append(
                    OutlineLintIssue(
                        lineNumber: entry.lineNumber,
                        level: entry.level,
                        title: "",
                        kind: .emptyHeadingTitle,
                        severity: .warning
                    )
                )
            }

            if entry.level == 1 {
                if let existingH1Line = firstH1Line {
                    issues.append(
                        OutlineLintIssue(
                            lineNumber: entry.lineNumber,
                            level: 1,
                            title: trimmedTitle,
                            kind: .multipleH1(firstLineNumber: existingH1Line),
                            severity: .warning
                        )
                    )
                } else {
                    firstH1Line = entry.lineNumber
                }
            }

            if let previousLevel, entry.level > previousLevel + 1 {
                issues.append(
                    OutlineLintIssue(
                        lineNumber: entry.lineNumber,
                        level: entry.level,
                        title: trimmedTitle,
                        kind: .skippedHeadingLevel(from: previousLevel, to: entry.level),
                        severity: .warning
                    )
                )
            }

            if !trimmedTitle.isEmpty {
                let normalized = normalizeTitleForDuplicateCheck(trimmedTitle)
                if let firstLine = seenTitles[normalized] {
                    issues.append(
                        OutlineLintIssue(
                            lineNumber: entry.lineNumber,
                            level: entry.level,
                            title: trimmedTitle,
                            kind: .duplicateHeadingTitle(title: trimmedTitle, firstLineNumber: firstLine),
                            severity: .warning
                        )
                    )
                } else {
                    seenTitles[normalized] = entry.lineNumber
                }
            }

            previousLevel = entry.level
        }

        return issues
    }

    private static func normalizeTitleForDuplicateCheck(_ title: String) -> String {
        title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }
}
