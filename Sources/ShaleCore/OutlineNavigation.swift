import Foundation

/// The same heading occurrence for Preview and the native editor.
public struct OutlineTarget: Equatable, Sendable {
    public let heading: OutlineHeading
    /// The line in the original text, in UTF-16 units, excluding its terminator.
    public let sourceRange: NSRange
}

/// A document window's pending Outline navigation and independent pane delivery.
public struct OutlineNavigation: Sendable {
    public enum Pane: Hashable, Sendable {
        case preview
        case editor
    }

    public struct SourceVersion: Equatable, Sendable {
        public let documentID: UUID
        public let revision: UInt64

        /// Advance the revision on every source mutation, including undo.
        public init(documentID: UUID, revision: UInt64) {
            self.documentID = documentID
            self.revision = revision
        }
    }

    public struct Request: Equatable, Sendable {
        public let token: UUID
        public let heading: OutlineHeading
        public let source: SourceVersion
    }

    public private(set) var request: Request?
    private var consumedPanes: Set<Pane> = []

    public init() {}

    /// Every activation, including a repeat of the same row, replaces the pending request.
    public mutating func activate(_ heading: OutlineHeading, in source: SourceVersion) {
        request = Request(token: UUID(), heading: heading, source: source)
        consumedPanes.removeAll()
    }

    /// Call when the source revision or document identity changes.
    public mutating func sourceDidChange(to source: SourceVersion) {
        guard request?.source != source else { return }
        request = nil
        consumedPanes.removeAll()
    }

    /// Consume only the current request after the pane can reveal its resolved target.
    public mutating func consume(
        _ token: UUID,
        in pane: Pane,
        source: SourceVersion,
        markdown: String,
        whenReady: (OutlineTarget) -> Bool = { _ in true }
    ) -> OutlineTarget? {
        guard let request, request.token == token, request.source == source,
              !consumedPanes.contains(pane),
              let target = OutlineParser.resolve(
                  lineNumber: request.heading.lineNumber, slug: request.heading.slug, in: markdown
              ),
              whenReady(target) else { return nil }
        consumedPanes.insert(pane)
        return target
    }
}
