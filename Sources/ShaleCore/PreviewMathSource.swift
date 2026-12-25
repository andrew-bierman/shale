import Foundation
internal import Markdown

/// Mask TeX before Markdown interprets its emphasis and escapes, keeping a map
/// back to the unmodified UTF-8 source for literal fallbacks and task markers.
struct PreviewMathSource: Sendable {
    struct Edit: Sendable {
        let range: Range<Int>
        let body: String
        let source: String
        var maskedEnd = 0
        var offsetCorrection = 0
    }

    let prefix: String
    let edits: [Edit]
    let markdown: String
    private let original: SourceLines

    init(_ markdown: String, document: Document) {
        let source = SourceLines(markdown)
        original = source
        prefix = Self.unusedPrefix(in: source.bytes)
        let scanner = MathScanner(source: source)
        let scanned = markdown.contains("$") ? scanner.edits(in: document) : []
        var edits: [Edit] = []
        var masked: [UInt8] = []
        var cursor = 0
        for var edit in scanned {
            let range = edit.range
            // An out-of-order range from the parser cannot be masked; leave it literal instead of trapping.
            guard range.lowerBound >= cursor else { continue }
            masked += source.bytes[cursor..<range.lowerBound]
            masked += "\(prefix)\(edits.count)Z".utf8
            edit.maskedEnd = masked.count
            edit.offsetCorrection = range.upperBound - masked.count
            cursor = range.upperBound
            edits.append(edit)
        }
        self.edits = edits
        if edits.isEmpty {
            self.markdown = markdown
        } else {
            masked += source.bytes[cursor...]
            self.markdown = String(decoding: masked, as: UTF8.self)
        }
    }

    /// A placeholder absent from the source: `SHALETEX` plus one more `X` than any occurrence carries.
    private static func unusedPrefix(in bytes: [UInt8]) -> String {
        let base = Array("SHALETEX".utf8)
        var padding = 0
        var cursor = 0
        while cursor + base.count <= bytes.count {
            guard bytes[cursor] == base[0], bytes[cursor..<(cursor + base.count)].elementsEqual(base) else {
                cursor += 1
                continue
            }
            cursor += base.count
            let start = cursor
            while cursor < bytes.count, bytes[cursor] == UInt8(ascii: "X") { cursor += 1 }
            padding = max(padding, cursor - start + 1)
        }
        return "SHALETEX" + String(repeating: "X", count: padding)
    }

    func originalOffset(_ offset: Int) -> Int {
        var lower = edits.startIndex
        var upper = edits.endIndex
        while lower < upper {
            let middle = (lower + upper) / 2
            if edits[middle].maskedEnd <= offset {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return offset + (lower > 0 ? edits[lower - 1].offsetCorrection : 0)
    }

    func originalText(in maskedRange: Range<Int>) -> String {
        String(decoding: original.bytes[originalOffset(maskedRange.lowerBound)..<originalOffset(maskedRange.upperBound)], as: UTF8.self)
    }
}

private struct MathScanner {
    let source: SourceLines
    typealias Edit = PreviewMathSource.Edit

    func edits(in node: any Markup) -> [Edit] {
        if node is Paragraph || node is Heading || node is Table.Cell {
            return edits(inlineContainer: node, allowsDisplay: node is Paragraph)
        }
        return node.children.flatMap { edits(in: $0) }
    }

    private func edits(inlineContainer node: any Markup, allowsDisplay: Bool) -> [Edit] {
        guard let locations = node.range, let range = source.offsets(locations) else { return [] }
        let protected = protectedRanges(in: node)
        let firstLine = locations.lowerBound.line - 1
        let lastLine = locations.upperBound.line - 1
        let leading = source.bytes[source.lines[firstLine].lowerBound..<range.lowerBound]
        let quoteDepth = leading.count(where: { $0 == 62 })
        let lines = (firstLine...lastLine).map { line in
            let physical = source.lines[line].clamped(to: range)
            return line == firstLine ? physical : withoutQuotePrefix(physical, depth: quoteDepth)
        }
        var result: [Edit] = []
        var line = 0
        while line < lines.count {
            let current = trim(lines[line])
            if allowsDisplay, let display = displayEdit(lines: lines, at: line, excluding: protected) {
                result.append(display.edit)
                line = display.end + 1
            } else {
                result += inlineEdits(in: current, excluding: protected)
                line += 1
            }
        }
        return result
    }

    private func protectedRanges(in node: any Markup) -> [Range<Int>] {
        node.children.flatMap { child in
            if child is InlineCode || child is InlineHTML || child is Link || child is Image {
                return child.range.flatMap(source.offsets).map { [$0] } ?? []
            }
            return protectedRanges(in: child)
        }
    }

    private func displayEdit(
        lines: [Range<Int>], at line: Int, excluding protected: [Range<Int>]
    ) -> (edit: Edit, end: Int)? {
        let opening = trim(lines[line])
        guard opening.count >= 2, text(opening.prefixRange(2)) == "$$",
              !protected.contains(where: { $0.contains(opening.lowerBound) }) else { return nil }
        if opening.count > 4, text((opening.upperBound - 2)..<opening.upperBound) == "$$",
           !escaped(opening.upperBound - 2, from: opening.lowerBound) {
            let body = text(trim((opening.lowerBound + 2)..<(opening.upperBound - 2)))
            guard !body.isEmpty else { return nil }
            return (Edit(range: opening, body: body, source: text(opening)), line)
        }
        guard opening.count == 2 else { return nil }
        var end = line + 1
        while end < lines.count {
            let candidate = trim(lines[end])
            if text(candidate.prefixRange(2)) == "$$" {
                guard candidate.count == 2, end > line + 1,
                      !protected.contains(where: { $0.contains(candidate.lowerBound) }) else {
                    return nil
                }
                let range = opening.lowerBound..<candidate.upperBound
                let body = lines[(line + 1)..<end].map(text).joined(separator: "\n")
                return (Edit(range: range, body: body, source: text(range)), end)
            }
            end += 1
        }
        return nil
    }

    private func inlineEdits(in line: Range<Int>, excluding protected: [Range<Int>]) -> [Edit] {
        var result: [Edit] = []
        var cursor = line.lowerBound
        while cursor < line.upperBound {
            guard dollar(cursor, in: line, excluding: protected),
                  canOpenInlineMath(at: cursor, on: line),
                  let closing = nextDollar(after: cursor, on: line, excluding: protected),
                  canCloseInlineMath(at: closing, on: line),
                  !protected.contains(where: { $0.overlaps(cursor..<(closing + 1)) }),
                  !opensBracketedMath(at: closing, on: line, excluding: protected) else {
                cursor += 1
                continue
            }
            let range = cursor..<(closing + 1)
            let body = text((cursor + 1)..<closing)
            result.append(Edit(range: range, body: body, source: text(range)))
            cursor = range.upperBound
        }
        return result
    }

    private func nextDollar(after offset: Int, on line: Range<Int>, excluding protected: [Range<Int>]) -> Int? {
        ((offset + 1)..<line.upperBound).first { dollar($0, in: line, excluding: protected) }
    }

    private func canOpenInlineMath(at offset: Int, on line: Range<Int>) -> Bool {
        offset + 1 < line.upperBound
            && !space(source.bytes[offset + 1])
            && !endsPrice(after: offset, on: line)
    }

    private func canCloseInlineMath(at offset: Int, on line: Range<Int>) -> Bool {
        !space(source.bytes[offset - 1])
            && (offset + 1 == line.upperBound || !digit(source.bytes[offset + 1]))
    }

    private func opensBracketedMath(at offset: Int, on line: Range<Int>, excluding protected: [Range<Int>]) -> Bool {
        // Prefer a complete expression following an opening bracket, as in "$20-per-month plan ($-x$)".
        guard [40, 91, 123].contains(source.bytes[offset - 1]),
              canOpenInlineMath(at: offset, on: line) else { return false }
        if let closing = nextDollar(after: offset, on: line, excluding: protected),
           canCloseInlineMath(at: closing, on: line),
           hasInlineClosingBoundary(after: closing, on: line),
           !protected.contains(where: { $0.overlaps(offset..<(closing + 1)) }) {
            return true
        }

        // Preserve an unfinished expression unless this dollar can end the preceding math.
        guard let next = nextScalar(after: offset, on: line) else { return true }
        if next.isASCII {
            let byte = UInt8(next.value)
            return !space(byte) && ![33, 41, 44, 46, 58, 59, 63, 93, 125].contains(byte)
        }
        return !next.properties.isWhitespace && next != "–" && next != "—"
    }

    private func hasInlineClosingBoundary(after offset: Int, on line: Range<Int>) -> Bool {
        guard offset + 1 < line.upperBound else { return true }
        guard let next = nextScalar(after: offset, on: line) else { return false }
        return next.properties.isWhitespace || CharacterSet.punctuationCharacters.contains(next)
    }

    private func nextScalar(after offset: Int, on line: Range<Int>) -> Unicode.Scalar? {
        var bytes = source.bytes[(offset + 1)..<line.upperBound].makeIterator()
        var decoder = Unicode.UTF8()
        guard case .scalarValue(let next) = decoder.decode(&bytes) else { return nil }
        return next
    }

    private func endsPrice(after opening: Int, on line: Range<Int>) -> Bool {
        var end = opening + 1
        while end < line.upperBound, digit(source.bytes[end]) { end += 1 }
        guard end > opening + 1 else { return false }
        while end + 1 < line.upperBound, [44, 46].contains(source.bytes[end]), digit(source.bytes[end + 1]) {
            end += 2
            while end < line.upperBound, digit(source.bytes[end]) { end += 1 }
        }
        if end == line.upperBound { return true }
        let next = source.bytes[end]
        if next == 36 { return true }
        // A spaced expression such as "$2 + 1$" is math, unlike "$12 each".
        let rest = trim(end..<line.upperBound)
        if let first = rest.first, [43, 45, 42, 47, 61, 94, 95].contains(source.bytes[first]) { return false }
        if [33, 34, 39, 41, 44, 46, 58, 59, 63, 93].contains(next) { return true }
        guard let separator = nextScalar(after: end - 1, on: line) else { return false }
        return separator.properties.isWhitespace || separator == "–" || separator == "—"
    }

    private func dollar(_ offset: Int, in line: Range<Int>, excluding protected: [Range<Int>]) -> Bool {
        source.bytes[offset] == 36
            && (offset == line.lowerBound || source.bytes[offset - 1] != 36)
            && (offset + 1 == line.upperBound || source.bytes[offset + 1] != 36)
            && !escaped(offset, from: line.lowerBound)
            && !protected.contains(where: { $0.contains(offset) })
    }

    private func escaped(_ offset: Int, from start: Int) -> Bool {
        var cursor = offset
        while cursor > start, source.bytes[cursor - 1] == 92 { cursor -= 1 }
        return (offset - cursor) % 2 == 1
    }

    private func withoutQuotePrefix(_ range: Range<Int>, depth: Int) -> Range<Int> {
        var cursor = range.lowerBound
        for _ in 0..<depth {
            let trimmed = trim(cursor..<range.upperBound)
            guard let first = trimmed.first, source.bytes[first] == 62 else { break }
            cursor = first + 1
            if cursor < range.upperBound, space(source.bytes[cursor]) { cursor += 1 }
        }
        return cursor..<range.upperBound
    }

    private func trim(_ range: Range<Int>) -> Range<Int> {
        var start = range.lowerBound
        var end = range.upperBound
        while start < end, space(source.bytes[start]) { start += 1 }
        while start < end, space(source.bytes[end - 1]) { end -= 1 }
        return start..<end
    }

    private func text(_ range: Range<Int>) -> String { String(decoding: source.bytes[range], as: UTF8.self) }
    private func space(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 }
    private func digit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
}

private extension Range<Int> {
    func prefixRange(_ length: Int) -> Range<Int> { lowerBound..<Swift.min(lowerBound + length, upperBound) }
}
