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
        let document = contents.withLock { $0 }
        let data = document.utf8Data
        OwnWriteLedger.shared.record(data, for: document.identity)
        return data
    }
}

/// The recent files shared by every window. Kept in `UserDefaults`, never in `config.json`.
@MainActor @Observable
final class RecentFilesStore {
    static let shared = RecentFilesStore()
    private static let key = "shale.recentFiles"

    private(set) var files: RecentFiles

    private init() {
        // UI tests launch with a clean slate.
        if ProcessInfo.processInfo.environment["SHALE_RESET_CONFIG"] == "1" {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
        let data = UserDefaults.standard.data(forKey: Self.key)
        files = data.flatMap { try? JSONDecoder().decode(RecentFiles.self, from: $0) } ?? RecentFiles()
    }

    func record(_ file: RecentFile) { update { $0.record(file) } }
    func remove(_ id: RecentFile.ID) { update { $0.remove(id) } }
    func clear() { update { $0 = RecentFiles() } }

    private func update(_ change: (inout RecentFiles) -> Void) {
        change(&files)
        UserDefaults.standard.set(try? JSONEncoder().encode(files), forKey: Self.key)
    }

    /// The file a bookmark leads to, or nil when it can no longer be reached. A file the person
    /// deleted still resolves, inside the trash, so that counts as gone.
    nonisolated static func resolve(_ bookmark: Data) async -> URL? {
        await Task.detached(priority: .userInitiated) { () -> URL? in
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale),
                  !url.pathComponents.contains(".Trash") else { return nil }
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer { if didStartAccess { url.stopAccessingSecurityScopedResource() } }
            return (try? url.checkResourceIsReachable()) == true ? url : nil
        }.value
    }
}

/// What was asked for while untitled text still needed a choice of Save, Discard or Cancel.
enum LeaveAction {
    case newDocument
    case open(URL, FileAccessScope)
}

/// The document shown in one iOS / iPadOS window, saved in place to the file it was opened from.
///
/// Edits are written back shortly after typing pauses, on demand (`⌘S`), and when the scene
/// leaves the foreground. An untitled document has no file until the user saves it somewhere;
/// until then its text is kept in this window's draft.
@MainActor @Observable
final class IOSDocumentSession {
    static let autosaveDelay: Duration = .milliseconds(800)

    private static let drafts = DraftStore(
        directory: URL.applicationSupportDirectory.appending(path: "Drafts", directoryHint: .isDirectory)
    )
    private struct WindowClaim { weak var session: IOSDocumentSession? }
    /// Which session holds each draft identifier. A closed window's session goes away, which
    /// frees its draft for another window.
    private static var claims: [UUID: WindowClaim] = [:]
    private static var didPrepareDrafts = false

    var document = MarkdownDocument() {
        didSet {
            if let file {
                guard !document.text.utf16.elementsEqual(file.markdown.text.utf16) else { return }
                file.markdown = document
            } else {
                guard !document.text.utf16.elementsEqual(oldValue.text.utf16) else { return }
            }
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
    /// The action waiting on the person's choice about untitled text.
    var pendingLeave: LeaveAction?
    var isAskingToLeave = false
    /// The open file as a bookmark, for the window to come back to.
    private(set) var openFile: RecentFile?

    @ObservationIgnored private var file: MarkdownFile?
    @ObservationIgnored private var scope: FileAccessScope?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var activeSaveTask: Task<Bool, Never>?
    /// Whether the current run of failed autosaves has been reported.
    @ObservationIgnored private var didReportSaveFailure = false
    @ObservationIgnored private var isTransitioning = false
    @ObservationIgnored private var windowID: UUID?
    @ObservationIgnored private var draftWriteFailed = false
    var isPrepared: Bool { windowID != nil }
    @ObservationIgnored private var restoreTask: Task<Void, Never>?

    var suggestedFilename: String {
        TitleExtractor.extractTitle(from: document.text)
    }

    /// Gives this window its draft identity and puts back the text kept for it. `savedID` is what
    /// scene storage held, and `restoresFile` whether the window is about to reopen a file.
    /// Safe to call more than once; returns the identity to store.
    func prepare(savedID: String, restoresFile: Bool) -> UUID {
        if let windowID { return windowID }
        if !Self.didPrepareDrafts {
            Self.didPrepareDrafts = true
            // UI tests launch with a clean slate.
            if ProcessInfo.processInfo.environment["SHALE_RESET_CONFIG"] == "1" {
                try? Self.drafts.deleteAll()
            }
        }
        let live = Set(Self.claims.filter { $0.value.session != nil }.keys)
        let saved = UUID(uuidString: savedID).flatMap { live.contains($0) ? nil : $0 }
        let id = saved ?? UUID()
        var kept = saved.flatMap(Self.drafts.text(for:))
        // A new window picks up a draft no window holds, such as one left by a closed window. A
        // restored window does so only when it is the first: others will ask for their own.
        if kept == nil, !restoresFile, saved == nil || live.isEmpty {
            kept = Self.drafts.adoptNewestDraft(as: id, excluding: live)
        }
        windowID = id
        Self.claims[id] = WindowClaim(session: self)
        if let kept, file == nil, document.text.isEmpty {
            document = MarkdownDocument(text: kept)
        }
        return id
    }

    /// Reopens the file this window showed last. A file named at launch wins over it, and UI tests
    /// that reset the app start blank.
    func restore(_ stored: RecentFile?) {
        guard restoreTask == nil else { return }
        let environment = ProcessInfo.processInfo.environment
        guard let stored, file == nil,
              (environment["SHALE_OPEN_FILE"] ?? "").isEmpty,
              environment["SHALE_RESET_CONFIG"] != "1" else { return }
        // Held from the start, so that giving up on it below clears what the window stored.
        openFile = stored
        restoreTask = Task {
            guard let url = await RecentFilesStore.resolve(stored.bookmark) else {
                errorMessage = "Shale couldn’t reopen “\(stored.name)”. It may have been moved or deleted."
                openFile = nil
                return
            }
            _ = await replace(with: url, scope: FileAccessScope(url), settled: nil)
        }
    }

    /// Opens a file from the recents menu. One that is gone is named and dropped from the list.
    func openRecent(_ recent: RecentFile) async {
        guard let url = await RecentFilesStore.resolve(recent.bookmark) else {
            errorMessage = "Shale couldn’t find “\(recent.name)”. It may have been moved or deleted."
            RecentFilesStore.shared.remove(recent.id)
            return
        }
        await requestOpen(url)
    }

    /// Opens the file named by `SHALE_OPEN_FILE`, which UI tests use to launch into a fixture.
    func openLaunchFile() async {
        guard file == nil,
              let path = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"], !path.isEmpty else { return }
        await requestOpen(URL(fileURLWithPath: path))
    }

    /// Opens `url`, asking first when that would replace untitled text.
    func requestOpen(_ url: URL) async {
        // A window still reopening its file would otherwise drop this request.
        await restoreTask?.value
        if let currentURL = fileURL, currentURL.standardizedFileURL == url.standardizedFileURL {
            return
        }
        // Taken now: access to a picked file can lapse while the question is on screen.
        await perform(.open(url, FileAccessScope(url)))
    }

    func requestNewDocument() async {
        await perform(.newDocument)
    }

    /// Carries out the dialog's "Discard": the draft goes only once something has replaced it.
    func discardDraft(andThen action: LeaveAction) async {
        pendingLeave = nil
        let discarded = document.text
        switch action {
        case .newDocument:
            guard !isTransitioning else { return }
            resetToUntitled()
            deleteDraft()
        case .open(let url, let scope):
            if await replace(with: url, scope: scope, settled: discarded) {
                deleteDraft()
            }
        }
    }

    /// Adopts the file the exporter just wrote for the untitled text, then carries on with whatever
    /// was waiting for that save.
    func didExportDraft(to url: URL) async {
        let action = pendingLeave
        pendingLeave = nil
        let exported = document.text
        guard await replace(with: url, scope: FileAccessScope(url), settled: exported) else { return }
        if !document.text.utf8.elementsEqual(exported.utf8) {
            // The file does not hold what was typed: keep the typed text and write it.
            document.text = exported
            guard await save() else { return }
        }
        deleteDraft()
        if let action { await perform(action) }
    }

    private func perform(_ action: LeaveAction) async {
        if file == nil, !document.text.isEmpty {
            ask(action)
            return
        }
        switch action {
        case .newDocument:
            await newDocument()
        case .open(let url, let scope):
            _ = await replace(with: url, scope: scope, settled: nil)
        }
    }

    private func ask(_ action: LeaveAction) {
        pendingLeave = action
        isAskingToLeave = true
    }

    /// Shows `url` in this window. Returns false, leaving the window as it was, when the file cannot
    /// be opened, the current one cannot be closed, or there is untitled text other than `settled`.
    private func replace(with url: URL, scope nextScope: FileAccessScope, settled: String?) async -> Bool {
        guard !isTransitioning else { return false }
        isTransitioning = true
        defer { isTransitioning = false }

        let opened = MarkdownFile(fileURL: url)
        guard await opened.openForEditing() else {
            errorMessage = "Shale couldn’t open “\(url.lastPathComponent)”."
            return false
        }
        // Checked after the last wait, so text typed while the file was loading is asked about too.
        if file == nil, !document.text.isEmpty,
           settled.map({ $0.utf8.elementsEqual(document.text.utf8) }) != true {
            _ = await opened.saveAndClose()
            ask(.open(url, nextScope))
            return false
        }
        guard await closeFile() else {
            _ = await opened.saveAndClose()
            return false
        }
        self.scope = nextScope
        // This session saves the file itself, after checking the disk for conflicts.
        opened.isAutosaveSuspended = true
        file = opened
        fileURL = url
        hasExternalConflict = false
        detectedConflictDiskText = nil
        didReportSaveFailure = false
        savedText = opened.markdown.text
        document = opened.markdown
        remember(url)
        return true
    }

    private func newDocument() async {
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        guard await closeFile() else { return }
        resetToUntitled()
    }

    /// Records an open file as recent. Called while access to it is held, so the bookmark can
    /// restore that access later.
    private func remember(_ url: URL) {
        guard let bookmark = try? url.bookmarkData() else {
            openFile = nil
            return
        }
        let recent = RecentFile(url: url, bookmark: bookmark)
        openFile = recent
        RecentFilesStore.shared.record(recent)
    }

    private func resetToUntitled() {
        openFile = nil
        pendingSave?.cancel()
        pendingSave = nil
        fileURL = nil
        savedText = nil
        hasExternalConflict = false
        detectedConflictDiskText = nil
        document = MarkdownDocument()
    }

    private func writeDraft() {
        guard file == nil, let windowID else { return }
        do {
            try Self.drafts.write(document.text, for: windowID)
            draftWriteFailed = false
        } catch {
            // The text stays in the editor and the next change tries again. Said once, not on
            // every pause in typing.
            if !draftWriteFailed {
                errorMessage = "Shale couldn’t keep a copy of this text. Save it to a file so it isn’t lost."
            }
            draftWriteFailed = true
        }
    }

    private func deleteDraft() {
        guard let windowID else { return }
        try? Self.drafts.delete(windowID)
    }

    /// Writes pending edits to the open file. Returns false for an untitled document (whose text
    /// goes to the window's draft instead), an unresolved conflict, or a failed write.
    @discardableResult
    func save(isAutosave: Bool = false) async -> Bool {
        await runSave(isAutosave: isAutosave, keepingLocalEdits: false)
    }

    /// `keepingLocalEdits` marks the save that carries out the user's "Keep Local Edits" choice.
    private func runSave(isAutosave: Bool, keepingLocalEdits: Bool) async -> Bool {
        pendingSave?.cancel()
        pendingSave = nil

        while let running = activeSaveTask {
            let succeeded = await running.value
            let outcome = ExternalFileSyncPolicy.afterJoinedSave(
                succeeded: succeeded,
                hasUnsavedChanges: file?.hasUnsavedChanges == true,
                isAutosave: isAutosave,
                keepingLocalEdits: keepingLocalEdits
            )
            if case .finished(let result) = outcome { return result }
            // The save that just ended may have scheduled another; this one replaces it.
            pendingSave?.cancel()
            pendingSave = nil
        }

        guard file != nil else {
            writeDraft()
            return false
        }

        let task = Task { @MainActor in
            // Cleared here, before anyone waiting resumes, so that they never wait on a finished save.
            defer { activeSaveTask = nil }
            return await performSave(isAutosave: isAutosave, keepingLocalEdits: keepingLocalEdits)
        }
        activeSaveTask = task
        return await task.value
    }

    /// Updates conflict state from the file watcher and cancels any pending autosave on conflict.
    func setExternalConflict(_ hasConflict: Bool) {
        hasExternalConflict = hasConflict
        if hasConflict {
            pendingSave?.cancel()
            pendingSave = nil
        } else {
            detectedConflictDiskText = nil
            // Autosave was held back during the conflict, so edits made then are still waiting.
            if file?.hasUnsavedChanges == true { scheduleSave() }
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
                adoptMovedLocation(of: file)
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
            // A failing autosave is reported once, not on every pause in typing.
            if !isAutosave || !didReportSaveFailure {
                didReportSaveFailure = true
                errorMessage = "Shale couldn’t save “\(file.fileURL.lastPathComponent)”. Your changes are still in the editor."
            }
            return false
        }

        if self.file === file {
            didReportSaveFailure = false
            let revisionChanged = file.markdown.sourceRevision != revisionBeforeSave
            if !revisionChanged || savedText == savedTextBeforeWrite {
                // `textBeforeSave` is on disk now, even if the user typed while it was being
                // written. Left alone only when a reload or conflict choice replaced it meanwhile.
                savedText = textBeforeSave
            }
            if revisionChanged {
                // User typed while the coordinated write was in flight; ensure the newer edit saves.
                scheduleSave()
            } else {
                adoptMovedLocation(of: file)
            }
        }
        return true
    }

    /// `UIDocument` follows a file that is renamed or moved while open. The title, the file watcher
    /// and the recents list follow here, once the editor and the file are known to agree.
    private func adoptMovedLocation(of file: MarkdownFile) {
        guard self.file === file, let fileURL,
              fileURL.standardizedFileURL != file.fileURL.standardizedFileURL,
              !file.fileURL.pathComponents.contains(".Trash") else { return }
        let oldPath = fileURL.standardizedFileURL.path
        self.fileURL = file.fileURL
        remember(file.fileURL)
        RecentFilesStore.shared.remove(oldPath)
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
