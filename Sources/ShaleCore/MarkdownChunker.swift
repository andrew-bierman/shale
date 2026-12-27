import Foundation

/// Splits long Markdown so that no single view has to lay all of it out at once.
///
/// A split never falls inside a fenced code block or a table. Documents that define reference
/// links or footnotes stay whole, because a later piece could not see the definition.
public enum MarkdownChunker {
    public static func chunks(for source: String, maxLines: Int = 200) -> [String] {
        // Scalars, because "\r\n" is one Character and a CRLF file would count as a single line.
        let lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { Substring($0) }
        guard lines.count > maxLines, !lines.contains(where: isDefinition) else { return [source] }

        var chunks: [String] = []
        var current: [Substring] = []
        var fence: Fence?
        for line in lines {
            current.append(line)
            if let open = fence {
                let at = start(of: line)
                // A quoted fence ends with its quote, and one on a list line with its list item. Any
                // other indented four or more may be text in an indented code block, so it also ends
                // where the text moves back out.
                let outside = open.listColumn.map { at.indent < $0 } ?? (open.indent >= 4 && at.indent < open.indent - 3)
                let movedOut = outside && !at.body.allSatisfy(\.isWhitespace)
                if at.quotes >= open.quotes, !movedOut {
                    // It closes on the same character, at least as long, with nothing after it, and
                    // is neither quoted deeper nor indented much further than the opener.
                    let deepest = open.listColumn.map { $0 + 3 } ?? max(3, open.indent)
                    if at.quotes == open.quotes, at.indent <= deepest,
                       let run = fenceRun(at.body), run.hasPrefix(open.run),
                       at.body.drop(while: { $0 == open.run.first }).allSatisfy(\.isWhitespace) {
                        fence = nil
                    }
                    continue
                }
                fence = nil
            }
            if let opened = openedFence(line) {
                fence = opened
                continue
            }
            let isBlank = line.allSatisfy(\.isWhitespace)
            let isFull = current.count >= maxLines && !line.contains("|")
            if isFull || (isBlank && current.count >= maxLines / 2) {
                chunks.append(current.joined(separator: "\n"))
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty { chunks.append(current.joined(separator: "\n")) }
        return chunks
    }

    private struct Fence {
        let run: Substring
        let indent: Int
        let quotes: Int
        /// Where the list item's text starts, for a fence opened on the list line itself.
        let listColumn: Int?
    }

    /// A line's quote markers, how far the text after them is indented, and that text.
    private static func start(of line: Substring) -> (quotes: Int, indent: Int, body: Substring) {
        var body = line
        var quotes = 0
        while case let rest = body.drop(while: { $0 == " " }), rest.first == ">" {
            body = rest.dropFirst()
            if body.first == " " { body = body.dropFirst() }
            quotes += 1
        }
        var indent = 0
        while let character = body.first, character == " " || character == "\t" {
            indent += character == "\t" ? 4 : 1
            body = body.dropFirst()
        }
        return (quotes, indent, body)
    }

    /// The fence this line opens, which may follow a list marker.
    private static func openedFence(_ line: Substring) -> Fence? {
        let at = start(of: line)
        var body = at.body
        var listColumn: Int?
        let number = body.prefix(while: \.isNumber)
        let marker = body.dropFirst(number.count)
        if let mark = marker.first, (number.isEmpty ? "-*+" : ".)").contains(mark), marker.dropFirst().first == " " {
            let text = marker.dropFirst().drop(while: { $0 == " " })
            listColumn = at.indent + body.count - text.count
            body = text
        }
        return fenceRun(body).map {
            Fence(run: $0, indent: listColumn ?? at.indent, quotes: at.quotes, listColumn: listColumn)
        }
    }

    /// The run of backticks or tildes that opens or closes a fenced code block.
    private static func fenceRun(_ body: Substring) -> Substring? {
        guard let first = body.first, first == "`" || first == "~" else { return nil }
        let run = body.prefix(while: { $0 == first })
        // Backticks again on the same line make it inline code, not a fence.
        guard run.count >= 3, first != "`" || !body.dropFirst(run.count).contains("`") else { return nil }
        return run
    }

    private static func isDefinition(_ line: Substring) -> Bool {
        let body = line.drop(while: { $0 == " " })
        return body.first == "[" && body.contains("]:")
    }
}
