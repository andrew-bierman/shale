import Foundation
import Observation
import ShaleCore
#if os(macOS)
import AppKit
#endif

/// Synchronizes `UserDefaults` settings (`@AppStorage`) with `~/.config/shale/config.json`.
///
/// The file belongs to the user: `ShaleConfigSyncPolicy` decides when it is loaded, written, or left
/// alone. A file that exists but cannot be read or parsed is never overwritten (except by an explicit
/// reset); the problem is shown in `lastStatusMessage` and the app keeps running on `UserDefaults`.
@MainActor
@Observable
final class ShaleConfigStore {
    static let shared = ShaleConfigStore()

    private(set) var configURL: URL
    private(set) var lastStatusMessage: String?
    private var started = false
    private var isApplyingFromFile = false
    /// The file's bytes as of the last load or write. Tells our own writes and already-loaded
    /// content apart from edits made outside the app.
    private var lastSyncedData: Data?
    /// The in-app settings as of the last load or write.
    private var lastSyncedConfig: ShaleConfig?
    /// Set while the file is being left alone because it is missing, unreadable, or malformed.
    private var holdReason: ShaleConfigHoldReason?
    /// Whether `lastStatusMessage` reports a problem that a later successful sync should clear.
    private var statusIsProblem = false
    /// The status message when it reports a problem, and nil for routine notes such as "Reloaded".
    var problemStatusMessage: String? { statusIsProblem ? lastStatusMessage : nil }
    private var fileSource: DispatchSourceFileSystemObject?
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?
    private var defaultsObserver: (any NSObjectProtocol)?
    private var isSyncScheduled = false

    private init() {
        self.configURL = Self.resolveConfigURL()
    }

    func start() {
        guard !started else { return }
        started = true
        if ProcessInfo.processInfo.environment["SHALE_RESET_CONFIG"] == "1" {
            resetToDefaults()
            startWatching()
            return
        }
        let file = readFile()
        switch ShaleConfigSyncPolicy.onLaunch(file: file.state) {
        case .load(let loaded):
            adopt(loaded, data: file.data)
        case .write:
            write(currentSettings())
        case .hold(let reason):
            hold(reason)
        case .unchanged:
            break
        }
        startWatching()
    }

    /// Call when an in-app setting may have changed. Writes the file only when that is safe.
    func syncFromDefaults() {
        guard !isApplyingFromFile else { return }
        let current = currentSettings()
        let file = readFile()
        let decision = ShaleConfigSyncPolicy.onSettingsChanged(
            file: file.state,
            fileMatchesLastSync: matchesLastSync(file.data),
            current: current,
            lastSynced: lastSyncedConfig
        )
        switch decision {
        case .write:
            write(current)
        case .load(let loaded):
            // The file was edited outside the app (or parses again after a hold): it wins.
            adopt(loaded, data: file.data)
            reportReloaded(issueCount: loaded.validate().count)
        case .hold(let reason):
            hold(reason)
        case .unchanged:
            break
        }
    }

    @discardableResult
    func reloadFromDisk() -> Bool {
        reload(userInitiated: true)
    }

    @discardableResult
    private func reload(userInitiated: Bool) -> Bool {
        attachFileSource()
        let file = readFile()
        let decision = ShaleConfigSyncPolicy.onFileChanged(
            file: file.state,
            fileMatchesLastSync: matchesLastSync(file.data),
            userInitiated: userInitiated
        )
        switch decision {
        case .load(let loaded):
            adopt(loaded, data: file.data)
            reportReloaded(issueCount: loaded.validate().count)
            return true
        case .unchanged:
            // Our own write, or content that is already loaded.
            return true
        case .hold(let reason):
            hold(reason)
            return false
        case .write:
            return false
        }
    }

    #if os(macOS)
    func openConfigInFinder() {
        syncFromDefaults()
        NSWorkspace.shared.activateFileViewerSelecting([configURL])
    }
    #endif

    /// Explicit, user-confirmed reset: the one path that overwrites the file whatever it holds.
    func resetToDefaults() {
        applyToDefaults(ShaleConfig.defaultConfig)
        if write(currentSettings()) {
            setStatus("Reset to defaults \(Date().formatted(date: .omitted, time: .standard))", isProblem: false)
        }
    }

    // MARK: - File access

    private func readFile() -> (state: ShaleConfigFileState, data: Data?) {
        let data = try? Data(contentsOf: configURL)
        let exists = data != nil || FileManager.default.fileExists(atPath: configURL.path)
        return (ShaleConfigFileState.classify(data: data, fileExists: exists), data)
    }

    /// Whether `data` is exactly what was last loaded or written. Always `false` while holding, so
    /// that the file is loaded again (and the status cleared) as soon as it parses.
    private func matchesLastSync(_ data: Data?) -> Bool {
        guard holdReason == nil, let data else { return false }
        return data == lastSyncedData
    }

    /// The in-app settings, with numbers made safe to encode (`encodedJSON()` throws on NaN/infinity).
    private func currentSettings() -> ShaleConfig {
        readFromDefaults().sanitizingNumbers()
    }

    private func adopt(_ loaded: ShaleConfig, data: Data?) {
        applyToDefaults(loaded.sanitized())
        lastSyncedData = data
        lastSyncedConfig = currentSettings()
        holdReason = nil
        clearProblemStatus()
    }

    @discardableResult
    private func write(_ config: ShaleConfig) -> Bool {
        // Write through a symlinked config file instead of replacing the link with a regular file.
        let target = configURL.resolvingSymlinksInPath()
        let data: Data
        do {
            data = try config.encodedJSON()
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: target, options: .atomic)
        } catch {
            setStatus("Could not write config.json: \(error.localizedDescription)", isProblem: true)
            return false
        }
        lastSyncedData = data
        lastSyncedConfig = config
        holdReason = nil
        clearProblemStatus()
        if dirSource == nil {
            attachDirSource()
        }
        attachFileSource()
        return true
    }

    // MARK: - Status

    private func hold(_ reason: ShaleConfigHoldReason) {
        holdReason = reason
        setStatus(reason.statusMessage, isProblem: true)
    }

    private func reportReloaded(issueCount: Int) {
        let timestamp = Date().formatted(date: .omitted, time: .standard)
        if issueCount == 0 {
            setStatus("Reloaded \(timestamp)", isProblem: false)
        } else {
            setStatus("Reloaded (\(issueCount) sanitized) \(timestamp)", isProblem: false)
        }
    }

    private func setStatus(_ message: String, isProblem: Bool) {
        statusIsProblem = isProblem
        if lastStatusMessage != message {
            lastStatusMessage = message
        }
    }

    private func clearProblemStatus() {
        guard statusIsProblem else { return }
        statusIsProblem = false
        lastStatusMessage = nil
    }

    private static func resolveConfigURL() -> URL {
        if let overridePath = ProcessInfo.processInfo.environment["SHALE_CONFIG_PATH"],
           !overridePath.isEmpty {
            let overrideURL = URL(fileURLWithPath: overridePath)
            try? FileManager.default.createDirectory(
                at: overrideURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            return overrideURL
        }
        #if os(macOS)
        let xdgConfig = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/shale", isDirectory: true)
        if ensureWritableDirectory(xdgConfig) {
            return xdgConfig.appendingPathComponent("config.json")
        }
        #endif
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let fallbackDir = appSupport.appendingPathComponent("Shale", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallbackDir, withIntermediateDirectories: true)
        return fallbackDir.appendingPathComponent("config.json")
    }

    private static func ensureWritableDirectory(_ url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return FileManager.default.isWritableFile(atPath: url.path)
        } catch {
            return false
        }
    }

    private func readFromDefaults() -> ShaleConfig {
        let d = UserDefaults.standard
        let defaults = ShaleConfig.defaultConfig
        return ShaleConfig(
            defaultViewMode: d.string(forKey: ShaleSettingsKeys.defaultViewMode) ?? defaults.defaultViewMode,
            toolbarModeStyle: d.string(forKey: ShaleSettingsKeys.toolbarModeStyle) ?? defaults.toolbarModeStyle,
            showOutlineByDefault: d.object(forKey: ShaleSettingsKeys.showOutlineByDefault) as? Bool ?? defaults.showOutlineByDefault,
            showFormattingBarByDefault: d.object(forKey: ShaleSettingsKeys.showFormattingBarByDefault) as? Bool ?? defaults.showFormattingBarByDefault,
            showWordCountFooter: d.object(forKey: ShaleSettingsKeys.showWordCountFooter) as? Bool ?? defaults.showWordCountFooter,
            theme: d.string(forKey: ShaleSettingsKeys.editorTheme) ?? defaults.theme,
            fontSize: d.object(forKey: ShaleSettingsKeys.editorFontSize) as? Double ?? defaults.fontSize,
            contentPadding: d.object(forKey: ShaleSettingsKeys.contentPadding) as? Double ?? defaults.contentPadding,
            readingWidth: d.string(forKey: ShaleSettingsKeys.readingWidth) ?? defaults.readingWidth,
            lineSpacing: d.string(forKey: ShaleSettingsKeys.lineSpacing) ?? defaults.lineSpacing,
            previewStyle: d.string(forKey: ShaleSettingsKeys.previewStyle) ?? defaults.previewStyle,
            windowTransparency: d.object(forKey: ShaleSettingsKeys.windowTransparency) as? Double ?? defaults.windowTransparency,
            vibrancyMaterial: d.string(forKey: ShaleSettingsKeys.vibrancyMaterial) ?? defaults.vibrancyMaterial,
            hideInactiveSyntaxMarkers: d.object(forKey: ShaleSettingsKeys.hideInactiveSyntaxMarkers) as? Bool ?? defaults.hideInactiveSyntaxMarkers,
            highlightCodeFencesInline: d.object(forKey: ShaleSettingsKeys.highlightCodeFencesInline) as? Bool ?? defaults.highlightCodeFencesInline,
            showDiagramsDrawerInInline: d.object(forKey: ShaleSettingsKeys.showDiagramsDrawerInInline) as? Bool ?? defaults.showDiagramsDrawerInInline,
            autoLinkPastedURLs: d.object(forKey: ShaleSettingsKeys.autoLinkPastedURLs) as? Bool ?? defaults.autoLinkPastedURLs,
            externalReloadBehavior: d.string(forKey: ShaleSettingsKeys.externalReloadBehavior) ?? defaults.externalReloadBehavior,
            floatByDefault: d.object(forKey: ShaleSettingsKeys.floatByDefault) as? Bool ?? defaults.floatByDefault,
            translucentWhenFloating: d.object(forKey: ShaleSettingsKeys.translucentWhenFloating) as? Bool ?? defaults.translucentWhenFloating,
            hideTitleBar: d.object(forKey: ShaleSettingsKeys.hideTitleBar) as? Bool ?? defaults.hideTitleBar,
            titleBarStyle: d.string(forKey: ShaleSettingsKeys.titleBarStyle) ?? defaults.titleBarStyle,
            showPinButtonInToolbar: d.object(forKey: ShaleSettingsKeys.showPinButtonInToolbar) as? Bool ?? defaults.showPinButtonInToolbar,
            showSectionCollapseChevrons: d.object(forKey: ShaleSettingsKeys.showSectionCollapseChevrons) as? Bool ?? defaults.showSectionCollapseChevrons,
            repairStreamingMarkdown: d.object(forKey: ShaleSettingsKeys.repairStreamingMarkdown) as? Bool ?? defaults.repairStreamingMarkdown,
            editorAutoClosePairs: d.object(forKey: ShaleSettingsKeys.editorAutoClosePairs) as? Bool ?? defaults.editorAutoClosePairs,
            exportTheme: d.string(forKey: ShaleSettingsKeys.exportTheme) ?? defaults.exportTheme,
            exportIncludeTableOfContents: d.object(forKey: ShaleSettingsKeys.exportIncludeTableOfContents) as? Bool ?? defaults.exportIncludeTableOfContents,
            exportIncludePrintStyles: d.object(forKey: ShaleSettingsKeys.exportIncludePrintStyles) as? Bool ?? defaults.exportIncludePrintStyles,
            launchBehavior: d.string(forKey: ShaleSettingsKeys.launchBehavior) ?? defaults.launchBehavior
        )
    }

    private func applyToDefaults(_ c: ShaleConfig) {
        isApplyingFromFile = true
        defer { isApplyingFromFile = false }
        let d = UserDefaults.standard

        func setString(_ value: String, forKey key: String) {
            if (d.object(forKey: key) as? String) != value {
                d.set(value, forKey: key)
            }
        }
        func setBool(_ value: Bool, forKey key: String) {
            if (d.object(forKey: key) as? Bool) != value {
                d.set(value, forKey: key)
            }
        }
        func setDouble(_ value: Double, forKey key: String) {
            if (d.object(forKey: key) as? Double) != value {
                d.set(value, forKey: key)
            }
        }

        setString(c.defaultViewMode, forKey: ShaleSettingsKeys.defaultViewMode)
        setString(c.toolbarModeStyle, forKey: ShaleSettingsKeys.toolbarModeStyle)
        setBool(c.showOutlineByDefault, forKey: ShaleSettingsKeys.showOutlineByDefault)
        setBool(c.showFormattingBarByDefault, forKey: ShaleSettingsKeys.showFormattingBarByDefault)
        setBool(c.showWordCountFooter, forKey: ShaleSettingsKeys.showWordCountFooter)
        setString(c.theme, forKey: ShaleSettingsKeys.editorTheme)
        setDouble(c.fontSize, forKey: ShaleSettingsKeys.editorFontSize)
        setDouble(c.contentPadding, forKey: ShaleSettingsKeys.contentPadding)
        setString(c.readingWidth, forKey: ShaleSettingsKeys.readingWidth)
        setString(c.lineSpacing, forKey: ShaleSettingsKeys.lineSpacing)
        setString(c.previewStyle, forKey: ShaleSettingsKeys.previewStyle)
        setDouble(c.windowTransparency, forKey: ShaleSettingsKeys.windowTransparency)
        setString(c.vibrancyMaterial, forKey: ShaleSettingsKeys.vibrancyMaterial)
        setBool(c.hideInactiveSyntaxMarkers, forKey: ShaleSettingsKeys.hideInactiveSyntaxMarkers)
        setBool(c.highlightCodeFencesInline, forKey: ShaleSettingsKeys.highlightCodeFencesInline)
        setBool(c.showDiagramsDrawerInInline, forKey: ShaleSettingsKeys.showDiagramsDrawerInInline)
        setBool(c.autoLinkPastedURLs, forKey: ShaleSettingsKeys.autoLinkPastedURLs)
        setString(c.externalReloadBehavior, forKey: ShaleSettingsKeys.externalReloadBehavior)
        setBool(c.floatByDefault, forKey: ShaleSettingsKeys.floatByDefault)
        setBool(c.translucentWhenFloating, forKey: ShaleSettingsKeys.translucentWhenFloating)
        setBool(c.hideTitleBar, forKey: ShaleSettingsKeys.hideTitleBar)
        setString(c.titleBarStyle, forKey: ShaleSettingsKeys.titleBarStyle)
        setBool(c.showPinButtonInToolbar, forKey: ShaleSettingsKeys.showPinButtonInToolbar)
        setBool(c.showSectionCollapseChevrons, forKey: ShaleSettingsKeys.showSectionCollapseChevrons)
        setBool(c.repairStreamingMarkdown, forKey: ShaleSettingsKeys.repairStreamingMarkdown)
        setBool(c.editorAutoClosePairs, forKey: ShaleSettingsKeys.editorAutoClosePairs)
        setString(c.exportTheme, forKey: ShaleSettingsKeys.exportTheme)
        setBool(c.exportIncludeTableOfContents, forKey: ShaleSettingsKeys.exportIncludeTableOfContents)
        setBool(c.exportIncludePrintStyles, forKey: ShaleSettingsKeys.exportIncludePrintStyles)
        setString(c.launchBehavior, forKey: ShaleSettingsKeys.launchBehavior)
    }

    private func startWatching() {
        attachDirSource()
        attachFileSource()
        observeDefaults()
    }

    /// Settings also change outside the Settings screen (the More menu's theme, `⌥⌘B`, `⌥⌘S`). The
    /// file wins at launch, so a change that never reached it would be undone by the next launch.
    private func observeDefaults() {
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ShaleConfigStore.shared.scheduleSyncFromDefaults() }
        }
    }

    /// Joins the changes made in one pass, and ignores defaults that are not settings, such as window
    /// frames, so that they never touch the file.
    private func scheduleSyncFromDefaults() {
        guard !isSyncScheduled, !isApplyingFromFile else { return }
        isSyncScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            isSyncScheduled = false
            if currentSettings() != lastSyncedConfig { syncFromDefaults() }
        }
    }

    private func attachDirSource() {
        dirSource?.cancel()
        let dir = configURL.deletingLastPathComponent()
        dirSource = makeSource(path: dir.path, mask: [.write, .rename]) { [weak self] in
            self?.scheduleReload()
        }
    }

    private func attachFileSource() {
        fileSource?.cancel()
        fileSource = makeSource(path: configURL.path, mask: [.write, .rename, .delete, .extend]) { [weak self] in
            self?.scheduleReload()
        }
    }

    private func makeSource(
        path: String,
        mask: DispatchSource.FileSystemEvent,
        handler: @escaping @MainActor () -> Void
    ) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { handler() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    private func scheduleReload() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.reload(userInitiated: false)
        }
    }
}
