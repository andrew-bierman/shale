import Foundation

/// The active document's values at the start of an export or copy action.
public struct MarkdownExportSnapshot: Sendable {
    public let markdown: String
    public let title: String
    public let basename: String

    private static let invalidBasenameCharacters: CharacterSet = CharacterSet.controlCharacters
        .union(.newlines)
        .union(CharacterSet(charactersIn: "/\\:"))
    private static let trimmedBasenameCharacters: CharacterSet = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "."))

    public init(markdown: String, fileURL: URL? = nil) {
        self.markdown = markdown
        let extractedTitle = TitleExtractor.extractTitle(from: markdown, fileURL: fileURL)
        title = extractedTitle

        let fileStem = fileURL.map { Self.sanitizedBasename($0.deletingPathExtension().lastPathComponent) } ?? ""
        let stem = fileStem.isEmpty ? Self.sanitizedBasename(extractedTitle) : fileStem
        // Budget for the longest extension and the filesystem's decomposed filename.
        let prefix: Substring
        if stem.utf8.count <= 250, stem.utf8.allSatisfy({ $0 < 0x80 }) {
            prefix = stem[...]
        } else {
            var remainingBytes = 250
            prefix = stem.prefix { character in
                let decomposedBytes = character.isASCII
                    ? character.utf8.count
                    : String(character).decomposedStringWithCanonicalMapping.utf8.count
                remainingBytes -= decomposedBytes
                return remainingBytes >= 0
            }
        }
        let fitted = prefix.trimmingCharacters(in: Self.trimmedBasenameCharacters)
        basename = fitted.isEmpty ? "Untitled" : fitted
    }

    private static func sanitizedBasename(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        let sanitized = value
            .components(separatedBy: invalidBasenameCharacters)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return sanitized.trimmingCharacters(in: trimmedBasenameCharacters)
    }
}
