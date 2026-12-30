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
        let localLine = (source as NSString).lineRange(for: NSRange(location: range.location, length: 0))
        let column = range.location - localLine.location
        let prefix = (source as NSString).substring(with: NSRange(location: localLine.location, length: column))
        let body = prefix.drop(while: { $0 == " " || $0 == "\t" })
        guard replacement.contains(where: \.isNewline) || source[replaced].contains(where: \.isNewline)
            || (body.count <= 11 && !body.contains(where: { $0.isLetter })) else { return nil }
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
    let all = WritingSourceLine.read(source)
    guard !all.isEmpty else { return nil }
    let selStart = selection.location
    if selection.length == 0 {
        var low = 0
        var high = all.count
        while low < high {
            let mid = low + (high - low) / 2
            if all[mid].location <= selStart {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let idx = low - 1
        guard idx >= 0, selStart <= all[idx].end else { return nil }
        return [all[idx]]
    }

    let selEnd = NSMaxRange(selection)
    // First line whose `end >= selStart`
    var low = 0
    var high = all.count
    while low < high {
        let mid = low + (high - low) / 2
        if all[mid].end < selStart {
            low = mid + 1
        } else {
            high = mid
        }
    }
    let firstIdx = low
    guard firstIdx < all.count, all[firstIdx].location < selEnd else { return nil }
    var lastIdx = firstIdx
    while lastIdx + 1 < all.count && all[lastIdx + 1].location < selEnd {
        lastIdx += 1
    }
    return Array(all[firstIdx...lastIdx])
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

    init?(_ line: WritingSourceLine, indentation: Substring) {
        let body = line.text.dropFirst(indentation.count)
        let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
        let suffix = body.dropFirst(digits.count)
        guard (1...9).contains(digits.count), let ordinal = Int(digits),
              let delimiter = suffix.first, delimiter == "." || delimiter == ")",
              let space = suffix.dropFirst().first, space == " " || space == "\t" else { return nil }
        self.style = Style(indentation: String(indentation), delimiter: delimiter)
        self.ordinal = ordinal
        self.range = NSRange(location: line.location + indentation.utf16.count, length: digits.count)
    }
}

private func orderedBlocks(_ source: String) -> [[OrderedMarker]] {
    var blocks: [[OrderedMarker]] = []
    var active: [(indent: Int, block: Int)] = []
    for line in WritingSourceLine.read(source) {
        let indentation = line.text.prefix(while: { $0 == " " || $0 == "\t" })
        let columns = indentation.reduce(0) { $1 == "\t" ? ($0 / 4 + 1) * 4 : $0 + 1 }
        if line.isFenced {
            // An indented fence can be content within a list item.
            while let last = active.last, last.indent >= columns { active.removeLast() }
            continue
        }
        if indentation.count == line.text.count {
            active.removeAll()
            continue
        }
        while let last = active.last, last.indent > columns { active.removeLast() }
        guard let marker = OrderedMarker(line, indentation: indentation) else {
            if active.last?.indent == columns { active.removeLast() }
            continue
        }
        if let last = active.last, last.indent == columns {
            if blocks[last.block][0].style == marker.style {
                blocks[last.block].append(marker)
                continue
            }
            active.removeLast()
        }
        // A top-level item cannot start inside an indented code block.
        guard columns < 4 || !active.isEmpty else { continue }
        active.append((columns, blocks.count))
        blocks.append([marker])
    }
    return blocks
}
