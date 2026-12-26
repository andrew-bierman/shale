import Foundation

/// Splits long Markdown so that no single view has to lay all of it out at once.
///
/// A split never falls inside a fenced code block or a table. Documents that define reference
/// links or footnotes stay whole, because a later piece could not see the definition.
public enum MarkdownChunker {
    public static func chunks(for source: String, maxLines: Int = 200) -> [String] {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > maxLines, !lines.contains(where: isDefinition) else { return [source] }

        var chunks: [String] = []
        var current: [Substring] = []
        var fence: Substring?
        for line in lines {
            current.append(line)
            let marker = fenceMarker(line)
            if let open = fence {
                // A fence closes on the same character, at least as long, with nothing after it.
                if let marker, marker.hasPrefix(open),
                   line.drop(while: \.isWhitespace).drop(while: { $0 == open.first }).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                continue
            }
            if let marker {
                fence = marker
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

    /// The run of backticks or tildes that opens or closes a fenced code block.
    private static func fenceMarker(_ line: Substring) -> Substring? {
        let body = line.drop(while: { $0 == " " })
        guard line.count - body.count <= 3, let first = body.first, first == "`" || first == "~" else { return nil }
        let run = body.prefix(while: { $0 == first })
        return run.count >= 3 ? run : nil
    }

    private static func isDefinition(_ line: Substring) -> Bool {
        let body = line.drop(while: { $0 == " " })
        return body.first == "[" && body.contains("]:")
    }
}
