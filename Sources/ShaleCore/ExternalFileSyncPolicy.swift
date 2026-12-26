import Foundation

/// Outcome of comparing an incoming on-disk change against the editor's last known disk state.
public enum ExternalFileSyncDecision: Equatable, Sendable {
    case unchanged
    /// The disk holds an earlier save of this document. It is the new baseline; nothing else changes.
    case ownWrite(String)
    case reload(String)
    case conflict(diskText: String)
}

/// Decides whether an external file change can hot-reload cleanly or needs user conflict resolution.
public enum ExternalFileSyncPolicy {
    public static func evaluate(
        lastDiskText: String,
        currentText: String,
        incomingDiskText: String,
        isOwnWrite: Bool = false,
        mayReload: Bool = true
    ) -> ExternalFileSyncDecision {
        // Compare bytes, not `String ==`: canonically equivalent text (NFC vs NFD) is still a
        // different file on disk, and callers track clean/dirty state byte-for-byte.
        if sameBytes(incomingDiskText, currentText) {
            return .unchanged
        }
        if sameBytes(incomingDiskText, lastDiskText) {
            return .unchanged
        }
        if isOwnWrite {
            return .ownWrite(incomingDiskText)
        }
        if mayReload, sameBytes(currentText, lastDiskText) {
            return .reload(incomingDiskText)
        }
        return .conflict(diskText: incomingDiskText)
    }

    private static func sameBytes(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }
}

/// What is on disk at the moment a save is about to overwrite it.
public enum SaveDiskState: Equatable, Sendable {
    /// The file holds this UTF-8 text.
    case text(String)
    /// The file holds bytes that are not UTF-8, so it is certainly not something the editor wrote.
    /// `lossyText` is a repaired decoding, good enough to show and to tell two such states apart.
    case undecodable(lossyText: String)
    /// There is no file, so a write cannot destroy anything.
    case missing
    /// The file exists but could not be read; nothing is known about its content.
    case unverifiable

    /// Classifies the bytes read from the file.
    public static func decoding(_ data: Data) -> SaveDiskState {
        if let text = String(data: data, encoding: .utf8) {
            return SaveDiskState.text(text)
        }
        return SaveDiskState.undecodable(lossyText: String(decoding: data, as: UTF8.self))
    }
}

/// What a save must do, given what is on disk right before it would write.
public enum SaveDecision: Equatable, Sendable {
    /// Write the editor text: the disk holds nothing that would be lost.
    case write
    /// Nothing to write.
    case skip
    /// Do not write. The editor has no edits of its own, so take the newer disk text instead.
    case adoptDisk(String)
    /// Do not write. The user must choose between the editor text and this disk text.
    case conflict(diskText: String)
}

extension ExternalFileSyncPolicy {
    /// Decides whether a save may overwrite the file.
    ///
    /// A save never writes over disk content that differs from `lastDiskText` (what was last read
    /// from or written to the file). The one exception is `keepingLocalEdits`: the user was shown
    /// `lastDiskText` as the conflicting disk content and chose the editor text over it.
    ///
    /// - Parameters:
    ///   - lastDiskText: The text last read from or written to the file, or, after the user chose
    ///     to keep local edits, the disk text they chose to overwrite.
    ///   - currentText: The editor text the save would write.
    ///   - disk: What is on disk now.
    ///   - hasUnsavedChanges: Whether there is anything pending to write.
    ///   - keepingLocalEdits: Whether this save carries out an explicit "keep local edits" choice.
    ///   - autoReloadsWhenClean: Whether newer disk text may replace an unedited editor without
    ///     asking. When false, that case is a conflict so the user is asked.
    public static func saveDecision(
        lastDiskText: String,
        currentText: String,
        disk: SaveDiskState,
        hasUnsavedChanges: Bool,
        keepingLocalEdits: Bool = false,
        autoReloadsWhenClean: Bool = true
    ) -> SaveDecision {
        guard hasUnsavedChanges else { return SaveDecision.skip }

        switch disk {
        case .missing, .unverifiable:
            // Nothing readable would be lost, and the editor may hold the only copy of the text.
            return SaveDecision.write
        case .undecodable(let lossyText):
            if keepingLocalEdits, sameBytes(lossyText, lastDiskText) {
                return SaveDecision.write
            }
            return SaveDecision.conflict(diskText: lossyText)
        case .text(let diskText):
            if sameBytes(diskText, lastDiskText) || sameBytes(diskText, currentText) {
                return SaveDecision.write
            }
            if !keepingLocalEdits, autoReloadsWhenClean, sameBytes(currentText, lastDiskText) {
                return SaveDecision.adoptDisk(diskText)
            }
            return SaveDecision.conflict(diskText: diskText)
        }
    }
}
