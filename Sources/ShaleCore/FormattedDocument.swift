import Foundation

/// Inline styles a person can switch on and off while the Markdown symbols are hidden.
public enum InlineTextStyle: Hashable, CaseIterable, Sendable {
    case bold
    case italic
    case strikethrough
    case code

    var delimiter: String {
        switch self {
        case .bold: "**"
        case .italic: "*"
        case .strikethrough: "~~"
        case .code: "`"
        }
    }
}

/// A Markdown source seen the way it reads with its symbols hidden: lines of visible characters,
/// each inside zero or more styled spans. All offsets are UTF-16.
///
/// It adds no grammar of its own. What is a symbol and what is text comes from
/// `InlineMarkdownStyler`, so this always agrees with what the editor draws.
///
/// Unchecked only for `text`, an `NSString` that is never mutable here.
public struct FormattedDocument: @unchecked Sendable {
    struct Span: Equatable {
        enum Kind: Equatable {
            case style(InlineTextStyle)
            case link(url: String)
        }

        let kind: Kind
        var open: String
        var close: String
        /// The text between the two symbols. Empty for a span that was not parsed.
        var content = NSRange(location: 0, length: 0)

        var style: InlineTextStyle? {
            if case .style(let style) = kind { return style }
            return nil
        }

        var symbols: [NSRange] {
            let (opening, closing) = (open.utf16.count, close.utf16.count)
            return [
                NSRange(location: content.location - opening, length: opening),
                NSRange(location: NSMaxRange(content), length: closing),
            ]
        }

        /// The text with both symbols.
        var extent: NSRange { NSUnionRange(symbols[0], symbols[1]) }

        /// Whether the two overlap with neither inside the text of the other.
        func crosses(_ other: Span) -> Bool {
            func holds(_ outer: NSRange, _ inner: NSRange) -> Bool {
                outer.location <= inner.location && NSMaxRange(inner) <= NSMaxRange(outer)
            }
            return NSIntersectionRange(extent, other.extent).length > 0
                && !holds(content, other.extent) && !holds(other.content, extent)
        }

        /// Spans that Markdown does not allow to begin or end with a space.
        var isEmphasis: Bool { style.map { $0 != .code } ?? false }
    }

    struct Line {
        let location: Int
        /// Where the line's text ends, before its line break.
        let end: Int
        let ending: String
        /// Where the text starts, after any indent and `#`, `>`, bullet, number or checkbox.
        var contentStart: Int
        var isList = false
        /// Nothing in the line is Markdown: code blocks, tables and rules.
        var isLiteral = false
        /// Set on the lines that open and close a code block.
        var fence: Fence?
        var spans: [Span] = []

        var next: Int { end + ending.utf16.count }
        var hasPrefix: Bool { contentStart > location }
    }

    enum Fence {
        case opening
        case closing
    }

    struct Unit {
        let text: String
        let range: NSRange
        /// The spans around the character, outermost first, as indices into the line's spans.
        let stack: [Int]
    }

    public let source: String
    let text: NSString
    let lines: [Line]
    /// Every symbol that is not drawn, merged and in order.
    public let hiddenRanges: [NSRange]
    /// Bullets of plain list items, which are drawn as a round bullet.
    public let bulletRanges: [NSRange]
    /// `[ ]` and `[x]`, which are drawn as a box.
    public let checkboxes: [(range: NSRange, isChecked: Bool)]
    public let codeBlocks: [FormattedCodeBlock]
    public let quotes: [FormattedQuote]
    public let tables: [FormattedTable]
    /// Lines of `---`, which are drawn as a rule.
    public let rules: [NSRange]

    public init(_ source: String) {
        self.source = source
        text = source as NSString
        var lines = Self.splitLines(text)
        var hidden: [NSRange] = []
        var bullets: [NSRange] = []
        var checkboxes: [(range: NSRange, isChecked: Bool)] = []
        var quoteDepths: [(line: Int, depth: Int)] = []
        var fenced = IndexSet()
        var tableLines: [ClosedRange<Int>] = []
        var rules: [NSRange] = []
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        var lineIndex = 0
        var index = 0
        while index < runs.count {
            let run = runs[index]
            while lineIndex + 1 < lines.count, run.range.location >= lines[lineIndex].next { lineIndex += 1 }
            let line = lines[lineIndex]
            switch run.kind {
            case .codeFence:
                fenced.insert(lineIndex)
            case .tableHeader:
                lines[lineIndex].isLiteral = true
                tableLines.append(lineIndex...lineIndex)
            case .tableDelimiter, .tableRow:
                lines[lineIndex].isLiteral = true
                if let table = tableLines.popLast() { tableLines.append(table.lowerBound...lineIndex) }
            case .horizontalRule:
                lines[lineIndex].isLiteral = true
                rules.append(run.range)
            case .listMarker:
                lines[lineIndex].isList = true
                // One space belongs to the marker.
                var contentStart = min(NSMaxRange(run.range) + 1, line.end)
                if index + 1 < runs.count, case .taskCheckbox(let isChecked) = runs[index + 1].kind {
                    let box = runs[index + 1].range
                    checkboxes.append((box, isChecked))
                    hidden.append(NSRange(location: run.range.location, length: box.location - run.range.location))
                    contentStart = min(NSMaxRange(box) + 1, line.end)
                } else if run.range.length == 1 {
                    bullets.append(run.range)
                }
                lines[lineIndex].contentStart = contentStart
            case .syntaxMarker:
                if let span = Self.span(at: index, in: runs, text: text) {
                    lines[lineIndex].spans.append(span)
                    index += 3
                    continue
                }
                let symbol = text.character(at: run.range.location)
                if symbol == 0x23 { // `#`
                    lines[lineIndex].contentStart = NSMaxRange(run.range)
                    hidden.append(run.range)
                } else if symbol == 0x3E { // `>`
                    let quote = FormattedQuote.prefix(in: text, from: run.range.location, to: line.end)
                    lines[lineIndex].contentStart = NSMaxRange(quote.range)
                    hidden.append(quote.range)
                    quoteDepths.append((lineIndex, quote.depth))
                }
                // What is left is a link with no label. Hiding its symbols would hide all of it.
            default:
                break
            }
            index += 1
        }
        for index in lines.indices where !lines[index].spans.isEmpty {
            if lines[index].spans.count > 1 { Self.nest(&lines[index].spans) }
            hidden += lines[index].spans.flatMap(\.symbols)
        }
        codeBlocks = FormattedCodeBlock.find(in: &lines, fenced: fenced, text: text, hidden: &hidden)
        quotes = FormattedQuote.find(quoteDepths, in: lines)
        tables = tableLines.compactMap { [lines, text] in FormattedTable(lines: lines[$0], text: text) }
        self.rules = rules
        self.lines = lines
        hiddenRanges = Self.merged(hidden)
        bulletRanges = bullets
        self.checkboxes = checkboxes
    }

    /// The styler writes a span as three runs in a row: a symbol, the text, and a symbol.
    private static func span(at index: Int, in runs: [InlineStyleRun], text: NSString) -> Span? {
        guard index + 2 < runs.count, case .syntaxMarker = runs[index + 2].kind,
              runs[index + 1].range.location == NSMaxRange(runs[index].range),
              runs[index + 2].range.location == NSMaxRange(runs[index + 1].range) else { return nil }
        let kind: Span.Kind
        switch runs[index + 1].kind {
        case .bold: kind = .style(.bold)
        case .italic: kind = .style(.italic)
        case .strikethrough: kind = .style(.strikethrough)
        case .inlineCode: kind = .style(.code)
        case .link(let url): kind = .link(url: url)
        default: return nil
        }
        return Span(
            kind: kind,
            open: text.substring(with: runs[index].range),
            close: text.substring(with: runs[index + 2].range),
            content: runs[index + 1].range
        )
    }

    /// Puts spans that begin or end together inside one another. In `***a** b*` and `**a *b***` the
    /// styler gives the outer span the symbol nearest the words. Spans that cross, as in
    /// `**a *b** c*`, cannot both be styles, so the later one is left as plain text.
    private static func nest(_ spans: inout [Span]) {
        for italic in spans.indices where spans[italic].style == .italic {
            let content = spans[italic].content
            for bold in spans.indices where spans[bold].style == .bold {
                let other = spans[bold].content
                if other.location + 1 == content.location, NSMaxRange(other) < NSMaxRange(content),
                   spans[bold].open.first == spans[italic].open.first {
                    spans[italic].content = NSRange(location: content.location - 2, length: content.length + 2)
                    spans[bold].content = NSRange(location: other.location + 1, length: other.length - 1)
                    break
                }
                if other.location < content.location, content.location < NSMaxRange(other),
                   NSMaxRange(other) + 2 == NSMaxRange(content),
                   spans[bold].close.first == spans[italic].close.first {
                    spans[italic].content.length -= 2
                    spans[bold].content.length += 1
                    break
                }
            }
        }
        // Links hold together before styles do.
        let links = spans.filter { $0.style == nil }
        spans.removeAll { span in span.style != nil && links.contains { $0.crosses(span) } }
        var kept: [Span] = []
        var open: [Span] = []
        for span in spans.sorted(by: {
            let (a, b) = ($0.extent, $1.extent)
            return a.location != b.location ? a.location < b.location : a.length > b.length
        }) {
            while let last = open.last, NSMaxRange(last.extent) <= span.extent.location { open.removeLast() }
            if let last = open.last, last.crosses(span) { continue }
            open.append(span)
            kept.append(span)
        }
        if kept.count < spans.count { spans = kept }
    }

    private static func splitLines(_ text: NSString) -> [Line] {
        var lines: [Line] = []
        var start = 0
        var index = 0
        while index < text.length {
            let unit = text.character(at: index)
            guard isLineBreak(unit) else {
                index += 1
                continue
            }
            let length = unit == 0x0D && index + 1 < text.length && text.character(at: index + 1) == 0x0A ? 2 : 1
            let ending = text.substring(with: NSRange(location: index, length: length))
            lines.append(Line(location: start, end: index, ending: ending, contentStart: start))
            index += length
            start = index
        }
        lines.append(Line(location: start, end: text.length, ending: "", contentStart: start))
        return lines
    }

    /// The same characters as `CharacterSet.newlines`, where the styler's lines break.
    static func isLineBreak(_ unit: unichar) -> Bool {
        (0x0A...0x0D).contains(unit) || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    /// The symbols not drawn in the text of a table's cell.
    public static func hiddenRanges(inCell source: String) -> [NSRange] {
        let text = source as NSString
        let runs = InlineMarkdownStyler.inlineRuns(in: source)
        var spans: [Span] = []
        var index = 0
        while index < runs.count {
            guard case .syntaxMarker = runs[index].kind, let span = span(at: index, in: runs, text: text) else {
                index += 1
                continue
            }
            spans.append(span)
            index += 3
        }
        nest(&spans)
        return merged(spans.flatMap(\.symbols))
    }

    private static func merged(_ ranges: [NSRange]) -> [NSRange] {
        var result: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) where range.length > 0 {
            if let last = result.last, range.location <= NSMaxRange(last) {
                result[result.count - 1] = NSUnionRange(last, range)
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// Headings and quotes with no text yet, with the heading level or 0.
    public var emptyFormattedLines: [(range: NSRange, headingLevel: Int)] {
        lines.compactMap { line in
            guard line.hasPrefix, line.contentStart == line.end, !line.isList, line.fence == nil else { return nil }
            let range = NSRange(location: line.location, length: line.next - line.location)
            let level = text.substring(with: range).prefix { $0 == "#" }.count
            return (range, level)
        }
    }

    // MARK: - Lookup

    func lineIndex(at offset: Int) -> Int {
        var low = 0
        var high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].location <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }

    private func hiddenRange(containing offset: Int) -> NSRange? {
        var low = 0
        var high = hiddenRanges.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(hiddenRanges[middle]) <= offset { low = middle + 1 } else { high = middle }
        }
        guard low < hiddenRanges.count, hiddenRanges[low].location <= offset else { return nil }
        return hiddenRanges[low]
    }

    private func nextHidden(after offset: Int) -> Int? {
        var low = 0
        var high = hiddenRanges.count
        while low < high {
            let middle = (low + high) / 2
            if hiddenRanges[middle].location <= offset { low = middle + 1 } else { high = middle }
        }
        return low < hiddenRanges.count ? hiddenRanges[low].location : nil
    }

    /// The visible characters of a line.
    func units(of line: Line) -> [Unit] {
        var units: [Unit] = []
        let order = line.spans.indices.sorted {
            let (a, b) = (line.spans[$0].content, line.spans[$1].content)
            return a.location != b.location ? a.location < b.location : a.length > b.length
        }
        var offset = line.contentStart
        while offset < line.end {
            if let hidden = hiddenRange(containing: offset) {
                offset = NSMaxRange(hidden)
                continue
            }
            let limit = nextHidden(after: offset).map { min($0, line.end) } ?? line.end
            let whole = text.rangeOfComposedCharacterSequence(at: offset)
            let range = NSRange(location: offset, length: max(1, min(NSMaxRange(whole), limit) - offset))
            units.append(Unit(
                text: text.substring(with: range),
                range: range,
                stack: order.filter { NSLocationInRange(offset, line.spans[$0].content) }
            ))
            offset = NSMaxRange(range)
        }
        return units
    }

    /// How many of a line's visible characters end at or before `offset`.
    static func unitIndex(at offset: Int, in units: [Unit]) -> Int {
        units.firstIndex { NSMaxRange($0.range) > offset } ?? units.count
    }

    /// The spans text typed at `offset` would land in, outermost first.
    func stack(at offset: Int, in line: Line) -> [Int] {
        line.spans.indices
            .filter { line.spans[$0].content.location <= offset && offset <= NSMaxRange(line.spans[$0].content) }
            .sorted { line.spans[$0].content.length > line.spans[$1].content.length }
    }

    /// The styles text typed at `offset` would take.
    public func styles(at offset: Int) -> Set<InlineTextStyle> {
        let line = lines[lineIndex(at: offset)]
        return Set(stack(at: offset, in: line).compactMap { line.spans[$0].style })
    }

    // MARK: - Moving

    /// Where the cursor sits at the start of a line's text, inside any span that opens there.
    private func textStart(of line: Line, units: [Unit]) -> Int {
        units.first?.range.location ?? line.contentStart
    }

    /// Whether the cursor passes over a line: one that closes a code block, unless the text ends
    /// there and the cursor has nowhere else to go.
    private func isPassedOver(_ index: Int) -> Bool {
        lines[index].fence == .closing && index + 1 < lines.count
    }

    /// `offset` moved out of the middle of a hidden symbol, to the same place on screen.
    /// `origin` is where the cursor came from, which decides the side of a code block's end.
    public func restingOffset(_ offset: Int, from origin: Int? = nil) -> Int {
        let index = lineIndex(at: offset)
        let line = lines[index]
        if line.fence == .closing {
            guard isPassedOver(index) else { return line.end }
            guard let origin, origin < line.location else { return lines[index - 1].end }
            return textStart(of: lines[index + 1], units: units(of: lines[index + 1]))
        }
        if offset < line.contentStart { return textStart(of: line, units: units(of: line)) }
        guard let hidden = hiddenRange(containing: offset), hidden.location < offset else { return offset }
        // A heading's own symbols can run into those of a span that opens its text.
        if offset == line.contentStart { return textStart(of: line, units: units(of: line)) }
        let units = units(of: line)
        let position = Self.unitIndex(at: offset, in: units)
        return position == 0 ? textStart(of: line, units: units) : NSMaxRange(units[position - 1].range)
    }

    /// `restingOffset` for both ends. A selection may also start before a line's own symbols, which
    /// is how a whole line is selected.
    public func restingSelection(_ range: NSRange, from origin: Int? = nil) -> NSRange {
        guard range.length > 0 else {
            return NSRange(location: restingOffset(range.location, from: origin), length: 0)
        }
        let first = lines[lineIndex(at: range.location)]
        if first.fence == .closing, NSMaxRange(range) <= first.end {
            // A double tap under a block takes the fence for a word. There is nothing to select.
            return NSRange(location: restingOffset(range.location, from: origin), length: 0)
        }
        func rest(_ offset: Int) -> Int {
            let line = lines[lineIndex(at: offset)]
            if line.location == offset { return offset }
            return line.fence == .closing ? line.end : restingOffset(offset)
        }
        let start = rest(range.location)
        return NSRange(location: start, length: max(0, rest(NSMaxRange(range)) - start))
    }

    /// Where the table, rule or opening fence starts that holds the whole selection. These look
    /// different while the cursor is in them.
    public func openBlock(at selection: NSRange) -> Int? {
        if let table = tables.first(where: { $0.contains(selection) }) { return table.range.location }
        return (rules + codeBlocks.map(\.opening)).first {
            selection.location >= $0.location && NSMaxRange(selection) <= NSMaxRange($0)
        }?.location
    }

    /// Whether two offsets are the same place on screen.
    public func looksSame(_ first: Int, _ second: Int) -> Bool {
        let line = lines[lineIndex(at: first)]
        guard line.location == lines[lineIndex(at: second)].location else { return false }
        // Only looks at what is between them: this is asked at every step past a long address.
        let end = min(max(first, second), line.end)
        var offset = max(min(first, second), line.contentStart)
        while offset < end {
            if let hidden = hiddenRange(containing: offset) {
                offset = NSMaxRange(hidden)
                continue
            }
            let whole = NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset))
            return end < min(whole, nextHidden(after: offset) ?? whole)
        }
        return true
    }

    /// Where a click or an arrow key leaves the cursor: text typed there takes the style of the
    /// character before it, except that it does not grow a link.
    public func cursorOffset(_ offset: Int, from origin: Int? = nil) -> Int {
        let line = lines[lineIndex(at: offset)]
        guard line.fence == nil else { return restingOffset(offset, from: origin) }
        guard !line.isLiteral else { return offset }
        let units = units(of: line)
        let index = offset < line.contentStart ? 0 : Self.unitIndex(at: offset, in: units)
        guard index > 0 else { return textStart(of: line, units: units) }
        let following = index < units.count ? units[index].stack : []
        if let link = units[index - 1].stack.first(where: { line.spans[$0].style == nil && !following.contains($0) }) {
            return NSMaxRange(line.spans[link].content) + line.spans[link].close.utf16.count
        }
        return NSMaxRange(units[index - 1].range)
    }

    /// The next place on screen from `offset`, one visible character or line break along.
    public func offset(after offset: Int) -> Int {
        let index = lineIndex(at: offset)
        let units = units(of: lines[index])
        let position = Self.unitIndex(at: offset, in: units)
        if position < units.count { return cursorOffset(NSMaxRange(units[position].range)) }
        guard index + 1 < lines.count else { return offset }
        let next = isPassedOver(index + 1) ? index + 2 : index + 1
        if lines[next].fence == .closing { return lines[next].end }
        return textStart(of: lines[next], units: self.units(of: lines[next]))
    }

    /// The previous place on screen from `offset`, one visible character or line break back.
    public func offset(before offset: Int) -> Int {
        let index = lineIndex(at: offset)
        let line = lines[index]
        let units = units(of: line)
        let position = Self.unitIndex(at: offset, in: units)
        if position > 0 { return cursorOffset(units[position - 1].range.location) }
        guard index > 0 else { return textStart(of: line, units: units) }
        return cursorOffset(lines[isPassedOver(index - 1) ? index - 2 : index - 1].end)
    }
}
