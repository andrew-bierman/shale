#if os(iOS)
import SwiftUI
import UIKit
import os
import ShaleCore

/// Holds a security-scoped URL open for as long as a document or folder is in use.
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

    var markdown: MarkdownDocument {
        get { contents.withLock { $0 } }
        set {
            contents.withLock { $0 = newValue }
            updateChangeCount(.done)
        }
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
            save(to: fileURL, for: .forOverwriting, completionHandler: { continuation.resume(returning: $0) })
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
    var errorMessage: String?

    @ObservationIgnored private var file: MarkdownFile?
    @ObservationIgnored private var scope: FileAccessScope?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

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
        let scope = FileAccessScope(url)
        let opened = MarkdownFile(fileURL: url)
        guard await opened.openForEditing() else {
            errorMessage = "Shale couldn’t open “\(url.lastPathComponent)”."
            return
        }
        guard await closeFile() else {
            _ = await opened.saveAndClose()
            return
        }
        self.scope = scope
        file = opened
        fileURL = url
        savedText = opened.markdown.text
        document = opened.markdown
    }

    func newDocument() async {
        guard await closeFile() else { return }
        fileURL = nil
        savedText = nil
        document = MarkdownDocument()
    }

    /// Writes pending edits to the open file. Returns false for an untitled document or a failed write.
    @discardableResult
    func save() async -> Bool {
        guard let file else { return false }
        let snapshot = file.markdown.text
        guard await file.saveNow() else {
            errorMessage = "Shale couldn’t save “\(file.fileURL.lastPathComponent)”. Your changes are still in the editor."
            return false
        }
        if self.file === file { savedText = snapshot }
        return true
    }

    /// Adopts text the file watcher just reloaded from disk, so it is not written straight back
    /// over whatever the external writer does next.
    func didReloadFromDisk(_ text: String) {
        file?.adoptDiskContents(MarkdownDocument(text: text))
        savedText = text
    }

    /// Saves and releases the open file. Keeps it open and returns false when the save fails.
    private func closeFile() async -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard let file else { return true }
        guard await save() else { return false }
        _ = await file.saveAndClose()
        self.file = nil
        scope = nil
        return true
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: IOSDocumentSession.autosaveDelay)
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }
}
#endif
