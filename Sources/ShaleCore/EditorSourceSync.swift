/// Reconciles a native editor's buffer with the last source it shared with its document.
public struct EditorSourceSync: Sendable {
    public enum CommitAction: Equatable, Sendable {
        case unchanged
        case publishEditor
        case reloadDocument
    }

    private var synchronizedSource: String

    public init(source: String) {
        synchronizedSource = source
    }

    /// Call when the editor is ready to display an external document change.
    public mutating func acceptDocument(_ document: String) -> Bool {
        guard !ExternalFileSyncPolicy.sameBytes(synchronizedSource, document) else { return false }
        synchronizedSource = document
        return true
    }

    /// Call after marked text ends or a regular edit finishes.
    public mutating func commit(editor: String, document: String) -> CommitAction {
        let documentChanged = acceptDocument(document)
        guard !ExternalFileSyncPolicy.sameBytes(editor, document) else { return .unchanged }
        if documentChanged { return .reloadDocument }
        synchronizedSource = editor
        return .publishEditor
    }
}
