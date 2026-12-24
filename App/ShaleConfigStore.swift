import Foundation
import Observation
import ShaleCore
#if os(macOS)
import AppKit
#endif

/// Synchronizes `UserDefaults` settings (`@AppStorage`) with `~/.config/shale/config.json`.
@MainActor
@Observable
final class ShaleConfigStore {
    static let shared = ShaleConfigStore()

    private(set) var configURL: URL
    private(set) var lastStatusMessage: String?
    private var started = false
    private var isWriting = false
    private var isApplyingFromFile = false
    private var fileSource: DispatchSourceFileSystemObject?
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?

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
        if let data = try? Data(contentsOf: configURL),
           let loaded = try? ShaleConfig.decode(data) {
            applyToDefaults(loaded.sanitized())
        } else {
            syncFromDefaults()
        }
        startWatching()
    }

    func syncFromDefaults() {
        guard !isApplyingFromFile else { return }
        let config = readFromDefaults()
        guard let data = try? config.encodedJSON() else { return }
        if let existing = try? Data(contentsOf: configURL), existing == data {
            return
        }
        isWriting = true
        defer { isWriting = false }
        let dir = configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: configURL, options: .atomic)
        attachFileSource()
    }

    @discardableResult
    func reloadFromDisk() -> Bool {
        attachFileSource()
        do {
            let data = try Data(contentsOf: configURL)
            let config = try ShaleConfig.decode(data)
            let issues = config.validate()
            applyToDefaults(config.sanitized())
            let timestamp = Date().formatted(date: .omitted, time: .standard)
            if issues.isEmpty {
                lastStatusMessage = "Reloaded \(timestamp)"
            } else {
                lastStatusMessage = "Reloaded (\(issues.count) sanitized) \(timestamp)"
            }
            return true
        } catch {
            lastStatusMessage = "Failed: \(error.localizedDescription)"
            return false
        }
    }

    #if os(macOS)
    func openConfigInFinder() {
        syncFromDefaults()
        NSWorkspace.shared.activateFileViewerSelecting([configURL])
    }
    #endif

    func resetToDefaults() {
        applyToDefaults(ShaleConfig())
        syncFromDefaults()
        lastStatusMessage = "Reset to defaults \(Date().formatted(date: .omitted, time: .standard))"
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
        let defaults = ShaleConfig()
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
            repairStreamingMarkdown: d.object(forKey: ShaleSettingsKeys.repairStreamingMarkdown) as? Bool ?? defaults.repairStreamingMarkdown
        )
    }

    private func applyToDefaults(_ c: ShaleConfig) {
        isApplyingFromFile = true
        defer { isApplyingFromFile = false }
        let d = UserDefaults.standard
        d.set(c.defaultViewMode, forKey: ShaleSettingsKeys.defaultViewMode)
        d.set(c.toolbarModeStyle, forKey: ShaleSettingsKeys.toolbarModeStyle)
        d.set(c.showOutlineByDefault, forKey: ShaleSettingsKeys.showOutlineByDefault)
        d.set(c.showFormattingBarByDefault, forKey: ShaleSettingsKeys.showFormattingBarByDefault)
        d.set(c.showWordCountFooter, forKey: ShaleSettingsKeys.showWordCountFooter)
        d.set(c.theme, forKey: ShaleSettingsKeys.editorTheme)
        d.set(c.fontSize, forKey: ShaleSettingsKeys.editorFontSize)
        d.set(c.contentPadding, forKey: ShaleSettingsKeys.contentPadding)
        d.set(c.readingWidth, forKey: ShaleSettingsKeys.readingWidth)
        d.set(c.lineSpacing, forKey: ShaleSettingsKeys.lineSpacing)
        d.set(c.previewStyle, forKey: ShaleSettingsKeys.previewStyle)
        d.set(c.windowTransparency, forKey: ShaleSettingsKeys.windowTransparency)
        d.set(c.vibrancyMaterial, forKey: ShaleSettingsKeys.vibrancyMaterial)
        d.set(c.hideInactiveSyntaxMarkers, forKey: ShaleSettingsKeys.hideInactiveSyntaxMarkers)
        d.set(c.highlightCodeFencesInline, forKey: ShaleSettingsKeys.highlightCodeFencesInline)
        d.set(c.showDiagramsDrawerInInline, forKey: ShaleSettingsKeys.showDiagramsDrawerInInline)
        d.set(c.autoLinkPastedURLs, forKey: ShaleSettingsKeys.autoLinkPastedURLs)
        d.set(c.externalReloadBehavior, forKey: ShaleSettingsKeys.externalReloadBehavior)
        d.set(c.floatByDefault, forKey: ShaleSettingsKeys.floatByDefault)
        d.set(c.translucentWhenFloating, forKey: ShaleSettingsKeys.translucentWhenFloating)
        d.set(c.hideTitleBar, forKey: ShaleSettingsKeys.hideTitleBar)
        d.set(c.titleBarStyle, forKey: ShaleSettingsKeys.titleBarStyle)
        d.set(c.showPinButtonInToolbar, forKey: ShaleSettingsKeys.showPinButtonInToolbar)
        d.set(c.showSectionCollapseChevrons, forKey: ShaleSettingsKeys.showSectionCollapseChevrons)
        d.set(c.repairStreamingMarkdown, forKey: ShaleSettingsKeys.repairStreamingMarkdown)
    }

    private func startWatching() {
        let dir = configURL.deletingLastPathComponent()
        dirSource = makeSource(path: dir.path, mask: [.write, .rename]) { [weak self] in
            self?.scheduleReload()
        }
        attachFileSource()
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
        guard !isWriting else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.reloadFromDisk()
        }
    }
}
