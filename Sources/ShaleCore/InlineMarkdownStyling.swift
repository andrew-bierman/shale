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
    public static func styleRuns(in source: String, activeSelection: NSRange) -> [InlineStyleRun] {
        guard !source.isEmpty else { return [] }
        let totalUTF16 = source.utf16.count
        let clampedSelection = clamp(activeSelection, maxUTF16: totalUTF16)
        let lines = WritingSourceLine.read(source)
        var runs: [InlineStyleRun] = []

        var lineIndex = 0
        while lineIndex < lines.count {
            let line = lines[lineIndex]
            let lineUTF16Length = line.text.utf16.count
            guard lineUTF16Length > 0 else {
                lineIndex += 1
                continue
            }
            let lineRange = NSRange(location: line.location, length: lineUTF16Length)
            let isActive = isLineActive(line, selection: clampedSelection)

            if line.isFenced {
                runs.append(InlineStyleRun(range: lineRange, kind: .codeFence))
                lineIndex += 1
                continue
            }

            if lineIndex + 1 < lines.count,
               !lines[lineIndex + 1].isFenced,
               isTablePipeRow(line.text),
               isTableDelimiterLine(lines[lineIndex + 1].text) {
                runs.append(InlineStyleRun(range: lineRange, kind: .tableHeader))
                appendPipeRuns(in: line.text, baseLocation: line.location, into: &runs)

                let delim = lines[lineIndex + 1]
                let delimRange = NSRange(location: delim.location, length: delim.text.utf16.count)
                runs.append(InlineStyleRun(range: delimRange, kind: .tableDelimiter))
                appendPipeRuns(in: delim.text, baseLocation: delim.location, into: &runs)

                lineIndex += 2
                while lineIndex < lines.count, !lines[lineIndex].isFenced, isTablePipeRow(lines[lineIndex].text) {
                    let row = lines[lineIndex]
                    let rowRange = NSRange(location: row.location, length: row.text.utf16.count)
                    runs.append(InlineStyleRun(range: rowRange, kind: .tableRow))
                    appendPipeRuns(in: row.text, baseLocation: row.location, into: &runs)
                    lineIndex += 1
                }
                continue
            }

            if isHorizontalRule(line.text) {
                runs.append(InlineStyleRun(range: lineRange, kind: .horizontalRule))
                lineIndex += 1
                continue
            }

            if let heading = parseHeading(line.text) {
                let prefixRange = NSRange(location: line.location, length: heading.prefixUTF16Length)
                runs.append(InlineStyleRun(range: prefixRange, kind: .syntaxMarker(hidden: !isActive)))
                let contentLocation = line.location + heading.prefixUTF16Length
                let contentLength = lineUTF16Length - heading.prefixUTF16Length
                if contentLength > 0 {
                    let contentRange = NSRange(location: contentLocation, length: contentLength)
                    runs.append(InlineStyleRun(range: contentRange, kind: .heading(level: heading.level)))
                    appendInlineRuns(
                        in: heading.content,
                        baseLocation: contentLocation,
                        isActive: isActive,
                        into: &runs
                    )
                }
                lineIndex += 1
                continue
            }

            if let quote = parseBlockquote(line.text) {
                let prefixRange = NSRange(location: line.location + quote.indentUTF16Length, length: quote.markerUTF16Length)
                runs.append(InlineStyleRun(range: prefixRange, kind: .syntaxMarker(hidden: !isActive)))
                let contentLocation = line.location + quote.indentUTF16Length + quote.markerUTF16Length
                let contentLength = lineUTF16Length - (quote.indentUTF16Length + quote.markerUTF16Length)
                if contentLength > 0 {
                    runs.append(InlineStyleRun(range: NSRange(location: contentLocation, length: contentLength), kind: .blockquote))
                    appendInlineRuns(
                        in: quote.content,
                        baseLocation: contentLocation,
                        isActive: isActive,
                        into: &runs
                    )
                }
                lineIndex += 1
                continue
            }

            if let task = parseTaskItem(line.text) {
                let markerRange = NSRange(location: line.location + task.bulletOffset, length: task.bulletLength)
                let boxRange = NSRange(location: line.location + task.checkboxOffset, length: task.checkboxLength)
                runs.append(InlineStyleRun(range: markerRange, kind: .listMarker))
                runs.append(InlineStyleRun(range: boxRange, kind: .taskCheckbox(checked: task.checked)))
                let contentLocation = line.location + task.contentOffset
                if task.contentLength > 0 {
                    appendInlineRuns(
                        in: task.content,
                        baseLocation: contentLocation,
                        isActive: isActive,
                        into: &runs
                    )
                }
                lineIndex += 1
                continue
            }

            if let list = parseListItem(line.text) {
                let markerRange = NSRange(location: line.location + list.markerOffset, length: list.markerLength)
                runs.append(InlineStyleRun(range: markerRange, kind: .listMarker))
                let contentLocation = line.location + list.contentOffset
                if list.contentLength > 0 {
                    appendInlineRuns(
                        in: list.content,
                        baseLocation: contentLocation,
                        isActive: isActive,
                        into: &runs
                    )
                }
                lineIndex += 1
                continue
            }

            appendInlineRuns(in: line.text, baseLocation: line.location, isActive: isActive, into: &runs)
            lineIndex += 1
        }

        return runs
    }

    /// Extracts fenced code block bodies and language tags for syntax highlighting.
    public static func codeFenceBlocks(in source: String) -> [InlineCodeFenceBlock] {
        guard !source.isEmpty else { return [] }
        let lines = WritingSourceLine.read(source)
        var blocks: [InlineCodeFenceBlock] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            guard line.isFenced, let open = parseFenceOpener(line.text) else {
                i += 1
                continue
            }
            var j = i + 1
            var bodyLines: [WritingSourceLine] = []
            while j < lines.count, lines[j].isFenced {
                if isFenceCloser(lines[j].text, marker: open.marker, minCount: open.count) {
                    break
                }
                bodyLines.append(lines[j])
                j += 1
            }
            if !bodyLines.isEmpty, let first = bodyLines.first, let last = bodyLines.last {
                let start = first.location
                let end = last.end
                let length = max(0, end - start)
                if length > 0 {
                    let bodyText = (source as NSString).substring(with: NSRange(location: start, length: length))
                    blocks.append(InlineCodeFenceBlock(
                        language: open.language,
                        bodyRange: NSRange(location: start, length: length),
                        source: bodyText
                    ))
                }
            }
            i = j + 1
        }
        return blocks
    }

    private static func clamp(_ selection: NSRange, maxUTF16: Int) -> NSRange {
        let loc = max(0, min(selection.location, maxUTF16))
        let len = max(0, min(selection.length, maxUTF16 - loc))
        return NSRange(location: loc, length: len)
    }

    private static func isLineActive(_ line: WritingSourceLine, selection: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= line.location && selection.location <= line.end
        }
        let selEnd = NSMaxRange(selection)
        if line.text.isEmpty {
            return selection.location <= line.location && selEnd >= line.location
        }
        return selection.location < line.end && selEnd > line.location
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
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

    private static func parseBlockquote(_ line: String) -> (indentUTF16Length: Int, markerUTF16Length: Int, content: String)? {
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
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

    private static func parseTaskItem(_ line: String) -> (
        bulletOffset: Int, bulletLength: Int,
        checkboxOffset: Int, checkboxLength: Int,
        checked: Bool, contentOffset: Int, contentLength: Int, content: String
    )? {
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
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

    private static func parseListItem(_ line: String) -> (
        markerOffset: Int, markerLength: Int, contentOffset: Int, contentLength: Int, content: String
    )? {
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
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

    private static func appendInlineRuns(
        in text: String,
        baseLocation: Int,
        isActive: Bool,
        into runs: inout [InlineStyleRun]
    ) {
        let codeSpans = text.markdownCodeSpans()
        var excludedRanges: [Range<String.Index>] = []
        // Emphasis markers are literal inside code spans and link destinations (`[x](https://a/__init__.py)`).
        var emphasisExcluded = codeSpans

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

        // Links: [label](url)
        var cursor = text.startIndex
        while cursor < text.endIndex {
            if isInside(cursor, ranges: excludedRanges) {
                cursor = text.index(after: cursor)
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

        // Delimited spans: ***both***, **bold**, __bold__, ~~strike~~, *italic*, _italic_
        for marker: Character in ["*", "_"] {
            scanTripleEmphasis(
                in: text,
                marker: marker,
                baseLocation: baseLocation,
                isActive: isActive,
                excluded: emphasisExcluded,
                claimed: &emphasisExcluded,
                into: &runs
            )
        }
        scanDelimited(in: text, delimiter: "**", kind: .bold, baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        scanDelimited(in: text, delimiter: "__", kind: .bold, baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        scanDelimited(in: text, delimiter: "~~", kind: .strikethrough, baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        scanSingleItalic(in: text, delimiter: "*", baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
        scanSingleItalic(in: text, delimiter: "_", baseLocation: baseLocation, isActive: isActive, excluded: emphasisExcluded, into: &runs)
    }

    /// Styles `***text***` / `___text___` (delimiter runs of exactly three on both sides) as bold and
    /// italic over the same content, and records each matched span in `claimed` so the bold and
    /// italic scanners do not re-read its markers.
    private static func scanTripleEmphasis(
        in text: String,
        marker: Character,
        baseLocation: Int,
        isActive: Bool,
        excluded: [Range<String.Index>],
        claimed: inout [Range<String.Index>],
        into runs: inout [InlineStyleRun]
    ) {
        var idx = text.startIndex
        while idx < text.endIndex {
            guard text[idx] == marker, !isInside(idx, ranges: excluded), !text.isMarkdownEscaped(at: idx) else {
                idx = text.index(after: idx)
                continue
            }
            var openEnd = idx
            var openLength = 0
            while openEnd < text.endIndex, text[openEnd] == marker {
                openLength += 1
                openEnd = text.index(after: openEnd)
            }
            var opens = openLength == 3 && openEnd < text.endIndex && !text[openEnd].isWhitespace
            if opens, marker == "_", idx > text.startIndex {
                let prev = text[text.index(before: idx)]
                if prev.isLetter || prev.isNumber { opens = false }
            }
            guard opens else {
                idx = openEnd
                continue
            }

            // The next unescaped marker run must be the matching closer; anything else is left
            // to the bold and italic scanners.
            var search = openEnd
            var closeRange: Range<String.Index>?
            while search < text.endIndex {
                guard text[search] == marker, !isInside(search, ranges: excluded), !text.isMarkdownEscaped(at: search) else {
                    search = text.index(after: search)
                    continue
                }
                var closeEnd = search
                var closeLength = 0
                while closeEnd < text.endIndex, text[closeEnd] == marker {
                    closeLength += 1
                    closeEnd = text.index(after: closeEnd)
                }
                let validWordBoundary = marker != "_" || closeEnd == text.endIndex
                    || !(text[closeEnd].isLetter || text[closeEnd].isNumber)
                if closeLength == 3, !text[text.index(before: search)].isWhitespace, validWordBoundary {
                    closeRange = search..<closeEnd
                }
                break
            }
            guard let closeRange else {
                idx = openEnd
                continue
            }

            let contentRange = utf16Range(openEnd..<closeRange.lowerBound, in: text, base: baseLocation)
            runs.append(InlineStyleRun(range: utf16Range(idx..<openEnd, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            runs.append(InlineStyleRun(range: contentRange, kind: .bold))
            runs.append(InlineStyleRun(range: contentRange, kind: .italic))
            runs.append(InlineStyleRun(range: utf16Range(closeRange, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            claimed.append(idx..<closeRange.upperBound)
            idx = closeRange.upperBound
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
            if isInside(idx, ranges: excluded) {
                idx = text.index(after: idx)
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

    private static func scanDelimited(
        in text: String,
        delimiter: String,
        kind: InlineStyleKind,
        baseLocation: Int,
        isActive: Bool,
        excluded: [Range<String.Index>],
        into runs: inout [InlineStyleRun]
    ) {
        let count = delimiter.count
        // `__` only opens or closes emphasis at a word boundary (`snake__case__name` stays literal).
        let wordBounded = delimiter == "__"
        var idx = text.startIndex
        while idx < text.endIndex {
            if isInside(idx, ranges: excluded) {
                idx = text.index(after: idx)
                continue
            }
            guard text[idx...].hasPrefix(delimiter), !text.isMarkdownEscaped(at: idx) else {
                idx = text.index(after: idx)
                continue
            }
            let contentStart = text.index(idx, offsetBy: count)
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
            var foundClose: String.Index?
            while search < text.endIndex {
                if isInside(search, ranges: excluded) {
                    search = text.index(after: search)
                    continue
                }
                if text[search...].hasPrefix(delimiter), !text.isMarkdownEscaped(at: search) {
                    let prev = text.index(before: search)
                    let afterClose = text.index(search, offsetBy: count)
                    let validWordBoundary = !wordBounded || afterClose == text.endIndex
                        || !(text[afterClose].isLetter || text[afterClose].isNumber)
                    if !text[prev].isWhitespace && validWordBoundary {
                        foundClose = search
                        break
                    }
                }
                search = text.index(after: search)
            }
            // Whether a position can close a span does not depend on the opener, so when no closer
            // exists after this opener none exists for any later one. Stopping here keeps a line of
            // unmatched openers linear instead of quadratic.
            guard let closeStart = foundClose else { return }
            let closeEnd = text.index(closeStart, offsetBy: count)
            runs.append(InlineStyleRun(range: utf16Range(idx..<contentStart, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            runs.append(InlineStyleRun(range: utf16Range(contentStart..<closeStart, in: text, base: baseLocation), kind: kind))
            runs.append(InlineStyleRun(range: utf16Range(closeStart..<closeEnd, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            idx = closeEnd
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
        var idx = text.startIndex
        while idx < text.endIndex {
            if isInside(idx, ranges: excluded) {
                idx = text.index(after: idx)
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
                if isInside(search, ranges: excluded) {
                    search = text.index(after: search)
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
            // As in `scanDelimited`: a failed search proves no later opener can close either.
            guard let closeStart = foundClose else { return }
            let closeEnd = text.index(after: closeStart)
            runs.append(InlineStyleRun(range: utf16Range(opener..<next, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            runs.append(InlineStyleRun(range: utf16Range(next..<closeStart, in: text, base: baseLocation), kind: .italic))
            runs.append(InlineStyleRun(range: utf16Range(closeStart..<closeEnd, in: text, base: baseLocation), kind: .syntaxMarker(hidden: !isActive)))
            idx = closeEnd
        }
    }

    private static func isInside(_ index: String.Index, ranges: [Range<String.Index>]) -> Bool {
        ranges.contains { $0.contains(index) }
    }

    private static func utf16Range(_ range: Range<String.Index>, in text: String, base: Int) -> NSRange {
        let local = NSRange(range, in: text)
        return NSRange(location: base + local.location, length: local.length)
    }

    private static func isTablePipeRow(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.contains("|") && !trimmed.isEmpty
    }

    private static func isTableDelimiterLine(_ line: String) -> Bool {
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

    private static func appendPipeRuns(in line: String, baseLocation: Int, into runs: inout [InlineStyleRun]) {
        var idx = line.startIndex
        while idx < line.endIndex {
            if line[idx] == "|", !line.isMarkdownEscaped(at: idx) {
                let next = line.index(after: idx)
                runs.append(InlineStyleRun(range: utf16Range(idx..<next, in: line, base: baseLocation), kind: .tablePipe))
            }
            idx = line.index(after: idx)
        }
    }

    private static func parseFenceOpener(_ line: String) -> (marker: Character, count: Int, language: String?)? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let run = trimmed.prefix(while: { $0 == marker })
        guard run.count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(run.count)).trimmingCharacters(in: .whitespaces)
        let lang = rest.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return (marker, run.count, lang)
    }

    private static func isFenceCloser(_ line: String, marker: Character, minCount: Int) -> Bool {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.first == marker else { return false }
        let run = trimmed.prefix(while: { $0 == marker })
        let rest = trimmed.dropFirst(run.count)
        return run.count >= minCount && rest.allSatisfy { $0 == " " || $0 == "\t" }
    }
}
