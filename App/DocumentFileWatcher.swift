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
    @ObservationIgnored private var debounce = ChangeDebounce(
        quiet: DocumentFileWatcher.quietPeriod,
        maximumWait: max(.seconds(1), DocumentFileWatcher.quietPeriod * 4)
    )
    /// Changes whenever watching starts or stops, so a read begun before that is ignored.
    @ObservationIgnored private var watchID = UUID()
    /// Reads run one at a time: two at once could finish out of order and put old text back.
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var needsAnotherLook = false
    /// Prevents continuous burst events after `maximumWait` from canceling an immediate flush before it starts.
    @ObservationIgnored private var isDeadlineFlush = false
    /// Changes whenever `lastDiskText` is set from outside a read. A read that was under way then
    /// may hold the bytes from before a save, so it must not be compared with the new baseline.
    @ObservationIgnored private var baselineID = UUID()
    private var currentTextProvider: (() -> String)?
    private var documentIDProvider: (() -> UUID)?
    private var onReload: ((String) -> Void)?
    private var alwaysAsk = false
    /// Set until the first look at a newly watched file. `lastDiskText` is then only the editor
    /// text, which may be unsaved, so a difference must be asked about and never reloaded.
    private var baselineIsUnverified = false
    /// How long the file must be quiet before it is read. UI tests lengthen it, so that typing
    /// reliably lands between a save and the look at the disk.
    private static let quietPeriod: Duration = ProcessInfo.processInfo.environment["SHALE_WATCH_DEBOUNCE_MS"]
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
        baselineID = UUID()
        lastDiskText = text
        conflictDiskText = nil
    }

    /// `hasFile` is separate from being watched: with watching turned off, emptying a file's text is
    /// still an edit to save.
    func isClean(currentText: String, hasFile: Bool) -> Bool {
        let isVerified = watchedURL != nil && !baselineIsUnverified && conflictDiskText == nil
        return ExternalFileSyncPolicy.isClean(
            currentText: currentText,
            verifiedDiskText: isVerified ? lastDiskText : nil,
            hasFile: hasFile
        )
    }

    func acceptDiskReload() {
        guard let diskText = conflictDiskText else { return }
        baselineID = UUID()
        lastDiskText = diskText
        conflictDiskText = nil
        onReload?(diskText)
    }

    func keepLocalEdits() {
        if let diskText = conflictDiskText {
            baselineID = UUID()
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
        debounce.reset()
        isDeadlineFlush = false
        watchID = UUID()
        isReading = false
        needsAnotherLook = false
        fileSource?.cancel()
        fileSource = nil
        directorySource?.cancel()
        directorySource = nil
        watchedURL = nil
    }

    /// Stops for good, when the window goes away. The callbacks capture the view that owns this
    /// watcher, so keeping them would keep the closed document in memory.
    func disconnect() {
        stop()
        currentTextProvider = nil
        documentIDProvider = nil
        onReload = nil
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
        if isDeadlineFlush { return }
        let action = debounce.action(forChangeAt: .now)
        debounceTask?.cancel()
        switch action {
        case .flushNow:
            isDeadlineFlush = true
            debounceTask = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.isDeadlineFlush = false
                await self.checkDisk()
            }
        case .wait(let delay):
            debounceTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.debounce.reset()
                await self?.checkDisk()
            }
        }
    }

    private func checkDisk() async {
        guard !isReading else {
            needsAnotherLook = true
            return
        }
        isReading = true
        let watch = watchID
        repeat {
            needsAnotherLook = false
            guard let url = watchedURL else { break }
            // Reattach the file descriptor in case an atomic rename replaced the inode.
            attachFileSource(at: url)

            let baseline = baselineID
            let data: Data? = await Task.detached(priority: .utility) {
                try? Data(contentsOf: url)
            }.value

            // `stop()` already reset the flags, and another read may be using them by now.
            guard watch == watchID else { return }
            if baseline != baselineID {
                needsAnotherLook = true
            } else if let data {
                compare(data)
                // Reloading can run code that stops watching.
                guard watch == watchID else { return }
            }
        } while needsAnotherLook
        isReading = false
    }

    private func compare(_ data: Data) {
        guard let incoming = MarkdownText.decode(data),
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
            if ExternalFileSyncPolicy.sameBytes(incoming, currentText),
               !ExternalFileSyncPolicy.sameBytes(incoming, lastDiskText) {
                lastDiskText = incoming
            }
            // The outside change is gone again, or matches the editor: nothing is left to resolve.
            conflictDiskText = nil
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
