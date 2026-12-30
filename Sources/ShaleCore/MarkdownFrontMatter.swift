import Foundation

/// A YAML front matter block at the very start of a Markdown document.
///
/// Detection is strict on purpose: `---` also opens a thematic break, and a loose match would hide
/// real headings. Any line that is not plainly YAML means the document has no front matter.
struct MarkdownFrontMatter: Equatable, Sendable {
    /// The lines between the delimiters, without line terminators.
    let yamlLines: [String]

    /// The number of source lines in the block, including both delimiters.
    var lineCount: Int { yamlLines.count + 2 }

    /// 1-based source lines of the block, from the opening to the closing delimiter.
    var lineRange: ClosedRange<Int> { 1...lineCount }

    /// The YAML as a fenced `yaml` code block, with a fence longer than any backtick run inside it.
    var fencedMarkdown: String {
        var longestRun = 0
        for line in yamlLines {
            var run = 0
            for character in line {
                run = character == "`" ? run + 1 : 0
                longestRun = max(longestRun, run)
            }
        }
        let fence = String(repeating: "`", count: max(3, longestRun + 1))
        return (["\(fence)yaml"] + yamlLines + [fence]).joined(separator: "\n")
    }

    /// Finds front matter in `lines`, which must start at line 1 of the document.
    ///
    /// Line 1 must be `---`, the first line with content must be a top-level `key:`, and the block must
    /// close with `---` or `...`. Lines may keep the carriage return of a CRLF terminator.
    static func detect(in lines: some Sequence<Substring>) -> MarkdownFrontMatter? {
        var yamlLines: [String] = []
        var hasKey = false
        var isFirstLine = true

        for sourceLine in lines {
            let line = sourceLine.last == "\r" ? sourceLine.dropLast() : sourceLine
            if isFirstLine {
                guard isDelimiter(droppingByteOrderMark(line), marker: "---") else { return nil }
                isFirstLine = false
                continue
            }
            if isDelimiter(line, marker: "---") || isDelimiter(line, marker: "...") {
                return hasKey ? MarkdownFrontMatter(yamlLines: yamlLines) : nil
            }
            if isTopLevelKey(line) {
                hasKey = true
            } else if !line.allSatisfy(\.isWhitespace) {
                guard hasKey, isIndented(line) || isSequenceItem(line) || line.first == "#" else { return nil }
            }
            yamlLines.append(String(line))
        }

        // No closing delimiter: a thematic break, or a file that is still being written.
        return nil
    }

    private static func droppingByteOrderMark(_ line: Substring) -> Substring {
        guard line.unicodeScalars.first == "\u{FEFF}" else { return line }
        return line[line.unicodeScalars.index(after: line.startIndex)...]
    }

    private static func isDelimiter(_ line: Substring, marker: String) -> Bool {
        line.hasPrefix(marker) && line.dropFirst(marker.count).allSatisfy(isBlank)
    }

    private static func isIndented(_ line: Substring) -> Bool {
        line.first.map(isBlank) ?? false
    }

    private static func isSequenceItem(_ line: Substring) -> Bool {
        line.first == "-" && isBlankOrEnd(line.dropFirst().first)
    }

    /// A quoted key, or a plain key without spaces, so prose such as `See also: this` does not match.
    private static func isTopLevelKey(_ line: Substring) -> Bool {
        guard let first = line.first else { return false }
        let rest: Substring
        if first == "\"" || first == "'" {
            let quoted = line.dropFirst()
            guard let close = quoted.firstIndex(of: first), close > quoted.startIndex else { return false }
            rest = quoted[quoted.index(after: close)...]
        } else {
            guard first.isLetter || first.isNumber || first == "_" else { return false }
            rest = line.drop { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }
        }
        return rest.first == ":" && isBlankOrEnd(rest.dropFirst().first)
    }

    private static func isBlankOrEnd(_ character: Character?) -> Bool {
        character.map(isBlank) ?? true
    }

    private static func isBlank(_ character: Character) -> Bool {
        character == " " || character == "\t"
    }
}
