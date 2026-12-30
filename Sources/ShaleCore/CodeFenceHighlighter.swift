import Foundation
import HighlightSwift
import SwiftUI

public enum CodeFenceLanguage: String, CaseIterable, Sendable {
    case swift, python, typescript, javascript, rust, go, json, yaml, toml
    case bash, sql, html, css, markdown, c, cpp, java, kotlin, ruby, diff, shell, lua, csharp

    public init?(fenceTag: String) {
        // Only the first word of an info string names the language: `swift {1,3}`, `js title="x"`.
        let tag: String
        let utf8 = fenceTag.utf8
        var start = utf8.startIndex
        let end = utf8.endIndex
        var usedFallback = false
        var fallbackTag = ""
        while start < end {
            let b = utf8[start]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C {
                start = utf8.index(after: start)
            } else if b >= 0x80 {
                usedFallback = true
                fallbackTag = fenceTag.trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix { !$0.isWhitespace && $0 != "{" && $0 != "," }
                    .lowercased()
                break
            } else {
                break
            }
        }
        if usedFallback {
            tag = fallbackTag
        } else {
            // Longest valid language tag or alias is 12 ASCII bytes ("shellsession", "postgresql").
            var lowerBytes: [UInt8] = []
            lowerBytes.reserveCapacity(12)
            var cursor = start
            while cursor < end {
                let b = utf8[cursor]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C ||
                    b == 0x7B || b == 0x2C { // '{' or ','
                    break
                }
                if b >= 0x80 {
                    // Non-ASCII byte inside token: check if it's Unicode whitespace (stops token) or non-matching char.
                    guard let scalarIdx = cursor.samePosition(in: fenceTag.unicodeScalars) else {
                        return nil
                    }
                    if fenceTag.unicodeScalars[scalarIdx].properties.isWhitespace {
                        break
                    }
                    return nil
                }
                if lowerBytes.count >= 12 {
                    return nil
                }
                lowerBytes.append((b >= 0x41 && b <= 0x5A) ? (b + 0x20) : b)
                cursor = utf8.index(after: cursor)
            }
            guard !lowerBytes.isEmpty else { return nil }
            tag = String(decoding: lowerBytes, as: UTF8.self)
        }
        switch tag {
        case "py", "python3": self = .python
        case "ts", "tsx", "mts", "cts": self = .typescript
        case "js", "jsx", "mjs", "cjs": self = .javascript
        case "rs": self = .rust
        case "golang": self = .go
        case "jsonc", "jsonl": self = .json
        case "yml": self = .yaml
        case "sh", "zsh", "fish": self = .bash
        case "postgres", "postgresql", "sqlite", "mysql": self = .sql
        case "xml", "htm", "svg", "xhtml": self = .html
        case "scss", "less": self = .css
        case "md", "mdx": self = .markdown
        case "h": self = .c
        case "c++", "cc", "cxx", "hpp", "hxx", "hh": self = .cpp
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
