import Foundation
import HighlightSwift
import SwiftUI

public enum CodeFenceLanguage: String, CaseIterable, Sendable {
    case swift, python, typescript, javascript, rust, go, json, yaml, toml
    case bash, sql, html, css, markdown, c, cpp, java, kotlin, ruby, diff, shell, lua, csharp

    public init?(fenceTag: String) {
        guard let normalized = Self.extractPrimaryTag(from: fenceTag) else {
            return nil
        }
        self.init(normalizedTag: normalized)
    }

    fileprivate init?(normalizedTag tag: String) {
        switch tag {
        case "py", "python3", "pyi": self = .python
        case "ts", "tsx", "mts", "cts", "typescriptreact": self = .typescript
        case "js", "jsx", "mjs", "cjs", "javascriptreact": self = .javascript
        case "rs", "rust-lang", "rustlang": self = .rust
        case "golang": self = .go
        case "jsonc", "jsonl", "ndjson": self = .json
        case "yml", "github-actions": self = .yaml
        case "ini", "cfg", "conf", "cargo-toml": self = .toml
        case "sh", "zsh", "fish", "ksh": self = .bash
        case "postgres", "postgresql", "psql", "plpgsql", "sqlite", "sqlite3", "mysql", "mariadb", "tsql", "duckdb":
            self = .sql
        case "xml", "htm", "svg", "xhtml": self = .html
        case "scss", "less": self = .css
        case "md", "mdx", "gfm": self = .markdown
        case "h": self = .c
        case "c++", "cc", "cxx", "hpp", "hxx", "hh": self = .cpp
        case "kt", "kts": self = .kotlin
        case "rb": self = .ruby
        case "patch", "udiff", "git-diff": self = .diff
        case "console", "shellsession": self = .shell
        case "cs", "c#", "dotnet": self = .csharp
        default: self.init(rawValue: tag)
        }
    }

    /// Extracts and lowercases the primary language token from a fence info string using a fast ASCII UTF-8 scan.
    fileprivate static func extractPrimaryTag(from fenceTag: String) -> String? {
        // Only the first word of an info string names the language: `swift {1,3}`, `js title="x"`.
        let utf8 = fenceTag.utf8
        var start = utf8.startIndex
        let end = utf8.endIndex
        while start < end {
            let b = utf8[start]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C {
                start = utf8.index(after: start)
            } else if b >= 0x80 {
                let fallback = fenceTag.trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix { !$0.isWhitespace && $0 != "{" && $0 != "," }
                    .lowercased()
                return fallback.isEmpty ? nil : fallback
            } else {
                break
            }
        }
        // Longest valid language tag or alias fits well within 24 ASCII bytes (e.g. "typescriptreact").
        var lowerBytes: [UInt8] = []
        lowerBytes.reserveCapacity(16)
        var cursor = start
        while cursor < end {
            let b = utf8[cursor]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C ||
                b == 0x7B || b == 0x2C { // '{' or ','
                break
            }
            if b >= 0x80 {
                guard let scalarIdx = cursor.samePosition(in: fenceTag.unicodeScalars) else {
                    return nil
                }
                if fenceTag.unicodeScalars[scalarIdx].properties.isWhitespace {
                    break
                }
                return nil
            }
            if lowerBytes.count >= 24 {
                return nil
            }
            lowerBytes.append((b >= 0x41 && b <= 0x5A) ? (b + 0x20) : b)
            cursor = utf8.index(after: cursor)
        }
        guard !lowerBytes.isEmpty else { return nil }
        return String(decoding: lowerBytes, as: UTF8.self)
    }

    /// Bundled HighlightSwift / highlight.js grammar identifier.
    public var highlightGrammar: String {
        grammar
    }

    /// Human-readable canonical language label for UI headers and accessibility descriptions.
    public var displayName: String {
        switch self {
        case .swift: "Swift"
        case .python: "Python"
        case .typescript: "TypeScript"
        case .javascript: "JavaScript"
        case .rust: "Rust"
        case .go: "Go"
        case .json: "JSON"
        case .yaml: "YAML"
        case .toml: "TOML"
        case .bash: "Bash"
        case .sql: "SQL"
        case .html: "HTML"
        case .css: "CSS"
        case .markdown: "Markdown"
        case .c: "C"
        case .cpp: "C++"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .ruby: "Ruby"
        case .diff: "Diff"
        case .shell: "Shell"
        case .lua: "Lua"
        case .csharp: "C#"
        }
    }

    /// Canonical tag plus recognized aliases mapping to this language grammar.
    public var supportedAliases: [String] {
        switch self {
        case .swift: ["swift"]
        case .python: ["python", "py", "python3", "pyi"]
        case .typescript: ["typescript", "ts", "tsx", "mts", "cts", "typescriptreact"]
        case .javascript: ["javascript", "js", "jsx", "mjs", "cjs", "javascriptreact"]
        case .rust: ["rust", "rs", "rust-lang", "rustlang"]
        case .go: ["go", "golang"]
        case .json: ["json", "jsonc", "jsonl", "ndjson"]
        case .yaml: ["yaml", "yml", "github-actions"]
        case .toml: ["toml", "ini", "cfg", "conf", "cargo-toml"]
        case .bash: ["bash", "sh", "zsh", "fish", "ksh"]
        case .sql: ["sql", "postgres", "postgresql", "psql", "plpgsql", "sqlite", "sqlite3", "mysql", "mariadb", "tsql", "duckdb"]
        case .html: ["html", "xml", "htm", "svg", "xhtml"]
        case .css: ["css", "scss", "less"]
        case .markdown: ["markdown", "md", "mdx", "gfm"]
        case .c: ["c", "h"]
        case .cpp: ["cpp", "c++", "cc", "cxx", "hpp", "hxx", "hh"]
        case .java: ["java"]
        case .kotlin: ["kotlin", "kt", "kts"]
        case .ruby: ["ruby", "rb"]
        case .diff: ["diff", "patch", "udiff", "git-diff"]
        case .shell: ["shell", "console", "shellsession"]
        case .lua: ["lua"]
        case .csharp: ["csharp", "cs", "c#", "dotnet"]
        }
    }

    /// Dialect-aware display label for a fence info string (e.g. `"TSX"` for `tsx`, `"PostgreSQL"` for `postgresql`).
    public static func displayName(forFenceTag fenceTag: String) -> String? {
        guard let normalized = extractPrimaryTag(from: fenceTag),
              let language = CodeFenceLanguage(normalizedTag: normalized) else {
            return nil
        }
        switch normalized {
        case "tsx", "typescriptreact": return "TSX"
        case "jsx", "javascriptreact": return "JSX"
        case "postgres", "postgresql", "psql": return "PostgreSQL"
        case "plpgsql": return "PL/pgSQL"
        case "sqlite", "sqlite3": return "SQLite"
        case "mysql": return "MySQL"
        case "mariadb": return "MariaDB"
        case "tsql": return "T-SQL"
        case "duckdb": return "DuckDB"
        case "mdx": return "MDX"
        case "scss": return "SCSS"
        case "less": return "Less"
        case "xml": return "XML"
        case "svg": return "SVG"
        case "zsh": return "Zsh"
        case "fish": return "Fish"
        case "ini": return "INI"
        case "patch": return "Patch"
        case "jsonc": return "JSONC"
        case "jsonl", "ndjson": return "JSON Lines"
        default: return language.displayName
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

/// Structured metadata parsed from a fenced code block's info string (`tsx {1,3-5} title="App.tsx"`).
public struct CodeFenceInfo: Equatable, Sendable {
    /// Upper bound on parsed 1-based highlighted line numbers so untrusted ranges stay O(1) bounded.
    public static let maxHighlightedLineNumber = 10_000

    public let language: CodeFenceLanguage?
    public let rawTag: String?
    public let displayLabel: String?
    public let title: String?
    public let highlightedLines: IndexSet

    public init(
        language: CodeFenceLanguage?,
        rawTag: String?,
        displayLabel: String?,
        title: String?,
        highlightedLines: IndexSet = IndexSet()
    ) {
        self.language = language
        self.rawTag = rawTag
        self.displayLabel = displayLabel
        self.title = title
        self.highlightedLines = highlightedLines
    }

    public static func parse(_ infoString: String?) -> CodeFenceInfo {
        guard let infoString else {
            return CodeFenceInfo(language: nil, rawTag: nil, displayLabel: nil, title: nil)
        }
        let trimmed = infoString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return CodeFenceInfo(language: nil, rawTag: nil, displayLabel: nil, title: nil)
        }

        let rawTag: String?
        if trimmed.first == "{" {
            rawTag = nil
        } else {
            let token = trimmed.prefix { !$0.isWhitespace && $0 != "{" && $0 != "," }
            if token.contains("=") {
                rawTag = nil
            } else {
                rawTag = token.isEmpty ? nil : String(token)
            }
        }

        let language = rawTag.flatMap { CodeFenceLanguage(fenceTag: $0) }
        let displayLabel = rawTag.flatMap { CodeFenceLanguage.displayName(forFenceTag: $0) }
        let title = parseTitleAttribute(in: trimmed)
        let highlightedLines = parseHighlightedLines(in: trimmed)

        return CodeFenceInfo(
            language: language,
            rawTag: rawTag,
            displayLabel: displayLabel,
            title: title,
            highlightedLines: highlightedLines
        )
    }

    private static func parseTitleAttribute(in info: String) -> String? {
        for key in ["title=", "filename=", "file="] {
            guard let range = info.range(of: key, options: [.caseInsensitive]) else { continue }
            if range.lowerBound > info.startIndex {
                let prev = info[info.index(before: range.lowerBound)]
                if prev.isLetter || prev.isNumber || prev == "_" || prev == "-" {
                    continue
                }
            }
            let after = info[range.upperBound...]
            guard let first = after.first else { continue }
            if first == "\"" || first == "'" {
                let quote = first
                let bodyStart = after.index(after: after.startIndex)
                var cursor = bodyStart
                while cursor < after.endIndex {
                    if after[cursor] == quote {
                        let candidate = String(after[bodyStart..<cursor])
                        return candidate.isEmpty ? nil : candidate
                    }
                    cursor = after.index(after: cursor)
                }
            } else {
                let unquoted = after.prefix { !$0.isWhitespace && $0 != "," && $0 != "{" }
                if !unquoted.isEmpty {
                    return String(unquoted)
                }
            }
        }
        return nil
    }

    private static func parseHighlightedLines(in info: String) -> IndexSet {
        var lines = IndexSet()
        if let openBrace = info.firstIndex(of: "{"),
           let closeBrace = info[openBrace...].firstIndex(of: "}"),
           closeBrace > info.index(after: openBrace) {
            let spec = info[info.index(after: openBrace)..<closeBrace]
            insertLineRanges(from: spec, into: &lines)
        }
        if let hlRange = info.range(of: "hl_lines=", options: [.caseInsensitive]) {
            let after = info[hlRange.upperBound...]
            let spec: Substring
            if let first = after.first, (first == "\"" || first == "'") {
                let rest = after.dropFirst()
                spec = rest.prefix { $0 != first }
            } else {
                spec = after.prefix { !$0.isWhitespace }
            }
            insertLineRanges(from: spec, into: &lines)
        }
        return lines
    }

    private static func insertLineRanges(from spec: Substring, into lines: inout IndexSet) {
        for rawPart in spec.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let part = rawPart.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            if let dash = part.firstIndex(of: "-") {
                let lhs = part[..<dash].trimmingCharacters(in: .whitespaces)
                let rhs = part[part.index(after: dash)...].trimmingCharacters(in: .whitespaces)
                guard let start = Int(lhs), let end = Int(rhs), start > 0, end >= start else { continue }
                let clampedStart = min(start, maxHighlightedLineNumber)
                let clampedEnd = min(end, maxHighlightedLineNumber)
                if clampedStart <= clampedEnd {
                    lines.insert(integersIn: clampedStart...clampedEnd)
                }
            } else if let line = Int(part), line > 0, line <= maxHighlightedLineNumber {
                lines.insert(line)
            }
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

    /// Default upper bound (128 KiB) above which raw code fences skip JS tokenization to protect editor responsiveness.
    public static let defaultMaxHighlightableUTF8Bytes = 128 * 1024

    private final class CachedResult: NSObject {
        let result: Result
        init(_ result: Result) {
            self.result = result
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedResult> = {
            let cache = NSCache<NSString, CachedResult>()
            cache.countLimit = 256
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
    }

    private actor InFlightCoalescer {
        private var tasks: [String: Task<Result?, Never>] = [:]

        func run(
            key: String,
            operation: @Sendable @escaping () async -> Result?
        ) async -> Result? {
            if let existing = tasks[key] {
                return await existing.value
            }
            let task = Task {
                await operation()
            }
            tasks[key] = task
            let value = await task.value
            tasks[key] = nil
            return value
        }
    }

    private static let sharedCache = CacheBox()
    private static let sharedEngine = Highlight()
    private static let coalescer = InFlightCoalescer()
    private let engine = Self.sharedEngine
    public let maxHighlightableUTF8Bytes: Int

    public init(maxHighlightableUTF8Bytes: Int = Self.defaultMaxHighlightableUTF8Bytes) {
        self.maxHighlightableUTF8Bytes = max(0, maxHighlightableUTF8Bytes)
    }

    public func highlight(
        _ source: String,
        fenceTag: String?,
        appearance: Appearance
    ) async -> Result {
        let plain = Result(source: source, styledText: nil, backgroundColor: nil)
        guard !source.isEmpty,
              source.utf8.count <= maxHighlightableUTF8Bytes,
              let fenceTag,
              let language = CodeFenceLanguage(fenceTag: fenceTag),
              !Task.isCancelled else { return plain }

        #if os(macOS)
        let rawKey = "\(appearance == .dark ? "d" : "l")|\(language.grammar)|\(source)"
        let cacheKey = rawKey as NSString
        if let cached = Self.sharedCache.cache.object(forKey: cacheKey) {
            return cached.result
        }

        let engine = self.engine
        let grammar = language.grammar
        let colors: HighlightColors = appearance == .dark ? .dark(.github) : .light(.github)
        let highlighted = await Self.coalescer.run(key: rawKey) {
            if let cached = Self.sharedCache.cache.object(forKey: rawKey as NSString) {
                return cached.result
            }
            do {
                let result = try await engine.request(
                    source,
                    mode: .languageAlias(grammar),
                    colors: colors
                )
                guard !result.isUndefined,
                      !result.hasIllegal,
                      result.attributedText.unicodeScalars.elementsEqual(source.unicodeScalars)
                else { return nil }

                let computed = Result(
                    source: source,
                    styledText: result.attributedText,
                    backgroundColor: result.backgroundColor
                )
                Self.sharedCache.cache.setObject(
                    CachedResult(computed),
                    forKey: rawKey as NSString,
                    cost: source.utf8.count
                )
                return computed
            } catch {
                return nil
            }
        }
        guard !Task.isCancelled, let highlighted else { return plain }
        return highlighted
        #else
        return plain
        #endif
    }
}
