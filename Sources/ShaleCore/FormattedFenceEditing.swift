import Foundation

/// Edits beside the hidden fences of a code block. A fence that lost its line break, or its other
/// half, would turn the rest of the text into code, so an edit goes around it or takes both.
extension FormattedEditing {
    /// Nil when the edit is not about a fence.
    static func fenceEdit(
        _ range: NSRange, with replacement: String, in document: FormattedDocument, selection: NSRange
    ) -> Result? {
        let index = document.lineIndex(at: range.location)
        if range.length == 0, replacement.count == 1, let result = typedFence(replacement, at: range.location, line: index, in: document) {
            return result
        }
        if hasFence(replacement) {
            if range.length > 0 { return pasteOver(range, replacement, in: document) }
            if let result = pastedBlock(replacement, at: range.location, line: index, in: document) { return result }
        }
        guard !document.codeBlocks.isEmpty || !document.rules.isEmpty else { return nil }
        if let result = codeWithFence(range, with: replacement, in: document) { return result }
        if range.length == 0 { return insertion(replacement, at: range.location, line: index, in: document) }
        if replacement.isEmpty, selection.length == 0 {
            if NSMaxRange(range) <= selection.location {
                if let result = backspace(at: selection.location, in: document) { return result }
            } else if let result = forwardDelete(at: selection.location, in: document) {
                return result
            }
        }
        let line = document.lines[index]
        if line.fence == .opening, range.location > line.location, let block = block(at: index, in: document),
           range.location > line.contentStart || NSMaxRange(range) < NSMaxRange(block.range) || block.closing == nil,
           replacement.contains(block.marker) { return nothing }
        let whole = selection.length == 0 ? range : wholeRules(range, in: document)
        if let result = aroundFences(whole, with: replacement, in: document) { return result }
        guard whole != range else { return nil }
        return replaceVisible(whole, with: replacement, in: document)
            ?? edit(whole, replacement, caret: whole.location + replacement.utf16.count)
    }

    private static func hasFence(_ text: String) -> Bool { text.contains("```") || text.contains("~~~") }

    /// Code goes in after what was selected is gone, by the rules for the place the cursor is then in.
    private static func pasteOver(_ range: NSRange, _ text: String, in document: FormattedDocument) -> Result? {
        let deletion = replace(range, with: "", in: document, selection: range)
            ?? edit(range, "", caret: range.location)
        guard let deleted = deletion.edit, let left = deleted.applying(to: document.source) else { return nothing }
        let cursor = NSRange(location: deleted.selection.location, length: 0)
        let paste = replace(cursor, with: text, in: FormattedDocument(left), selection: cursor)
            ?? edit(cursor, text, caret: cursor.location + text.utf16.count)
        guard let pasted = paste.edit, let final = pasted.applying(to: left) else { return nothing }
        return Result(edit: smallest(from: document.source, to: final, selection: pasted.selection), typingStyles: nil)
    }

    /// A fence only counts on a line of its own, so code pasted beside text gets one.
    private static func pastedBlock(
        _ text: String, at offset: Int, line index: Int, in document: FormattedDocument
    ) -> Result? {
        let line = document.lines[index], cursor = NSRange(location: offset, length: 0)
        let newline = lineEnding(in: document), pasted = FormattedDocument(text)
        if line.fence == .opening || line.hasPrefix, offset == line.location {
            return edit(cursor, text + newline, caret: offset + text.utf16.count)
        }
        guard block(at: index, in: document) == nil else { return nil }
        let before = document.text.substring(with: NSRange(location: line.location, length: offset - line.location))
        let breaksBefore = pasted.lines.first?.fence == .opening && !before.allSatisfy(\.isWhitespace)
        let breaksAfter = pasted.lines.last?.fence == .closing && offset < line.end
        guard breaksBefore || breaksAfter else { return nil }
        let whole = (breaksBefore ? newline : "") + text + (breaksAfter ? newline : "")
        return replace(cursor, with: whole, in: document, selection: cursor)
            ?? edit(cursor, whole, caret: offset + whole.utf16.count)
    }

    /// `range` with all of a rule that it reaches into from outside: half of one shows its dashes.
    static func wholeRules(_ range: NSRange, in document: FormattedDocument) -> NSRange {
        document.rules.reduce(range) { range, rule in
            let shared = NSIntersectionRange(range, rule).length
            let isInside = range.location >= rule.location && NSMaxRange(range) <= NSMaxRange(rule)
            return shared > 0 && !isInside ? NSUnionRange(range, rule) : range
        }
    }

    /// Code that comes to hold a line like its own closing fence, which would end the block there and
    /// turn the text below into code. Longer fences around it keep it code.
    private static func codeWithFence(
        _ range: NSRange, with replacement: String, in document: FormattedDocument
    ) -> Result? {
        let first = document.lineIndex(at: range.location), last = document.lineIndex(at: NSMaxRange(range))
        guard let block = block(at: first, in: document), let closing = block.closing,
              block.body.contains(first), block.body.contains(last) else { return nil }
        let start = document.lines[first].location
        // A delete may end between the two halves of a line break.
        let touched = NSRange(location: start, length: max(document.lines[last].end, NSMaxRange(range)) - start)
        let text = (document.text.substring(with: touched) as NSString).replacingCharacters(
            in: NSRange(location: range.location - start, length: range.length), with: replacement
        )
        func length(_ fence: Substring) -> Int {
            fence.drop { $0 == " " || $0 == "\t" }.prefix { $0 == block.marker }.count
        }
        let count = length(Substring(document.text.substring(with: block.opening)))
        let longest = text.split(whereSeparator: \.isNewline)
            .filter { InlineMarkdownStyler.isFenceCloser($0, marker: block.marker, minCount: count) }.map(length).max()
        guard let longest else { return nil }
        let source = NSMutableString(string: document.source)
        var added = 0
        /// Goes in front of the fence's own symbols.
        func lengthen(_ fence: NSRange) {
            let text = Substring(document.text.substring(with: fence))
            added = max(0, longest + 1 - length(text))
            let indent = text.prefix { $0 == " " || $0 == "\t" }.utf16.count
            source.insert(String(repeating: block.marker, count: added), at: fence.location + indent)
        }
        lengthen(closing)
        source.replaceCharacters(in: range, with: replacement)
        lengthen(block.opening)
        let caret = range.location + replacement.utf16.count + added
        return Result(
            edit: smallest(from: document.source, to: source as String, selection: NSRange(location: caret, length: 0)),
            typingStyles: nil
        )
    }

    // MARK: Copying

    /// What to copy so that no fence comes without its other half: the range, and what goes before
    /// and after it.
    static func copiedFences(
        _ range: NSRange, in document: FormattedDocument
    ) -> (range: NSRange, before: String, after: String) {
        var start = range.location, end = NSMaxRange(range)
        let first = document.lineIndex(at: start), last = document.lineIndex(at: end)
        let opens = block(at: first, in: document), ends = block(at: last, in: document)
        var before = "", after = ""
        if opens != nil, first == last, document.lines[first].fence == .opening {
            // Some of the language is only text.
            start = min(max(start, document.lines[first].contentStart), end)
            return (NSRange(location: start, length: end - start), "", "")
        }
        if let opens {
            let line = document.lines[first]
            if line.fence == .closing {
                start = min(line.next, end)
            } else if line.fence == .opening, start <= line.contentStart {
                start = line.location
            } else if let closing = opens.closing, end > closing.location {
                if line.fence == .opening { start = line.next }
                before = document.text.substring(with: opens.opening) + lineEnding(in: document)
            }
        }
        if let ends, document.lines[last].fence != .closing, start <= ends.range.location {
            let line = document.lines[last]
            if line.fence == .opening, end <= line.contentStart {
                end = max(start, line.location)
            } else {
                let fence = document.text.substring(with: ends.opening).drop { $0 == " " || $0 == "\t" }
                    .prefix { $0 == ends.marker }
                let breaks = document.lines[last].location == end && line.fence == nil
                after = (breaks ? "" : lineEnding(in: document)) + fence
            }
        } else if let ends, document.lines[last].fence == .closing, end > document.lines[last].location {
            end = max(start, NSMaxRange(ends.range))
        } else if let ends, document.lines[last].fence == .closing, start <= ends.range.location {
            end = NSMaxRange(ends.range)
        }
        return (NSRange(location: start, length: end - start), before, after)
    }

    private static let nothing = Result(edit: nil, typingStyles: nil)

    private static func edit(_ range: NSRange, _ replacement: String, caret: Int) -> Result {
        Result(edit: MarkdownEdit(range: range, replacement: replacement, caret: caret), typingStyles: nil)
    }

    private static func moveCursor(to offset: Int) -> Result {
        edit(NSRange(location: offset, length: 0), "", caret: offset)
    }

    private static func lineEnding(in document: FormattedDocument) -> String {
        document.lines.first.map(\.ending).flatMap { $0.isEmpty ? nil : $0 } ?? "\n"
    }

    private static func block(at line: Int, in document: FormattedDocument) -> FormattedCodeBlock? {
        document.codeBlocks.first { $0.firstLine <= line && line <= $0.lastLine }
    }

    /// Where the cursor goes to be at the end of a block's code.
    private static func codeEnd(_ block: FormattedCodeBlock, in document: FormattedDocument) -> Int {
        document.lines[block.body.last ?? block.firstLine].end
    }

    private static func isBlank(_ block: FormattedCodeBlock, in document: FormattedDocument) -> Bool {
        document.lines[block.body].allSatisfy { line in
            document.text.substring(with: NSRange(location: line.location, length: line.end - line.location))
                .allSatisfy(\.isWhitespace)
        }
    }

    // MARK: Typing

    /// The third backtick opens a block that is already closed, so the text below stays as it is.
    /// At the end of the code, it leaves the block.
    private static func typedFence(
        _ typed: String, at offset: Int, line index: Int, in document: FormattedDocument
    ) -> Result? {
        guard typed == "`" || typed == "~" else { return nil }
        let line = document.lines[index]
        guard offset == line.end else { return nil }
        let text = document.text.substring(with: NSRange(location: line.location, length: line.end - line.location))
        guard text.drop(while: { $0 == " " || $0 == "\t" }) == typed + typed else { return nil }
        guard let block = block(at: index, in: document) else {
            guard !line.isLiteral else { return nil }
            let newline = line.ending.isEmpty ? lineEnding(in: document) : line.ending
            return edit(
                NSRange(location: offset, length: 0), typed + newline + newline + String(repeating: typed, count: 3),
                caret: offset + 1
            )
        }
        guard let closing = block.closing, index == block.lastLine - 1, String(block.marker) == typed,
              document.text.substring(with: closing).filter({ $0 == block.marker }).count == 3 else { return nil }
        let removed = closing.location - line.location
        let after = block.lastLine + 1 < document.lines.count
            ? document.restingOffset(document.lines[block.lastLine + 1].location) : NSMaxRange(closing)
        return edit(NSRange(location: line.location, length: removed), "", caret: after - removed)
    }

    private static func insertion(
        _ text: String, at offset: Int, line index: Int, in document: FormattedDocument
    ) -> Result? {
        let line = document.lines[index]
        guard let fence = line.fence, let block = block(at: index, in: document) else { return nil }
        let isBreak = text.utf16.count <= 2 && !text.isEmpty && text.utf16.allSatisfy(FormattedDocument.isLineBreak)
        let newline = lineEnding(in: document)
        if fence == .closing {
            // The cursor is only here when the text ends with the block. What is typed goes under it.
            let inserted = isBreak ? text : newline + text
            return edit(NSRange(location: line.end, length: 0), inserted, caret: line.end + inserted.utf16.count)
        }
        guard isBreak else { return text.contains(block.marker) ? nothing : nil }
        if block.closing == nil, block.body.isEmpty {
            let fence = document.text.substring(with: block.opening).trimmingCharacters(in: .whitespaces)
                .prefix { $0 == block.marker }
            return edit(NSRange(location: line.end, length: 0), text + text + fence, caret: line.end + text.utf16.count)
        }
        if let first = block.body.first, document.lines[first].location == document.lines[first].end {
            return moveCursor(to: document.lines[first].location)
        }
        if offset <= line.contentStart, !isBlank(block, in: document) {
            // As with a heading, Return at the very start makes room above.
            return edit(
                NSRange(location: line.location, length: 0), text, caret: line.contentStart + text.utf16.count
            )
        }
        return edit(NSRange(location: line.end, length: 0), text, caret: line.end + text.utf16.count)
    }

    // MARK: Deleting at the cursor

    private static func backspace(at cursor: Int, in document: FormattedDocument) -> Result? {
        let index = document.lineIndex(at: cursor)
        let line = document.lines[index]
        if line.fence == .closing, let block = block(at: index, in: document) {
            return moveCursor(to: codeEnd(block, in: document))
        }
        guard FormattedDocument.unitIndex(at: cursor, in: document.units(of: line)) == 0 else { return nil }
        if line.fence == .opening, let block = block(at: index, in: document) {
            // Like a heading, the block goes and its text stays.
            let code = block.body.isEmpty || isBlank(block, in: document) ? "" : document.text.substring(with: NSRange(
                location: document.lines[block.body.lowerBound].location,
                length: codeEnd(block, in: document) - document.lines[block.body.lowerBound].location
            ))
            return edit(block.range, code, caret: block.range.location)
        }
        // A heading, quote or list loses its own symbols first.
        guard index > 0, !line.hasPrefix else { return nil }
        let previous = document.lines[index - 1]
        if document.rules.contains(where: { $0.location == previous.location }) {
            return edit(
                NSRange(location: previous.location, length: line.location - previous.location), "",
                caret: previous.location
            )
        }
        guard previous.fence != nil, let block = block(at: index - 1, in: document) else { return nil }
        if previous.fence == .opening {
            return isBlank(block, in: document)
                ? edit(block.range, "", caret: block.range.location) : moveCursor(to: previous.end)
        }
        let end = codeEnd(block, in: document)
        guard line.location == line.end else { return moveCursor(to: end) }
        return edit(NSRange(location: previous.end, length: line.location - previous.end), "", caret: end)
    }

    private static func forwardDelete(at cursor: Int, in document: FormattedDocument) -> Result? {
        let index = document.lineIndex(at: cursor)
        let line = document.lines[index]
        let units = document.units(of: line)
        guard index + 1 < document.lines.count,
              FormattedDocument.unitIndex(at: cursor, in: units) == units.count else { return nil }
        let next = document.lines[index + 1]
        // An empty line can go without touching the block under it.
        if next.fence == .opening, line.location == line.end { return nil }
        return line.fence != nil || next.fence != nil ? nothing : nil
    }

    // MARK: Deleting and replacing selections

    /// Takes what is selected on both sides of a fence and leaves the fence. A block that is
    /// selected from end to end goes whole.
    private static func aroundFences(
        _ range: NSRange, with replacement: String, in document: FormattedDocument
    ) -> Result? {
        var start = range.location
        let end = NSMaxRange(range)
        var kept: [NSRange] = []
        // Nothing may share a line with a closing fence.
        let typesAfterBlock = !replacement.isEmpty && document.lines[document.lineIndex(at: start)].fence == .closing
        for block in document.codeBlocks where block.range.location <= end && NSMaxRange(block.range) >= start {
            let opening = document.lines[block.firstLine]
            if start <= opening.contentStart, end >= NSMaxRange(block.range), block.closing != nil || start <= opening.location {
                start = min(start, opening.location)
                continue
            }
            for index in [block.firstLine, block.lastLine] {
                let line = document.lines[index]
                guard line.fence != nil, line.location <= end, line.end >= start else { continue }
                if start > line.location {
                    // Starts in the language, or after the closing fence: only the line break stays.
                    if end >= line.next, line.next > line.end {
                        kept.append(NSRange(location: line.end, length: line.next - line.end))
                    }
                    continue
                }
                let first = document.lineIndex(at: start)
                // Lines that go whole take their line break along, but code keeps a line to type on.
                let startsLine = if let previous = kept.last {
                    NSMaxRange(previous) == line.location || !typesAfterBlock
                } else {
                    document.lines[first].location == start && replacement.isEmpty
                        && (first == 0 || document.lines[first - 1].fence != .opening)
                }
                let from = startsLine || index == first ? line.location : document.lines[index - 1].end
                let to = end >= line.next ? line.next : min(end, line.contentStart)
                if to > from { kept.append(NSRange(location: from, length: to - from)) }
            }
        }
        guard !kept.isEmpty || start != range.location else { return nil }

        var parts: [NSRange] = []
        var offset = start
        for fence in kept {
            parts.append(NSRange(location: offset, length: max(0, fence.location - offset)))
            offset = max(offset, NSMaxRange(fence))
        }
        parts.append(NSRange(location: offset, length: max(0, end - offset)))

        // Typing over a selection that starts at a fence goes on a line of its own.
        let target = typesAfterBlock ? 1 : 0
        let startsAtFence = !typesAfterBlock && !replacement.isEmpty && kept.first?.location == start
            && document.lines[document.lineIndex(at: start)].location == start
        // From the last part to the first, so that the places of the others hold.
        var source = document.source
        var caret = start
        // Nor may what is typed between two blocks share a line with the second.
        let below = document.lines[document.lineIndex(at: NSMaxRange(parts[target]))]
        let needsBreak = startsAtFence
            || typesAfterBlock && below.fence == .opening && below.location == NSMaxRange(parts[target])
        for (index, part) in parts.enumerated().reversed() {
            let text = index != target ? "" : needsBreak ? replacement + lineEnding(in: document) : replacement
            guard part.length > 0 || !text.isEmpty else { continue }
            let plain = MarkdownEdit(range: part, replacement: text, caret: part.location + text.utf16.count)
            let step = needsBreak && index == target
                ? plain : replaceVisible(part, with: text, in: FormattedDocument(source))?.edit ?? plain
            source = (source as NSString).replacingCharacters(in: step.range, with: step.replacement)
            if index == target { caret = needsBreak ? part.location + replacement.utf16.count : step.selection.location }
        }
        return Result(
            edit: smallest(from: document.source, to: source, selection: NSRange(location: caret, length: 0)),
            typingStyles: nil
        )
    }
}
