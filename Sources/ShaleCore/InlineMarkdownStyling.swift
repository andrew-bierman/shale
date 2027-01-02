import Foundation

/// Semantic and syntax-marker styling kinds produced by `InlineMarkdownStyler`.
public enum InlineStyleKind: Equatable, Sendable {
    case heading(level: Int)
    case bold
    case italic
    case strikethrough
    case inlineCode
    case codeFence
    case blockquote
    case link(url: String)
    case listMarker
    case taskCheckbox(checked: Bool)
    case horizontalRule
    case tableHeader
    case tableDelimiter
    case tableRow
    case tablePipe
    case syntaxMarker(hidden: Bool)
}

/// A fenced code block's language tag and body UTF-16 range for async syntax highlighting.
public struct InlineCodeFenceBlock: Equatable, Sendable {
    public let language: String?
    public let bodyRange: NSRange
    public let source: String

    public init(language: String?, bodyRange: NSRange, source: String) {
        self.language = language
        self.bodyRange = bodyRange
        self.source = source
    }
}

/// A UTF-16 range paired with an inline Markdown style.
public struct InlineStyleRun: Equatable, Sendable {
    public let range: NSRange
    public let kind: InlineStyleKind

    public init(range: NSRange, kind: InlineStyleKind) {
        self.range = range
        self.kind = kind
    }
}

/// Computes inline Markdown style runs for a source string and active selection.
///
/// Syntax markers on lines overlapping `activeSelection` are marked `hidden: false`
/// so the user can edit raw Markdown on the active line while other lines render cleanly.
public enum InlineMarkdownStyler {
    private final class BoundedCache<Value: Sendable>: @unchecked Sendable {
        private final class Entry: Sendable {
            let value: Value
            init(_ value: Value) {
                self.value = value
            }
        }

        private let cache: NSCache<NSString, AnyObject>
        private let maxEntryCost: Int

        init(countLimit: Int, totalCostLimit: Int, maxEntryCost: Int) {
            let cache = NSCache<NSString, AnyObject>()
            cache.countLimit = countLimit
            cache.totalCostLimit = totalCostLimit
            self.cache = cache
            self.maxEntryCost = maxEntryCost
        }

        func value(forKey key: String) -> Value? {
            (cache.object(forKey: key as NSString) as? Entry)?.value
        }

        func setValue(_ value: Value, forKey key: String, cost: Int) {
            let boundedCost = max(1, cost)
            guard boundedCost <= maxEntryCost else { return }
            cache.setObject(Entry(value), forKey: key as NSString, cost: boundedCost)
        }
    }

    private struct CachedLineRuns: Sendable {
        let runs: [InlineStyleRun]
        let hasSyntaxMarkers: Bool
    }

    private struct CachedSyntaxLine: Sendable {
        let location: Int
        let end: Int
        let runRange: Range<Int>
    }

    private struct CachedDocument: Sendable {
        let totalUTF16: Int
        let runs: [InlineStyleRun]
        let syntaxLines: [CachedSyntaxLine]
    }

    private struct InlineSyntaxFlags {
        var backtickCount = 0
        var hasOpenBracket = false
        var hasLinkJoin = false
        var hasCloseParen = false
        var asteriskCount = 0
        var underscoreCount = 0
        var tildeCount = 0
        var hasDoubleAsterisk = false
        var hasDoubleUnderscore = false
        var hasDoubleTilde = false

        var canHaveCodeSpan: Bool { backtickCount >= 2 }
        var canHaveLink: Bool { hasCloseParen }
        var canHaveDoubleAsterisk: Bool { hasDoubleAsterisk && asteriskCount >= 4 }
        var canHaveDoubleUnderscore: Bool { hasDoubleUnderscore && underscoreCount >= 4 }
        var canHaveDoubleTilde: Bool { hasDoubleTilde && tildeCount >= 4 }
        var canHaveSingleAsterisk: Bool { asteriskCount >= 2 }
        var canHaveSingleUnderscore: Bool { underscoreCount >= 2 }

        var hasAny: Bool {
            canHaveCodeSpan
                || canHaveLink
                || canHaveDoubleAsterisk
                || canHaveDoubleUnderscore
                || canHaveDoubleTilde
                || canHaveSingleAsterisk
                || canHaveSingleUnderscore
        }
    }

    private static let documentCache = BoundedCache<CachedDocument>(
        countLimit: 32,
        totalCostLimit: 4 * 1024 * 1024,
        maxEntryCost: 512 * 1024
    )
    private static let lineCache = BoundedCache<CachedLineRuns>(
        countLimit: 2048,
        totalCostLimit: 2 * 1024 * 1024,
        maxEntryCost: 64 * 1024
    )
    private static let codeFenceCache = BoundedCache<[InlineCodeFenceBlock]>(
        countLimit: 64,
        totalCostLimit: 2 * 1024 * 1024,
        maxEntryCost: 512 * 1024
    )

    public static func styleRuns(in source: String, activeSelection: NSRange) -> [InlineStyleRun] {
        guard !source.isEmpty else { return [] }
        let document: CachedDocument
        if let cached = documentCache.value(forKey: source) {
            document = cached
        } else {
            let parsed = parseDocument(source)
            let cost = source.utf8.count + parsed.runs.count * 40 + parsed.syntaxLines.count * 32
            documentCache.setValue(parsed, forKey: source, cost: cost)
            document = parsed
        }
        return applyActiveSelection(activeSelection, to: document)
    }

    private static func parseDocument(_ source: String) -> CachedDocument {
        let totalUTF16 = source.utf16.count
        var runs: [InlineStyleRun] = []
        var syntaxLines: [CachedSyntaxLine] = []

        func emitStyledLine(_ content: Substring, location: Int, utf16Length: Int) {
            guard mayProduceLineRuns(content) else { return }
            let lineText = String(content)
            let lineRuns = cachedRelativeLineRuns(for: lineText, utf16Length: utf16Length)
            guard !lineRuns.runs.isEmpty else { return }
            let runStart = runs.count
            if location == 0 {
                runs.append(contentsOf: lineRuns.runs)
            } else {
                runs.reserveCapacity(runs.count + lineRuns.runs.count)
                for run in lineRuns.runs {
                    runs.append(InlineStyleRun(
                        range: NSRange(location: location + run.range.location, length: run.range.length),
                        kind: run.kind
                    ))
                }
            }
            if lineRuns.hasSyntaxMarkers {
                syntaxLines.append(CachedSyntaxLine(
                    location: location,
                    end: location + utf16Length,
                    runRange: runStart..<runs.count
                ))
            }
        }

        var pendingPipeLine: (content: Substring, location: Int, utf16Length: Int)?
        var inTableBody = false

        WritingSourceLine.forEach(in: source) { content, location, _, isFenced in
            let utf16Length = content.utf16.count

            if let pending = pendingPipeLine {
                pendingPipeLine = nil
                if !isFenced, utf16Length > 0, isTableDelimiterLine(content) {
                    runs.append(InlineStyleRun(
                        range: NSRange(location: pending.location, length: pending.utf16Length),
                        kind: .tableHeader
                    ))
                    appendPipeRuns(in: pending.content, baseLocation: pending.location, into: &runs)

                    runs.append(InlineStyleRun(
                        range: NSRange(location: location, length: utf16Length),
                        kind: .tableDelimiter
                    ))
                    appendPipeRuns(in: content, baseLocation: location, into: &runs)
                    inTableBody = true
                    return true
                }
                emitStyledLine(pending.content, location: pending.location, utf16Length: pending.utf16Length)
            }

            if inTableBody {
                if !isFenced, utf16Length > 0, isTablePipeRow(content), !startsOtherBlock(content) {
                    runs.append(InlineStyleRun(
                        range: NSRange(location: location, length: utf16Length),
                        kind: .tableRow
                    ))
                    appendPipeRuns(in: content, baseLocation: location, into: &runs)
                    return true
                }
                inTableBody = false
            }

            guard utf16Length > 0 else { return true }

            if isFenced {
                runs.append(InlineStyleRun(
                    range: NSRange(location: location, length: utf16Length),
                    kind: .codeFence
                ))
                return true
            }

            if isTablePipeRow(content), !startsOtherBlock(content) {
                pendingPipeLine = (content, location, utf16Length)
                return true
            }

            emitStyledLine(content, location: location, utf16Length: utf16Length)
            return true
        }

        if let pending = pendingPipeLine {
            emitStyledLine(pending.content, location: pending.location, utf16Length: pending.utf16Length)
        }

        return CachedDocument(totalUTF16: totalUTF16, runs: runs, syntaxLines: syntaxLines)
    }

    /// Zero-allocation `Substring` prefilter skipping `String` materialization and `NSCache` bridging
    /// on plain prose lines that carry neither block-prefix syntax nor inline delimiter pairs.
    private static func mayProduceLineRuns(_ content: Substring) -> Bool {
        let utf8 = content.utf8
        var idx = utf8.startIndex
        while idx < utf8.endIndex && (utf8[idx] == 0x20 || utf8[idx] == 0x09) {
            idx = utf8.index(after: idx)
        }
        guard idx < utf8.endIndex else { return false }
        switch utf8[idx] {
        case UInt8(ascii: "#"), UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "_"),
             UInt8(ascii: ">"), UInt8(ascii: "+"), UInt8(ascii: "0")...UInt8(ascii: "9"):
            return true
        default:
            return scanInlineSyntaxFlags(in: utf8).hasAny
        }
    }

    private static func applyActiveSelection(
        _ activeSelection: NSRange,
        to document: CachedDocument
    ) -> [InlineStyleRun] {
        guard !document.syntaxLines.isEmpty else { return document.runs }
        let selection = clamp(activeSelection, maxUTF16: document.totalUTF16)
        let selEnd = NSMaxRange(selection)

        // Binary search for the first syntax-bearing line that could overlap `selection`.
        var low = 0
        var high = document.syntaxLines.count
        while low < high {
            let mid = (low + high) / 2
            if document.syntaxLines[mid].end < selection.location {
                low = mid + 1
            } else {
                high = mid
            }
        }

        var didCopy = false
        var mutableRuns: [InlineStyleRun] = []
        var idx = low
        while idx < document.syntaxLines.count {
            let line = document.syntaxLines[idx]
            if line.location > selEnd { break }
            let isActive = selection.length == 0
                ? (selection.location >= line.location && selection.location <= line.end)
                : (selection.location < line.end && selEnd > line.location)
            if isActive {
                if !didCopy {
                    mutableRuns = document.runs
                    didCopy = true
                }
                for runIdx in line.runRange {
                    if case .syntaxMarker(hidden: true) = mutableRuns[runIdx].kind {
                        mutableRuns[runIdx] = InlineStyleRun(
                            range: mutableRuns[runIdx].range,
                            kind: .syntaxMarker(hidden: false)
                        )
                    }
                }
            }
            idx += 1
        }

        return didCopy ? mutableRuns : document.runs
    }

    private static func cachedRelativeLineRuns(for lineText: String, utf16Length: Int) -> CachedLineRuns {
        if let cached = lineCache.value(forKey: lineText) {
            return cached
        }
        var runs: [InlineStyleRun] = []
        computeRelativeLineRuns(for: lineText, utf16Length: utf16Length, into: &runs)
        let hasSyntaxMarkers = runs.contains {
            if case .syntaxMarker = $0.kind { return true }
            return false
        }
        let entry = CachedLineRuns(runs: runs, hasSyntaxMarkers: hasSyntaxMarkers)
        let cost = lineText.utf8.count + runs.count * 40
        lineCache.setValue(entry, forKey: lineText, cost: cost)
        return entry
    }

    private static func computeRelativeLineRuns(
        for lineText: String,
        utf16Length: Int,
        into runs: inout [InlineStyleRun]
    ) {
        if lineText.first == "#", let heading = parseHeading(lineText) {
            let prefixRange = NSRange(location: 0, length: heading.prefixUTF16Length)
            runs.append(InlineStyleRun(range: prefixRange, kind: .syntaxMarker(hidden: true)))
            let contentLocation = heading.prefixUTF16Length
            let contentLength = utf16Length - heading.prefixUTF16Length
            if contentLength > 0 {
                let contentRange = NSRange(location: contentLocation, length: contentLength)
                runs.append(InlineStyleRun(range: contentRange, kind: .heading(level: heading.level)))
                appendInlineRuns(
                    in: heading.content,
                    baseLocation: contentLocation,
                    isActive: false,
                    into: &runs
                )
            }
            return
        }

        var firstNonSpace = lineText.startIndex
        while firstNonSpace < lineText.endIndex, lineText[firstNonSpace] == " " || lineText[firstNonSpace] == "\t" {
            firstNonSpace = lineText.index(after: firstNonSpace)
        }

        if firstNonSpace < lineText.endIndex {
            let lead = lineText[firstNonSpace]
            switch lead {
            case "-", "*", "_":
                if isHorizontalRule(lineText[firstNonSpace...]) {
                    runs.append(InlineStyleRun(range: NSRange(location: 0, length: utf16Length), kind: .horizontalRule))
                    return
                }
                if lead != "_" {
                    if let task = parseTaskItem(lineText, from: firstNonSpace) {
                        appendTaskRuns(task, into: &runs)
                        return
                    }
                    if let list = parseListItem(lineText, from: firstNonSpace) {
                        appendListRuns(list, into: &runs)
                        return
                    }
                }
            case ">":
                if let quote = parseBlockquote(lineText, from: firstNonSpace) {
                    let prefixRange = NSRange(location: quote.indentUTF16Length, length: quote.markerUTF16Length)
                    runs.append(InlineStyleRun(range: prefixRange, kind: .syntaxMarker(hidden: true)))
                    let contentLocation = quote.indentUTF16Length + quote.markerUTF16Length
                    let contentLength = utf16Length - contentLocation
                    if contentLength > 0 {
                        runs.append(InlineStyleRun(
                            range: NSRange(location: contentLocation, length: contentLength),
                            kind: .blockquote
                        ))
                        appendInlineRuns(
                            in: quote.content,
                            baseLocation: contentLocation,
                            isActive: false,
                            into: &runs
                        )
                    }
                    return
                }
            case "+":
                if let task = parseTaskItem(lineText, from: firstNonSpace) {
                    appendTaskRuns(task, into: &runs)
                    return
                }
                if let list = parseListItem(lineText, from: firstNonSpace) {
                    appendListRuns(list, into: &runs)
                    return
                }
            default:
                if lead.isASCII && lead.isNumber, let list = parseListItem(lineText, from: firstNonSpace) {
                    appendListRuns(list, into: &runs)
                    return
                }
            }
        }

        appendInlineRuns(in: lineText, baseLocation: 0, isActive: false, into: &runs)
    }

    private static func appendTaskRuns(
        _ task: (
            bulletOffset: Int, bulletLength: Int,
            checkboxOffset: Int, checkboxLength: Int,
            checked: Bool, contentOffset: Int, contentLength: Int, content: String
        ),
        into runs: inout [InlineStyleRun]
    ) {
        let markerRange = NSRange(location: task.bulletOffset, length: task.bulletLength)
        let boxRange = NSRange(location: task.checkboxOffset, length: task.checkboxLength)
        runs.append(InlineStyleRun(range: markerRange, kind: .listMarker))
        runs.append(InlineStyleRun(range: boxRange, kind: .taskCheckbox(checked: task.checked)))
        if task.contentLength > 0 {
            appendInlineRuns(
                in: task.content,
                baseLocation: task.contentOffset,
                isActive: false,
                into: &runs
            )
        }
    }

    private static func appendListRuns(
        _ list: (
            markerOffset: Int, markerLength: Int, contentOffset: Int, contentLength: Int, content: String
        ),
        into runs: inout [InlineStyleRun]
    ) {
        let markerRange = NSRange(location: list.markerOffset, length: list.markerLength)
        runs.append(InlineStyleRun(range: markerRange, kind: .listMarker))
        if list.contentLength > 0 {
            appendInlineRuns(
                in: list.content,
                baseLocation: list.contentOffset,
                isActive: false,
                into: &runs
            )
        }
    }

    /// Bold, links and other styles inside a line, for text that cannot hold a heading or a list,
    /// such as a table cell.
    public static func inlineRuns(in text: String) -> [InlineStyleRun] {
        var runs: [InlineStyleRun] = []
        appendInlineRuns(in: text, baseLocation: 0, isActive: false, into: &runs)
        return runs
    }

    /// Extracts fenced code block bodies and language tags for syntax highlighting.
    public static func codeFenceBlocks(in source: String) -> [InlineCodeFenceBlock] {
        guard !source.isEmpty, hasFenceMarker(in: source) else { return [] }
        if let cached = codeFenceCache.value(forKey: source) {
            return cached
        }
        var blocks: [InlineCodeFenceBlock] = []
        var activeFence: (marker: Character, count: Int, language: String?)?
        var firstBodyLocation: Int?
        var lastBodyEnd = 0

        func flushActiveBlock() {
            defer {
                activeFence = nil
                firstBodyLocation = nil
                lastBodyEnd = 0
            }
            guard let open = activeFence, let start = firstBodyLocation else { return }
            let length = max(0, lastBodyEnd - start)
            guard length > 0 else { return }
            let bodyRange = NSRange(location: start, length: length)
            let bodyText = Range(bodyRange, in: source).map { String(source[$0]) }
                ?? (source as NSString).substring(with: bodyRange)
            blocks.append(InlineCodeFenceBlock(
                language: open.language,
                bodyRange: bodyRange,
                source: bodyText
            ))
        }

        WritingSourceLine.forEach(in: source) { content, location, _, isFenced in
            guard isFenced else {
                if activeFence != nil {
                    flushActiveBlock()
                }
                return true
            }
            if let open = activeFence {
                if isFenceCloser(content, marker: open.marker, minCount: open.count) {
                    flushActiveBlock()
                } else {
                    if firstBodyLocation == nil {
                        firstBodyLocation = location
                    }
                    lastBodyEnd = location + content.utf16.count
                }
            } else if let open = parseFenceOpener(content) {
                activeFence = open
                firstBodyLocation = nil
                lastBodyEnd = 0
            }
            return true
        }
        if activeFence != nil {
            flushActiveBlock()
        }

        let cost = source.utf8.count + blocks.count * 64
        codeFenceCache.setValue(blocks, forKey: source, cost: cost)
        return blocks
    }

    private static func hasFenceMarker(in source: String) -> Bool {
        if let found = source.utf8.withContiguousStorageIfAvailable({ hasFenceMarker(in: $0) }) {
            return found
        }
        return hasFenceMarker(in: source.utf8)
    }

    private static func hasFenceMarker<S: Sequence>(in bytes: S) -> Bool where S.Element == UInt8 {
        var tickRun = 0
        var tildeRun = 0
        for byte in bytes {
            if byte == 96 {
                tickRun += 1
                tildeRun = 0
                if tickRun == 3 { return true }
            } else if byte == 126 {
                tildeRun += 1
                tickRun = 0
                if tildeRun == 3 { return true }
            } else {
                tickRun = 0
                tildeRun = 0
            }
        }
        return false
    }

    private static func clamp(_ selection: NSRange, maxUTF16: Int) -> NSRange {
        let loc = max(0, min(selection.location, maxUTF16))
        let len = max(0, min(selection.length, maxUTF16 - loc))
        return NSRange(location: loc, length: len)
    }

    private static func isHorizontalRule(_ trimmed: Substring) -> Bool {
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

    private static func parseHeading(_ line: String) -> (level: Int, prefixUTF16Length: Int, content: String)? {
        var idx = line.startIndex
        var level = 0
        while idx < line.endIndex, line[idx] == "#", level < 6 {
            level += 1
            idx = line.index(after: idx)
        }
        guard level >= 1, idx < line.endIndex, line[idx] == " " || line[idx] == "\t" else {
            return nil
        }
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
        let prefixLen = line[..<idx].utf16.count
        return (level, prefixLen, String(line[idx...]))
    }

    private static func parseBlockquote(
        _ line: String,
        from firstNonSpace: String.Index
    ) -> (indentUTF16Length: Int, markerUTF16Length: Int, content: String)? {
        var idx = firstNonSpace
        let indentLen = line[..<idx].utf16.count
        guard idx < line.endIndex, line[idx] == ">" else { return nil }
        let markerStart = idx
        idx = line.index(after: idx)
        if idx < line.endIndex, line[idx] == " " {
            idx = line.index(after: idx)
        }
        let markerLen = line[markerStart..<idx].utf16.count
        return (indentLen, markerLen, String(line[idx...]))
    }

    private static func parseTaskItem(
        _ line: String,
        from firstNonSpace: String.Index
    ) -> (
        bulletOffset: Int, bulletLength: Int,
        checkboxOffset: Int, checkboxLength: Int,
        checked: Bool, contentOffset: Int, contentLength: Int, content: String
    )? {
        var idx = firstNonSpace
        let bulletStart = idx
        guard idx < line.endIndex, line[idx] == "-" || line[idx] == "*" || line[idx] == "+" else {
            return nil
        }
        idx = line.index(after: idx)
        let bulletEnd = idx
        guard idx < line.endIndex, line[idx] == " " || line[idx] == "\t" else { return nil }
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
        let boxStart = idx
        guard idx < line.endIndex, line[idx] == "[" else { return nil }
        idx = line.index(after: idx)
        guard idx < line.endIndex else { return nil }
        let state = line[idx]
        guard state == " " || state == "x" || state == "X" else { return nil }
        idx = line.index(after: idx)
        guard idx < line.endIndex, line[idx] == "]" else { return nil }
        idx = line.index(after: idx)
        let boxEnd = idx
        guard idx < line.endIndex, line[idx] == " " || line[idx] == "\t" else { return nil }
        idx = line.index(after: idx)
        let content = String(line[idx...])
        return (
            bulletOffset: line[..<bulletStart].utf16.count,
            bulletLength: line[bulletStart..<bulletEnd].utf16.count,
            checkboxOffset: line[..<boxStart].utf16.count,
            checkboxLength: line[boxStart..<boxEnd].utf16.count,
            checked: state == "x" || state == "X",
            contentOffset: line[..<idx].utf16.count,
            contentLength: content.utf16.count,
            content: content
        )
    }

    private static func parseListItem(
        _ line: String,
        from firstNonSpace: String.Index
    ) -> (
        markerOffset: Int, markerLength: Int, contentOffset: Int, contentLength: Int, content: String
    )? {
        var idx = firstNonSpace
        let markerStart = idx
        guard idx < line.endIndex else { return nil }
        if line[idx] == "-" || line[idx] == "*" || line[idx] == "+" {
            idx = line.index(after: idx)
        } else if line[idx].isASCII && line[idx].isNumber {
            while idx < line.endIndex, line[idx].isASCII && line[idx].isNumber {
                idx = line.index(after: idx)
            }
            guard idx < line.endIndex, line[idx] == "." || line[idx] == ")" else { return nil }
            idx = line.index(after: idx)
        } else {
            return nil
        }
        let markerEnd = idx
        guard idx < line.endIndex, line[idx] == " " || line[idx] == "\t" else { return nil }
        idx = line.index(after: idx)
        let content = String(line[idx...])
        return (
            markerOffset: line[..<markerStart].utf16.count,
            markerLength: line[markerStart..<markerEnd].utf16.count,
            contentOffset: line[..<idx].utf16.count,
            contentLength: content.utf16.count,
            content: content
        )
    }

    private static func scanInlineSyntaxFlags(in text: String) -> InlineSyntaxFlags {
        if let flags = text.utf8.withContiguousStorageIfAvailable({ scanInlineSyntaxFlags(in: $0) }) {
            return flags
        }
        return scanInlineSyntaxFlags(in: text.utf8)
    }

    private static func scanInlineSyntaxFlags<S: Sequence>(in bytes: S) -> InlineSyntaxFlags where S.Element == UInt8 {
        var flags = InlineSyntaxFlags()
        var prev: UInt8 = 0
        for byte in bytes {
            switch byte {
            case 96: // `
                flags.backtickCount += 1
            case 91: // [
                flags.hasOpenBracket = true
            case 40: // (
                if prev == 93 && flags.hasOpenBracket {
                    flags.hasLinkJoin = true
                }
            case 41: // )
                if flags.hasLinkJoin {
                    flags.hasCloseParen = true
                }
            case 42: // *
                flags.asteriskCount += 1
                if prev == 42 { flags.hasDoubleAsterisk = true }
            case 95: // _
                flags.underscoreCount += 1
                if prev == 95 { flags.hasDoubleUnderscore = true }
            case 126: // ~
                flags.tildeCount += 1
                if prev == 126 { flags.hasDoubleTilde = true }
            default:
                break
            }
            prev = byte
        }
        return flags
    }

    private static func appendInlineRuns(
        in text: String,
        baseLocation: Int,
        isActive: Bool,
        into runs: inout [InlineStyleRun]
    ) {
        let flags = scanInlineSyntaxFlags(in: text)
        guard flags.hasAny else { return }

        let codeSpans = flags.canHaveCodeSpan ? text.markdownCodeSpans() : []
        var excludedRanges: [Range<String.Index>] = []
        // Emphasis markers are literal inside code spans and link destinations (`[x](https://a/__init__.py)`).
        var emphasisExcluded = codeSpans

        if !codeSpans.isEmpty {
            excludedRanges.reserveCapacity(codeSpans.count)
            for span in codeSpans {
                excludedRanges.append(span)
                let tickCount = text[span].prefix(while: { $0 == "`" }).count
                guard tickCount > 0,
                      let openEnd = text.index(span.lowerBound, offsetBy: tickCount, limitedBy: span.upperBound),
                      let closeStart = text.index(span.upperBound, offsetBy: -tickCount, limitedBy: span.lowerBound),
                      openEnd <= closeStart else { continue }
                let openRange = utf16Range(span.lowerBound..<openEnd, in: text, base: baseLocation)
                let bodyRange = utf16Range(openEnd..<closeStart, in: text, base: baseLocation)
                let closeRange = utf16Range(closeStart..<span.upperBound, in: text, base: baseLocation)
                runs.append(InlineStyleRun(range: openRange, kind: .syntaxMarker(hidden: !isActive)))
                if bodyRange.length > 0 {
                    runs.append(InlineStyleRun(range: bodyRange, kind: .inlineCode))
                }
                runs.append(InlineStyleRun(range: closeRange, kind: .syntaxMarker(hidden: !isActive)))
            }
        }

        // Links: [label](url)
        if flags.canHaveLink {
            var cursor = text.startIndex
            while cursor < text.endIndex {
                if !excludedRanges.isEmpty,
                   let skipTo = excludedUpperBound(containing: cursor, in: excludedRanges) {
                    cursor = skipTo
                    continue
                }
                if text[cursor] == "[", !text.isMarkdownEscaped(at: cursor),
                   let link = parseLink(in: text, from: cursor, excluded: excludedRanges) {
                    excludedRanges.append(link.fullRange)
                    emphasisExcluded.append(link.labelRange.upperBound..<link.fullRange.upperBound)
                    let openBracket = utf16Range(link.fullRange.lowerBound..<link.labelRange.lowerBound, in: text, base: baseLocation)
                    let labelRange = utf16Range(link.labelRange, in: text, base: baseLocation)
                    let suffixRange = utf16Range(link.labelRange.upperBound..<link.fullRange.upperBound, in: text, base: baseLocation)
                    runs.append(InlineStyleRun(range: openBracket, kind: .syntaxMarker(hidden: !isActive)))
                    if labelRange.length > 0 {
                        runs.append(InlineStyleRun(range: labelRange, kind: .link(url: link.url)))
                    }
                    runs.append(InlineStyleRun(range: suffixRange, kind: .syntaxMarker(hidden: !isActive)))
                    cursor = link.fullRange.upperBound
                    continue
                }
                cursor = text.index(after: cursor)
            }
        }

        // Delimited spans: **bold**, __bold__, ~~strike~~, *italic*, _italic_
        if flags.canHaveDoubleAsterisk {
            scanDoubleDelimited(in: text, delimiterChar: "*", kind: .bold, baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        }
        if flags.canHaveDoubleUnderscore {
            scanDoubleDelimited(in: text, delimiterChar: "_", kind: .bold, baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        }
        if flags.canHaveDoubleTilde {
            scanDoubleDelimited(in: text, delimiterChar: "~", kind: .strikethrough, baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        }
        if flags.canHaveSingleAsterisk {
            scanSingleItalic(in: text, delimiter: "*", baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        }
        if flags.canHaveSingleUnderscore {
            scanSingleItalic(in: text, delimiter: "_", baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        }
    }

    private static func parseLink(
        in text: String,
        from openBracket: String.Index,
        excluded: [Range<String.Index>]
    ) -> (fullRange: Range<String.Index>, labelRange: Range<String.Index>, url: String)? {
        // Skip image syntax ![alt](url)
        if openBracket > text.startIndex, text[text.index(before: openBracket)] == "!",
           !text.isMarkdownEscaped(at: text.index(before: openBracket)) {
            return nil
        }
        let labelStart = text.index(after: openBracket)
        var idx = labelStart
        while idx < text.endIndex {
            if !excluded.isEmpty,
               let skipTo = excludedUpperBound(containing: idx, in: excluded) {
                idx = skipTo
                continue
            }
            if text[idx] == "]", !text.isMarkdownEscaped(at: idx) {
                let next = text.index(after: idx)
                guard next < text.endIndex, text[next] == "(" else { return nil }
                let urlStart = text.index(after: next)
                var urlIdx = urlStart
                var parenDepth = 0
                while urlIdx < text.endIndex {
                    let ch = text[urlIdx]
                    if ch == "(" && !text.isMarkdownEscaped(at: urlIdx) {
                        parenDepth += 1
                    } else if ch == ")" && !text.isMarkdownEscaped(at: urlIdx) {
                        if parenDepth == 0 {
                            let url = String(text[urlStart..<urlIdx])
                            let fullEnd = text.index(after: urlIdx)
                            return (openBracket..<fullEnd, labelStart..<idx, url)
                        }
                        parenDepth -= 1
                    }
                    urlIdx = text.index(after: urlIdx)
                }
                return nil
            }
            if text[idx] == "\n" { return nil }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func scanDoubleDelimited(
        in text: String,
        delimiterChar: Character,
        kind: InlineStyleKind,
        baseLocation: Int,
        isActive: Bool,
        excluded: [Range<String.Index>],
        into runs: inout [InlineStyleRun]
    ) {
        // `__` only opens or closes emphasis at a word boundary (`snake__case__name` stays literal).
        let wordBounded = delimiterChar == "_"
        let hasExcluded = !excluded.isEmpty
        var idx = text.startIndex
        while idx < text.endIndex {
            if hasExcluded, let skipTo = excludedUpperBound(containing: idx, in: excluded) {
                idx = skipTo
                continue
            }
            guard text[idx] == delimiterChar else {
                idx = text.index(after: idx)
                continue
            }
            let secondIdx = text.index(after: idx)
            guard secondIdx < text.endIndex, text[secondIdx] == delimiterChar,
                  !text.isMarkdownEscaped(at: idx) else {
                idx = secondIdx
                continue
            }
            let contentStart = text.index(after: secondIdx)
            guard contentStart < text.endIndex, !text[contentStart].isWhitespace else {
                idx = contentStart
                continue
            }
            if wordBounded, idx > text.startIndex {
                let before = text[text.index(before: idx)]
                if before.isLetter || before.isNumber {
                    idx = contentStart
                    continue
                }
            }
            // The span needs at least one character of content, so `****` is not an empty bold span.
            var search = text.index(after: contentStart)
            var foundClose: (start: String.Index, end: String.Index)?
            while search < text.endIndex {
                if hasExcluded, let skipTo = excludedUpperBound(containing: search, in: excluded) {
                    search = skipTo
                    continue
                }
                if text[search] == delimiterChar {
                    let closeSecond = text.index(after: search)
                    if closeSecond < text.endIndex, text[closeSecond] == delimiterChar,
                       !text.isMarkdownEscaped(at: search) {
                        let prev = text.index(before: search)
                        let afterClose = text.index(after: closeSecond)
                        let validWordBoundary = !wordBounded || afterClose == text.endIndex
                            || !(text[afterClose].isLetter || text[afterClose].isNumber)
                        if !text[prev].isWhitespace && validWordBoundary {
                            foundClose = (search, afterClose)
                            break
                        }
                    }
                }
                search = text.index(after: search)
            }
            // Whether a position can close a span does not depend on the opener, so when no closer
            // exists after this opener none exists for any later one. Stopping here keeps a line of
            // unmatched openers linear instead of quadratic.
            guard let close = foundClose else { return }
            runs.append(InlineStyleRun(range: utf16Range(idx..<contentStart, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            runs.append(InlineStyleRun(range: utf16Range(contentStart..<close.start, in: text, base: baseLocation), kind: kind))
            runs.append(InlineStyleRun(range: utf16Range(close.start..<close.end, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            idx = close.end
        }
    }

    private static func scanSingleItalic(
        in text: String,
        delimiter: Character,
        baseLocation: Int,
        isActive: Bool,
        excluded: [Range<String.Index>],
        into runs: inout [InlineStyleRun]
    ) {
        let hasExcluded = !excluded.isEmpty
        var idx = text.startIndex
        while idx < text.endIndex {
            if hasExcluded, let skipTo = excludedUpperBound(containing: idx, in: excluded) {
                idx = skipTo
                continue
            }
            guard text[idx] == delimiter, !text.isMarkdownEscaped(at: idx) else {
                idx = text.index(after: idx)
                continue
            }
            var opener = idx
            var next = text.index(after: idx)
            if next < text.endIndex, text[next] == delimiter {
                var skip = next
                var runLength = 1
                while skip < text.endIndex, text[skip] == delimiter {
                    skip = text.index(after: skip)
                    runLength += 1
                }
                // Skip ** / __, but in `***x***` the first two markers are bold and the third opens italic.
                guard runLength == 3 else {
                    idx = skip
                    continue
                }
                opener = text.index(before: skip)
                next = skip
            }
            if delimiter == "_", idx > text.startIndex {
                let prev = text[text.index(before: idx)]
                if prev.isLetter || prev.isNumber {
                    idx = next
                    continue
                }
            }
            guard next < text.endIndex, !text[next].isWhitespace else {
                idx = next
                continue
            }
            var search = next
            var foundClose: String.Index?
            while search < text.endIndex {
                if hasExcluded, let skipTo = excludedUpperBound(containing: search, in: excluded) {
                    search = skipTo
                    continue
                }
                if text[search] == delimiter, !text.isMarkdownEscaped(at: search) {
                    var closer = search
                    var afterClose = text.index(after: search)
                    if afterClose < text.endIndex, text[afterClose] == delimiter {
                        var skip = afterClose
                        var runLength = 1
                        while skip < text.endIndex, text[skip] == delimiter {
                            skip = text.index(after: skip)
                            runLength += 1
                        }
                        // Bold takes the first two markers of a closing `***`; the third closes italic.
                        guard runLength == 3 else {
                            search = skip
                            continue
                        }
                        closer = text.index(before: skip)
                        afterClose = skip
                    }
                    let prev = text[text.index(before: search)]
                    let validWordBoundary = delimiter != "_" || afterClose == text.endIndex || !(text[afterClose].isLetter || text[afterClose].isNumber)
                    if !prev.isWhitespace && validWordBoundary {
                        foundClose = closer
                        break
                    }
                    search = afterClose
                    continue
                }
                search = text.index(after: search)
            }
            // As in `scanDoubleDelimited`: a failed search proves no later opener can close either.
            guard let closeStart = foundClose else { return }
            let closeEnd = text.index(after: closeStart)
            runs.append(InlineStyleRun(range: utf16Range(opener..<next, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            runs.append(InlineStyleRun(range: utf16Range(next..<closeStart, in: text, base: baseLocation), kind: .italic))
            runs.append(InlineStyleRun(range: utf16Range(closeStart..<closeEnd, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            idx = closeEnd
        }
    }

    private static func excludedUpperBound(
        containing index: String.Index,
        in ranges: [Range<String.Index>]
    ) -> String.Index? {
        for range in ranges where range.contains(index) {
            return range.upperBound
        }
        return nil
    }

    private static func utf16Range(_ range: Range<String.Index>, in text: String, base: Int) -> NSRange {
        let local = NSRange(range, in: text)
        return NSRange(location: base + local.location, length: local.length)
    }

    private static func isTablePipeRow(_ line: Substring) -> Bool {
        // `|` (0x7C) is 7-bit ASCII and cannot appear inside multi-byte UTF-8 sequences.
        if let hit = line.utf8.withContiguousStorageIfAvailable({ $0.contains(0x7C) }) {
            return hit
        }
        return line.utf8.contains(0x7C)
    }

    /// Whether a line opens a quote, heading or list item, which no row of a table can.
    private static func startsOtherBlock(_ line: Substring) -> Bool {
        let text = line.utf8.drop { $0 == 0x20 || $0 == 0x09 }
        func isMarker(_ marker: Substring.UTF8View) -> Bool {
            guard let next = marker.first else { return true }
            return next == 0x20 || next == 0x09
        }
        guard let first = text.first else { return false }
        switch first {
        case UInt8(ascii: ">"):
            return true
        case UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "+"):
            return isMarker(text.dropFirst())
        case UInt8(ascii: "#"):
            let rest = text.drop { $0 == UInt8(ascii: "#") }
            return text.count - rest.count <= 6 && isMarker(rest)
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            let rest = text.drop { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
            guard rest.first == UInt8(ascii: ".") || rest.first == UInt8(ascii: ")") else { return false }
            return isMarker(rest.dropFirst())
        default:
            return false
        }
    }

    private static func isTableDelimiterLine(_ line: Substring) -> Bool {
        if let asciiResult = line.utf8.withContiguousStorageIfAvailable({ isASCIITableDelimiterLine($0) }),
           let resolved = asciiResult {
            return resolved
        }
        return isUnicodeTableDelimiterLine(line)
    }

    /// Returns `Bool` when `bytes` is pure ASCII, or `nil` if non-ASCII bytes require Unicode whitespace handling.
    private static func isASCIITableDelimiterLine(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool? {
        for byte in bytes where byte >= 0x80 {
            return nil
        }
        var start = 0
        var end = bytes.count
        while start < end, bytes[start] == 0x20 || bytes[start] == 0x09 {
            start += 1
        }
        while end > start, bytes[end - 1] == 0x20 || bytes[end - 1] == 0x09 {
            end -= 1
        }
        guard start < end else { return false }

        var sawPipe = false
        var cellCount = 0
        var cursor = start
        while cursor <= end {
            var segEnd = cursor
            while segEnd < end, bytes[segEnd] != 0x7C {
                segEnd += 1
            }
            if segEnd < end {
                sawPipe = true
            }
            if cursor < segEnd {
                var cStart = cursor
                var cEnd = segEnd
                while cStart < cEnd, bytes[cStart] == 0x20 || bytes[cStart] == 0x09 {
                    cStart += 1
                }
                while cEnd > cStart, bytes[cEnd - 1] == 0x20 || bytes[cEnd - 1] == 0x09 {
                    cEnd -= 1
                }
                guard cStart < cEnd else { return false }
                while cStart < cEnd, bytes[cStart] == 0x3A {
                    cStart += 1
                }
                while cEnd > cStart, bytes[cEnd - 1] == 0x3A {
                    cEnd -= 1
                }
                guard cStart < cEnd else { return false }
                var idx = cStart
                while idx < cEnd {
                    if bytes[idx] != 0x2D { return false }
                    idx += 1
                }
                cellCount += 1
            }
            cursor = segEnd + 1
        }
        return sawPipe && cellCount > 0
    }

    private static func isUnicodeTableDelimiterLine(_ line: Substring) -> Bool {
        guard line.utf8.contains(UInt8(ascii: "|")), line.utf8.contains(UInt8(ascii: "-")) else {
            return false
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        let cells = trimmed.split(separator: "|", omittingEmptySubsequences: true)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return false }
            let core = c.drop(while: { $0 == ":" }).reversed().drop(while: { $0 == ":" })
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    private static func appendPipeRuns(in line: Substring, baseLocation: Int, into runs: inout [InlineStyleRun]) {
        var idx = line.startIndex
        var utf16Offset = 0
        while idx < line.endIndex {
            let ch = line[idx]
            let chLen = ch.utf16.count
            if ch == "|", !line.base.isMarkdownEscaped(at: idx) {
                runs.append(InlineStyleRun(
                    range: NSRange(location: baseLocation + utf16Offset, length: chLen),
                    kind: .tablePipe
                ))
            }
            utf16Offset += chLen
            idx = line.index(after: idx)
        }
    }

    static func parseFenceOpener(_ line: Substring) -> (marker: Character, count: Int, language: String?)? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let run = trimmed.prefix(while: { $0 == marker })
        guard run.count >= 3 else { return nil }
        let rest = trimmed.dropFirst(run.count).drop(while: { $0.isWhitespace })
        let langSlice = rest.prefix(while: { !$0.isWhitespace })
        let lang = langSlice.isEmpty ? nil : String(langSlice)
        return (marker, run.count, lang)
    }

    static func isFenceCloser(_ line: Substring, marker: Character, minCount: Int) -> Bool {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.first == marker else { return false }
        let run = trimmed.prefix(while: { $0 == marker })
        let rest = trimmed.dropFirst(run.count)
        return run.count >= minCount && rest.allSatisfy { $0 == " " || $0 == "\t" }
    }
}
