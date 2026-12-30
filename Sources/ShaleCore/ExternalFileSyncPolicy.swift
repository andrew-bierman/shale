import Foundation

/// User-configured external file reload preference mapped from `ShaleConfig.externalReloadBehavior`.
public enum ExternalFileReloadMode: String, Equatable, Hashable, CaseIterable, Sendable {
    case autoReloadWhenClean = "Auto-reload when clean"
    case alwaysAsk = "Always ask before reloading"
    case disabled = "Disabled"

    /// Resolves a config string, defaulting safely to `.autoReloadWhenClean`.
    public init(configValue: String) {
        self = ExternalFileReloadMode(rawValue: configValue) ?? .autoReloadWhenClean
    }
}

/// Detected newline convention for a Markdown file.
public enum LineEndingStyle: String, Equatable, Hashable, Sendable {
    case none
    case lf
    case crlf
    case mixed
}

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

    /// Policy evaluation incorporating the user's `ExternalFileReloadMode` preference.
    public static func evaluate(
        lastDiskText: String,
        currentText: String,
        incomingDiskText: String,
        reloadMode: ExternalFileReloadMode,
        isOwnWrite: Bool = false,
        mayReload: Bool = true
    ) -> ExternalFileSyncDecision {
        switch reloadMode {
        case .disabled:
            if sameBytes(incomingDiskText, currentText) || sameBytes(incomingDiskText, lastDiskText) {
                return .unchanged
            }
            return isOwnWrite ? .ownWrite(incomingDiskText) : .unchanged
        case .alwaysAsk:
            return evaluate(
                lastDiskText: lastDiskText,
                currentText: currentText,
                incomingDiskText: incomingDiskText,
                isOwnWrite: isOwnWrite,
                mayReload: false
            )
        case .autoReloadWhenClean:
            return evaluate(
                lastDiskText: lastDiskText,
                currentText: currentText,
                incomingDiskText: incomingDiskText,
                isOwnWrite: isOwnWrite,
                mayReload: mayReload
            )
        }
    }

    /// Detects whether `text` uses LF, CRLF, mixed, or no line endings in a single UTF-8 pass.
    public static func detectLineEndingStyle(_ text: String) -> LineEndingStyle {
        var hasLF = false
        var hasCRLF = false
        var prevWasCR = false
        for byte in text.utf8 {
            if byte == 0x0A {
                if prevWasCR {
                    hasCRLF = true
                } else {
                    hasLF = true
                }
                if hasLF && hasCRLF {
                    return .mixed
                }
                prevWasCR = false
            } else {
                prevWasCR = (byte == 0x0D)
            }
        }
        if hasCRLF { return .crlf }
        if hasLF { return .lf }
        return .none
    }

    /// Returns `true` when `lhs` and `rhs` differ in raw UTF-8 bytes solely due to `\r\n` vs `\n`.
    public static func isLineEndingOnlyDifference(_ lhs: String, _ rhs: String) -> Bool {
        guard !sameBytes(lhs, rhs) else { return false }
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        var i = 0
        var j = 0
        while i < lhsBytes.count || j < rhsBytes.count {
            if i + 1 < lhsBytes.count && lhsBytes[i] == 0x0D && lhsBytes[i + 1] == 0x0A {
                i += 1
            }
            if j + 1 < rhsBytes.count && rhsBytes[j] == 0x0D && rhsBytes[j + 1] == 0x0A {
                j += 1
            }
            guard i < lhsBytes.count && j < rhsBytes.count, lhsBytes[i] == rhsBytes[j] else {
                return false
            }
            i += 1
            j += 1
        }
        return true
    }

    /// Whether the document holds nothing that still has to be written.
    ///
    /// - Parameters:
    ///   - verifiedDiskText: What the file is known to hold, or nil while that is not known: it has
    ///     not been read yet, nothing is watching it, or a conflict is unresolved.
    ///   - hasFile: Whether the document has a file. Without one, only an empty document is clean.
    public static func isClean(currentText: String, verifiedDiskText: String?, hasFile: Bool) -> Bool {
        guard hasFile else { return currentText.isEmpty }
        guard let verifiedDiskText else { return false }
        return sameBytes(currentText, verifiedDiskText)
    }

    public static func sameBytes(_ lhs: String, _ rhs: String) -> Bool {
        let lhsUTF8 = lhs.utf8
        let rhsUTF8 = rhs.utf8
        guard lhsUTF8.count == rhsUTF8.count else { return false }
        let sharedStorage = lhsUTF8.withContiguousStorageIfAvailable { lhsBuf in
            rhsUTF8.withContiguousStorageIfAvailable { rhsBuf in
                lhsBuf.baseAddress == rhsBuf.baseAddress
            }
        }
        if sharedStorage == true {
            return true
        }
        return lhsUTF8.elementsEqual(rhsUTF8)
    }
}

/// What a save request does after waiting for a save that was already running.
public enum JoinedSaveOutcome: Equatable, Sendable {
    /// The running save covered this request; report whether it succeeded.
    case finished(Bool)
    /// The running save did not cover this request, so it must save as well.
    case saveAgain
}

extension ExternalFileSyncPolicy {
    /// A running save holds the text as it was when that save started, so a request made meanwhile
    /// is covered only if nothing is left to write.
    ///
    /// - Parameters:
    ///   - succeeded: Whether the running save succeeded.
    ///   - hasUnsavedChanges: Whether edits remain after it.
    ///   - isAutosave: Whether the waiting request is an autosave. One that a person asked for is
    ///     tried again after a failure, so that the failure is reported.
    ///   - keepingLocalEdits: Whether the waiting request carries out "Keep Local Edits".
    public static func afterJoinedSave(
        succeeded: Bool,
        hasUnsavedChanges: Bool,
        isAutosave: Bool,
        keepingLocalEdits: Bool
    ) -> JoinedSaveOutcome {
        if keepingLocalEdits { return .saveAgain }
        if succeeded { return hasUnsavedChanges ? .saveAgain : .finished(true) }
        return isAutosave ? .finished(false) : .saveAgain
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
        if let text = MarkdownText.decode(data) {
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
