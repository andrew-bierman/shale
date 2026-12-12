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
        guard !synchronizedSource.utf8.elementsEqual(document.utf8) else { return false }
        synchronizedSource = document
        return true
    }

    /// Call after marked text ends or a regular edit finishes.
    public mutating func commit(editor: String, document: String) -> CommitAction {
        let documentChanged = acceptDocument(document)
        guard !editor.utf8.elementsEqual(document.utf8) else { return .unchanged }
        if documentChanged { return .reloadDocument }
        synchronizedSource = editor
        return .publishEditor
    }
}
