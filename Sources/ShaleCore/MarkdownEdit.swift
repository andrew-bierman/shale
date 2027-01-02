import Foundation

/// A single native edit and the UTF-16 selection that follows it.
public struct MarkdownEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    public let selection: NSRange
    public let fallsThrough: Bool

    public init(range: NSRange, replacement: String, caret: Int, fallsThrough: Bool = false) {
        self.range = range
        self.replacement = replacement
        self.selection = NSRange(location: caret, length: 0)
        self.fallsThrough = fallsThrough
    }

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
        fallsThrough = false
    }

    public func applying(to source: String) -> String? {
        guard let range = source.editorRange(range) else { return nil }
        return source.replacingCharacters(in: range, with: replacement)
    }

    static func selectionOnly(from position: Int, to caret: Int, fallsThrough: Bool = false) -> Self {
        Self(range: NSRange(location: position, length: 0), replacement: "", caret: caret, fallsThrough: fallsThrough)
    }
}

public enum MarkdownWritingTools {
    public static func typePair(in source: String, selection: NSRange, input: String) -> MarkdownEdit? {
        guard selection.length == 0, input.utf8.count == 1, let byte = input.utf8.first else { return nil }
        let closer: Character?
        let isClosing: Bool
        switch byte {
        case UInt8(ascii: "("): closer = ")"; isClosing = false
        case UInt8(ascii: "["): closer = "]"; isClosing = false
        case UInt8(ascii: "{"): closer = "}"; isClosing = false
        case UInt8(ascii: "\""): closer = "\""; isClosing = true
        case UInt8(ascii: "'"): closer = "'"; isClosing = true
        case UInt8(ascii: ")"), UInt8(ascii: "]"), UInt8(ascii: "}"): closer = nil; isClosing = true
        default: return nil
        }

        guard let caret = source.editorRange(selection)?.lowerBound,
              !source.isMarkdownEscaped(at: caret) else { return nil }

        let key = Character(UnicodeScalar(byte))
        if isClosing, caret < source.endIndex, source[caret] == key {
            return .selectionOnly(from: selection.location, to: selection.location + 1)
        }
        guard let closer else { return nil }
        if key == closer {
            if caret > source.startIndex {
                let preceding = source[source.index(before: caret)]
                if preceding.isLetter || preceding.isNumber || preceding == "_" { return nil }
            }
            if caret < source.endIndex {
                let following = source[caret]
                if following.isLetter || following.isNumber || following == "_" { return nil }
            }
        }
        return MarkdownEdit(range: selection, replacement: input + String(closer),
                            caret: selection.location + 1)
    }

    public static func renumberList(in source: String, range: NSRange, replacement: String) -> MarkdownEdit? {
        guard let replaced = source.editorRange(range) else { return nil }
        // Ordinary body typing does not need to scan both copies of the document.
        if !containsNewlineBytes(replacement[...]) && !containsNewlineBytes(source[replaced]) {
            let prefix = linePrefix(in: source, upTo: replaced.lowerBound)
            let body = prefix.drop(while: { $0 == " " || $0 == "\t" })
            guard body.count <= 11 && !body.contains(where: { $0.isLetter }) else { return nil }
        }
        let candidate = source.replacingCharacters(in: replaced, with: replacement)
        let oldBlocks = orderedBlocks(source)
        let newBlocks = orderedBlocks(candidate)
        let delta = replacement.utf16.count - range.length
        let editEnd = range.location + replacement.utf16.count

        // Match unchanged marker locations across the edit. A genuine insertion or
        // removal changes the sibling count and leaves at least one shared marker.
        var newBlockIndexByLocation: [Int: Int] = [:]
        for (index, block) in newBlocks.enumerated() {
            for marker in block { newBlockIndexByLocation[marker.range.location] = index }
        }
        var oldBlocksByNewIndex: [Int: [[OrderedMarker]]] = [:]
        for old in oldBlocks {
            guard let oldStyle = old.first?.style else { continue }
            var survivorCount = 0
            var matchedIndex: Int?
            var matchedStyleCount = 0
            var ambiguous = false
            for marker in old {
                let shiftedLocation: Int
                if NSMaxRange(marker.range) <= range.location {
                    shiftedLocation = marker.range.location
                } else if marker.range.location >= NSMaxRange(range) {
                    shiftedLocation = marker.range.location + delta
                } else {
                    continue
                }
                survivorCount += 1
                guard let candidateIndex = newBlockIndexByLocation[shiftedLocation] else { continue }
                guard newBlocks[candidateIndex].first?.style == oldStyle else { continue }
                if let existing = matchedIndex {
                    if existing != candidateIndex {
                        ambiguous = true
                        break
                    }
                } else {
                    matchedIndex = candidateIndex
                }
                matchedStyleCount += 1
            }
            guard survivorCount > 0 else { continue }
            // An edit dividing one existing list into separate blocks is ambiguous.
            guard !ambiguous else { return nil }
            guard let index = matchedIndex else { continue }
            guard matchedStyleCount == survivorCount else { return nil }
            oldBlocksByNewIndex[index, default: []].append(old)
        }
        let changedIndices = oldBlocksByNewIndex.keys.filter { index in
            let oldCount = oldBlocksByNewIndex[index, default: []].reduce(0) { $0 + $1.count }
            return newBlocks[index].count != oldCount
        }
        guard changedIndices.count == 1, let index = changedIndices.first,
              let startOrdinal = oldBlocksByNewIndex[index]?.first?.first?.ordinal else { return nil }

        var corrections: [(range: NSRange, text: String)] = []
        for (index, marker) in newBlocks[index].enumerated() {
            let ordinal = startOrdinal + index
            guard ordinal <= 999_999_999 else { return nil }
            if marker.ordinal != ordinal { corrections.append((marker.range, String(ordinal))) }
        }
        guard !corrections.isEmpty else { return nil }
        let start = min(range.location, corrections[0].range.location)
        let finish = max(editEnd, NSMaxRange(corrections[corrections.count - 1].range))
        let corrected = NSMutableString(string: candidate)
        var caret = editEnd
        for correction in corrections.reversed() {
            let end = NSMaxRange(correction.range)
            let width = correction.text.utf16.count
            if editEnd >= end {
                caret += width - correction.range.length
            } else if editEnd > correction.range.location {
                caret += min(editEnd - correction.range.location, width) - (editEnd - correction.range.location)
            }
            corrected.replaceCharacters(in: correction.range, with: correction.text)
        }
        let shift = corrections.reduce(0) { $0 + $1.text.utf16.count - $1.range.length }
        return MarkdownEdit(range: NSRange(location: start, length: finish - delta - start),
                            replacement: corrected.substring(with: NSRange(location: start, length: finish + shift - start)),
                            caret: caret)
    }

    /// Indents list items overlapping `selection` by `spaces` spaces.
    public static func indentList(in source: String, selection: NSRange, spaces: Int = 2) -> MarkdownEdit? {
        guard spaces > 0, let lines = overlappingLines(in: source, selection: selection),
              lines.contains(where: isListLine) else { return nil }
        let pad = String(repeating: " ", count: spaces)
        let firstLoc = lines[0].location
        let lastEnd = lines[lines.count - 1].end
        var replacement = ""
        replacement.reserveCapacity((lastEnd - firstLoc) + lines.count * spaces)
        for (idx, line) in lines.enumerated() {
            if !line.text.isEmpty {
                replacement += pad
                replacement += line.text
            }
            if idx < lines.count - 1 { replacement += line.ending }
        }
        let caret: Int
        if selection.length == 0 {
            caret = lines[0].text.isEmpty ? selection.location : selection.location + spaces
        } else {
            caret = firstLoc + replacement.utf16.count
        }
        return MarkdownEdit(range: NSRange(location: firstLoc, length: lastEnd - firstLoc),
                            replacement: replacement, caret: caret)
    }

    /// Outdents list items overlapping `selection` by up to `spaces` spaces (or one tab).
    public static func outdentList(in source: String, selection: NSRange, spaces: Int = 2) -> MarkdownEdit? {
        guard spaces > 0, let lines = overlappingLines(in: source, selection: selection),
              lines.contains(where: isListLine) else { return nil }
        let firstLoc = lines[0].location
        let lastEnd = lines[lines.count - 1].end
        var replacement = ""
        replacement.reserveCapacity(lastEnd - firstLoc)
        var changed = false
        var firstRemoved = 0
        for (idx, line) in lines.enumerated() {
            let removed = leadingIndentCount(line.text, maxSpaces: spaces)
            if removed > 0 { changed = true }
            if idx == 0 { firstRemoved = removed }
            replacement.append(contentsOf: line.text.dropFirst(removed))
            if idx < lines.count - 1 { replacement += line.ending }
        }
        guard changed else { return nil }
        let caret: Int
        if selection.length == 0 {
            caret = max(firstLoc, selection.location - firstRemoved)
        } else {
            caret = firstLoc + replacement.utf16.count
        }
        return MarkdownEdit(range: NSRange(location: firstLoc, length: lastEnd - firstLoc),
                            replacement: replacement, caret: caret)
    }

    /// Toggles GFM task list checkboxes (`[ ]` <-> `[x]`) on lines overlapping `selection`.
    public static func toggleTask(in source: String, selection: NSRange) -> MarkdownEdit? {
        guard let lines = overlappingLines(in: source, selection: selection) else { return nil }
        let firstLoc = lines[0].location
        let lastEnd = lines[lines.count - 1].end
        var replacement = ""
        var toggled = false
        for (idx, line) in lines.enumerated() {
            if let updated = togglingTaskLine(line) {
                replacement += updated
                toggled = true
            } else {
                replacement += line.text
            }
            if idx < lines.count - 1 { replacement += line.ending }
        }
        guard toggled else { return nil }
        let caret = selection.length == 0 ? selection.location : firstLoc + replacement.utf16.count
        return MarkdownEdit(range: NSRange(location: firstLoc, length: lastEnd - firstLoc),
                            replacement: replacement, caret: caret)
    }

    /// Inserts a GitHub-style alert callout (`> [!NOTE]`, etc.) at `selection`, wrapping any selected text.
    public static func insertCallout(_ kind: AlertKind, in source: String, selection: NSRange) -> MarkdownEdit? {
        guard let range = source.editorRange(selection) else { return nil }
        let nl = containsCRLFBytes(source) ? "\r\n" : "\n"
        let header = "> [!\(kind.rawValue)]"
        let needsLeadingNewline = selection.location > 0 && {
            let prev = source.index(before: range.lowerBound)
            return !source[prev].isNewline
        }()
        let prefix = needsLeadingNewline ? nl : ""
        if selection.length > 0 {
            let selected = String(source[range])
            let bodyLines = selected.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { "> \($0)" }
                .joined(separator: nl)
            let replacement = prefix + header + nl + bodyLines
            return MarkdownEdit(range: selection, replacement: replacement,
                                caret: selection.location + replacement.utf16.count)
        }
        let replacement = prefix + header + nl + "> "
        return MarkdownEdit(range: selection, replacement: replacement,
                            caret: selection.location + replacement.utf16.count)
    }

    /// Converts overlapping lines between unordered (`- `) and ordered (`1. `) lists,
    /// or turns plain non-empty lines into a bullet list when no list marker is present.
    public static func toggleListType(in source: String, selection: NSRange) -> MarkdownEdit? {
        guard let lines = overlappingLines(in: source, selection: selection) else { return nil }
        let nonFenced = lines.filter { !$0.isFenced }
        guard !nonFenced.isEmpty else { return nil }

        let hasUnordered = nonFenced.contains { parseUnorderedPrefix($0.text) != nil }
        let hasOrdered = nonFenced.contains { parseOrderedPrefix($0.text) != nil }

        let firstLoc = lines[0].location
        let lastEnd = lines[lines.count - 1].end
        var replacement = ""
        replacement.reserveCapacity(lastEnd - firstLoc + lines.count * 4)
        var changed = false
        var nextOrdinal = 1

        for (idx, line) in lines.enumerated() {
            if line.isFenced || line.text.trimmingCharacters(in: .whitespaces).isEmpty {
                replacement += line.text
            } else if hasUnordered {
                if let match = parseUnorderedPrefix(line.text) {
                    replacement += match.indent + "\(nextOrdinal). " + match.body
                    nextOrdinal += 1
                    changed = true
                } else {
                    replacement += line.text
                }
            } else if hasOrdered {
                if let match = parseOrderedPrefix(line.text) {
                    replacement += match.indent + "- " + match.body
                    changed = true
                } else {
                    replacement += line.text
                }
            } else {
                let indent = line.text.prefix(while: { $0 == " " || $0 == "\t" })
                let body = line.text.dropFirst(indent.count)
                replacement += String(indent) + "- " + String(body)
                changed = true
            }
            if idx < lines.count - 1 { replacement += line.ending }
        }
        guard changed else { return nil }
        let caret = firstLoc + replacement.utf16.count
        return MarkdownEdit(range: NSRange(location: firstLoc, length: lastEnd - firstLoc),
                            replacement: replacement, caret: caret)
    }

    /// Moves the active list line up (`direction < 0`) or down (`direction > 0`), swapping with its neighbor.
    public static func moveListItem(in source: String, selection: NSRange, direction: Int) -> MarkdownEdit? {
        guard direction != 0, source.editorRange(selection) != nil else { return nil }
        let allLines = WritingSourceLine.read(source)
        guard let activeIndex = allLines.firstIndex(where: {
            selection.location >= $0.location && selection.location <= $0.end
        }) else { return nil }
        let activeLine = allLines[activeIndex]
        guard isListLine(activeLine) else { return nil }

        let swapIndex = direction < 0 ? activeIndex - 1 : activeIndex + 1
        guard allLines.indices.contains(swapIndex) else { return nil }
        let neighborLine = allLines[swapIndex]
        guard isListLine(neighborLine) else { return nil }

        let upperIndex = min(activeIndex, swapIndex)
        let lowerIndex = max(activeIndex, swapIndex)
        let upper = allLines[upperIndex]
        let lower = allLines[lowerIndex]
        let caretOffsetInLine = max(0, selection.location - activeLine.location)

        let replacement: String
        let newCaret: Int
        if direction < 0 {
            // Active line moves into upper slot.
            replacement = activeLine.text + upper.ending + neighborLine.text
            newCaret = upper.location + min(caretOffsetInLine, activeLine.text.utf16.count)
        } else {
            // Neighbor moves up, active line moves into lower slot.
            replacement = neighborLine.text + upper.ending + activeLine.text
            let lowerStart = upper.location + neighborLine.text.utf16.count + upper.ending.utf16.count
            newCaret = lowerStart + min(caretOffsetInLine, activeLine.text.utf16.count)
        }
        let span = NSRange(location: upper.location, length: lower.end - upper.location)
        return MarkdownEdit(range: span, replacement: replacement, caret: newCaret)
    }

    /// Explicitly renumbers the ordered list block containing `selection.location`.
    public static func renumberListAtSelection(in source: String, selection: NSRange) -> MarkdownEdit? {
        guard source.editorRange(selection) != nil else { return nil }
        let blocks = orderedBlocks(source)
        guard !blocks.isEmpty else { return nil }

        let lines = WritingSourceLine.read(source)
        guard let activeLine = lines.first(where: {
            selection.location >= $0.location && selection.location <= $0.end
        }) else { return nil }

        guard let block = blocks.first(where: { markers in
            markers.contains { marker in
                marker.range.location >= activeLine.location && marker.range.location <= activeLine.end
            }
        }) else { return nil }

        let startOrdinal = max(1, block[0].ordinal)
        var corrections: [(range: NSRange, text: String)] = []
        for (idx, marker) in block.enumerated() {
            let expected = startOrdinal + idx
            if marker.ordinal != expected {
                corrections.append((marker.range, String(expected)))
            }
        }
        guard !corrections.isEmpty else { return nil }

        let start = corrections[0].range.location
        let end = NSMaxRange(corrections[corrections.count - 1].range)
        let mutable = NSMutableString(string: source)
        var caret = selection.location
        for correction in corrections.reversed() {
            let corrEnd = NSMaxRange(correction.range)
            let delta = correction.text.utf16.count - correction.range.length
            if caret >= corrEnd {
                caret += delta
            }
            mutable.replaceCharacters(in: correction.range, with: correction.text)
        }
        let totalShift = corrections.reduce(0) { $0 + $1.text.utf16.count - $1.range.length }
        return MarkdownEdit(
            range: NSRange(location: start, length: end - start),
            replacement: mutable.substring(with: NSRange(location: start, length: (end - start) + totalShift)),
            caret: caret
        )
    }
}

private func parseUnorderedPrefix(_ text: String) -> (indent: String, body: String)? {
    let indent = text.prefix(while: { $0 == " " || $0 == "\t" })
    let afterIndent = text.dropFirst(indent.count)
    guard let bullet = afterIndent.first, bullet == "-" || bullet == "*" || bullet == "+" else { return nil }
    let afterBullet = afterIndent.dropFirst()
    guard let sep = afterBullet.first, sep == " " || sep == "\t" else { return nil }
    let body = afterBullet.dropFirst()
    // Leave GFM task list items untouched so checkboxes are not lost.
    if body.hasPrefix("[ ] ") || body.hasPrefix("[x] ") || body.hasPrefix("[X] ") { return nil }
    return (String(indent), String(body))
}

private func parseOrderedPrefix(_ text: String) -> (indent: String, body: String)? {
    let indent = text.prefix(while: { $0 == " " || $0 == "\t" })
    let afterIndent = text.dropFirst(indent.count)
    let digits = afterIndent.prefix(while: { $0.isASCII && $0.isNumber })
    guard (1...9).contains(digits.count) else { return nil }
    let afterDigits = afterIndent.dropFirst(digits.count)
    guard let delim = afterDigits.first, delim == "." || delim == ")" else { return nil }
    let afterDelim = afterDigits.dropFirst()
    guard let sep = afterDelim.first, sep == " " || sep == "\t" else { return nil }
    return (String(indent), String(afterDelim.dropFirst()))
}

private func containsNewlineBytes(_ slice: Substring) -> Bool {
    let utf8 = slice.utf8
    var idx = utf8.startIndex
    while idx < utf8.endIndex {
        let byte = utf8[idx]
        if byte == 0x0A || byte == 0x0D || byte == 0x0B || byte == 0x0C {
            return true
        }
        if byte == 0xC2 {
            let next = utf8.index(after: idx)
            if next < utf8.endIndex && utf8[next] == 0x85 {
                return true
            }
        } else if byte == 0xE2 {
            let b1 = utf8.index(after: idx)
            if b1 < utf8.endIndex && utf8[b1] == 0x80 {
                let b2 = utf8.index(after: b1)
                if b2 < utf8.endIndex && (utf8[b2] == 0xA8 || utf8[b2] == 0xA9) {
                    return true
                }
            }
        }
        idx = utf8.index(after: idx)
    }
    return false
}

/// Returns the zero-copy slice from the start of the line containing `index` up to `index`,
/// matching `NSString.lineRange(for:)` line breaks without bridging to `NSString`.
private func linePrefix(in source: String, upTo index: String.Index) -> Substring {
    let utf8 = source.utf8
    var cursor = index
    while cursor > utf8.startIndex {
        let prev = utf8.index(before: cursor)
        let byte = utf8[prev]
        if byte == 0x0A || byte == 0x0D {
            return source[cursor..<index]
        }
        if byte == 0x85 && prev > utf8.startIndex {
            let b0 = utf8.index(before: prev)
            if utf8[b0] == 0xC2 {
                return source[cursor..<index]
            }
        } else if (byte == 0xA8 || byte == 0xA9) && prev > utf8.startIndex {
            let b1 = utf8.index(before: prev)
            if utf8[b1] == 0x80 && b1 > utf8.startIndex {
                let b0 = utf8.index(before: b1)
                if utf8[b0] == 0xE2 {
                    return source[cursor..<index]
                }
            }
        }
        cursor = prev
    }
    return source[utf8.startIndex..<index]
}

private func containsCRLFBytes(_ source: String) -> Bool {
    var sawCR = false
    for byte in source.utf8 {
        if byte == 0x0A && sawCR { return true }
        sawCR = byte == 0x0D
    }
    return false
}

private func overlappingLines(in source: String, selection: NSRange) -> [WritingSourceLine]? {
    guard source.editorRange(selection) != nil else { return nil }
    let selStart = selection.location
    if selection.length == 0 {
        var matched: WritingSourceLine?
        WritingSourceLine.forEach(in: source) { content, location, ending, isFenced in
            if location > selStart { return false }
            let end = location + content.utf16.count
            if selStart <= end {
                matched = WritingSourceLine(
                    text: String(content),
                    location: location,
                    ending: String(ending),
                    isFenced: isFenced
                )
                return false
            }
            return true
        }
        return matched.map { [$0] }
    }

    let selEnd = NSMaxRange(selection)
    var matched: [WritingSourceLine] = []
    WritingSourceLine.forEach(in: source) { content, location, ending, isFenced in
        if location >= selEnd { return false }
        let end = location + content.utf16.count
        if end >= selStart {
            matched.append(WritingSourceLine(
                text: String(content),
                location: location,
                ending: String(ending),
                isFenced: isFenced
            ))
        }
        return true
    }
    return matched.isEmpty ? nil : matched
}

private func isListLine(_ line: WritingSourceLine) -> Bool {
    guard !line.isFenced else { return false }
    let trimmed = line.text.drop(while: { $0 == " " || $0 == "\t" })
    if let first = trimmed.first, first == "-" || first == "*" || first == "+" {
        let after = trimmed.dropFirst()
        return after.first == " " || after.first == "\t"
    }
    let digits = trimmed.prefix(while: { $0.isASCII && $0.isNumber })
    guard (1...9).contains(digits.count) else { return false }
    let afterDigits = trimmed.dropFirst(digits.count)
    guard let delim = afterDigits.first, delim == "." || delim == ")" else { return false }
    let afterDelim = afterDigits.dropFirst()
    return afterDelim.first == " " || afterDelim.first == "\t"
}

private func leadingIndentCount(_ text: String, maxSpaces: Int) -> Int {
    if text.first == "\t" { return 1 }
    var count = 0
    for ch in text {
        if ch == " " && count < maxSpaces { count += 1 }
        else { break }
    }
    return count
}

private func togglingTaskLine(_ line: WritingSourceLine) -> String? {
    guard !line.isFenced else { return nil }
    let indent = line.text.prefix(while: { $0 == " " || $0 == "\t" })
    let afterIndent = line.text.dropFirst(indent.count)
    guard let bullet = afterIndent.first, bullet == "-" || bullet == "*" || bullet == "+" else { return nil }
    let afterBullet = afterIndent.dropFirst()
    guard afterBullet.first == " " || afterBullet.first == "\t" else { return nil }
    let afterSpace = afterBullet.dropFirst()
    guard afterSpace.hasPrefix("[") else { return nil }
    let boxStart = afterSpace.index(after: afterSpace.startIndex)
    guard boxStart < afterSpace.endIndex else { return nil }
    let state = afterSpace[boxStart]
    guard state == " " || state == "x" || state == "X" else { return nil }
    let closeBracket = afterSpace.index(after: boxStart)
    guard closeBracket < afterSpace.endIndex, afterSpace[closeBracket] == "]" else { return nil }
    let afterBox = afterSpace.index(after: closeBracket)
    guard afterBox < afterSpace.endIndex, afterSpace[afterBox] == " " || afterSpace[afterBox] == "\t" else { return nil }
    let nextState = state == " " ? "x" : " "
    return String(line.text[..<boxStart]) + nextState + String(line.text[closeBracket...])
}

private struct OrderedMarker {
    struct Style: Equatable {
        let indentation: String
        let delimiter: Character
    }

    let style: Style
    let range: NSRange
    let ordinal: Int

    init?(_ content: Substring, location: Int, indentation: Substring) {
        let body = content[indentation.endIndex...]
        let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
        let suffix = body[digits.endIndex...]
        guard (1...9).contains(digits.count), let ordinal = Int(digits),
              let delimiter = suffix.first, delimiter == "." || delimiter == ")",
              let space = suffix.dropFirst().first, space == " " || space == "\t" else { return nil }
        self.style = Style(indentation: String(indentation), delimiter: delimiter)
        self.ordinal = ordinal
        self.range = NSRange(location: location + indentation.utf16.count, length: digits.count)
    }
}

private func orderedBlocks(_ source: String) -> [[OrderedMarker]] {
    var blocks: [[OrderedMarker]] = []
    var active: [(indent: Int, block: Int)] = []
    WritingSourceLine.forEach(in: source) { content, location, _, isFenced in
        let bytes = content.utf8
        var indentEnd = bytes.startIndex
        var columns = 0
        while indentEnd < bytes.endIndex {
            let b = bytes[indentEnd]
            if b == 0x20 {
                columns += 1
                indentEnd = bytes.index(after: indentEnd)
            } else if b == 0x09 {
                columns = (columns / 4 + 1) * 4
                indentEnd = bytes.index(after: indentEnd)
            } else {
                break
            }
        }
        if isFenced {
            // An indented fence can be content within a list item.
            while let last = active.last, last.indent >= columns { active.removeLast() }
            return true
        }
        if indentEnd == bytes.endIndex {
            active.removeAll()
            return true
        }
        while let last = active.last, last.indent > columns { active.removeLast() }
        // Fast reject lines that cannot begin an ordered list marker (`0`–`9`).
        let firstBodyByte = bytes[indentEnd]
        guard firstBodyByte >= 0x30 && firstBodyByte <= 0x39,
              let marker = OrderedMarker(content, location: location, indentation: content[..<indentEnd]) else {
            if active.last?.indent == columns { active.removeLast() }
            return true
        }
        if let last = active.last, last.indent == columns {
            if blocks[last.block][0].style == marker.style {
                blocks[last.block].append(marker)
                return true
            }
            active.removeLast()
        }
        // A top-level item cannot start inside an indented code block.
        guard columns < 4 || !active.isEmpty else { return true }
        active.append((columns, blocks.count))
        blocks.append([marker])
        return true
    }
    return blocks
}
