import Foundation

/// Resolves a clean document title from the first H1 heading or falls back to the filename.
public enum TitleExtractor {
    /// Returns the first level-1 heading in `markdown`, or the filename without extension, or `"Untitled"`.
    public static func extractTitle(from markdown: String, fileURL: URL? = nil) -> String {
        if let firstH1 = OutlineParser.parse(markdown).first(where: { $0.level == 1 }) {
            return firstH1.title
        }

        if let fileURL {
            let stem = fileURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !stem.isEmpty {
                return stem
            }
        }

        return "Untitled"
    }
}
