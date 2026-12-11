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
    /// Extracts all GitHub-style blockquote alerts from Markdown text.
    public static func parse(_ markdown: String) -> [GitHubAlert] {
        var alerts: [GitHubAlert] = []
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)

        var activeKind: AlertKind?
        var bodyLines: [String] = []
        var startLine = 0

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
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            let trimmed = line.drop(while: { $0 == " " })

            guard trimmed.hasPrefix(">") else {
                flush(endLine: index)
                continue
            }

            var content = String(trimmed.dropFirst())
            if content.hasPrefix(" ") {
                content.removeFirst()
            }

            if activeKind == nil {
                if let kind = matchAlertHeader(content) {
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

    private static func matchAlertHeader(_ content: String) -> AlertKind? {
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!") && trimmed.hasSuffix("]") else {
            return nil
        }
        let token = String(trimmed.dropFirst(2).dropLast()).uppercased()
        return AlertKind(rawValue: token)
    }
}
