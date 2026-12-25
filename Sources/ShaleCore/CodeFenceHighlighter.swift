import Foundation
import HighlightSwift
import SwiftUI

public enum CodeFenceLanguage: String, CaseIterable, Sendable {
    case swift, python, typescript, javascript, rust, go, json, yaml, toml
    case bash, sql, html, css, markdown, c, cpp, java, kotlin, ruby, diff, shell, lua, csharp

    public init?(fenceTag: String) {
        // Only the first word of an info string names the language: `swift {1,3}`, `js title="x"`.
        let tag = fenceTag.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix { !$0.isWhitespace && $0 != "{" && $0 != "," }
            .lowercased()
        switch tag {
        case "py": self = .python
        case "ts", "tsx": self = .typescript
        case "js", "jsx", "mjs", "cjs": self = .javascript
        case "rs": self = .rust
        case "golang": self = .go
        case "yml": self = .yaml
        case "sh", "zsh": self = .bash
        case "xml", "htm": self = .html
        case "md": self = .markdown
        case "c++", "cc", "cxx", "hpp": self = .cpp
        case "kt", "kts": self = .kotlin
        case "rb": self = .ruby
        case "patch": self = .diff
        case "console", "shellsession": self = .shell
        case "cs", "c#": self = .csharp
        default: self.init(rawValue: tag)
        }
    }

    fileprivate var grammar: String {
        switch self {
        case .html: "xml"
        case .toml: "ini"
        default: rawValue
        }
    }
}

public struct CodeFenceHighlighter: Sendable {
    public enum Appearance: Sendable {
        case light, dark
    }

    public struct Result: Sendable {
        public let source: String
        public let styledText: AttributedString?
        public let backgroundColor: Color?
    }

    private let engine = Highlight()

    public init() {}

    public func highlight(
        _ source: String,
        fenceTag: String?,
        appearance: Appearance
    ) async -> Result {
        let plain = Result(source: source, styledText: nil, backgroundColor: nil)
        guard !source.isEmpty,
              let fenceTag,
              let language = CodeFenceLanguage(fenceTag: fenceTag),
              !Task.isCancelled else { return plain }

        #if os(macOS)
        let colors: HighlightColors = appearance == .dark ? .dark(.github) : .light(.github)
        do {
            let result = try await engine.request(
                source,
                mode: .languageAlias(language.grammar),
                colors: colors
            )
            guard !result.isUndefined,
                  !result.hasIllegal,
                  !Task.isCancelled,
                  String(result.attributedText.characters).utf8.elementsEqual(source.utf8)
            else { return plain }

            return Result(
                source: source,
                styledText: result.attributedText,
                backgroundColor: result.backgroundColor
            )
        } catch {
            return plain
        }
        #else
        return plain
        #endif
    }
}
