import Foundation

struct WritingSourceLine {
    let text: String
    let location: Int
    let ending: String
    let isFenced: Bool

    var end: Int { location + text.utf16.count }

    static func read(_ source: String) -> [Self] {
        var lines: [Self] = []
        forEach(in: source) { content, location, ending, isFenced in
            lines.append(Self(text: String(content), location: location, ending: String(ending), isFenced: isFenced))
            return true
        }
        return lines
    }

    /// Streams source lines with exact UTF-16 start offsets and fence tracking without allocating
    /// a `[WritingSourceLine]` array or per-line `String`s. Return `false` from `body` to stop early.
    static func forEach(
        in source: String,
        _ body: (_ content: Substring, _ location: Int, _ ending: Substring, _ isFenced: Bool) -> Bool
    ) {
        var start = source.startIndex
        var offset = 0
        var fence: (marker: UInt8, count: Int)?
        let utf8 = source.utf8
        let hasFenceByte = utf8.contains(UInt8(ascii: "`")) || utf8.contains(UInt8(ascii: "~"))

        func emit(_ content: Substring, ending: Substring, endingUTF16: Int) -> Bool {
            var fenced = fence != nil
            if hasFenceByte {
                let cBytes = content.utf8
                var trimIdx = cBytes.startIndex
                while trimIdx < cBytes.endIndex && (cBytes[trimIdx] == 0x20 || cBytes[trimIdx] == 0x09) {
                    trimIdx = cBytes.index(after: trimIdx)
                }
                if trimIdx < cBytes.endIndex {
                    let firstByte = cBytes[trimIdx]
                    if firstByte == UInt8(ascii: "`") || firstByte == UInt8(ascii: "~") {
                        var runCount = 0
                        var runIdx = trimIdx
                        while runIdx < cBytes.endIndex && cBytes[runIdx] == firstByte {
                            runCount += 1
                            runIdx = cBytes.index(after: runIdx)
                        }
                        if runCount >= 3 {
                            let rest = cBytes[runIdx...]
                            if let active = fence {
                                var onlySpaces = true
                                for b in rest where b != 0x20 && b != 0x09 {
                                    onlySpaces = false
                                    break
                                }
                                if active.marker == firstByte && runCount >= active.count && onlySpaces {
                                    fence = nil
                                }
                            } else if firstByte == UInt8(ascii: "~") || !rest.contains(UInt8(ascii: "`")) {
                                fence = (firstByte, runCount)
                                fenced = true
                            }
                        }
                    }
                }
            }
            let keepGoing = body(content, offset, ending, fenced)
            offset += content.utf16.count + endingUTF16
            return keepGoing
        }

        var cursor = utf8.startIndex
        while cursor < utf8.endIndex {
            let byte = utf8[cursor]
            if byte == 0x0A { // \n
                let next = utf8.index(after: cursor)
                guard emit(source[start..<cursor], ending: source[cursor..<next], endingUTF16: 1) else { return }
                cursor = next
                start = cursor
            } else if byte == 0x0D { // \r or \r\n
                let next = utf8.index(after: cursor)
                if next < utf8.endIndex && utf8[next] == 0x0A {
                    let after = utf8.index(after: next)
                    guard emit(source[start..<cursor], ending: source[cursor..<after], endingUTF16: 2) else { return }
                    cursor = after
                } else {
                    guard emit(source[start..<cursor], ending: source[cursor..<next], endingUTF16: 1) else { return }
                    cursor = next
                }
                start = cursor
            } else if byte == 0x0B || byte == 0x0C {
                let next = utf8.index(after: cursor)
                guard emit(source[start..<cursor], ending: source[cursor..<next], endingUTF16: 1) else { return }
                cursor = next
                start = cursor
            } else if byte == 0xC2 {
                // U+0085 (NEL): C2 85
                let next = utf8.index(after: cursor)
                if next < utf8.endIndex && utf8[next] == 0x85 {
                    let after = utf8.index(after: next)
                    guard emit(source[start..<cursor], ending: source[cursor..<after], endingUTF16: 1) else { return }
                    cursor = after
                    start = cursor
                } else {
                    cursor = next
                }
            } else if byte == 0xE2 {
                // U+2028 (Line Separator) / U+2029 (Paragraph Separator): E2 80 A8 / E2 80 A9
                let b1 = utf8.index(after: cursor)
                if b1 < utf8.endIndex && utf8[b1] == 0x80 {
                    let b2 = utf8.index(after: b1)
                    if b2 < utf8.endIndex && (utf8[b2] == 0xA8 || utf8[b2] == 0xA9) {
                        let after = utf8.index(after: b2)
                        guard emit(source[start..<cursor], ending: source[cursor..<after], endingUTF16: 1) else { return }
                        cursor = after
                        start = cursor
                        continue
                    }
                }
                cursor = b1
            } else {
                cursor = utf8.index(after: cursor)
            }
        }
        _ = emit(source[start...], ending: source[source.endIndex..<source.endIndex], endingUTF16: 0)
    }
}

extension String {
    func isMarkdownEscaped(at index: Index) -> Bool {
        guard var cursor = index.samePosition(in: utf8) else { return false }
        var backslashes = 0
        while cursor > utf8.startIndex {
            let prev = utf8.index(before: cursor)
            guard utf8[prev] == UInt8(ascii: "\\") else { break }
            backslashes += 1
            cursor = prev
        }
        return backslashes % 2 == 1
    }

    func markdownCodeSpans() -> [Range<Index>] {
        guard utf8.contains(UInt8(ascii: "`")) else { return [] }
        var runs: [Range<Index>] = []
        var index = utf8.startIndex
        while index < utf8.endIndex {
            let start = index
            index = utf8.index(after: index)
            guard utf8[start] == UInt8(ascii: "`") else { continue }
            while index < utf8.endIndex, utf8[index] == UInt8(ascii: "`") {
                utf8.formIndex(after: &index)
            }
            runs.append(start..<index)
        }

        // Runs grouped by length, so an opener finds its closer without rescanning every later run.
        var runsByLength: [Int: [Int]] = [:]
        for (index, run) in runs.enumerated() {
            runsByLength[utf8.distance(from: run.lowerBound, to: run.upperBound), default: []].append(index)
        }
        var nextCandidate: [Int: Int] = [:]

        /// Openers only move forward, so candidates already passed are never revisited.
        func closer(after opening: Int, length: Int) -> Int? {
            guard let candidates = runsByLength[length] else { return nil }
            var position = nextCandidate[length, default: 0]
            while position < candidates.count, candidates[position] <= opening { position += 1 }
            nextCandidate[length] = position
            return position < candidates.count ? candidates[position] : nil
        }

        var spans: [Range<Index>] = []
        var opening = 0
        while opening < runs.count {
            let run = runs[opening]
            var start = run.lowerBound
            if isMarkdownEscaped(at: start) { utf8.formIndex(after: &start) }
            let length = utf8.distance(from: start, to: run.upperBound)
            if length > 0, let closing = closer(after: opening, length: length) {
                spans.append(start..<runs[closing].upperBound)
                opening = closing + 1
            } else {
                opening += 1
            }
        }
        return spans
    }

    /// O(1) grapheme-cluster boundary check avoiding O(N) `indices.contains(_:)` scans on large documents.
    private func isCharacterBoundary(_ idx: Index) -> Bool {
        if idx == startIndex || idx == endIndex { return true }
        // Reject UTF-16 mid-surrogate indices before indexing into `utf8`.
        guard let utf8Idx = idx.samePosition(in: utf8) else { return false }
        let byte = utf8[utf8Idx]
        let prevByte = utf8[utf8.index(before: utf8Idx)]
        // Between two ASCII bytes, CRLF is the only multi-scalar extended grapheme cluster (UAX #29).
        if byte < 0x80 && prevByte < 0x80 {
            return !(byte == 0x0A && prevByte == 0x0D)
        }
        return rangeOfComposedCharacterSequence(at: utf8Idx).lowerBound == utf8Idx
    }

    func editorRange(_ range: NSRange) -> Range<Index>? {
        guard range.location >= 0, range.length >= 0, range.location <= utf16.count,
              range.length <= utf16.count - range.location,
              let converted = Range(range, in: self),
              isCharacterBoundary(converted.lowerBound),
              isCharacterBoundary(converted.upperBound) else { return nil }
        return converted
    }
}
