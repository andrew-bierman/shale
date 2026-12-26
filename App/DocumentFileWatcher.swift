import Foundation
import Observation
import ShaleCore

/// Watches an open document's file and parent directory for external writes or atomic replacements.
@MainActor
@Observable
final class DocumentFileWatcher {
    private(set) var conflictDiskText: String?
    private(set) var lastDiskText: String = ""
    private var watchedURL: URL?
    /// The file `lastDiskText` describes. Outlives `stop()` so pausing and resuming the watcher for
    /// the same file keeps the real disk baseline instead of re-seeding it from unsaved editor text.
    private var baselineURL: URL?
    private var fileSource: DispatchSourceFileSystemObject?
    private var directorySource: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?
    private var currentTextProvider: (() -> String)?
    private var documentIDProvider: (() -> UUID)?
    private var onReload: ((String) -> Void)?
    private var alwaysAsk = false
    /// Set until the first look at a newly watched file. `lastDiskText` is then only the editor
    /// text, which may be unsaved, so a difference must be asked about and never reloaded.
    private var baselineIsUnverified = false
    /// How long the file must be quiet before it is read. UI tests lengthen it, so that typing
    /// reliably lands between a save and the look at the disk.
    private static let debounce: Duration = ProcessInfo.processInfo.environment["SHALE_WATCH_DEBOUNCE_MS"]
        .flatMap { Int($0) }.map { .milliseconds($0) } ?? .milliseconds(150)

    func configure(
        url: URL?,
        initialText: String,
        alwaysAsk: Bool = false,
        currentText: @escaping () -> String,
        documentID: @escaping () -> UUID,
        onReload: @escaping (String) -> Void
    ) {
        self.alwaysAsk = alwaysAsk
        self.currentTextProvider = currentText
        self.documentIDProvider = documentID
        self.onReload = onReload

        if url == nil { baselineURL = nil }
        if watchedURL == url {
            return
        }

        stop()
        watchedURL = url
        let resumesSameFile = url != nil && baselineURL == url
        if !resumesSameFile {
            baselineURL = url
            lastDiskText = initialText
            baselineIsUnverified = true
            conflictDiskText = nil
        }

        guard let url else { return }
        startWatching(url: url)
        // Look at once: the disk may have changed while nothing was watching, and writes Shale made
        // before this point must be used up now so they cannot vouch for a later outside change.
        scheduleCheck()
    }

    func recordSavedOrLoaded(text: String) {
        lastDiskText = text
        conflictDiskText = nil
    }

    func isClean(currentText: String) -> Bool {
        if watchedURL != nil {
            return currentText.utf8.elementsEqual(lastDiskText.utf8)
        }
        return currentText.isEmpty
    }

    func acceptDiskReload() {
        guard let diskText = conflictDiskText else { return }
        lastDiskText = diskText
        conflictDiskText = nil
        onReload?(diskText)
    }

    func keepLocalEdits() {
        if let diskText = conflictDiskText {
            lastDiskText = diskText
        }
        conflictDiskText = nil
    }

    func reportConflict(diskText: String) {
        conflictDiskText = diskText
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        fileSource?.cancel()
        fileSource = nil
        directorySource?.cancel()
        directorySource = nil
        watchedURL = nil
    }

    private func startWatching(url: URL) {
        let dirURL = url.deletingLastPathComponent()
        directorySource = makeSource(for: dirURL.path, mask: [.write, .rename]) { [weak self] in
            self?.scheduleCheck()
        }
        attachFileSource(at: url)
    }

    private func attachFileSource(at url: URL) {
        fileSource?.cancel()
        fileSource = makeSource(for: url.path, mask: [.write, .rename, .delete, .extend, .attrib]) { [weak self] in
            self?.scheduleCheck()
        }
    }

    private func makeSource(
        for path: String,
        mask: DispatchSource.FileSystemEvent,
        handler: @escaping @MainActor () -> Void
    ) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: mask,
            queue: .main
        )
        source.setEventHandler {
            MainActor.assumeIsolated {
                handler()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        return source
    }

    private func scheduleCheck() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            await self?.checkDisk()
        }
    }

    private func checkDisk() async {
        guard let url = watchedURL else { return }
        // Reattach the file descriptor in case an atomic rename replaced the inode.
        attachFileSource(at: url)

        let data: Data? = await Task.detached(priority: .utility) {
            try? Data(contentsOf: url)
        }.value

        guard watchedURL == url, let data, let incoming = String(data: data, encoding: .utf8),
              let currentText = currentTextProvider?(), let documentID = documentIDProvider?() else { return }
        // Consumed on every look, so a write vouches for itself only the first time it is seen.
        let isOwnWrite = OwnWriteLedger.shared.consume(data, for: documentID)

        defer { baselineIsUnverified = false }
        switch ExternalFileSyncPolicy.evaluate(
            lastDiskText: lastDiskText,
            currentText: currentText,
            incomingDiskText: incoming,
            isOwnWrite: isOwnWrite,
            mayReload: !baselineIsUnverified
        ) {
        case .unchanged:
            if incoming.utf8.elementsEqual(currentText.utf8), !incoming.utf8.elementsEqual(lastDiskText.utf8) {
                lastDiskText = incoming
            }
        case .ownWrite(let savedText):
            lastDiskText = savedText
            conflictDiskText = nil
        case .reload(let newText):
            if alwaysAsk {
                conflictDiskText = newText
            } else {
                lastDiskText = newText
                conflictDiskText = nil
                onReload?(newText)
            }
        case .conflict(let diskText):
            conflictDiskText = diskText
        }
    }
}
