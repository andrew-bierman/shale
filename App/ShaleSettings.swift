import SwiftUI
import ShaleCore

enum ShaleSettingsKeys {
    static let launchBehavior = "launchBehavior"
    static let defaultViewMode = "defaultViewMode"
    static let showOutlineByDefault = "showOutlineByDefault"
    static let toolbarModeStyle = "toolbarModeStyle"
    static let showFormattingBarByDefault = "showFormattingBarByDefault"
    static let showWordCountFooter = "showWordCountFooter"
    static let showSectionCollapseChevrons = "showSectionCollapseChevrons"
    static let repairStreamingMarkdown = "repairStreamingMarkdown"

    static let editorTheme = "editorTheme"
    static let editorFontSize = "editorFontSize"
    static let contentPadding = "contentPadding"
    static let readingWidth = "readingWidth"
    static let lineSpacing = "lineSpacing"
    static let previewStyle = "previewStyle"
    static let windowTransparency = "windowTransparency"
    static let vibrancyMaterial = "vibrancyMaterial"

    static let showMarkdownSymbols = "showMarkdownSymbols"
    static let highlightCodeFencesInline = "highlightCodeFencesInline"
    static let showDiagramsDrawerInInline = "showDiagramsDrawerInInline"
    static let autoLinkPastedURLs = "autoLinkPastedURLs"
    static let editorAutoClosePairs = "editorAutoClosePairs"

    static let exportTheme = "exportTheme"
    static let exportIncludeTableOfContents = "exportIncludeTableOfContents"
    static let exportIncludePrintStyles = "exportIncludePrintStyles"

    static let externalReloadBehavior = "externalReloadBehavior"
    static let floatByDefault = "floatByDefault"
    static let translucentWhenFloating = "translucentWhenFloating"
    static let hideTitleBar = "hideTitleBar"
    static let titleBarStyle = "titleBarStyle"
    static let showPinButtonInToolbar = "showPinButtonInToolbar"
}

extension MarkdownSymbols {
    /// The saved choice, or the one that matches the on/off setting it replaced.
    static var current: MarkdownSymbols {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: ShaleSettingsKeys.showMarkdownSymbols) {
            return Self(rawValue: saved) ?? standard
        }
        let old = defaults.object(forKey: "hideInactiveSyntaxMarkers") as? Bool
        return old.map(Self.init(hidingInactiveMarkers:)) ?? standard
    }

    private static let standard = Self(rawValue: ShaleConfig.defaultConfig.showMarkdownSymbols)!

    var title: LocalizedStringKey {
        switch self {
        case .never: "Never"
        case .activeLine: "On the Line I'm Editing"
        case .always: "Always"
        }
    }
}

extension LaunchBehavior {
    /// The choice in Settings, for code that runs outside a view.
    static var current: LaunchBehavior {
        UserDefaults.standard.string(forKey: ShaleSettingsKeys.launchBehavior).flatMap(Self.init) ?? .welcome
    }

    var title: LocalizedStringKey {
        switch self {
        #if os(macOS)
        case .welcome: "Show the Welcome Window"
        #else
        case .welcome: "Show the Welcome Screen"
        #endif
        case .blankNote: "Start a New Blank Note"
        }
    }
}

enum ToolbarModeStyle: String, CaseIterable, Identifiable, Sendable {
    case toggle = "Minimal Toggle"
    case hidden = "Hidden"
    case compactIcons = "Compact Icons"
    case menu = "Dropdown Menu"
    case segmented = "Segmented Text"

    var id: Self { self }
}

enum ReadingWidthPreset: String, CaseIterable, Identifiable, Sendable {
    case full = "Full Width"
    case narrow = "Narrow (680pt)"
    case medium = "Medium (820pt)"
    case wide = "Wide (980pt)"

    var id: Self { self }

    var maxWidth: CGFloat? {
        switch self {
        case .full: nil
        case .narrow: 680
        case .medium: 820
        case .wide: 980
        }
    }
}

enum LineSpacingPreset: String, CaseIterable, Identifiable, Sendable {
    case compact = "Compact"
    case comfortable = "Comfortable"
    case relaxed = "Relaxed"

    var id: Self { self }

    var points: CGFloat {
        switch self {
        case .compact: 2
        case .comfortable: 5
        case .relaxed: 9
        }
    }
}

enum ExternalReloadBehavior: String, CaseIterable, Identifiable, Sendable {
    case autoWhenClean = "Auto-reload when clean"
    case alwaysAsk = "Always ask before reloading"
    case off = "Disabled"

    var id: Self { self }
}

enum WindowVibrancyStyle: String, CaseIterable, Identifiable, Sendable {
    case hud = "HUD Glass"
    case sidebar = "Sidebar Glass"
    case popover = "Popover Glass"

    var id: Self { self }
}

enum ExportThemePreset: String, CaseIterable, Identifiable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
    case sepia = "Sepia"

    var id: Self { self }
}

struct ShaleSettingsView: View {
    @AppStorage(ShaleSettingsKeys.launchBehavior) private var launchBehavior = LaunchBehavior.welcome.rawValue
    @AppStorage(ShaleSettingsKeys.defaultViewMode) private var defaultViewMode = ShaleViewMode.standard.rawValue
    @AppStorage(ShaleSettingsKeys.showOutlineByDefault) private var showOutlineByDefault = true
    @AppStorage(ShaleSettingsKeys.toolbarModeStyle) private var toolbarModeStyle = ToolbarModeStyle.compactIcons.rawValue
    @AppStorage(ShaleSettingsKeys.showFormattingBarByDefault) private var showFormattingBarByDefault = false
    @AppStorage(ShaleSettingsKeys.showWordCountFooter) private var showWordCountFooter = true
    @AppStorage(ShaleSettingsKeys.showSectionCollapseChevrons) private var showSectionCollapseChevrons = true
    @AppStorage(ShaleSettingsKeys.repairStreamingMarkdown) private var repairStreamingMarkdown = true

    @AppStorage(ShaleSettingsKeys.editorTheme) private var editorTheme = ShaleTheme.system.rawValue
    @AppStorage(ShaleSettingsKeys.editorFontSize) private var editorFontSize = 15.0
    @AppStorage(ShaleSettingsKeys.contentPadding) private var contentPadding = 24.0
    @AppStorage(ShaleSettingsKeys.readingWidth) private var readingWidth = ReadingWidthPreset.full.rawValue
    @AppStorage(ShaleSettingsKeys.lineSpacing) private var lineSpacing = LineSpacingPreset.comfortable.rawValue
    @AppStorage(ShaleSettingsKeys.previewStyle) private var previewStyle = PreviewStylePreset.gitHub.rawValue
    @AppStorage(ShaleSettingsKeys.windowTransparency) private var windowTransparency = 0.0
    @AppStorage(ShaleSettingsKeys.vibrancyMaterial) private var vibrancyMaterial = WindowVibrancyStyle.hud.rawValue

    @AppStorage(ShaleSettingsKeys.showMarkdownSymbols) private var showMarkdownSymbols = MarkdownSymbols.current.rawValue
    @AppStorage(ShaleSettingsKeys.highlightCodeFencesInline) private var highlightCodeFencesInline = true
    @AppStorage(ShaleSettingsKeys.showDiagramsDrawerInInline) private var showDiagramsDrawerInInline = true
    @AppStorage(ShaleSettingsKeys.autoLinkPastedURLs) private var autoLinkPastedURLs = true
    @AppStorage(ShaleSettingsKeys.editorAutoClosePairs) private var editorAutoClosePairs = true

    @AppStorage(ShaleSettingsKeys.exportTheme) private var exportTheme = ExportThemePreset.system.rawValue
    @AppStorage(ShaleSettingsKeys.exportIncludeTableOfContents) private var exportIncludeTableOfContents = false
    @AppStorage(ShaleSettingsKeys.exportIncludePrintStyles) private var exportIncludePrintStyles = true

    @AppStorage(ShaleSettingsKeys.externalReloadBehavior) private var externalReloadBehavior = ExternalReloadBehavior.autoWhenClean.rawValue
    @AppStorage(ShaleSettingsKeys.floatByDefault) private var floatByDefault = false
    @AppStorage(ShaleSettingsKeys.translucentWhenFloating) private var translucentWhenFloating = true
    @AppStorage(ShaleSettingsKeys.hideTitleBar) private var hideTitleBar = false
    @AppStorage(ShaleSettingsKeys.titleBarStyle) private var titleBarStyle = TitleBarStyle.softBlur.rawValue
    @AppStorage(ShaleSettingsKeys.showPinButtonInToolbar) private var showPinButtonInToolbar = true
    @State private var showResetConfirmation = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if !os(macOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        #if os(macOS)
        settingsTabs
        #else
        NavigationStack {
            Form {
                Section("General") { generalControls }
                Section("Appearance & Layout") { appearanceControls }
                Section("Inline Editor") { editorControls }
                Section {
                    filesWindowControls
                } header: {
                    Text("Files & Window")
                } footer: {
                    // Says why the config file is being left alone (unreadable, malformed, unwritable).
                    // Routine notes ("Reloaded 10:42") are left out: iOS has no config-file row to
                    // attach them to, so here they would read as a stray timestamp.
                    if let status = ShaleConfigStore.shared.problemStatusMessage {
                        Text(status)
                            .accessibilityIdentifier("shale.settings.configStatus")
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                #if compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                            .accessibilityIdentifier("shale.settings.done")
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("shale.settings.done")
                    }
                }
                #else
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("shale.settings.done")
                }
                #endif
            }
            .disablingVerticalToolbar()
        }
        #endif
    }

    #if os(macOS)
    /// The settings window's tabs adapt to a sidebar when the window can accommodate one.
    @ViewBuilder
    private var settingsTabs: some View {
        if #available(macOS 15.0, *) {
            settingsTabView
                .tabViewStyle(.sidebarAdaptable)
        } else {
            settingsTabView
        }
    }

    private var settingsTabView: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            appearanceTab
                .tabItem { Label("Appearance", systemImage: "textformat.size") }
            editorTab
                .tabItem { Label("Inline Editor", systemImage: "doc.richtext") }
            filesWindowTab
                .tabItem { Label("Files & Window", systemImage: "macwindow") }
        }
    }
    private var generalTab: some View {
        Form {
            generalControls
        }
        .formStyle(.grouped)
    }

    private var appearanceTab: some View {
        Form {
            appearanceControls
        }
        .formStyle(.grouped)
    }

    private var editorTab: some View {
        Form {
            editorControls
        }
        .formStyle(.grouped)
    }

    private var filesWindowTab: some View {
        Form {
            filesWindowControls
        }
        .formStyle(.grouped)
    }
    #endif

    private func sliderRow(
        _ title: LocalizedStringKey,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        display: String
    ) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: step) { Text(title) }
                    .labelsHidden()
                    .accessibilityValue(display)
                Text(display)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var generalControls: some View {
        Picker("When Shale Opens", selection: $launchBehavior) {
            ForEach(LaunchBehavior.allCases) { behavior in
                Text(behavior.title).tag(behavior.rawValue)
            }
        }
        .accessibilityIdentifier("shale.settings.launchBehavior")
        Picker("Default View Mode", selection: $defaultViewMode) {
            ForEach(ShaleViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode.rawValue)
            }
        }
        Picker("Toolbar Mode Switcher", selection: $toolbarModeStyle) {
            ForEach(ToolbarModeStyle.allCases) { style in
                Text(style.rawValue).tag(style.rawValue)
            }
        }
        .accessibilityIdentifier("shale.settings.toolbarModeStyle")
        #if os(macOS)
        Toggle("Show Pin (Always on Top) Button in Toolbar", isOn: $showPinButtonInToolbar)
        #endif
        Toggle("Show Outline Sidebar", isOn: $showOutlineByDefault)
        Toggle("Show Collapsible Section Chevrons", isOn: $showSectionCollapseChevrons)
        Toggle("Repair Incomplete / Streaming Markdown in Preview", isOn: $repairStreamingMarkdown)
        Toggle("Show Format Menu in Inline Mode", isOn: $showFormattingBarByDefault)
        Toggle("Show Word & Character Count Footer", isOn: $showWordCountFooter)
            .accessibilityIdentifier("shale.settings.showWordCountFooter")
    }

    @ViewBuilder
    private var appearanceControls: some View {
        Picker("Theme", selection: $editorTheme) {
            ForEach(ShaleTheme.allCases) { theme in
                Text(theme.rawValue).tag(theme.rawValue)
            }
        }
        sliderRow("Font Size", value: $editorFontSize, in: 12...22, step: 1, display: "\(Int(editorFontSize)) pt")
        sliderRow("Content Padding", value: $contentPadding, in: 12...64, step: 4, display: "\(Int(contentPadding)) pt")
        Picker("Reading Width", selection: $readingWidth) {
            ForEach(ReadingWidthPreset.allCases) { preset in
                Text(preset.rawValue).tag(preset.rawValue)
            }
        }
        Picker("Line Spacing", selection: $lineSpacing) {
            ForEach(LineSpacingPreset.allCases) { preset in
                Text(preset.rawValue).tag(preset.rawValue)
            }
        }
        Picker("Preview Style", selection: $previewStyle) {
            ForEach(PreviewStylePreset.allCases) { preset in
                Text(preset.rawValue).tag(preset.rawValue)
            }
        }
        #if os(macOS)
        sliderRow("Window Transparency", value: $windowTransparency, in: 0.0...0.85, step: 0.05, display: "\(Int(windowTransparency * 100))%")
            .disabled(reduceTransparency)
        if reduceTransparency {
            HStack(spacing: 8) {
                Image(systemName: "eye.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Reduce Transparency is active in System Settings — Liquid Glass and translucent windows automatically use high-contrast opaque surfaces.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .shaleGlassSurface(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if windowTransparency > 0.01 {
            Picker("Glass Material", selection: $vibrancyMaterial) {
                ForEach(WindowVibrancyStyle.allCases) { style in
                    Text(style.rawValue).tag(style.rawValue)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: windowTransparency > 0.01)
        }
        Picker("Title Bar Style", selection: $titleBarStyle) {
            ForEach(TitleBarStyle.allCases) { style in
                Text(style.rawValue).tag(style.rawValue)
            }
        }
        .disabled(hideTitleBar)
        #endif
    }

    @ViewBuilder
    private var editorControls: some View {
        Picker("Show Markdown Symbols", selection: $showMarkdownSymbols) {
            ForEach(MarkdownSymbols.allCases) { choice in
                Text(choice.title).tag(choice.rawValue)
            }
        }
        .accessibilityIdentifier("shale.settings.showMarkdownSymbols")
        Toggle("Syntax-Highlight Fenced Code Blocks", isOn: $highlightCodeFencesInline)
        Toggle("Show Diagrams & Math Drawer in Inline Mode", isOn: $showDiagramsDrawerInInline)
        Toggle("Auto-Link Pasted URLs Over Selected Text", isOn: $autoLinkPastedURLs)
            .accessibilityIdentifier("shale.settings.autoLinkPastedURLs")
        Toggle("Auto-Close Markdown Delimiter Pairs", isOn: $editorAutoClosePairs)
            .accessibilityIdentifier("shale.settings.editorAutoClosePairs")
    }

    @ViewBuilder
    private var filesWindowControls: some View {
        Picker("External File Changes", selection: $externalReloadBehavior) {
            ForEach(ExternalReloadBehavior.allCases) { behavior in
                Text(behavior.rawValue).tag(behavior.rawValue)
            }
        }
        Section("Export") {
            Picker("HTML Export Theme", selection: $exportTheme) {
                ForEach(ExportThemePreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset.rawValue)
                }
            }
            Toggle("Include Table of Contents in Exports", isOn: $exportIncludeTableOfContents)
            Toggle("Embed Print Stylesheet in HTML Exports", isOn: $exportIncludePrintStyles)
        }
        #if os(macOS)
        Section {
            Toggle("Float Above Other Windows", isOn: $floatByDefault)
            Toggle("Translucent Background When Floating", isOn: $translucentWhenFloating)
            Toggle("Hide Title Bar (Pure Canvas)", isOn: $hideTitleBar)
        } footer: {
            Text("With the title bar hidden, drag the window from its background. Toggle anytime with ⌥⌘B.")
        }
        LabeledContent {
            HStack {
                Button("Reload Config") {
                    ShaleConfigStore.shared.reloadFromDisk()
                }
                Button("Open config.json") {
                    ShaleConfigStore.shared.openConfigInFinder()
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Config File")
                Text(ShaleConfigStore.shared.configURL.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let status = ShaleConfigStore.shared.lastStatusMessage {
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("shale.settings.configStatus")
                }
            }
        }
        #endif
        Button("Reset All Settings to Defaults", role: .destructive) {
            showResetConfirmation = true
        }
        .confirmationDialog(
            "Reset all settings to defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                ShaleConfigStore.shared.resetToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This restores all preferences and config.json to their default values.")
        }
    }
}
