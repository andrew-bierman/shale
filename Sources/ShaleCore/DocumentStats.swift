import Foundation

/// Live word, character, and line counts for a Markdown document.
public struct DocumentStats: Equatable, Sendable {
    public let words: Int
    public let characters: Int
    public let lines: Int

    public init(words: Int, characters: Int, lines: Int) {
        self.words = words
        self.characters = characters
        self.lines = lines
    }

    public static func compute(_ source: String) -> DocumentStats {
        guard !source.isEmpty else {
            return DocumentStats(words: 0, characters: 0, lines: 0)
        }
        var words = 0
        var inWord = false
        var lines = 1
        for ch in source {
            if ch.isNewline {
                lines += 1
                inWord = false
            } else if ch.isWhitespace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return DocumentStats(words: words, characters: source.count, lines: lines)
    }
}
