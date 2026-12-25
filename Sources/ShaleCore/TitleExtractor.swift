import Foundation

/// Resolves a clean document title from the first H1 heading or falls back to the filename.
public enum TitleExtractor {
    /// Returns the first level-1 heading in `markdown`, or the filename without extension, or `"Untitled"`.
    public static func extractTitle(from markdown: String, fileURL: URL? = nil) -> String {
        if let firstH1 = OutlineParser.parse(markdown).first(where: { $0.level == 1 }) {
            return plainText(firstH1.title)
        }

        if let fileURL {
            let stem = fileURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !stem.isEmpty {
                return stem
            }
        }

        return "Untitled"
    }

    /// Drops inline Markdown syntax (`**bold**`, `[text](url)`, `` `code` ``) so the title reads as rendered.
    private static func plainText(_ title: String) -> String {
        // Titles without inline syntax characters are returned untouched.
        guard title.contains(where: { "*_`[]\\&~".contains($0) }),
              let rendered = try? AttributedString(
            markdown: title,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return title
        }
        let plain = String(rendered.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? title : plain
    }
}
