import Foundation

struct MarkdownSourceLine: Sendable {
    let content: Substring
    let utf16Range: NSRange

    static func split(_ source: String) -> [Self] {
        let bytes = source.utf8
        var lines: [Self] = []
        lines.reserveCapacity(max(1, bytes.count / 48 + 1))

        var start = bytes.startIndex
        var index = start
        var utf16Offset = 0
        var asciiBytesInLine = 0
        var lineIsASCII = true
        var prevWasCR = false

        // CRLF is one Swift Character, so find LF in the encoded UTF-8 view while tracking pure-ASCII
        // lines in the same pass to avoid a second O(L) UTF-16 length scan per line.
        while index < bytes.endIndex {
            let byte = bytes[index]
            if byte == 0x0A {
                let end: String.Index
                let lineUTF16Length: Int
                let separatorUTF16: Int
                if prevWasCR {
                    end = bytes.index(before: index)
                    lineUTF16Length = lineIsASCII ? (asciiBytesInLine - 1) : source[start..<end].utf16.count
                    separatorUTF16 = 2
                } else {
                    end = index
                    lineUTF16Length = lineIsASCII ? asciiBytesInLine : source[start..<end].utf16.count
                    separatorUTF16 = 1
                }
                let slice = source[start..<end]
                lines.append(Self(slice, utf16Range: NSRange(location: utf16Offset, length: lineUTF16Length)))
                utf16Offset += lineUTF16Length + separatorUTF16

                index = bytes.index(after: index)
                start = index
                asciiBytesInLine = 0
                lineIsASCII = true
                prevWasCR = false
            } else {
                if byte >= 0x80 {
                    lineIsASCII = false
                    prevWasCR = false
                } else {
                    asciiBytesInLine += 1
                    prevWasCR = (byte == 0x0D)
                }
                index = bytes.index(after: index)
            }
        }

        let tail = source[start...]
        let tailUTF16Length = lineIsASCII ? asciiBytesInLine : tail.utf16.count
        lines.append(Self(tail, utf16Range: NSRange(location: utf16Offset, length: tailUTF16Length)))
        return lines
    }

    private init(_ content: Substring, utf16Range: NSRange) {
        self.content = content
        self.utf16Range = utf16Range
    }
}

/// Tracks CommonMark HTML comment blocks for the line-based scanners.
struct HTMLCommentBlock: Sendable {
    private var isOpen = false

    /// Whether `line` belongs to a comment block. Call once per line, in order, outside fenced code.
    mutating func consume(_ line: Substring) -> Bool {
        let bytes = line.utf8
        if !isOpen {
            // A block starts with `<!--` after at most 3 spaces of indentation.
            var cursor = bytes.startIndex
            var spaces = 0
            while cursor < bytes.endIndex, bytes[cursor] == 0x20, spaces < 4 {
                spaces += 1
                cursor = bytes.index(after: cursor)
            }
            guard spaces < 4, Self.hasHTMLCommentOpen(in: bytes, from: cursor) else { return false }
        }
        // It ends on the first line containing `-->`, which may be the opening line.
        isOpen = !Self.containsHTMLCommentClose(in: bytes)
        return true
    }

    private static func hasHTMLCommentOpen(in bytes: Substring.UTF8View, from start: String.Index) -> Bool {
        guard start < bytes.endIndex, bytes[start] == UInt8(ascii: "<") else { return false }
        let i1 = bytes.index(after: start)
        guard i1 < bytes.endIndex, bytes[i1] == UInt8(ascii: "!") else { return false }
        let i2 = bytes.index(after: i1)
        guard i2 < bytes.endIndex, bytes[i2] == UInt8(ascii: "-") else { return false }
        let i3 = bytes.index(after: i2)
        return i3 < bytes.endIndex && bytes[i3] == UInt8(ascii: "-")
    }

    private static func containsHTMLCommentClose(in bytes: Substring.UTF8View) -> Bool {
        var cursor = bytes.startIndex
        while cursor < bytes.endIndex {
            if bytes[cursor] == UInt8(ascii: "-") {
                let i1 = bytes.index(after: cursor)
                if i1 < bytes.endIndex, bytes[i1] == UInt8(ascii: "-") {
                    let i2 = bytes.index(after: i1)
                    if i2 < bytes.endIndex, bytes[i2] == UInt8(ascii: ">") {
                        return true
                    }
                }
            }
            cursor = bytes.index(after: cursor)
        }
        return false
    }
}
