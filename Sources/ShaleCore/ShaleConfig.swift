import Foundation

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

/// Portable JSON configuration model for Shale (`~/.config/shale/config.json`).
///
/// Missing keys in a hand-edited JSON file fall back to their default values.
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

    public var hideInactiveSyntaxMarkers: Bool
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

    public init(
        defaultViewMode: String = "Split",
        toolbarModeStyle: String = "Minimal Toggle",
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
        hideInactiveSyntaxMarkers: Bool = true,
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
        repairStreamingMarkdown: Bool = true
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
        self.hideInactiveSyntaxMarkers = hideInactiveSyntaxMarkers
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
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ShaleConfig()
        defaultViewMode = try c.decodeIfPresent(String.self, forKey: .defaultViewMode) ?? d.defaultViewMode
        toolbarModeStyle = try c.decodeIfPresent(String.self, forKey: .toolbarModeStyle) ?? d.toolbarModeStyle
        showOutlineByDefault = try c.decodeIfPresent(Bool.self, forKey: .showOutlineByDefault) ?? d.showOutlineByDefault
        showFormattingBarByDefault = try c.decodeIfPresent(Bool.self, forKey: .showFormattingBarByDefault) ?? d.showFormattingBarByDefault
        showWordCountFooter = try c.decodeIfPresent(Bool.self, forKey: .showWordCountFooter) ?? d.showWordCountFooter
        theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? d.theme
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? d.fontSize
        contentPadding = try c.decodeIfPresent(Double.self, forKey: .contentPadding) ?? d.contentPadding
        readingWidth = try c.decodeIfPresent(String.self, forKey: .readingWidth) ?? d.readingWidth
        lineSpacing = try c.decodeIfPresent(String.self, forKey: .lineSpacing) ?? d.lineSpacing
        previewStyle = try c.decodeIfPresent(String.self, forKey: .previewStyle) ?? d.previewStyle
        windowTransparency = try c.decodeIfPresent(Double.self, forKey: .windowTransparency) ?? d.windowTransparency
        vibrancyMaterial = try c.decodeIfPresent(String.self, forKey: .vibrancyMaterial) ?? d.vibrancyMaterial
        hideInactiveSyntaxMarkers = try c.decodeIfPresent(Bool.self, forKey: .hideInactiveSyntaxMarkers) ?? d.hideInactiveSyntaxMarkers
        highlightCodeFencesInline = try c.decodeIfPresent(Bool.self, forKey: .highlightCodeFencesInline) ?? d.highlightCodeFencesInline
        showDiagramsDrawerInInline = try c.decodeIfPresent(Bool.self, forKey: .showDiagramsDrawerInInline) ?? d.showDiagramsDrawerInInline
        autoLinkPastedURLs = try c.decodeIfPresent(Bool.self, forKey: .autoLinkPastedURLs) ?? d.autoLinkPastedURLs
        externalReloadBehavior = try c.decodeIfPresent(String.self, forKey: .externalReloadBehavior) ?? d.externalReloadBehavior
        floatByDefault = try c.decodeIfPresent(Bool.self, forKey: .floatByDefault) ?? d.floatByDefault
        translucentWhenFloating = try c.decodeIfPresent(Bool.self, forKey: .translucentWhenFloating) ?? d.translucentWhenFloating
        hideTitleBar = try c.decodeIfPresent(Bool.self, forKey: .hideTitleBar) ?? d.hideTitleBar
        titleBarStyle = try c.decodeIfPresent(String.self, forKey: .titleBarStyle) ?? d.titleBarStyle
        showPinButtonInToolbar = try c.decodeIfPresent(Bool.self, forKey: .showPinButtonInToolbar) ?? d.showPinButtonInToolbar
        showSectionCollapseChevrons = try c.decodeIfPresent(Bool.self, forKey: .showSectionCollapseChevrons) ?? d.showSectionCollapseChevrons
        repairStreamingMarkdown = try c.decodeIfPresent(Bool.self, forKey: .repairStreamingMarkdown) ?? d.repairStreamingMarkdown
    }

    public static func decode(_ data: Data) throws -> ShaleConfig {
        try JSONDecoder().decode(ShaleConfig.self, from: data)
    }

    public func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Validates all configurable values against supported UI options and numeric bounds.
    public func validate() -> [ValidationIssue] {
        var issues: [ValidationIssue] = []

        for (key, value, allowed) in stringEnumRules() where !allowed.contains(value) {
            issues.append(ValidationIssue(
                key: key,
                message: "Unsupported value '\(value)'. Allowed: \(allowed.joined(separator: ", "))."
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
        let defaults = ShaleConfig()
        var copy = self
        copy.defaultViewMode = Self.sanitizeEnum(defaultViewMode, allowed: Self.allowedDefaultViewModes, fallback: defaults.defaultViewMode)
        copy.toolbarModeStyle = Self.sanitizeEnum(toolbarModeStyle, allowed: Self.allowedToolbarModeStyles, fallback: defaults.toolbarModeStyle)
        copy.theme = Self.sanitizeEnum(theme, allowed: Self.allowedThemes, fallback: defaults.theme)
        copy.readingWidth = Self.sanitizeEnum(readingWidth, allowed: Self.allowedReadingWidths, fallback: defaults.readingWidth)
        copy.lineSpacing = Self.sanitizeEnum(lineSpacing, allowed: Self.allowedLineSpacings, fallback: defaults.lineSpacing)
        copy.previewStyle = Self.sanitizeEnum(previewStyle, allowed: Self.allowedPreviewStyles, fallback: defaults.previewStyle)
        copy.vibrancyMaterial = Self.sanitizeEnum(vibrancyMaterial, allowed: Self.allowedVibrancyMaterials, fallback: defaults.vibrancyMaterial)
        copy.externalReloadBehavior = Self.sanitizeEnum(externalReloadBehavior, allowed: Self.allowedExternalReloadBehaviors, fallback: defaults.externalReloadBehavior)
        copy.titleBarStyle = Self.sanitizeEnum(titleBarStyle, allowed: Self.allowedTitleBarStyles, fallback: defaults.titleBarStyle)

        copy.fontSize = Self.sanitizeNumber(fontSize, range: Self.fontSizeRange, fallback: defaults.fontSize)
        copy.contentPadding = Self.sanitizeNumber(contentPadding, range: Self.contentPaddingRange, fallback: defaults.contentPadding)
        copy.windowTransparency = Self.sanitizeNumber(windowTransparency, range: Self.windowTransparencyRange, fallback: defaults.windowTransparency)
        return copy
    }

    private func stringEnumRules() -> [(key: String, value: String, allowed: [String])] {
        [
            ("defaultViewMode", defaultViewMode, Self.allowedDefaultViewModes),
            ("toolbarModeStyle", toolbarModeStyle, Self.allowedToolbarModeStyles),
            ("theme", theme, Self.allowedThemes),
            ("readingWidth", readingWidth, Self.allowedReadingWidths),
            ("lineSpacing", lineSpacing, Self.allowedLineSpacings),
            ("previewStyle", previewStyle, Self.allowedPreviewStyles),
            ("vibrancyMaterial", vibrancyMaterial, Self.allowedVibrancyMaterials),
            ("externalReloadBehavior", externalReloadBehavior, Self.allowedExternalReloadBehaviors),
            ("titleBarStyle", titleBarStyle, Self.allowedTitleBarStyles)
        ]
    }

    private func numericRangeRules() -> [(key: String, value: Double, range: ClosedRange<Double>)] {
        [
            ("fontSize", fontSize, Self.fontSizeRange),
            ("contentPadding", contentPadding, Self.contentPaddingRange),
            ("windowTransparency", windowTransparency, Self.windowTransparencyRange)
        ]
    }

    private static func sanitizeEnum(_ value: String, allowed: [String], fallback: String) -> String {
        allowed.contains(value) ? value : fallback
    }

    private static func sanitizeNumber(_ value: Double, range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
