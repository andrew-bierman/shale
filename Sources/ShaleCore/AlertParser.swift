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
        var activeKind: AlertKind?
        // GitHub only honours the marker on the first line of a blockquote.
        var isInsideQuote = false
        var bodyLines: [Substring] = []
        var startLine = 0
        var activeFence: Character?
        var activeFenceLength = 0
        var comment = HTMLCommentBlock()
        var lineCount = 0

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
                bodyLines.removeAll(keepingCapacity: true)
                startLine = 0
            }
        }

        forEachLine(in: markdown) { index, line in
            lineCount = index + 1
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            let trimmed = line.dropFirst(leadingSpaces)

            if activeFence == nil, comment.consume(line) {
                flush(endLine: index)
                isInsideQuote = false
                return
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
                return
            }

            if activeFence != nil {
                return
            }

            guard leadingSpaces < 4, trimmed.utf8.first == UInt8(ascii: ">") else {
                flush(endLine: index)
                isInsideQuote = false
                return
            }
            let startsQuote = !isInsideQuote
            isInsideQuote = true

            var content = trimmed.dropFirst()
            if content.utf8.first == UInt8(ascii: " ") {
                content = content.dropFirst()
            }

            if activeKind == nil {
                // The marker only counts on the first line of a blockquote.
                if startsQuote, let kind = matchAlertHeader(content) {
                    activeKind = kind
                    startLine = index + 1
                    bodyLines.removeAll(keepingCapacity: true)
                }
            } else {
                bodyLines.append(content)
            }
        }

        flush(endLine: lineCount)
        return alerts
    }

    /// Streams LF/CRLF lines in-place over UTF-8 without allocating intermediate line arrays.
    private static func forEachLine(in source: String, _ body: (Int, Substring) -> Void) {
        let bytes = source.utf8
        var start = bytes.startIndex
        var cursor = start
        var index = 0
        while cursor < bytes.endIndex {
            if bytes[cursor] == 0x0A {
                var end = cursor
                if end > start, bytes[bytes.index(before: end)] == 0x0D {
                    end = bytes.index(before: end)
                }
                if end > start, bytes[bytes.index(before: end)] == 0x0D {
                    end = bytes.index(before: end)
                }
                body(index, source[start..<end])
                index += 1
                cursor = bytes.index(after: cursor)
                start = cursor
            } else {
                cursor = bytes.index(after: cursor)
            }
        }
        var tailEnd = bytes.endIndex
        if tailEnd > start, bytes[bytes.index(before: tailEnd)] == 0x0D {
            tailEnd = bytes.index(before: tailEnd)
        }
        body(index, source[start..<tailEnd])
    }

    private static func trimHorizontalWhitespace(_ slice: Substring) -> Substring {
        var start = slice.startIndex
        var end = slice.endIndex
        while start < end {
            let scalar = slice[start].unicodeScalars.first!
            if scalar == " " || scalar == "\t" || (scalar.value >= 0x80 && CharacterSet.whitespaces.contains(scalar)) {
                start = slice.index(after: start)
            } else {
                break
            }
        }
        while end > start {
            let prev = slice.index(before: end)
            let scalar = slice[prev].unicodeScalars.last!
            if scalar == " " || scalar == "\t" || (scalar.value >= 0x80 && CharacterSet.whitespaces.contains(scalar)) {
                end = prev
            } else {
                break
            }
        }
        return slice[start..<end]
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
        let rest = trimHorizontalWhitespace(trimmed[idx...])
        if first == "`" && rest.utf8.contains(UInt8(ascii: "`")) {
            return nil
        }
        return (first, count, rest.isEmpty)
    }

    static func matchAlertHeader(_ content: String) -> AlertKind? {
        matchAlertHeader(content[...])
    }

    static func matchAlertHeader(_ content: Substring) -> AlertKind? {
        let trimmed = trimHorizontalWhitespace(content)
        guard trimmed.utf8.count >= 6,
              trimmed.hasPrefix("[!"),
              trimmed.hasSuffix("]") else {
            return nil
        }
        let inner = trimmed.dropFirst(2).dropLast()
        let utf8 = inner.utf8
        for byte in utf8 where byte >= 0x80 {
            return AlertKind(rawValue: String(inner).uppercased())
        }
        switch utf8.count {
        case 3:
            return asciiEqualsLower(utf8, "tip") ? .tip : nil
        case 4:
            return asciiEqualsLower(utf8, "note") ? .note : nil
        case 7:
            if asciiEqualsLower(utf8, "warning") { return .warning }
            if asciiEqualsLower(utf8, "caution") { return .caution }
            return nil
        case 9:
            return asciiEqualsLower(utf8, "important") ? .important : nil
        default:
            return nil
        }
    }

    private static func asciiEqualsLower(_ slice: Substring.UTF8View, _ lowerLiteral: StaticString) -> Bool {
        var idx = slice.startIndex
        var offset = 0
        let ptr = lowerLiteral.utf8Start
        let len = lowerLiteral.utf8CodeUnitCount
        while idx < slice.endIndex && offset < len {
            let b = slice[idx]
            let lower = (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z")) ? (b | 0x20) : b
            if lower != ptr[offset] { return false }
            idx = slice.index(after: idx)
            offset += 1
        }
        return idx == slice.endIndex && offset == len
    }
}
