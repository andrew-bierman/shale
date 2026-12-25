import Foundation

struct MarkdownSourceLine: Sendable {
    let content: Substring
    let utf16Range: NSRange

    static func split(_ source: String) -> [Self] {
        let bytes = source.utf8
        var lines: [Self] = []
        var start = bytes.startIndex
        var utf16Offset = 0

        // CRLF is one Swift Character, so find LF in the encoded text instead.
        for index in bytes.indices where bytes[index] == 0x0A {
            let previous = index == start ? index : bytes.index(before: index)
            let end = bytes[previous] == 0x0D ? previous : index
            let line = Self(source[start..<end], utf16Offset: utf16Offset)
            lines.append(line)
            utf16Offset += line.utf16Range.length + (end == index ? 1 : 2)
            start = bytes.index(after: index)
        }

        lines.append(Self(source[start...], utf16Offset: utf16Offset))
        return lines
    }

    private init(_ content: Substring, utf16Offset: Int) {
        self.content = content
        self.utf16Range = NSRange(location: utf16Offset, length: content.utf16.count)
    }
}

/// Tracks CommonMark HTML comment blocks for the line-based scanners.
struct HTMLCommentBlock: Sendable {
    private var isOpen = false

    /// Whether `line` belongs to a comment block. Call once per line, in order, outside fenced code.
    mutating func consume(_ line: Substring) -> Bool {
        if !isOpen {
            // A block starts with `<!--` after at most 3 spaces of indentation.
            let indent = line.prefix { $0 == " " }
            guard indent.count < 4, line.dropFirst(indent.count).hasPrefix("<!--") else { return false }
        }
        // It ends on the first line containing `-->`, which may be the opening line.
        isOpen = line.range(of: "-->") == nil
        return true
    }
}
