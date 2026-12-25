import Foundation

/// Outcome of comparing an incoming on-disk change against the editor's last known disk state.
public enum ExternalFileSyncDecision: Equatable, Sendable {
    case unchanged
    case reload(String)
    case conflict(diskText: String)
}

/// Decides whether an external file change can hot-reload cleanly or needs user conflict resolution.
public enum ExternalFileSyncPolicy {
    public static func evaluate(
        lastDiskText: String,
        currentText: String,
        incomingDiskText: String
    ) -> ExternalFileSyncDecision {
        // Compare bytes, not `String ==`: canonically equivalent text (NFC vs NFD) is still a
        // different file on disk, and callers track clean/dirty state byte-for-byte.
        if sameBytes(incomingDiskText, currentText) {
            return .unchanged
        }
        if sameBytes(incomingDiskText, lastDiskText) {
            return .unchanged
        }
        if sameBytes(currentText, lastDiskText) {
            return .reload(incomingDiskText)
        }
        return .conflict(diskText: incomingDiskText)
    }

    private static func sameBytes(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }
}
