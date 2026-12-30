import Foundation

/// Supported GitHub-style alert callout kinds.
public enum AlertKind: String, CaseIterable, Sendable {
    case note = "NOTE"
    case tip = "TIP"
    case important = "IMPORTANT"
    case warning = "WARNING"
    case caution = "CAUTION"

    public var displayTitle: String {
        switch self {
        case .note: return "Note"
        case .tip: return "Tip"
        case .important: return "Important"
        case .warning: return "Warning"
        case .caution: return "Caution"
        }
    }

    public var systemImageName: String {
        switch self {
        case .note: return "info.circle"
        case .tip: return "lightbulb"
        case .important: return "exclamationmark.bubble"
        case .warning: return "exclamationmark.triangle"
        case .caution: return "exclamationmark.octagon"
        }
    }
}

/// A parsed GitHub-style blockquote alert (`> [!NOTE]`, `> [!TIP]`, etc.).
public struct GitHubAlert: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: AlertKind
    public let body: String
    /// 1-based start line in the Markdown source.
    public let startLine: Int
    /// 1-based end line in the Markdown source.
    public let endLine: Int

    public init(kind: AlertKind, body: String, startLine: Int, endLine: Int) {
        self.id = "\(startLine)-\(kind.rawValue)"
        self.kind = kind
        self.body = body
        self.startLine = startLine
        self.endLine = endLine
    }
}

/// Parses GitHub-style callout alerts (`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`).
public enum AlertParser {
    private final class CachedAlerts: NSObject {
        let alerts: [GitHubAlert]
        init(_ alerts: [GitHubAlert]) {
            self.alerts = alerts
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedAlerts> = {
            let cache = NSCache<NSString, CachedAlerts>()
            cache.countLimit = 64
            cache.totalCostLimit = 4 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    /// Fast zero-allocation UTF-8 prefilter checking whether `[!` appears anywhere in the source.
    private static func containsAlertMarker(_ markdown: String) -> Bool {
        var sawBracket = false
        for byte in markdown.utf8 {
            if sawBracket {
                if byte == 0x21 { return true } // '!'
                sawBracket = (byte == 0x5B)     // '['
            } else if byte == 0x5B {
                sawBracket = true
            }
        }
        return false
    }

    /// Extracts all GitHub-style blockquote alerts from Markdown text.
    public static func parse(_ markdown: String) -> [GitHubAlert] {
        guard !markdown.isEmpty, containsAlertMarker(markdown) else { return [] }
        let key = markdown as NSString
        if let cached = sharedCache.cache.object(forKey: key) {
            return cached.alerts
        }
        let parsed = parseUncached(markdown)
        sharedCache.cache.setObject(CachedAlerts(parsed), forKey: key, cost: markdown.utf8.count)
        return parsed
    }

    private static func parseUncached(_ markdown: String) -> [GitHubAlert] {
        var alerts: [GitHubAlert] = []
        // CRLF is one Swift Character, so split on encoded line feeds instead.
        let lines = MarkdownSourceLine.split(markdown).map(\.content)

        var activeKind: AlertKind?
        // GitHub only honours the marker on the first line of a blockquote.
        var isInsideQuote = false
        var bodyLines: [String] = []
        var startLine = 0
        var activeFence: Character?
        var activeFenceLength = 0
        var comment = HTMLCommentBlock()

        func flush(endLine: Int) {
            if let kind = activeKind {
                let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                alerts.append(
                    GitHubAlert(
                        kind: kind,
                        body: body,
                        startLine: startLine,
                        endLine: endLine
                    )
                )
                activeKind = nil
                bodyLines.removeAll()
                startLine = 0
            }
        }

        for (index, rawLine) in lines.enumerated() {
            let line: Substring = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            let trimmed = line.dropFirst(leadingSpaces)

            if activeFence == nil, comment.consume(line) {
                flush(endLine: index)
                isInsideQuote = false
                continue
            }

            if leadingSpaces < 4, let fence = parseFence(trimmed) {
                if let current = activeFence {
                    if current == fence.char && fence.length >= activeFenceLength && fence.isClosing {
                        activeFence = nil
                        activeFenceLength = 0
                    }
                } else {
                    flush(endLine: index)
                    isInsideQuote = false
                    activeFence = fence.char
                    activeFenceLength = fence.length
                }
                continue
            }

            if activeFence != nil {
                continue
            }

            guard leadingSpaces < 4, trimmed.hasPrefix(">") else {
                flush(endLine: index)
                isInsideQuote = false
                continue
            }
            let startsQuote = !isInsideQuote
            isInsideQuote = true

            var content = String(trimmed.dropFirst())
            if content.hasPrefix(" ") {
                content.removeFirst()
            }

            if activeKind == nil {
                // The marker only counts on the first line of a blockquote.
                if startsQuote, let kind = matchAlertHeader(content) {
                    activeKind = kind
                    startLine = index + 1
                    bodyLines = []
                }
            } else {
                bodyLines.append(content)
            }
        }

        flush(endLine: lines.count)
        return alerts
    }

    private static func parseFence(_ trimmed: Substring) -> (char: Character, length: Int, isClosing: Bool)? {
        guard let first = trimmed.first, first == "`" || first == "~" else {
            return nil
        }
        var count = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && trimmed[idx] == first {
            count += 1
            idx = trimmed.index(after: idx)
        }
        guard count >= 3 else { return nil }
        let rest = trimmed[idx...].trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") {
            return nil
        }
        return (first, count, rest.isEmpty)
    }

    static func matchAlertHeader(_ content: String) -> AlertKind? {
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!") && trimmed.hasSuffix("]") else {
            return nil
        }
        let token = String(trimmed.dropFirst(2).dropLast()).uppercased()
        return AlertKind(rawValue: token)
    }
}
