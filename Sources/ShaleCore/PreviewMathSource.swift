import Foundation
internal import Markdown

/// Mask TeX before Markdown interprets its emphasis and escapes, keeping a map
/// back to the unmodified UTF-8 source for literal fallbacks and task markers.
struct PreviewMathSource: Sendable {
    private final class BoundedCache: @unchecked Sendable {
        private final class Entry: Sendable {
            let value: PreviewMathSource
            init(_ value: PreviewMathSource) {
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

        func value(forKey key: String) -> PreviewMathSource? {
            (cache.object(forKey: key as NSString) as? Entry)?.value
        }

        func setValue(_ value: PreviewMathSource, forKey key: String, cost: Int) {
            let boundedCost = max(1, cost)
            guard boundedCost <= maxEntryCost else { return }
            cache.setObject(Entry(value), forKey: key as NSString, cost: boundedCost)
        }
    }

    struct Edit: Equatable, Sendable {
        let range: Range<Int>
        let body: String
        let source: String
        var maskedEnd = 0
        var offsetCorrection = 0
    }

    private static let placeholderBase: [UInt8] = Array("SHALETEX".utf8)
    private static let sharedCache = BoundedCache(
        countLimit: 128,
        totalCostLimit: 4 * 1024 * 1024,
        maxEntryCost: 512 * 1024
    )

    let prefix: String
    let edits: [Edit]
    let markdown: String
    private let originalSource: String

    init(_ markdown: String) {
        if let cached = Self.sharedCache.value(forKey: markdown) {
            self = cached
            return
        }
        let metadata = Self.scanSourceMetadata(in: markdown)
        guard metadata.hasDollar else {
            self.init(literal: markdown, prefix: metadata.prefix)
            Self.sharedCache.setValue(self, forKey: markdown, cost: markdown.utf8.count)
            return
        }
        self.init(markdown, document: Document(parsing: markdown))
    }

    /// Source with no math to mask.
    private init(literal markdown: String, prefix: String) {
        self.originalSource = markdown
        self.prefix = prefix
        self.edits = []
        self.markdown = markdown
    }

    init(_ markdown: String, document: Document) {
        if let cached = Self.sharedCache.value(forKey: markdown) {
            self = cached
            return
        }

        let metadata = Self.scanSourceMetadata(in: markdown)
        originalSource = markdown
        prefix = metadata.prefix

        guard metadata.hasDollar else {
            self.edits = []
            self.markdown = markdown
            Self.sharedCache.setValue(self, forKey: markdown, cost: markdown.utf8.count)
            return
        }

        let source = SourceLines(markdown)
        let scanner = MathScanner(source: source)
        var scanned: [Edit] = []
        scanner.appendEdits(in: document, into: &scanned)

        if scanned.isEmpty {
            self.edits = []
            self.markdown = markdown
        } else {
            var edits: [Edit] = []
            edits.reserveCapacity(scanned.count)
            var masked: [UInt8] = []
            masked.reserveCapacity(source.bytes.count + scanned.count * (prefix.count + 4))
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

        let cost = markdown.utf8.count
            + (self.edits.isEmpty ? 0 : self.markdown.utf8.count)
            + self.edits.count * 64
        Self.sharedCache.setValue(self, forKey: markdown, cost: cost)
    }

    /// Single-pass UTF-8 scan for dollar presence and a placeholder absent from the source:
    /// `SHALETEX` plus one more `X` than any occurrence carries.
    private static func scanSourceMetadata(in markdown: String) -> (hasDollar: Bool, prefix: String) {
        if let result = markdown.utf8.withContiguousStorageIfAvailable({ scanSourceMetadata(in: $0) }) {
            return result
        }
        return scanSourceMetadata(in: Array(markdown.utf8))
    }

    private static func scanSourceMetadata<C: RandomAccessCollection>(
        in bytes: C
    ) -> (hasDollar: Bool, prefix: String) where C.Element == UInt8, C.Index == Int {
        let base = placeholderBase
        let baseCount = base.count
        let firstByte = base[0]
        var hasDollar = false
        var padding = 0
        var cursor = bytes.startIndex
        let end = bytes.endIndex
        while cursor < end {
            let byte = bytes[cursor]
            if byte == 36 {
                hasDollar = true
                cursor += 1
                continue
            }
            if byte == firstByte, cursor + baseCount <= end {
                var matched = true
                var offset = 1
                while offset < baseCount {
                    if bytes[cursor + offset] != base[offset] {
                        matched = false
                        break
                    }
                    offset += 1
                }
                if matched {
                    cursor += baseCount
                    let start = cursor
                    while cursor < end, bytes[cursor] == UInt8(ascii: "X") {
                        cursor += 1
                    }
                    padding = max(padding, cursor - start + 1)
                    continue
                }
            }
            cursor += 1
        }
        let prefix = padding == 0 ? "SHALETEX" : "SHALETEX" + String(repeating: "X", count: padding)
        return (hasDollar, prefix)
    }

    func originalOffset(_ offset: Int) -> Int {
        guard !edits.isEmpty else { return offset }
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
        let lower = originalOffset(maskedRange.lowerBound)
        let upper = originalOffset(maskedRange.upperBound)
        if let decoded = originalSource.utf8.withContiguousStorageIfAvailable({ buffer in
            String(decoding: buffer[lower..<upper], as: UTF8.self)
        }) {
            return decoded
        }
        let utf8 = originalSource.utf8
        let start = utf8.index(utf8.startIndex, offsetBy: lower)
        let end = utf8.index(start, offsetBy: upper - lower)
        return String(decoding: utf8[start..<end], as: UTF8.self)
    }
}

private struct MathScanner {
    let source: SourceLines
    typealias Edit = PreviewMathSource.Edit

    func appendEdits(in node: any Markup, into result: inout [Edit]) {
        if node is Paragraph || node is Heading || node is Table.Cell {
            appendInlineContainerEdits(in: node, allowsDisplay: node is Paragraph, into: &result)
            return
        }
        if node is CodeBlock || node is ThematicBreak || node is HTMLBlock {
            return
        }
        for child in node.children {
            appendEdits(in: child, into: &result)
        }
    }

    private func appendInlineContainerEdits(
        in node: any Markup,
        allowsDisplay: Bool,
        into result: inout [Edit]
    ) {
        guard let locations = node.range, let range = source.offsets(locations),
              containsDollar(in: range) else { return }
        var protected: [Range<Int>] = []
        appendProtectedRanges(in: node, into: &protected)
        if protected.count > 1 {
            var isSorted = true
            for index in 1..<protected.count where protected[index - 1].lowerBound > protected[index].lowerBound {
                isSorted = false
                break
            }
            if !isSorted {
                protected.sort { $0.lowerBound < $1.lowerBound }
            }
            // Merge overlapping or adjacent sorted ranges so binary search is exact in O(log P).
            var merged: [Range<Int>] = []
            merged.reserveCapacity(protected.count)
            for range in protected {
                if let last = merged.last, range.lowerBound <= last.upperBound {
                    if range.upperBound > last.upperBound {
                        merged[merged.count - 1] = last.lowerBound..<range.upperBound
                    }
                } else {
                    merged.append(range)
                }
            }
            protected = merged
        }
        let firstLine = locations.lowerBound.line - 1
        let lastLine = locations.upperBound.line - 1
        let leading = source.bytes[source.lines[firstLine].lowerBound..<range.lowerBound]
        let quoteDepth = leading.count(where: { $0 == 62 })
        let lines = (firstLine...lastLine).map { line in
            let physical = source.lines[line].clamped(to: range)
            return line == firstLine ? physical : withoutQuotePrefix(physical, depth: quoteDepth)
        }
        var line = 0
        while line < lines.count {
            let current = trim(lines[line])
            if allowsDisplay,
               hasDoubleDollarPrefix(current),
               let display = displayEdit(lines: lines, at: line, opening: current, excluding: protected) {
                result.append(display.edit)
                line = display.end + 1
            } else {
                appendInlineEdits(in: current, excluding: protected, into: &result)
                line += 1
            }
        }
    }

    private func appendProtectedRanges(in node: any Markup, into protected: inout [Range<Int>]) {
        for child in node.children {
            if child is InlineCode || child is InlineHTML || child is Link || child is Image {
                if let locations = child.range, let range = source.offsets(locations) {
                    protected.append(range)
                }
            } else {
                appendProtectedRanges(in: child, into: &protected)
            }
        }
    }

    private func displayEdit(
        lines: [Range<Int>],
        at line: Int,
        opening: Range<Int>,
        excluding protected: [Range<Int>]
    ) -> (edit: Edit, end: Int)? {
        guard hasDoubleDollarPrefix(opening),
              !isProtected(opening.lowerBound, in: protected) else { return nil }
        if opening.count > 4, hasDoubleDollarSuffix(opening),
           !escaped(opening.upperBound - 2, from: opening.lowerBound) {
            let body = text(trim((opening.lowerBound + 2)..<(opening.upperBound - 2)))
            guard !body.isEmpty else { return nil }
            return (Edit(range: opening, body: body, source: text(opening)), line)
        }
        guard opening.count == 2 else { return nil }
        var end = line + 1
        while end < lines.count {
            let candidate = trim(lines[end])
            if hasDoubleDollarPrefix(candidate) {
                guard candidate.count == 2, end > line + 1,
                      !isProtected(candidate.lowerBound, in: protected) else {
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

    private func appendInlineEdits(
        in line: Range<Int>,
        excluding protected: [Range<Int>],
        into result: inout [Edit]
    ) {
        var cursor = line.lowerBound
        let upper = line.upperBound
        while cursor < upper {
            if source.bytes[cursor] != 36 {
                cursor += 1
                continue
            }
            guard dollar(cursor, in: line, excluding: protected),
                  canOpenInlineMath(at: cursor, on: line),
                  let closing = nextDollar(after: cursor, on: line, excluding: protected),
                  canCloseInlineMath(at: closing, on: line),
                  !overlapsProtected(cursor..<(closing + 1), in: protected),
                  !opensBracketedMath(at: closing, on: line, excluding: protected) else {
                cursor += 1
                continue
            }
            let range = cursor..<(closing + 1)
            let body = text((cursor + 1)..<closing)
            result.append(Edit(range: range, body: body, source: text(range)))
            cursor = range.upperBound
        }
    }

    private func nextDollar(after offset: Int, on line: Range<Int>, excluding protected: [Range<Int>]) -> Int? {
        var cursor = offset + 1
        let upper = line.upperBound
        while cursor < upper {
            if source.bytes[cursor] == 36, dollar(cursor, in: line, excluding: protected) {
                return cursor
            }
            cursor += 1
        }
        return nil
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
        guard isOpeningBracket(source.bytes[offset - 1]),
              canOpenInlineMath(at: offset, on: line) else { return false }
        if let closing = nextDollar(after: offset, on: line, excluding: protected),
           canCloseInlineMath(at: closing, on: line),
           hasInlineClosingBoundary(after: closing, on: line),
           !overlapsProtected(offset..<(closing + 1), in: protected) {
            return true
        }

        // Preserve an unfinished expression unless this dollar can end the preceding math.
        guard let next = nextScalar(after: offset, on: line) else { return true }
        if next.isASCII {
            let byte = UInt8(next.value)
            return !space(byte) && !isBracketedClosingPunctuation(byte)
        }
        return !next.properties.isWhitespace && next != "–" && next != "—"
    }

    private func hasInlineClosingBoundary(after offset: Int, on line: Range<Int>) -> Bool {
        guard offset + 1 < line.upperBound else { return true }
        let nextByte = source.bytes[offset + 1]
        if nextByte < 0x80 {
            return isASCIIWhitespaceOrPunctuation(nextByte)
        }
        guard let next = nextScalar(after: offset, on: line) else { return false }
        return next.properties.isWhitespace || CharacterSet.punctuationCharacters.contains(next)
    }

    private func isASCIIWhitespaceOrPunctuation(_ byte: UInt8) -> Bool {
        switch byte {
        // ASCII whitespace (TAB..CR, SPACE)
        case 0x09...0x0D, 0x20:
            return true
        // ASCII Unicode General Category P* (punctuation — excludes Sm/Sc/Sk symbols like $, +, <, =, >, ^, `, |, ~)
        case 0x21, 0x22, 0x23, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A,
             0x2C, 0x2D, 0x2E, 0x2F, 0x3A, 0x3B, 0x3F, 0x40,
             0x5B, 0x5C, 0x5D, 0x5F, 0x7B, 0x7D:
            return true
        default:
            return false
        }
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
        while end + 1 < line.upperBound, isNumberSeparator(source.bytes[end]), digit(source.bytes[end + 1]) {
            end += 2
            while end < line.upperBound, digit(source.bytes[end]) { end += 1 }
        }
        if end == line.upperBound { return true }
        let next = source.bytes[end]
        if next == 36 { return true }
        // A spaced expression such as "$2 + 1$" is math, unlike "$12 each".
        let rest = trim(end..<line.upperBound)
        if let first = rest.first, isMathOperator(source.bytes[first]) { return false }
        if isPriceTrailingPunctuation(next) { return true }
        guard let separator = nextScalar(after: end - 1, on: line) else { return false }
        return separator.properties.isWhitespace || separator == "–" || separator == "—"
    }

    private func dollar(_ offset: Int, in line: Range<Int>, excluding protected: [Range<Int>]) -> Bool {
        source.bytes[offset] == 36
            && (offset == line.lowerBound || source.bytes[offset - 1] != 36)
            && (offset + 1 == line.upperBound || source.bytes[offset + 1] != 36)
            && !escaped(offset, from: line.lowerBound)
            && !isProtected(offset, in: protected)
    }

    private func containsDollar(in range: Range<Int>) -> Bool {
        var cursor = range.lowerBound
        let upper = range.upperBound
        while cursor < upper {
            if source.bytes[cursor] == 36 { return true }
            cursor += 1
        }
        return false
    }

    private func hasDoubleDollarPrefix(_ range: Range<Int>) -> Bool {
        range.count >= 2
            && source.bytes[range.lowerBound] == 36
            && source.bytes[range.lowerBound + 1] == 36
    }

    private func hasDoubleDollarSuffix(_ range: Range<Int>) -> Bool {
        range.count >= 2
            && source.bytes[range.upperBound - 2] == 36
            && source.bytes[range.upperBound - 1] == 36
    }

    /// Binary-searches sorted disjoint protected ranges in O(log P).
    private func isProtected(_ offset: Int, in protected: [Range<Int>]) -> Bool {
        guard !protected.isEmpty else { return false }
        var low = 0
        var high = protected.count
        while low < high {
            let mid = low + (high - low) / 2
            let range = protected[mid]
            if offset < range.lowerBound {
                high = mid
            } else if offset >= range.upperBound {
                low = mid + 1
            } else {
                return true
            }
        }
        return false
    }

    /// Binary-searches sorted disjoint protected ranges for any overlap with `range` in O(log P).
    private func overlapsProtected(_ range: Range<Int>, in protected: [Range<Int>]) -> Bool {
        guard !protected.isEmpty, !range.isEmpty else { return false }
        var low = 0
        var high = protected.count
        while low < high {
            let mid = low + (high - low) / 2
            if protected[mid].upperBound <= range.lowerBound {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low < protected.count && protected[low].lowerBound < range.upperBound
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
    private func digit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }
    private func isOpeningBracket(_ byte: UInt8) -> Bool { byte == 40 || byte == 91 || byte == 123 }
    private func isNumberSeparator(_ byte: UInt8) -> Bool { byte == 44 || byte == 46 }

    private func isBracketedClosingPunctuation(_ byte: UInt8) -> Bool {
        switch byte {
        case 33, 41, 44, 46, 58, 59, 63, 93, 125: true
        default: false
        }
    }

    private func isMathOperator(_ byte: UInt8) -> Bool {
        switch byte {
        case 42, 43, 45, 47, 61, 94, 95: true
        default: false
        }
    }

    private func isPriceTrailingPunctuation(_ byte: UInt8) -> Bool {
        switch byte {
        case 33, 34, 39, 41, 44, 46, 58, 59, 63, 93: true
        default: false
        }
    }
}
