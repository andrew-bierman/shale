import Foundation
import Synchronization

/// Preview rendering style preset shared between the main app and Quick Look extension.
public enum PreviewStylePreset: String, CaseIterable, Identifiable, Sendable {
    case gitHub = "GitHub"
    case `default` = "Default"

    public var id: Self { self }
}

/// Title bar appearance style on macOS.
public enum TitleBarStyle: String, CaseIterable, Identifiable, Sendable {
    case softBlur = "Soft Blur"
    case frosted = "Frosted Blur"
    case solid = "Solid"
    case transparent = "Transparent"

    public var id: Self { self }
}

/// What Shale shows when it opens with no document to return to.
public enum LaunchBehavior: String, CaseIterable, Identifiable, Sendable {
    case welcome = "Welcome Window"
    case blankNote = "New Blank Note"

    public var id: Self { self }
}

/// When the formatted editor shows the Markdown behind the formatting, such as `**` and `#`.
public enum MarkdownSymbols: String, CaseIterable, Identifiable, Sendable {
    case never = "Never"
    case activeLine = "Active Line"
    case always = "Always"

    public var id: Self { self }

    /// The choice that matches the old on/off `hideInactiveSyntaxMarkers` setting.
    ///
    /// Off was always a deliberate choice, so it is kept. On was the default and was saved for
    /// everybody, so it says nothing about what a person wants, and they get the new default.
    public init(hidingInactiveMarkers: Bool) {
        self = hidingInactiveMarkers ? .never : .always
    }
}

/// Portable JSON configuration model for Shale (`~/.config/shale/config.json`).
///
/// Missing, `null`, or wrongly typed keys in a hand-edited JSON file fall back to their default values.
public struct ShaleConfig: Codable, Equatable, Sendable {
    public static let fontSizeRange: ClosedRange<Double> = 12.0...22.0
    public static let contentPaddingRange: ClosedRange<Double> = 12.0...64.0
    public static let windowTransparencyRange: ClosedRange<Double> = 0.0...0.85

    public static let allowedDefaultViewModes: [String] = [
        "Preview", "Inline", "Edit", "Split"
    ]
    public static let allowedToolbarModeStyles: [String] = [
        "Minimal Toggle", "Hidden", "Compact Icons", "Dropdown Menu", "Segmented Text"
    ]
    public static let allowedThemes: [String] = [
        "System", "Catppuccin", "Tokyo Night", "Rosé Pine", "Gruvbox",
        "Dracula", "Kanagawa", "GitHub", "Nord", "Solarized", "One Dark"
    ]
    public static let allowedReadingWidths: [String] = [
        "Full Width", "Narrow (680pt)", "Medium (820pt)", "Wide (980pt)"
    ]
    public static let allowedLineSpacings: [String] = [
        "Compact", "Comfortable", "Relaxed"
    ]
    public static let allowedPreviewStyles: [String] = [
        "GitHub", "Default"
    ]
    public static let allowedVibrancyMaterials: [String] = [
        "HUD Glass", "Sidebar Glass", "Popover Glass"
    ]
    public static let allowedExternalReloadBehaviors: [String] = [
        "Auto-reload when clean", "Always ask before reloading", "Disabled"
    ]
    public static let allowedTitleBarStyles: [String] = [
        "Soft Blur", "Frosted Blur", "Solid", "Transparent"
    ]
    public static let allowedExportThemes: [String] = [
        "System", "Light", "Dark", "Sepia"
    ]

    public static let allowedLaunchBehaviors: [String] = [
        "Welcome Window", "New Blank Note"
    ]
    public static let allowedMarkdownSymbols: [String] = [
        "Never", "Active Line", "Always"
    ]

    /// Shared immutable default configuration instance.
    public static let defaultConfig = ShaleConfig()

    private static let allowedDefaultViewModeSet = Set(allowedDefaultViewModes)
    private static let allowedToolbarModeStyleSet = Set(allowedToolbarModeStyles)
    private static let allowedThemeSet = Set(allowedThemes)
    private static let allowedReadingWidthSet = Set(allowedReadingWidths)
    private static let allowedLineSpacingSet = Set(allowedLineSpacings)
    private static let allowedPreviewStyleSet = Set(allowedPreviewStyles)
    private static let allowedVibrancyMaterialSet = Set(allowedVibrancyMaterials)
    private static let allowedExternalReloadBehaviorSet = Set(allowedExternalReloadBehaviors)
    private static let allowedTitleBarStyleSet = Set(allowedTitleBarStyles)
    private static let allowedExportThemeSet = Set(allowedExportThemes)
    private static let allowedLaunchBehaviorSet = Set(allowedLaunchBehaviors)
    private static let allowedMarkdownSymbolSet = Set(allowedMarkdownSymbols)

    private static let sharedDecoder = Mutex(JSONDecoder())
    private static let sharedEncoder: Mutex<JSONEncoder> = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return Mutex(encoder)
    }()

    /// A single configuration validation issue.
    public struct ValidationIssue: Equatable, Sendable {
        public let key: String
        public let message: String

        public init(key: String, message: String) {
            self.key = key
            self.message = message
        }
    }

    public var defaultViewMode: String
    public var toolbarModeStyle: String
    public var showOutlineByDefault: Bool
    public var showFormattingBarByDefault: Bool
    public var showWordCountFooter: Bool

    public var theme: String
    public var fontSize: Double
    public var contentPadding: Double
    public var readingWidth: String
    public var lineSpacing: String
    public var previewStyle: String
    public var windowTransparency: Double
    public var vibrancyMaterial: String

    public var showMarkdownSymbols: String
    public var highlightCodeFencesInline: Bool
    public var showDiagramsDrawerInInline: Bool
    public var autoLinkPastedURLs: Bool

    public var externalReloadBehavior: String
    public var floatByDefault: Bool
    public var translucentWhenFloating: Bool
    public var hideTitleBar: Bool
    public var titleBarStyle: String
    public var showPinButtonInToolbar: Bool
    public var showSectionCollapseChevrons: Bool
    public var repairStreamingMarkdown: Bool
    public var editorAutoClosePairs: Bool
    public var exportTheme: String
    public var exportIncludeTableOfContents: Bool
    public var exportIncludePrintStyles: Bool
    public var launchBehavior: String

    public init(
        defaultViewMode: String = "Inline",
        toolbarModeStyle: String = "Compact Icons",
        showOutlineByDefault: Bool = true,
        showFormattingBarByDefault: Bool = false,
        showWordCountFooter: Bool = true,
        theme: String = "System",
        fontSize: Double = 15,
        contentPadding: Double = 24,
        readingWidth: String = "Full Width",
        lineSpacing: String = "Comfortable",
        previewStyle: String = "GitHub",
        windowTransparency: Double = 0,
        vibrancyMaterial: String = "HUD Glass",
        showMarkdownSymbols: String = MarkdownSymbols.never.rawValue,
        highlightCodeFencesInline: Bool = true,
        showDiagramsDrawerInInline: Bool = true,
        autoLinkPastedURLs: Bool = true,
        externalReloadBehavior: String = "Auto-reload when clean",
        floatByDefault: Bool = false,
        translucentWhenFloating: Bool = true,
        hideTitleBar: Bool = false,
        titleBarStyle: String = TitleBarStyle.softBlur.rawValue,
        showPinButtonInToolbar: Bool = true,
        showSectionCollapseChevrons: Bool = true,
        repairStreamingMarkdown: Bool = true,
        editorAutoClosePairs: Bool = true,
        exportTheme: String = "System",
        exportIncludeTableOfContents: Bool = false,
        exportIncludePrintStyles: Bool = true,
        launchBehavior: String = LaunchBehavior.welcome.rawValue
    ) {
        self.defaultViewMode = defaultViewMode
        self.toolbarModeStyle = toolbarModeStyle
        self.showOutlineByDefault = showOutlineByDefault
        self.showFormattingBarByDefault = showFormattingBarByDefault
        self.showWordCountFooter = showWordCountFooter
        self.theme = theme
        self.fontSize = fontSize
        self.contentPadding = contentPadding
        self.readingWidth = readingWidth
        self.lineSpacing = lineSpacing
        self.previewStyle = previewStyle
        self.windowTransparency = windowTransparency
        self.vibrancyMaterial = vibrancyMaterial
        self.showMarkdownSymbols = showMarkdownSymbols
        self.highlightCodeFencesInline = highlightCodeFencesInline
        self.showDiagramsDrawerInInline = showDiagramsDrawerInInline
        self.autoLinkPastedURLs = autoLinkPastedURLs
        self.externalReloadBehavior = externalReloadBehavior
        self.floatByDefault = floatByDefault
        self.translucentWhenFloating = translucentWhenFloating
        self.hideTitleBar = hideTitleBar
        self.titleBarStyle = titleBarStyle
        self.showPinButtonInToolbar = showPinButtonInToolbar
        self.showSectionCollapseChevrons = showSectionCollapseChevrons
        self.repairStreamingMarkdown = repairStreamingMarkdown
        self.editorAutoClosePairs = editorAutoClosePairs
        self.exportTheme = exportTheme
        self.exportIncludeTableOfContents = exportIncludeTableOfContents
        self.exportIncludePrintStyles = exportIncludePrintStyles
        self.launchBehavior = launchBehavior
    }

    private enum CodingKeys: String, CodingKey {
        case defaultViewMode
        case toolbarModeStyle
        case showOutlineByDefault
        case showFormattingBarByDefault
        case showWordCountFooter
        case theme
        case fontSize
        case contentPadding
        case readingWidth
        case lineSpacing
        case previewStyle
        case windowTransparency
        case vibrancyMaterial
        case showMarkdownSymbols
        case highlightCodeFencesInline
        case showDiagramsDrawerInInline
        case autoLinkPastedURLs
        case externalReloadBehavior
        case floatByDefault
        case translucentWhenFloating
        case hideTitleBar
        case titleBarStyle
        case showPinButtonInToolbar
        case showSectionCollapseChevrons
        case repairStreamingMarkdown
        case editorAutoClosePairs
        case exportTheme
        case exportIncludeTableOfContents
        case exportIncludePrintStyles
        case launchBehavior
    }

    /// Keys that older versions wrote. They are read but never written.
    private enum LegacyKeys: String, CodingKey {
        case hideInactiveSyntaxMarkers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.defaultConfig
        defaultViewMode = c.decodeLenient(.defaultViewMode, fallback: d.defaultViewMode)
        toolbarModeStyle = c.decodeLenient(.toolbarModeStyle, fallback: d.toolbarModeStyle)
        showOutlineByDefault = c.decodeLenient(.showOutlineByDefault, fallback: d.showOutlineByDefault)
        showFormattingBarByDefault = c.decodeLenient(.showFormattingBarByDefault, fallback: d.showFormattingBarByDefault)
        showWordCountFooter = c.decodeLenient(.showWordCountFooter, fallback: d.showWordCountFooter)
        theme = c.decodeLenient(.theme, fallback: d.theme)
        fontSize = c.decodeLenient(.fontSize, fallback: d.fontSize)
        contentPadding = c.decodeLenient(.contentPadding, fallback: d.contentPadding)
        readingWidth = c.decodeLenient(.readingWidth, fallback: d.readingWidth)
        lineSpacing = c.decodeLenient(.lineSpacing, fallback: d.lineSpacing)
        previewStyle = c.decodeLenient(.previewStyle, fallback: d.previewStyle)
        windowTransparency = c.decodeLenient(.windowTransparency, fallback: d.windowTransparency)
        vibrancyMaterial = c.decodeLenient(.vibrancyMaterial, fallback: d.vibrancyMaterial)
        let hidInactive = try? decoder.container(keyedBy: LegacyKeys.self)
            .decodeIfPresent(Bool.self, forKey: .hideInactiveSyntaxMarkers)
        showMarkdownSymbols = c.decodeLenient(
            .showMarkdownSymbols,
            fallback: hidInactive.map { MarkdownSymbols(hidingInactiveMarkers: $0).rawValue } ?? d.showMarkdownSymbols
        )
        highlightCodeFencesInline = c.decodeLenient(.highlightCodeFencesInline, fallback: d.highlightCodeFencesInline)
        showDiagramsDrawerInInline = c.decodeLenient(.showDiagramsDrawerInInline, fallback: d.showDiagramsDrawerInInline)
        autoLinkPastedURLs = c.decodeLenient(.autoLinkPastedURLs, fallback: d.autoLinkPastedURLs)
        externalReloadBehavior = c.decodeLenient(.externalReloadBehavior, fallback: d.externalReloadBehavior)
        floatByDefault = c.decodeLenient(.floatByDefault, fallback: d.floatByDefault)
        translucentWhenFloating = c.decodeLenient(.translucentWhenFloating, fallback: d.translucentWhenFloating)
        hideTitleBar = c.decodeLenient(.hideTitleBar, fallback: d.hideTitleBar)
        titleBarStyle = c.decodeLenient(.titleBarStyle, fallback: d.titleBarStyle)
        showPinButtonInToolbar = c.decodeLenient(.showPinButtonInToolbar, fallback: d.showPinButtonInToolbar)
        showSectionCollapseChevrons = c.decodeLenient(.showSectionCollapseChevrons, fallback: d.showSectionCollapseChevrons)
        repairStreamingMarkdown = c.decodeLenient(.repairStreamingMarkdown, fallback: d.repairStreamingMarkdown)
        editorAutoClosePairs = c.decodeLenient(.editorAutoClosePairs, fallback: d.editorAutoClosePairs)
        exportTheme = c.decodeLenient(.exportTheme, fallback: d.exportTheme)
        exportIncludeTableOfContents = c.decodeLenient(.exportIncludeTableOfContents, fallback: d.exportIncludeTableOfContents)
        exportIncludePrintStyles = c.decodeLenient(.exportIncludePrintStyles, fallback: d.exportIncludePrintStyles)
        launchBehavior = c.decodeLenient(.launchBehavior, fallback: d.launchBehavior)
    }

    public static func decode(_ data: Data) throws -> ShaleConfig {
        try sharedDecoder.withLock { decoder in
            try decoder.decode(ShaleConfig.self, from: data)
        }
    }

    public func encodedJSON() throws -> Data {
        let snapshot = self
        return try Self.sharedEncoder.withLock { encoder in
            try encoder.encode(snapshot)
        }
    }

    /// Validates all configurable values against supported UI options and numeric bounds.
    public func validate() -> [ValidationIssue] {
        var issues: [ValidationIssue] = []

        for rule in stringEnumRules() where !rule.allowedSet.contains(rule.value) {
            issues.append(ValidationIssue(
                key: rule.key,
                message: "Unsupported value '\(rule.value)'. Allowed: \(rule.allowed.joined(separator: ", "))."
            ))
        }

        for (key, value, range) in numericRangeRules() {
            if !value.isFinite {
                issues.append(ValidationIssue(
                    key: key,
                    message: "Must be a finite number (got \(value))."
                ))
            } else if !range.contains(value) {
                issues.append(ValidationIssue(
                    key: key,
                    message: "Value \(value) is outside allowed range \(range.lowerBound)...\(range.upperBound)."
                ))
            }
        }

        return issues
    }

    /// Returns a copy with invalid enum strings reset to defaults, non-finite numbers
    /// replaced with defaults, and out-of-range finite numbers clamped into bounds.
    public func sanitized() -> ShaleConfig {
        let defaults = Self.defaultConfig
        var copy = self
        copy.defaultViewMode = Self.sanitizeEnum(defaultViewMode, allowed: Self.allowedDefaultViewModeSet, fallback: defaults.defaultViewMode)
        copy.toolbarModeStyle = Self.sanitizeEnum(toolbarModeStyle, allowed: Self.allowedToolbarModeStyleSet, fallback: defaults.toolbarModeStyle)
        copy.theme = Self.sanitizeEnum(theme, allowed: Self.allowedThemeSet, fallback: defaults.theme)
        copy.readingWidth = Self.sanitizeEnum(readingWidth, allowed: Self.allowedReadingWidthSet, fallback: defaults.readingWidth)
        copy.lineSpacing = Self.sanitizeEnum(lineSpacing, allowed: Self.allowedLineSpacingSet, fallback: defaults.lineSpacing)
        copy.previewStyle = Self.sanitizeEnum(previewStyle, allowed: Self.allowedPreviewStyleSet, fallback: defaults.previewStyle)
        copy.vibrancyMaterial = Self.sanitizeEnum(vibrancyMaterial, allowed: Self.allowedVibrancyMaterialSet, fallback: defaults.vibrancyMaterial)
        copy.externalReloadBehavior = Self.sanitizeEnum(externalReloadBehavior, allowed: Self.allowedExternalReloadBehaviorSet, fallback: defaults.externalReloadBehavior)
        copy.titleBarStyle = Self.sanitizeEnum(titleBarStyle, allowed: Self.allowedTitleBarStyleSet, fallback: defaults.titleBarStyle)
        copy.exportTheme = Self.sanitizeEnum(exportTheme, allowed: Self.allowedExportThemeSet, fallback: defaults.exportTheme)
        copy.showMarkdownSymbols = Self.sanitizeEnum(showMarkdownSymbols, allowed: Self.allowedMarkdownSymbolSet, fallback: defaults.showMarkdownSymbols)
        copy.launchBehavior = Self.sanitizeEnum(launchBehavior, allowed: Self.allowedLaunchBehaviorSet, fallback: defaults.launchBehavior)

        copy.fontSize = Self.sanitizeNumber(fontSize, range: Self.fontSizeRange, fallback: defaults.fontSize)
        copy.contentPadding = Self.sanitizeNumber(contentPadding, range: Self.contentPaddingRange, fallback: defaults.contentPadding)
        copy.windowTransparency = Self.sanitizeNumber(windowTransparency, range: Self.windowTransparencyRange, fallback: defaults.windowTransparency)
        return copy
    }

    /// Returns a copy whose numeric settings are safe to encode: non-finite values (which make
    /// `encodedJSON()` throw) are replaced with defaults and finite values are clamped into bounds.
    /// String settings are left untouched, unlike `sanitized()`.
    public func sanitizingNumbers() -> ShaleConfig {
        let defaults = Self.defaultConfig
        var copy = self
        copy.fontSize = Self.sanitizeNumber(fontSize, range: Self.fontSizeRange, fallback: defaults.fontSize)
        copy.contentPadding = Self.sanitizeNumber(contentPadding, range: Self.contentPaddingRange, fallback: defaults.contentPadding)
        copy.windowTransparency = Self.sanitizeNumber(windowTransparency, range: Self.windowTransparencyRange, fallback: defaults.windowTransparency)
        return copy
    }

    private struct StringEnumRule {
        let key: String
        let value: String
        let allowed: [String]
        let allowedSet: Set<String>
    }

    private func stringEnumRules() -> [StringEnumRule] {
        [
            StringEnumRule(key: "defaultViewMode", value: defaultViewMode, allowed: Self.allowedDefaultViewModes, allowedSet: Self.allowedDefaultViewModeSet),
            StringEnumRule(key: "toolbarModeStyle", value: toolbarModeStyle, allowed: Self.allowedToolbarModeStyles, allowedSet: Self.allowedToolbarModeStyleSet),
            StringEnumRule(key: "theme", value: theme, allowed: Self.allowedThemes, allowedSet: Self.allowedThemeSet),
            StringEnumRule(key: "readingWidth", value: readingWidth, allowed: Self.allowedReadingWidths, allowedSet: Self.allowedReadingWidthSet),
            StringEnumRule(key: "lineSpacing", value: lineSpacing, allowed: Self.allowedLineSpacings, allowedSet: Self.allowedLineSpacingSet),
            StringEnumRule(key: "previewStyle", value: previewStyle, allowed: Self.allowedPreviewStyles, allowedSet: Self.allowedPreviewStyleSet),
            StringEnumRule(key: "vibrancyMaterial", value: vibrancyMaterial, allowed: Self.allowedVibrancyMaterials, allowedSet: Self.allowedVibrancyMaterialSet),
            StringEnumRule(key: "externalReloadBehavior", value: externalReloadBehavior, allowed: Self.allowedExternalReloadBehaviors, allowedSet: Self.allowedExternalReloadBehaviorSet),
            StringEnumRule(key: "titleBarStyle", value: titleBarStyle, allowed: Self.allowedTitleBarStyles, allowedSet: Self.allowedTitleBarStyleSet),
            StringEnumRule(key: "exportTheme", value: exportTheme, allowed: Self.allowedExportThemes, allowedSet: Self.allowedExportThemeSet),
            StringEnumRule(key: "launchBehavior", value: launchBehavior, allowed: Self.allowedLaunchBehaviors, allowedSet: Self.allowedLaunchBehaviorSet),
            StringEnumRule(key: "showMarkdownSymbols", value: showMarkdownSymbols, allowed: Self.allowedMarkdownSymbols, allowedSet: Self.allowedMarkdownSymbolSet)
        ]
    }

    private func numericRangeRules() -> [(key: String, value: Double, range: ClosedRange<Double>)] {
        [
            ("fontSize", fontSize, Self.fontSizeRange),
            ("contentPadding", contentPadding, Self.contentPaddingRange),
            ("windowTransparency", windowTransparency, Self.windowTransparencyRange)
        ]
    }

    private static func sanitizeEnum(_ value: String, allowed: Set<String>, fallback: String) -> String {
        allowed.contains(value) ? value : fallback
    }

    private static func sanitizeNumber(_ value: Double, range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

private extension KeyedDecodingContainer {
    /// Decodes one key, falling back to the default when it is missing, `null`, or holds the wrong
    /// JSON type, so a single bad value in a hand-edited file does not discard every other setting.
    func decodeLenient<T: Decodable>(_ key: Key, fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

// MARK: - Config file sync policy

/// What the store found at the config file's path.
public enum ShaleConfigFileState: Equatable, Sendable {
    /// No file, or a file holding nothing but whitespace: there is nothing of the user's to lose.
    case missing
    /// Something exists at the path but its bytes cannot be read (permissions, a directory, I/O error).
    case unreadable
    /// The file has content that does not decode (JSON syntax error, non-object top level).
    case malformed
    /// The file decoded. The config is as decoded, not yet sanitized.
    case valid(ShaleConfig)

    /// Classifies the result of reading the config file.
    /// - Parameters:
    ///   - data: The file's bytes, or `nil` when reading failed.
    ///   - fileExists: Whether something exists at the path. Only consulted when `data` is `nil`.
    public static func classify(data: Data?, fileExists: Bool) -> ShaleConfigFileState {
        guard let data else {
            return fileExists ? .unreadable : .missing
        }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }) {
            return .missing
        }
        guard let config = try? ShaleConfig.decode(data) else {
            return .malformed
        }
        return .valid(config)
    }
}

/// Why the store is leaving the config file alone.
public enum ShaleConfigHoldReason: Equatable, Sendable {
    case missing
    case unreadable
    case malformed

    /// Message for the settings status line.
    public var statusMessage: String {
        switch self {
        case .missing:
            return "config.json not found. It is recreated the next time a setting changes."
        case .unreadable:
            return "config.json cannot be read, so settings are not saved to it. Fix its permissions or delete it."
        case .malformed:
            return "config.json is not valid JSON, so settings are not saved to it. Fix the file or delete it."
        }
    }
}

/// What the store should do with the config file and the in-app settings.
public enum ShaleConfigSyncDecision: Equatable, Sendable {
    /// Apply the file's config to the in-app settings.
    case load(ShaleConfig)
    /// Write the in-app settings to the file.
    case write
    /// Leave both the file and the in-app settings as they are and report the reason.
    case hold(ShaleConfigHoldReason)
    /// Nothing to do.
    case unchanged
}

/// Decides when the config file is loaded, written, or left alone.
///
/// The file belongs to the user. It is written only when it is missing (or empty), or when an in-app
/// setting changed while the file still holds exactly what the store last loaded or wrote. A file that
/// exists but cannot be read or parsed is never overwritten: the app keeps running on its in-memory
/// settings until the file parses again (the file then wins) or is removed (it is then recreated).
public enum ShaleConfigSyncPolicy {
    /// App launch: the file wins when it parses and is created when missing.
    public static func onLaunch(file: ShaleConfigFileState) -> ShaleConfigSyncDecision {
        switch file {
        case .missing: return .write
        case .unreadable: return .hold(.unreadable)
        case .malformed: return .hold(.malformed)
        case .valid(let config): return .load(config)
        }
    }

    /// An in-app setting may have changed.
    /// - Parameters:
    ///   - file: The file as it is on disk now.
    ///   - fileMatchesLastSync: Whether the file's bytes are exactly what the store last loaded or
    ///     wrote. `false` means it was edited outside the app and that edit has not been loaded yet,
    ///     or that the store has been holding.
    ///   - current: The in-app settings now.
    ///   - lastSynced: The in-app settings as of the last load or write, or `nil` if there was none.
    public static func onSettingsChanged(
        file: ShaleConfigFileState,
        fileMatchesLastSync: Bool,
        current: ShaleConfig,
        lastSynced: ShaleConfig?
    ) -> ShaleConfigSyncDecision {
        switch file {
        case .missing:
            return .write
        case .unreadable:
            return .hold(.unreadable)
        case .malformed:
            return .hold(.malformed)
        case .valid(let config):
            guard fileMatchesLastSync else { return .load(config) }
            return current == lastSynced ? .unchanged : .write
        }
    }

    /// The file changed on disk, or the user asked for a reload.
    /// - Parameters:
    ///   - file: The file as it is on disk now.
    ///   - fileMatchesLastSync: Whether the file's bytes are exactly what the store last loaded or wrote.
    ///   - userInitiated: `true` for an explicit reload, which always re-applies a valid file.
    public static func onFileChanged(
        file: ShaleConfigFileState,
        fileMatchesLastSync: Bool,
        userInitiated: Bool
    ) -> ShaleConfigSyncDecision {
        switch file {
        case .missing:
            return .hold(.missing)
        case .unreadable:
            return .hold(.unreadable)
        case .malformed:
            return .hold(.malformed)
        case .valid(let config):
            if fileMatchesLastSync && !userInitiated { return .unchanged }
            return .load(config)
        }
    }
}
