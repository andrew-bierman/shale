#if os(iOS)
import SwiftUI
import UIKit
import os
import ShaleCore

/// Holds a security-scoped URL open for as long as a document or folder is in use.
@MainActor
final class FileAccessScope {
    let url: URL
    private let didStartAccess: Bool

    init(_ url: URL) {
        self.url = url
        didStartAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStartAccess { url.stopAccessingSecurityScopedResource() }
    }
}

/// A Markdown file opened in place through coordinated `UIDocument` reads and writes.
final class MarkdownFile: UIDocument {
    // UIDocument loads and serializes on its coordinated I/O queue.
    private let contents = OSAllocatedUnfairLock(initialState: MarkdownDocument())
    // UIDocument doesn't promise to call `save` on the main actor.
    private let autosaveSuspended = OSAllocatedUnfairLock(initialState: false)

    var markdown: MarkdownDocument {
        get { contents.withLock { $0 } }
        set {
            contents.withLock { $0 = newValue }
            updateChangeCount(.done)
        }
    }

    /// Refuses the saves UIDocument starts by itself, on a timer and when the app leaves the
    /// foreground. They overwrite the file without checking whether someone else changed it.
    /// `saveNow()` still writes.
    var isAutosaveSuspended: Bool {
        get { autosaveSuspended.withLock { $0 } }
        set { autosaveSuspended.withLock { $0 = newValue } }
    }

    // Guarding `autosave(completionHandler:)` is not enough: when the app moves to the background,
    // UIKit calls this method directly.
    override func save(
        to url: URL,
        for saveOperation: UIDocument.SaveOperation,
        completionHandler: ((Bool) -> Void)? = nil
    ) {
        guard !isAutosaveSuspended else {
            completionHandler?(false)
            return
        }
        super.save(to: url, for: saveOperation, completionHandler: completionHandler)
    }

    /// Takes text that is already on disk without marking the document as edited.
    func adoptDiskContents(_ document: MarkdownDocument) {
        contents.withLock { $0 = document }
        updateChangeCount(.cleared)
    }

    @MainActor
    func openForEditing() async -> Bool {
        await withCheckedContinuation { continuation in
            open(completionHandler: { continuation.resume(returning: $0) })
        }
    }

    /// Writes pending edits to the file. Succeeds immediately when nothing changed.
    @MainActor
    func saveNow() async -> Bool {
        guard hasUnsavedChanges else { return true }
        return await withCheckedContinuation { continuation in
            // `super` skips the autosave guard: the caller has already checked for conflicts.
            super.save(to: fileURL, for: .forOverwriting, completionHandler: { continuation.resume(returning: $0) })
        }
    }

    @MainActor
    func saveAndClose() async -> Bool {
        await withCheckedContinuation { continuation in
            close(completionHandler: { continuation.resume(returning: $0) })
        }
    }

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard let data = contents as? Data else { throw CocoaError(.fileReadCorruptFile) }
        let document = try MarkdownDocument(utf8Data: data)
        self.contents.withLock { $0 = document }
    }

    override func contents(forType typeName: String) throws -> Any {
        contents.withLock { $0.utf8Data }
    }
}

/// The document shown in one iOS / iPadOS window, saved in place to the file it was opened from.
///
/// Edits are written back shortly after typing pauses, on demand (`⌘S`), and when the scene
/// leaves the foreground. An untitled document has no file until the user saves it somewhere.
@MainActor @Observable
final class IOSDocumentSession {
    static let autosaveDelay: Duration = .milliseconds(800)

    var document = MarkdownDocument() {
        didSet {
            guard let file, !document.text.utf16.elementsEqual(file.markdown.text.utf16) else { return }
            file.markdown = document
            scheduleSave()
        }
    }

    private(set) var fileURL: URL?
    /// The text most recently read from or written to `fileURL`.
    private(set) var savedText: String?
    /// True while an external disk change conflicts with unsaved local edits.
    private(set) var hasExternalConflict = false
    /// Set if a pre-save disk check detects a conflict before the file watcher debounce fires.
    private(set) var detectedConflictDiskText: String?
    var errorMessage: String?

    @ObservationIgnored private var file: MarkdownFile?
    @ObservationIgnored private var scope: FileAccessScope?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var activeSaveTask: Task<Bool, Never>?
    @ObservationIgnored private var isTransitioning = false

    var suggestedFilename: String {
        TitleExtractor.extractTitle(from: document.text)
    }

    /// Opens the file named by `SHALE_OPEN_FILE`, which UI tests use to launch into a fixture.
    func openLaunchFile() async {
        guard file == nil,
              let path = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"], !path.isEmpty else { return }
        await open(URL(fileURLWithPath: path))
    }

    func open(_ url: URL) async {
        guard !isTransitioning else { return }
        if let currentURL = fileURL, currentURL.standardizedFileURL == url.standardizedFileURL {
            return
        }
        isTransitioning = true
        defer { isTransitioning = false }

        let nextScope = FileAccessScope(url)
        let opened = MarkdownFile(fileURL: url)
        guard await opened.openForEditing() else {
            errorMessage = "Shale couldn’t open “\(url.lastPathComponent)”."
            return
        }
        guard await closeFile() else {
            _ = await opened.saveAndClose()
            return
        }
        self.scope = nextScope
        // This session saves the file itself, after checking the disk for conflicts.
        opened.isAutosaveSuspended = true
        file = opened
        fileURL = url
        hasExternalConflict = false
        detectedConflictDiskText = nil
        savedText = opened.markdown.text
        document = opened.markdown
    }

    func newDocument() async {
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        guard await closeFile() else { return }
        fileURL = nil
        savedText = nil
        hasExternalConflict = false
        detectedConflictDiskText = nil
        document = MarkdownDocument()
    }

    /// Writes pending edits to the open file. Returns false for an untitled document, an unresolved
    /// conflict, or a failed write.
    @discardableResult
    func save(isAutosave: Bool = false) async -> Bool {
        await runSave(isAutosave: isAutosave, keepingLocalEdits: false)
    }

    /// `keepingLocalEdits` marks the save that carries out the user's "Keep Local Edits" choice.
    private func runSave(isAutosave: Bool, keepingLocalEdits: Bool) async -> Bool {
        pendingSave?.cancel()
        pendingSave = nil

        if let activeSaveTask {
            return await activeSaveTask.value
        }

        let task = Task { @MainActor in
            await performSave(isAutosave: isAutosave, keepingLocalEdits: keepingLocalEdits)
        }
        activeSaveTask = task
        let result = await task.value
        activeSaveTask = nil
        return result
    }

    /// Updates conflict state from the file watcher and cancels any pending autosave on conflict.
    func setExternalConflict(_ hasConflict: Bool) {
        hasExternalConflict = hasConflict
        if hasConflict {
            pendingSave?.cancel()
            pendingSave = nil
        } else {
            detectedConflictDiskText = nil
        }
    }

    /// Resolves an external conflict in favor of local edits and persists them immediately.
    func didKeepLocalEdits(diskText: String) {
        hasExternalConflict = false
        detectedConflictDiskText = nil
        savedText = diskText
        Task { @MainActor in
            _ = await runSave(isAutosave: false, keepingLocalEdits: true)
        }
    }

    /// Adopts text the file watcher just reloaded from disk, so it is not written straight back
    /// over whatever the external writer does next.
    func didReloadFromDisk(_ text: String) {
        pendingSave?.cancel()
        pendingSave = nil
        hasExternalConflict = false
        detectedConflictDiskText = nil
        file?.adoptDiskContents(MarkdownDocument(text: text))
        savedText = text
    }

    private func performSave(isAutosave: Bool, keepingLocalEdits: Bool) async -> Bool {
        guard let file, !hasExternalConflict else { return false }

        // Guard against the watcher's 150ms debounce window by checking disk right before overwriting.
        let disk = await Self.readDiskState(at: file.fileURL)

        // Anything may have changed while the disk was being read, so take the editor state now.
        guard !hasExternalConflict else { return false }
        let revisionBeforeSave = file.markdown.sourceRevision
        let textBeforeSave = file.markdown.text

        if let lastDiskText = savedText {
            let decision = ExternalFileSyncPolicy.saveDecision(
                lastDiskText: lastDiskText,
                currentText: textBeforeSave,
                disk: disk,
                hasUnsavedChanges: file.hasUnsavedChanges,
                keepingLocalEdits: keepingLocalEdits,
                autoReloadsWhenClean: Self.autoReloadsWhenClean
            )
            switch decision {
            case .write:
                break
            case .skip:
                return true
            case .adoptDisk(let diskText):
                // The editor holds no edits of its own (say, typed then undone) and the file is
                // newer: take the disk text, as the file watcher would, instead of overwriting it.
                didReloadFromDisk(diskText)
                document.text = diskText
                return true
            case .conflict(let conflictingDiskText):
                hasExternalConflict = true
                detectedConflictDiskText = conflictingDiskText
                pendingSave?.cancel()
                pendingSave = nil
                return false
            }
        }

        let savedTextBeforeWrite = savedText
        guard await file.saveNow() else {
            if !isAutosave {
                errorMessage = "Shale couldn’t save “\(file.fileURL.lastPathComponent)”. Your changes are still in the editor."
            }
            return false
        }

        if self.file === file {
            let revisionChanged = file.markdown.sourceRevision != revisionBeforeSave
            if !revisionChanged || savedText == savedTextBeforeWrite {
                // `textBeforeSave` is on disk now, even if the user typed while it was being
                // written. Left alone only when a reload or conflict choice replaced it meanwhile.
                savedText = textBeforeSave
            }
            if revisionChanged {
                // User typed while the coordinated write was in flight; ensure the newer edit saves.
                scheduleSave()
            }
        }
        return true
    }

    /// Whether the user lets newer disk text replace an unedited editor without being asked.
    private static var autoReloadsWhenClean: Bool {
        guard let raw = UserDefaults.standard.string(forKey: ShaleSettingsKeys.externalReloadBehavior),
              let behavior = ExternalReloadBehavior(rawValue: raw) else { return true }
        return behavior == ExternalReloadBehavior.autoWhenClean
    }

    private nonisolated static func readDiskState(at url: URL) async -> SaveDiskState {
        await Task.detached(priority: .utility) { () -> SaveDiskState in
            guard let data = try? Data(contentsOf: url) else {
                return FileManager.default.fileExists(atPath: url.path)
                    ? SaveDiskState.unverifiable
                    : SaveDiskState.missing
            }
            return SaveDiskState.decoding(data)
        }.value
    }

    /// Saves and releases the open file. Keeps it open and returns false when the save fails or a conflict is active.
    private func closeFile() async -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard let file else { return true }
        if hasExternalConflict {
            errorMessage = "Resolve the external file conflict before closing “\(file.fileURL.lastPathComponent)”."
            return false
        }
        guard await save() else { return false }
        // Closing writes anything typed since that save through UIDocument's autosave.
        file.isAutosaveSuspended = false
        guard await file.saveAndClose() else {
            file.isAutosaveSuspended = true
            errorMessage = "Shale couldn’t close “\(file.fileURL.lastPathComponent)”. Your changes are still in the editor."
            return false
        }
        self.file = nil
        scope = nil
        return true
    }

    private func scheduleSave() {
        guard !hasExternalConflict else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: IOSDocumentSession.autosaveDelay)
            guard !Task.isCancelled else { return }
            await self?.save(isAutosave: true)
        }
    }
}
#endif
