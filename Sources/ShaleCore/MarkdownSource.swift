import Foundation

struct WritingSourceLine {
    let text: String
    let location: Int
    let ending: String
    let isFenced: Bool

    var end: Int { location + text.utf16.count }

    static func read(_ source: String) -> [Self] {
        var lines: [Self] = []
        var start = source.startIndex
        var offset = 0
        var fence: (marker: Character, count: Int)?
        func append(_ content: Substring, ending: String) {
            let trimmed = content.drop(while: { $0 == " " || $0 == "\t" })
            var fenced = fence != nil
            if let marker = trimmed.first, marker == "`" || marker == "~" {
                let run = trimmed.prefix(while: { $0 == marker })
                let rest = trimmed.dropFirst(run.count)
                if run.count >= 3 {
                    if let active = fence {
                        if active.marker == marker, run.count >= active.count,
                           rest.allSatisfy({ $0 == " " || $0 == "\t" }) {
                            fence = nil
                        }
                    } else if marker == "~" || !rest.contains("`") {
                        fence = (marker, run.count)
                        fenced = true
                    }
                }
            }
            lines.append(Self(text: String(content), location: offset, ending: ending, isFenced: fenced))
            offset += content.utf16.count + ending.utf16.count
        }
        for index in source.indices where source[index].isNewline {
            append(source[start..<index], ending: String(source[index]))
            start = source.index(after: index)
        }
        append(source[start...], ending: "")
        return lines
    }
}

extension String {
    func isMarkdownEscaped(at index: Index) -> Bool {
        self[..<index].reversed().prefix(while: { $0 == "\\" }).count % 2 == 1
    }

    func markdownCodeSpans() -> [Range<Index>] {
        var runs: [Range<Index>] = []
        var index = startIndex
        while index < endIndex {
            let start = index
            index = self.index(after: index)
            guard self[start] == "`" else { continue }
            while index < endIndex, self[index] == "`" { formIndex(after: &index) }
            runs.append(start..<index)
        }

        // Runs grouped by length, so an opener finds its closer without rescanning every later run.
        var runsByLength: [Int: [Int]] = [:]
        for (index, run) in runs.enumerated() {
            runsByLength[self[run].count, default: []].append(index)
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
            if isMarkdownEscaped(at: start) { formIndex(after: &start) }
            let length = distance(from: start, to: run.upperBound)
            if length > 0, let closing = closer(after: opening, length: length) {
                spans.append(start..<runs[closing].upperBound)
                opening = closing + 1
            } else {
                opening += 1
            }
        }
        return spans
    }

    func editorRange(_ range: NSRange) -> Range<Index>? {
        guard range.location >= 0, range.length >= 0, range.location <= utf16.count,
              range.length <= utf16.count - range.location,
              let converted = Range(range, in: self),
              converted.lowerBound == endIndex || indices.contains(converted.lowerBound),
              converted.upperBound == endIndex || indices.contains(converted.upperBound) else { return nil }
        return converted
    }
}
