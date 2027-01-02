import Foundation

/// Turns edits made to the visible text into edits of the Markdown behind it.
///
/// With the symbols hidden, a deletion must not take half a pair of `**`, a line break must not cut
/// a link in two, and a space typed after a bold word must not make the symbols reappear. Each edit
/// is made on visible characters that know their styles, and the lines it touches are written back
/// as Markdown. Lines it does not touch are never rewritten.
public enum FormattedEditing {
    public struct Result: Equatable, Sendable {
        /// Nil when only the typing styles change.
        public let edit: MarkdownEdit?
        /// The styles for text typed next, when they differ from the text at the cursor.
        public let typingStyles: Set<InlineTextStyle>?
    }

    // MARK: - Typing and deleting

    /// The edit to make in place of replacing `range` with `replacement`, or nil when the plain
    /// edit is already right.
    public static func replace(
        _ range: NSRange,
        with replacement: String,
        in document: FormattedDocument,
        selection: NSRange,
        typingStyles: Set<InlineTextStyle>? = nil
    ) -> Result? {
        guard range.location >= 0, NSMaxRange(range) <= document.text.length else { return nil }
        if keepsSymbols(range, replacement, in: document) { return nil }
        if let result = fenceEdit(range, with: replacement, in: document, selection: selection) { return result }
        let isCursor = selection.length == 0
        if replacement.isEmpty {
            guard range.length > 0 else { return nil }
            if isCursor, NSMaxRange(range) <= selection.location {
                return deleteBackward(range, in: document, cursor: selection.location)
            }
            if isCursor, range.location >= selection.location {
                return deleteForward(range, in: document, cursor: selection.location)
            }
        }
        if range.length == 0, isBreak(replacement),
           let result = lineBreak(replacement, at: range.location, in: document) { return result }
        return replaceVisible(range, with: replacement, in: document, typingStyles: typingStyles)
    }

    /// Whether the new text has the same hidden symbols in the same places, as when a word is made
    /// upper case.
    private static func keepsSymbols(_ range: NSRange, _ replacement: String, in document: FormattedDocument) -> Bool {
        let new = replacement as NSString
        guard range.length > 0, new.length == range.length else { return false }
        let hidden = document.hiddenRanges.map { NSIntersectionRange($0, range) }.filter { $0.length > 0 }
        let words = NSMutableString(string: replacement)
        for symbol in hidden.reversed() {
            words.deleteCharacters(in: NSRange(location: symbol.location - range.location, length: symbol.length))
        }
        return !hidden.isEmpty && isPlain(words as String) && hidden.allSatisfy {
            new.substring(with: NSRange(location: $0.location - range.location, length: $0.length))
                == document.text.substring(with: $0)
        }
    }

    /// Control-T: swaps the characters a person sees on either side of the cursor.
    public static func transpose(at cursor: Int, in document: FormattedDocument) -> Result? {
        let units = document.units(of: document.lines[document.lineIndex(at: cursor)])
        let second = min(FormattedDocument.unitIndex(at: cursor, in: units), units.count - 1)
        guard second > 0 else { return nil }
        let (left, right) = (units[second - 1], units[second])
        let range = NSUnionRange(left.range, right.range)
        let swapped = right.text + left.text
        return replaceVisible(range, with: swapped, in: document) ?? Result(
            edit: MarkdownEdit(range: range, replacement: swapped, caret: NSMaxRange(range)), typingStyles: nil
        )
    }

    /// The edit that puts right a change already made without asking `replace`, or nil when it did
    /// no harm. `typing` holds the styles switched on for text typed at an offset.
    public static func repair(
        from old: String, to new: String, typing: (styles: Set<InlineTextStyle>, offset: Int)? = nil
    ) -> Result? {
        guard !old.utf16.elementsEqual(new.utf16),
              let change = typing.flatMap({ inserted(at: $0.offset, from: old, to: new) })
                ?? smallest(from: old, to: new, selection: NSRange()) else { return nil }
        let result = replace(
            change.range, with: change.replacement, in: FormattedDocument(old), selection: change.range,
            typingStyles: change.range == NSRange(location: typing?.offset ?? -1, length: 0) ? typing?.styles : nil
        )
        guard let result, let wanted = result.edit?.applying(to: old) ?? Optional(old),
              !wanted.utf16.elementsEqual(new.utf16) else { return nil }
        let caret = result.edit?.selection ?? NSRange(location: change.range.location, length: 0)
        return Result(edit: smallest(from: new, to: wanted, selection: caret), typingStyles: result.typingStyles)
    }

    /// The change from `old` to `new`, if it only adds text at `offset`.
    private static func inserted(at offset: Int, from old: String, to new: String) -> MarkdownEdit? {
        let (a, b) = (old as NSString, new as NSString)
        let length = b.length - a.length
        guard length > 0, (0...a.length).contains(offset) else { return nil }
        let text = b.substring(with: NSRange(location: offset, length: length))
        let range = NSRange(location: offset, length: 0)
        guard a.replacingCharacters(in: range, with: text).utf16.elementsEqual(new.utf16) else { return nil }
        return MarkdownEdit(range: range, replacement: text, caret: offset)
    }

    private static func deleteBackward(_ range: NSRange, in document: FormattedDocument, cursor: Int) -> Result? {
        let lineIndex = document.lineIndex(at: cursor)
        let line = document.lines[lineIndex]
        let units = document.units(of: line)
        let position = FormattedDocument.unitIndex(at: cursor, in: units)
        if position == 0 {
            // At the start of the text, Backspace first takes the heading, quote or list away.
            if line.hasPrefix {
                let prefix = NSRange(location: line.location, length: line.contentStart - line.location)
                return Result(
                    edit: MarkdownEdit(range: prefix, replacement: "", caret: max(line.location, cursor - prefix.length)),
                    typingStyles: nil
                )
            }
            guard lineIndex > 0 else { return Result(edit: nil, typingStyles: nil) }
            let previous = document.lines[lineIndex - 1]
            return replaceVisible(NSRange(location: previous.end, length: line.location - previous.end), with: "", in: document, native: range)
        }
        let first = units.firstIndex { $0.range.location >= range.location } ?? units.count
        let start = first < position ? first : position - 1
        let from = range.location < line.location ? range.location : units[start].range.location
        return replaceVisible(
            NSRange(location: from, length: NSMaxRange(units[position - 1].range) - from), with: "", in: document,
            native: range
        )
    }

    private static func deleteForward(_ range: NSRange, in document: FormattedDocument, cursor: Int) -> Result? {
        let lineIndex = document.lineIndex(at: cursor)
        let line = document.lines[lineIndex]
        let units = document.units(of: line)
        let position = FormattedDocument.unitIndex(at: cursor, in: units)
        if position == units.count {
            guard lineIndex + 1 < document.lines.count else { return Result(edit: nil, typingStyles: nil) }
            let next = document.lines[lineIndex + 1]
            if units.isEmpty, !line.hasPrefix {
                // Taking away an empty line leaves the next one as it is, heading and all.
                return Result(
                    edit: MarkdownEdit(
                        range: NSRange(location: line.location, length: line.next - line.location),
                        replacement: "", caret: line.location + next.contentStart - next.location
                    ),
                    typingStyles: nil
                )
            }
            let end = max(next.contentStart, NSMaxRange(range))
            return replaceVisible(NSRange(location: line.end, length: end - line.end), with: "", in: document, native: range)
        }
        let last = FormattedDocument.unitIndex(at: NSMaxRange(range), in: units)
        let end = NSMaxRange(range) > line.end ? NSMaxRange(range) : NSMaxRange(units[max(last - 1, position)].range)
        let start = units[position].range.location
        return replaceVisible(NSRange(location: start, length: end - start), with: "", in: document, native: range)
    }

    /// Return at the start of a heading or list item moves it down, continues a list or quote from
    /// its end, and leaves the list from an empty item.
    private static func lineBreak(_ newline: String, at offset: Int, in document: FormattedDocument) -> Result? {
        let line = document.lines[document.lineIndex(at: offset)]
        guard line.hasPrefix, !line.isLiteral else { return nil }
        let units = document.units(of: line)
        let prefix = document.text.substring(with: NSRange(location: line.location, length: line.contentStart - line.location))
        if units.isEmpty {
            return Result(
                edit: MarkdownEdit(
                    range: NSRange(location: line.location, length: line.end - line.location),
                    replacement: "", caret: line.location
                ),
                typingStyles: nil
            )
        }
        if FormattedDocument.unitIndex(at: offset, in: units) == 0 {
            return Result(
                edit: MarkdownEdit(
                    range: NSRange(location: line.location, length: 0), replacement: newline,
                    caret: max(offset, line.contentStart) + newline.utf16.count
                ),
                typingStyles: nil
            )
        }
        guard let next = continuation(of: prefix) else { return nil }
        guard let result = replaceVisible(
            NSRange(location: offset, length: 0), with: newline, in: document, nextPrefix: next
        ), let edit = result.edit else { return nil }
        return Result(edit: renumbered(edit, in: document.source), typingStyles: nil)
    }

    /// The prefix for the line after one that starts with `prefix`, or nil for a heading.
    private static func continuation(of prefix: String) -> String? {
        let indent = prefix.prefix { $0 == " " || $0 == "\t" }
        let marker = prefix.dropFirst(indent.count)
        guard let first = marker.first, first != "#" else { return nil }
        let digits = marker.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty {
            guard let number = Int(digits), number < Int.max else { return nil }
            return "\(indent)\(number + 1)\(marker.dropFirst(digits.count))"
        }
        return prefix.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
    }

    /// `edit` with the numbers after a new item in a numbered list moved up by one. Stops at the
    /// first number that does not follow on, such as in a list that only uses `1.`.
    private static func renumbered(_ edit: MarkdownEdit, in source: String) -> MarkdownEdit {
        guard let edited = edit.applying(to: source) else { return edit }
        let document = FormattedDocument(edited)
        func item(_ line: FormattedDocument.Line) -> (indent: Int, digits: NSRange, number: Int)? {
            var start = line.location
            while start < line.end, [0x20, 0x09].contains(document.text.character(at: start)) { start += 1 }
            var end = start
            while line.isList, end < line.end, (0x30...0x39).contains(document.text.character(at: end)) { end += 1 }
            let digits = NSRange(location: start, length: end - start)
            return Int(document.text.substring(with: digits)).map { (start - line.location, digits, $0) }
        }
        let index = document.lineIndex(at: edit.selection.location)
        guard let new = item(document.lines[index]) else { return edit }
        let final = NSMutableString(string: edited)
        var (number, moved) = (new.number, 0)
        for line in document.lines[(index + 1)...] where line.end > line.location {
            guard let next = item(line), next.indent <= new.indent else {
                let first = document.text.character(at: line.location)
                if first == 0x20 || first == 0x09 { continue } // Belongs to the item above.
                break
            }
            guard next.indent == new.indent, next.number == number, number < Int.max else { break }
            number += 1
            let digits = String(number)
            final.replaceCharacters(in: NSRange(location: next.digits.location + moved, length: next.digits.length), with: digits)
            moved += digits.utf16.count - next.digits.length
        }
        return smallest(from: source, to: final as String, selection: edit.selection) ?? edit
    }

    // MARK: - Visible characters

    private struct Item {
        var text: String
        /// Indices into the region's spans, outermost first.
        var stack: [Int]
        /// Set on a line break: the prefix of the line that follows it.
        var nextPrefix: String?

        var isBreak: Bool { nextPrefix != nil }
        var isSpace: Bool { text.allSatisfy(\.isWhitespace) }
    }

    /// Whole lines as visible characters.
    private struct Region {
        let range: NSRange
        var prefix: String
        var items: [Item] = []
        var spans: [FormattedDocument.Span] = []

        /// Nil when the lines cannot be written back exactly, such as spans that overlap.
        init?(_ document: FormattedDocument, lines: ClosedRange<Int>) {
            let all = document.lines[lines]
            let start = all[lines.lowerBound].location
            range = NSRange(location: start, length: all[lines.upperBound].end - start)
            func prefix(of line: FormattedDocument.Line) -> String {
                document.text.substring(with: NSRange(location: line.location, length: line.contentStart - line.location))
            }
            self.prefix = prefix(of: all[lines.lowerBound])
            for index in lines {
                let line = all[index]
                if index > lines.lowerBound {
                    items.append(Item(text: all[index - 1].ending, stack: [], nextPrefix: prefix(of: line)))
                }
                let base = spans.count
                spans += line.spans
                items += document.units(of: line).map { Item(text: $0.text, stack: $0.stack.map { $0 + base }) }
            }
            guard markdown() == document.text.substring(with: range) else { return nil }
        }

        /// The Markdown for the lines, and where the character at `cursor` begins or the one before
        /// it ends.
        func written(cursor: Int? = nil, isAfter: Bool = true) -> (text: String, cursor: Int) {
            var result = prefix
            var length = prefix.utf16.count
            var open: [Int] = []
            var offset = length
            func add(_ text: String) {
                result += text
                length += text.utf16.count
            }
            func move(to stack: [Int]) {
                let shared = zip(open, stack).prefix { $0 == $1 }.count
                for span in open[shared...].reversed() { add(spans[span].close) }
                for span in stack[shared...] { add(spans[span].open) }
                open = stack
            }
            for (index, item) in items.enumerated() {
                move(to: item.stack)
                let startsLine = index == 0 || items[index - 1].isBreak
                if index == cursor, !isAfter || startsLine { offset = length }
                add(item.text + (item.nextPrefix ?? ""))
                if index + 1 == cursor, isAfter || index + 1 == items.count { offset = length }
            }
            move(to: [])
            return (result, offset)
        }

        func markdown() -> String { written().text }

        func styles(_ stack: [Int]) -> Set<InlineTextStyle> { Set(stack.compactMap { spans[$0].style }) }

        /// The run of items around `index` that share `span`.
        func extent(of span: Int, around index: Int) -> ClosedRange<Int> {
            var (low, high) = (index, index)
            while low > 0, items[low - 1].stack.contains(span) { low -= 1 }
            while high + 1 < items.count, items[high + 1].stack.contains(span) { high += 1 }
            return low...high
        }

        /// Markdown does not allow `** bold **`, so spaces at the edge of a span go outside it.
        mutating func trimSpans() {
            var changed = true
            while changed {
                changed = false
                for index in items.indices where items[index].isSpace && !items[index].isBreak {
                    for span in items[index].stack where spans[span].isEmphasis {
                        let before = index > 0 && items[index - 1].stack.contains(span)
                        let after = index + 1 < items.count && items[index + 1].stack.contains(span)
                        if before, after { continue }
                        items[index].stack.removeAll { $0 == span }
                        changed = true
                    }
                }
            }
        }

        /// Joins `**a****b**` into `**ab**` where an edit brought the two together.
        mutating func joinSpans(at index: Int) {
            guard index > 0, index < items.count, !items[index].isBreak, !items[index - 1].isBreak else { return }
            for left in items[index - 1].stack where !items[index].stack.contains(left) {
                guard spans[left].style != nil, let right = items[index].stack.first(where: {
                    spans[$0].kind == spans[left].kind && !items[index - 1].stack.contains($0)
                        && spans[$0].open == spans[left].open
                }) else { continue }
                for item in extent(of: right, around: index) {
                    items[item].stack = items[item].stack.map { $0 == right ? left : $0 }
                }
            }
        }

        /// Puts `span` around `targets`, outside the spans they wholly contain and inside the rest.
        mutating func add(_ span: FormattedDocument.Span, to targets: [Int]) {
            let id = spans.count
            spans.append(span)
            let covered = Set(targets)
            var isCovered: [Int: Bool] = [:]
            let places = targets.map { target in
                items[target].stack.firstIndex { span in
                    if let known = isCovered[span] { return known }
                    let result = extent(of: span, around: target).allSatisfy(covered.contains)
                    isCovered[span] = result
                    return result
                } ?? items[target].stack.count
            }
            for (target, place) in zip(targets, places) { items[target].stack.insert(id, at: place) }
        }

        /// The offset in the visible lines of a place in the source, as an item index.
        func index(of offset: Int, in document: FormattedDocument, lines: ClosedRange<Int>) -> Int {
            let target = document.lineIndex(at: offset)
            var index = 0
            for line in lines {
                let units = document.units(of: document.lines[line])
                if line == target { return index + FormattedDocument.unitIndex(at: offset, in: units) }
                index += units.count + 1
            }
            return items.count
        }

        /// Whether the lines read back as written: the same characters in the same styles.
        func readsBack(in source: String, as document: FormattedDocument, except: Range<Int>? = nil) -> Bool {
            let length = markdown().utf16.count
            let first = document.lineIndex(at: range.location)
            let last = document.lineIndex(at: range.location + length)
            guard let other = Region(document, lines: first...last), other.prefix.hasPrefix(prefix) else { return false }
            // Spaces left at the start of a heading or list item count as part of its symbols.
            let spaces = other.prefix.dropFirst(prefix.count)
            guard spaces.isEmpty || !prefix.isEmpty && items.prefix(spaces.count).allSatisfy({ $0.isSpace && !$0.isBreak }),
                  other.items.count == items.count - spaces.count else { return false }
            return zip(items.dropFirst(spaces.count), other.items).enumerated().allSatisfy { index, pair in
                let (mine, theirs) = pair
                guard mine.text == theirs.text, mine.nextPrefix == theirs.nextPrefix else { return false }
                if except?.contains(index + spaces.count) == true { return true }
                return styles(mine.stack) == other.styles(theirs.stack)
                    && links(mine.stack) == other.links(theirs.stack)
            }
        }

        /// Whether the lines still say the same, with no symbol showing among the words.
        func hasSameWords(as document: FormattedDocument) -> Bool {
            let end = document.lineIndex(at: range.location + markdown().utf16.count)
            let text = document.lines[document.lineIndex(at: range.location)...end].map { line in
                document.units(of: line).map(\.text).joined()
            }.joined()
            return text.filter { !$0.isWhitespace } == items.map(\.text).joined().filter { !$0.isWhitespace }
        }

        private func links(_ stack: [Int]) -> [String] {
            stack.compactMap { spans[$0].style == nil ? spans[$0].close : nil }
        }
    }

    static func replaceVisible(
        _ range: NSRange,
        with replacement: String,
        in document: FormattedDocument,
        typingStyles: Set<InlineTextStyle>? = nil,
        native: NSRange? = nil,
        nextPrefix: String? = nil
    ) -> Result? {
        let lines = document.lineIndex(at: range.location)...document.lineIndex(at: NSMaxRange(range))
        guard var region = Region(document, lines: lines) else { return nil }
        let first = document.lines[lines.lowerBound]
        let last = document.lines[lines.upperBound]
        let start = region.index(of: range.location, in: document, lines: lines)
        let end = range.length == 0 ? start : region.index(of: NSMaxRange(range), in: document, lines: lines)

        // Taking whole lines takes their heading, quote or list symbols too, and leaves the
        // symbols of the line that moves up.
        let takesFirstLine = start == 0 && range.length > 0
            && (range.location < first.contentStart
                || !first.hasPrefix && lines.count > 1 && NSMaxRange(range) <= last.location)
        if takesFirstLine, first.hasPrefix || lines.count > 1 {
            let keepsLast = lines.count > 1 && NSMaxRange(range) <= last.location
            region.prefix = keepsLast
                ? document.text.substring(with: NSRange(location: last.location, length: last.contentStart - last.location))
                : ""
        }

        var stack: [Int]
        if start < end {
            stack = region.items[start].stack
        } else {
            let base = document.lines[lines.lowerBound..<lines.upperBound].reduce(0) { $0 + $1.spans.count }
            stack = document.stack(at: range.location, in: last).map { $0 + base }
        }
        region.items.removeSubrange(start..<end)

        let styled = last.isLiteral || last.fence != nil || nextPrefix != nil ? nil : styledRegion(of: replacement)
        var inserted = styled?.items ?? pieces(of: replacement, nextPrefix: nextPrefix)
        let hasBreak = inserted.contains(where: \.isBreak)
        if !inserted.isEmpty, !hasBreak, let typingStyles {
            stack = apply(typingStyles, to: stack, at: start, in: &region)
        }
        let wanted = region.styles(stack)
        // Several lines stand on their own, and so do not take the style around them.
        let around = hasBreak ? [] : stack
        if let styled {
            let base = region.spans.count
            region.spans += styled.spans
            let isInCode = region.styles(around).contains(.code)
            for index in inserted.indices {
                // Bold pasted into bold is bold once, and a link cannot hold another.
                inserted[index].stack = around + inserted[index].stack.map { $0 + base }.filter { span in
                    !isInCode && !around.contains { region.spans[$0].style == region.spans[span].style }
                }
            }
            if start == 0, region.prefix.isEmpty {
                region.prefix = styled.prefix
            } else if start > 0 || region.prefix != styled.prefix {
                inserted = pieces(of: styled.prefix, nextPrefix: nil).map { Item(text: $0.text, stack: around) } + inserted
            }
        } else {
            for index in inserted.indices where !hasBreak { inserted[index].stack = around }
        }
        region.items.insert(contentsOf: inserted, at: start)
        region.joinSpans(at: start)
        region.joinSpans(at: start + inserted.count)
        region.trimSpans()

        // A space typed at the end of a bold word goes outside it, but the next word is still bold.
        let cursor = start + inserted.count
        var carried: Set<InlineTextStyle>?
        if !inserted.isEmpty, !hasBreak, region.styles(region.items[cursor - 1].stack) != wanted { carried = wanted }

        let plain = document.text.replacingCharacters(in: native ?? range, with: replacement)
        let isPlainText = styled != nil || isPlain(replacement)
        let attempts: [(inout Region) -> Void] = [
            { _ in },
            // `_` only works at the edge of a word; `*` works anywhere.
            { region in
                for index in region.spans.indices where region.spans[index].open.hasPrefix("_") {
                    region.spans[index].open = region.spans[index].open.replacingOccurrences(of: "_", with: "*")
                    region.spans[index].close = region.spans[index].open
                }
            },
            // Better to lose the style beside the edit than to show its symbols.
            { region in
                let beside = [start - 1, cursor].filter(region.items.indices.contains)
                let spans = Set(beside.flatMap { region.items[$0].stack }.filter { region.spans[$0].isEmphasis })
                for index in region.items.indices { region.items[index].stack.removeAll(where: spans.contains) }
            },
            { region in
                for index in region.items.indices {
                    region.items[index].stack.removeAll { region.spans[$0].isEmphasis }
                }
            },
        ]
        var broken: Result?
        for attempt in attempts {
            var candidate = region
            attempt(&candidate)
            let (markdown, offset) = candidate.written(cursor: cursor)
            let source = document.text.replacingCharacters(in: region.range, with: markdown)
            if source == plain {
                // Typing Markdown is meant to change how the line reads.
                if !isPlainText || candidate.readsBack(in: source, as: FormattedDocument(source)) {
                    return carried == nil ? nil : Result(
                        edit: MarkdownEdit(
                            range: native ?? range, replacement: replacement,
                            caret: (native ?? range).location + replacement.utf16.count
                        ),
                        typingStyles: carried
                    )
                }
                continue
            }
            let except = isPlainText ? nil : start..<cursor
            let selection = NSRange(location: region.range.location + offset, length: 0)
            let result = Result(edit: smallest(from: document.source, to: source, selection: selection), typingStyles: carried)
            let written = FormattedDocument(source)
            if candidate.readsBack(in: source, as: written, except: except) { return result }
            // A table's row shows its Markdown, so what joins it comes whole, symbols and all.
            if first.isLiteral || last.isLiteral, written.lines[lines.lowerBound].isLiteral { return result }
            guard hasBreak else { continue }
            // A line break can make new paragraphs, so the lines may differ, but not what they say.
            if candidate.hasSameWords(as: written) { return result }
            broken = broken ?? result
        }
        return broken
    }

    /// Pasted Markdown with styles or links in it, or nil for any other text.
    private static func styledRegion(of text: String) -> Region? {
        guard text.utf16.count > 2 else { return nil }
        let document = FormattedDocument(text)
        guard document.lines.contains(where: { !$0.spans.isEmpty }), !document.lines.contains(where: \.isLiteral) else { return nil }
        return Region(document, lines: 0...document.lines.count - 1)
    }

    /// Whether no character could be a symbol of Markdown.
    private static func isPlain(_ text: String) -> Bool { !text.contains { "\\`*_~[]()#>+-|!".contains($0) } }

    private static func isBreak(_ text: String) -> Bool { text == "\n" || text == "\r\n" || text == "\r" }

    private static func pieces(of text: String, nextPrefix: String?) -> [Item] {
        text.map { character in
            let unit = character.utf16.first ?? 0
            return Item(
                text: String(character), stack: [],
                nextPrefix: FormattedDocument.isLineBreak(unit) ? nextPrefix ?? "" : nil
            )
        }
    }

    /// `stack` with the spans for `styles` and no others. Goes on with a span that ends just before
    /// the cursor, across the spaces typed since, instead of starting another.
    private static func apply(
        _ styles: Set<InlineTextStyle>, to stack: [Int], at index: Int, in region: inout Region
    ) -> [Int] {
        var result = stack.filter { region.spans[$0].style.map(styles.contains) ?? true }
        var missing = styles.subtracting(region.styles(result))
        guard !missing.isEmpty else { return result }

        var previous = index - 1
        while previous >= 0, region.items[previous].isSpace, !region.items[previous].isBreak { previous -= 1 }
        if previous >= 0, !region.items[previous].isBreak {
            let kept = region.items[previous].stack.filter {
                region.spans[$0].style.map(styles.contains) ?? stack.contains($0)
            }
            if !region.styles(kept).isDisjoint(with: missing) {
                for space in (previous + 1)..<index { region.items[space].stack = kept }
                result = kept
                missing = styles.subtracting(region.styles(result))
            }
        }
        for style in InlineTextStyle.allCases where missing.contains(style) {
            region.spans.append(.init(kind: .style(style), open: style.delimiter, close: style.delimiter))
            // Code comes last: nothing inside it is read as Markdown.
            let code = result.last.map { region.spans[$0].style == .code } ?? false
            result.insert(region.spans.count - 1, at: code ? result.count - 1 : result.count)
        }
        return result
    }

    // MARK: - Styles

    /// Switches a style on or off for the selected text, or for what is typed next.
    /// Nil where styles do not apply, such as in a code block.
    public static func toggle(
        _ style: InlineTextStyle,
        in document: FormattedDocument,
        selection: NSRange,
        typingStyles: Set<InlineTextStyle>? = nil
    ) -> Result? {
        let lines = document.lineIndex(at: selection.location)...document.lineIndex(at: NSMaxRange(selection))
        guard !document.lines[lines].contains(where: \.isLiteral) else { return nil }
        if selection.length == 0 {
            let styles = typingStyles ?? document.styles(at: selection.location)
            return Result(edit: nil, typingStyles: styles.symmetricDifference([style]))
        }
        return restyle(document, lines: lines, selection: selection) { region, selected in
            let isOn = selected.allSatisfy { region.styles(region.items[$0].stack).contains(style) }
            var targets = selected
            if !isOn {
                // Take in the styled text it touches, so one span covers all of it.
                var taken: Set<Int> = []
                for index in [selected.first! - 1] + selected + [selected.last! + 1]
                where region.items.indices.contains(index) {
                    for span in region.items[index].stack where region.spans[span].style == style && taken.insert(span).inserted {
                        targets += region.extent(of: span, around: index)
                    }
                }
                targets = Set(targets).sorted()
            }
            for target in targets {
                region.items[target].stack.removeAll { region.spans[$0].style == style }
            }
            guard !isOn else { return }
            for line in runs(of: targets, in: region) {
                let text = line.map { region.items[$0].text }.joined()
                var ticks = style.delimiter
                while style == .code, text.contains(ticks) { ticks += "`" }
                region.add(.init(kind: .style(style), open: ticks, close: ticks), to: line)
            }
        }
    }

    /// A format command that is not one of the styles above. Nil when there is nothing to change,
    /// and in a code block: a heading or quote made of its hidden fences would show them.
    public static func format(
        _ action: MarkdownFormatAction, in document: FormattedDocument, selection: NSRange
    ) -> Result? {
        let lines = document.lineIndex(at: selection.location)...document.lineIndex(at: NSMaxRange(selection))
        guard !document.lines[lines].contains(where: { $0.isLiteral || $0.fence != nil }) else { return nil }
        // Clearing part of a bold word has to close the bold before it.
        var cleared: MarkdownEdit?
        if action == .clearFormatting, selection.length > 0 {
            cleared = restyle(document, lines: lines, selection: selection) { region, selected in
                for target in selected { region.items[target].stack = [] }
            }?.edit
            // With no words selected there is nothing to clear, only symbols nobody sees.
            guard cleared != nil else { return Result(edit: nil, typingStyles: nil) }
        }
        let source = cleared?.applying(to: document.source) ?? document.source
        let edit = MarkdownFormatter.apply(action, to: source, selection: cleared?.selection ?? selection)
        guard cleared != nil, let result = edit.applying(to: source) else { return Result(edit: edit, typingStyles: nil) }
        return Result(edit: smallest(from: document.source, to: result, selection: edit.selection), typingStyles: nil)
    }

    /// Splits item indices where a line ends.
    private static func runs(of targets: [Int], in region: Region) -> [[Int]] {
        var result: [[Int]] = [[]]
        for target in targets {
            if region.items[target].isBreak || result.last?.last.map({ target != $0 + 1 }) == true { result.append([]) }
            if !region.items[target].isBreak { result[result.count - 1].append(target) }
        }
        return result.filter { !$0.isEmpty }
    }

    private static func restyle(
        _ document: FormattedDocument,
        lines: ClosedRange<Int>,
        selection: NSRange,
        change: (inout Region, _ selected: [Int]) -> Void
    ) -> Result? {
        guard var region = Region(document, lines: lines) else { return nil }
        var start = region.index(of: selection.location, in: document, lines: lines)
        var end = region.index(of: NSMaxRange(selection), in: document, lines: lines)
        while start < end, region.items[start].isSpace { start += 1 }
        while start < end, region.items[end - 1].isSpace { end -= 1 }
        guard start < end else { return nil }
        change(&region, (start..<end).filter { !region.items[$0].isBreak })
        region.trimSpans()
        for asterisks in [false, true] {
            if asterisks {
                for index in region.spans.indices where region.spans[index].open.hasPrefix("_") {
                    region.spans[index].open = region.spans[index].open.replacingOccurrences(of: "_", with: "*")
                    region.spans[index].close = region.spans[index].open
                }
            }
            let (markdown, last) = region.written(cursor: end)
            let source = document.text.replacingCharacters(in: region.range, with: markdown)
            guard region.readsBack(in: source, as: FormattedDocument(source)) else { continue }
            let first = region.written(cursor: start, isAfter: false).cursor
            let kept = NSRange(location: region.range.location + first, length: last - first)
            return Result(edit: smallest(from: document.source, to: source, selection: kept), typingStyles: nil)
        }
        return nil
    }

    // MARK: - Links

    /// The address of the link around `selection`, if there is one.
    public static func linkAddress(in document: FormattedDocument, selection: NSRange) -> String? {
        link(in: document, selection: selection)?.address
    }

    private static func link(
        in document: FormattedDocument, selection: NSRange
    ) -> (address: String, label: NSRange, all: NSRange)? {
        let line = document.lines[document.lineIndex(at: selection.location)]
        for span in line.spans {
            guard case .link(let url) = span.kind else { continue }
            let all = NSRange(
                location: span.content.location - span.open.utf16.count,
                length: span.open.utf16.count + span.content.length + span.close.utf16.count
            )
            if selection.location >= all.location, NSMaxRange(selection) <= NSMaxRange(all) {
                return (url, span.content, all)
            }
        }
        return nil
    }

    /// Whether a link can go here. In a code block its symbols would show, so an address pasted
    /// there stays as it is.
    public static func takesLinks(in document: FormattedDocument, selection: NSRange) -> Bool {
        let lines = document.lineIndex(at: selection.location)...document.lineIndex(at: NSMaxRange(selection))
        return !document.lines[lines].contains { $0.isLiteral || $0.fence != nil }
    }

    /// Points the link around `selection` at `address`, makes one from the selected text, or types
    /// the address as a new link. An empty address removes the link and keeps its text. Nil where
    /// there cannot be a link.
    public static func setLink(
        _ address: String, in document: FormattedDocument, selection: NSRange
    ) -> Result? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = link(in: document, selection: selection) {
            guard trimmed != link.address else { return Result(edit: nil, typingStyles: nil) }
            let label = document.text.substring(with: link.label)
            let replacement = trimmed.isEmpty ? label : "[\(label)](\(escaped(trimmed)))"
            return Result(
                edit: MarkdownEdit(
                    range: link.all, replacement: replacement,
                    caret: link.all.location + (trimmed.isEmpty ? 0 : 1) + label.utf16.count
                ),
                typingStyles: nil
            )
        }
        guard !trimmed.isEmpty, takesLinks(in: document, selection: selection) else { return nil }
        let close = "](\(escaped(trimmed)))"
        if selection.length == 0 {
            let label = trimmed.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
            let replacement = "[\(label)\(close)"
            // Code shows a link's symbols, so the link goes after it.
            let line = document.lines[document.lineIndex(at: selection.location)]
            let code = document.stack(at: selection.location, in: line).map { line.spans[$0] }.first { $0.style == .code }
            let place = code.map { NSMaxRange($0.content) + $0.close.utf16.count } ?? selection.location
            return Result(
                edit: MarkdownEdit(
                    range: NSRange(location: place, length: 0), replacement: replacement,
                    caret: place + replacement.utf16.count
                ),
                typingStyles: nil
            )
        }
        let lines = document.lineIndex(at: selection.location)...document.lineIndex(at: NSMaxRange(selection))
        return restyle(document, lines: lines, selection: selection) { region, selected in
            for target in selected { region.items[target].stack.removeAll { region.spans[$0].style == nil } }
            for line in runs(of: selected, in: region) {
                region.add(.init(kind: .link(url: trimmed), open: "[", close: close), to: line)
            }
        }
    }

    /// Spaces and brackets would end the address early. A title, as in `url "title"`, is left alone.
    private static func escaped(_ address: String) -> String {
        guard !address.contains("\"") else { return address }
        return address
            .replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    // MARK: - Copying

    /// The selected text as Markdown that stands on its own: a word copied out of a bold sentence
    /// comes with its own `**`.
    public static func markdown(in range: NSRange, of document: FormattedDocument) -> String {
        let copied = copiedFences(wholeRules(range, in: document), in: document)
        return copied.before + lines(in: copied.range, of: document) + copied.after
    }

    private static func lines(in range: NSRange, of document: FormattedDocument) -> String {
        let raw = document.text.substring(with: range)
        let lines = document.lineIndex(at: range.location)...document.lineIndex(at: NSMaxRange(range))
        guard var region = Region(document, lines: lines) else { return raw }
        let first = document.lines[lines.lowerBound]
        let start = region.index(of: range.location, in: document, lines: lines)
        let end = region.index(of: NSMaxRange(range), in: document, lines: lines)
        region.items = Array(region.items[start..<max(start, end)])
        // Part of a heading or list item is just text. Several lines keep their symbols.
        if start > 0 || lines.count == 1 && range.location > first.location { region.prefix = "" }
        if NSMaxRange(range) <= document.lines[lines.upperBound].location, region.items.last?.isBreak == true {
            region.items[region.items.count - 1].nextPrefix = ""
        }
        region.trimSpans()
        return region.markdown()
    }

    /// The smallest single replacement that turns `old` into `new`.
    static func smallest(from old: String, to new: String, selection: NSRange) -> MarkdownEdit? {
        let (a, b) = (old as NSString, new as NSString)
        let limit = min(a.length, b.length)
        var head = 0
        while head < limit, a.character(at: head) == b.character(at: head) { head += 1 }
        var tail = 0
        while tail < limit - head, a.character(at: a.length - 1 - tail) == b.character(at: b.length - 1 - tail) { tail += 1 }
        // Never cut a character in two.
        func isBoundary(_ offset: Int, _ text: NSString) -> Bool {
            offset <= 0 || offset >= text.length || text.rangeOfComposedCharacterSequence(at: offset).location == offset
                && !(text.character(at: offset) == 0x0A && text.character(at: offset - 1) == 0x0D)
        }
        while head > 0, !isBoundary(head, a) || !isBoundary(head, b) { head -= 1 }
        while tail > 0, !isBoundary(a.length - tail, a) || !isBoundary(b.length - tail, b) { tail -= 1 }
        return MarkdownEdit(
            range: NSRange(location: head, length: a.length - head - tail),
            replacement: b.substring(with: NSRange(location: head, length: b.length - head - tail)),
            selection: selection
        )
    }
}
