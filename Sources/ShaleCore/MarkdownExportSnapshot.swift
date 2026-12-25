import Foundation

/// The active document's values at the start of an export or copy action.
public struct MarkdownExportSnapshot: Sendable {
    public let markdown: String
    public let title: String
    public let basename: String

    public init(markdown: String, fileURL: URL? = nil) {
        self.markdown = markdown
        title = TitleExtractor.extractTitle(from: markdown, fileURL: fileURL)

        let fileStem = Self.sanitizedBasename(fileURL?.deletingPathExtension().lastPathComponent ?? "")
        let titleStem = Self.sanitizedBasename(title)
        let stem = fileStem.isEmpty ? titleStem : fileStem
        // Budget for the longest extension and the filesystem's decomposed filename.
        var remainingBytes = 250
        let prefix = stem.prefix { character in
            remainingBytes -= String(character).decomposedStringWithCanonicalMapping.utf8.count
            return remainingBytes >= 0
        }
        let fitted = prefix.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        basename = fitted.isEmpty ? "Untitled" : fitted
    }

    private static func sanitizedBasename(_ value: String) -> String {
        let invalid = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/\\:"))
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let sanitized = value
            .components(separatedBy: invalid)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return sanitized.trimmingCharacters(in: trim)
    }
}
