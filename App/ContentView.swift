import SwiftUI
import ShaleCore
import Textual
import MermaidRender
#if os(iOS)
import UIKit
#endif

enum ShaleViewMode: String, CaseIterable, Identifiable, Sendable {
    case preview = "Preview"
    case inline = "Inline"
    case edit = "Edit"
    case split = "Split"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .preview: "eye"
        case .inline: "doc.richtext"
        case .edit: "pencil"
        case .split: "rectangle.split.2x1"
        }
    }
}

enum ShaleWritingMode: String, CaseIterable, Identifiable, Sendable {
    case normal = "Normal"
    case focus = "Focus"
    case typewriter = "Typewriter"
    case zen = "Zen"

    var id: Self { self }
}

private struct ShaleWritingModeKey: FocusedValueKey {
    typealias Value = Binding<ShaleWritingMode>
}

private struct ShaleViewModeKey: FocusedValueKey {
    typealias Value = Binding<ShaleViewMode>
}

private struct ShaleFindActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleFindStepActionKey: FocusedValueKey {
    typealias Value = (Int) -> Void
}

private struct ShaleCommandPaletteActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleInlineFormatActionKey: FocusedValueKey {
    typealias Value = (MarkdownFormatAction) -> Void
}

private struct ShaleToggleFormattingBarKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleFloatingActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleSnapTopRightActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleFoldActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleFoldCodeBlocksActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleUnfoldAllActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleTitleBarActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleSidebarActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleSaveActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleOpenActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var shaleWritingMode: Binding<ShaleWritingMode>? {
        get { self[ShaleWritingModeKey.self] }
        set { self[ShaleWritingModeKey.self] = newValue }
    }

    var shaleViewMode: Binding<ShaleViewMode>? {
        get { self[ShaleViewModeKey.self] }
        set { self[ShaleViewModeKey.self] = newValue }
    }

    var shaleFindAction: (() -> Void)? {
        get { self[ShaleFindActionKey.self] }
        set { self[ShaleFindActionKey.self] = newValue }
    }

    var shaleFindStepAction: ((Int) -> Void)? {
        get { self[ShaleFindStepActionKey.self] }
        set { self[ShaleFindStepActionKey.self] = newValue }
    }

    var shaleCommandPaletteAction: (() -> Void)? {
        get { self[ShaleCommandPaletteActionKey.self] }
        set { self[ShaleCommandPaletteActionKey.self] = newValue }
    }

    var shaleInlineFormatAction: ((MarkdownFormatAction) -> Void)? {
        get { self[ShaleInlineFormatActionKey.self] }
        set { self[ShaleInlineFormatActionKey.self] = newValue }
    }

    var shaleToggleFormattingBar: (() -> Void)? {
        get { self[ShaleToggleFormattingBarKey.self] }
        set { self[ShaleToggleFormattingBarKey.self] = newValue }
    }

    var shaleToggleFloatingAction: (() -> Void)? {
        get { self[ShaleToggleFloatingActionKey.self] }
        set { self[ShaleToggleFloatingActionKey.self] = newValue }
    }

    var shaleSnapTopRightAction: (() -> Void)? {
        get { self[ShaleSnapTopRightActionKey.self] }
        set { self[ShaleSnapTopRightActionKey.self] = newValue }
    }

    var shaleToggleFoldAction: (() -> Void)? {
        get { self[ShaleToggleFoldActionKey.self] }
        set { self[ShaleToggleFoldActionKey.self] = newValue }
    }

    var shaleFoldCodeBlocksAction: (() -> Void)? {
        get { self[ShaleFoldCodeBlocksActionKey.self] }
        set { self[ShaleFoldCodeBlocksActionKey.self] = newValue }
    }

    var shaleUnfoldAllAction: (() -> Void)? {
        get { self[ShaleUnfoldAllActionKey.self] }
        set { self[ShaleUnfoldAllActionKey.self] = newValue }
    }

    var shaleToggleTitleBarAction: (() -> Void)? {
        get { self[ShaleToggleTitleBarActionKey.self] }
        set { self[ShaleToggleTitleBarActionKey.self] = newValue }
    }

    var shaleToggleSidebarAction: (() -> Void)? {
        get { self[ShaleToggleSidebarActionKey.self] }
        set { self[ShaleToggleSidebarActionKey.self] = newValue }
    }

    var shaleSaveAction: (() -> Void)? {
        get { self[ShaleSaveActionKey.self] }
        set { self[ShaleSaveActionKey.self] = newValue }
    }

    var shaleOpenAction: (() -> Void)? {
        get { self[ShaleOpenActionKey.self] }
        set { self[ShaleOpenActionKey.self] = newValue }
    }
}

enum DocumentAction: Hashable, CaseIterable {
    case print
    case savePDF
    case saveHTML
    case sharePDF
    case shareHTML
    case copyFormatted
    case copyMarkdown

    var title: String {
        switch self {
        case .print: "Print…"
        case .savePDF: "Save as PDF…"
        case .saveHTML: "Save as HTML…"
        case .sharePDF: "Share PDF…"
        case .shareHTML: "Share HTML…"
        case .copyFormatted: "Copy as Formatted Text"
        case .copyMarkdown: "Copy as Markdown"
        }
    }
}

struct FocusedDocumentActions {
    let canRun: Bool
    let run: @MainActor (DocumentAction) -> Void
}

extension FocusedValues {
    @Entry var documentActions: FocusedDocumentActions?
}

/// The files the More menu offers to reopen.
struct RecentFilesMenu {
    let files: RecentFiles
    let open: (RecentFile) -> Void
    let clear: () -> Void
}

struct ContentView: View {
    @Binding var document: MarkdownDocument
    let fileURL: URL?
    var isEditable = true
    var showsOutline = true
    /// The text an owner that saves outside `DocumentGroup` last read from or wrote to `fileURL`.
    var savedText: String? = nil
    /// Non-nil when a pre-save check detected an external conflict before the watcher debounce fired.
    var externalConflictDiskText: String? = nil
    var onNewDocument: (() -> Void)? = nil
    var onOpenDocument: (() -> Void)? = nil
    /// iOS only: `DocumentGroup` has its own Open Recent menu on macOS.
    var recentFiles: RecentFilesMenu? = nil
    var onSaveDocument: (() -> Void)? = nil
    /// Called with text reloaded from disk just before it replaces the document.
    var onExternalReload: ((String) -> Void)? = nil
    /// Called when the file watcher's unresolved conflict state changes.
    var onExternalConflictChange: ((Bool) -> Void)? = nil
    /// Called when the user resolves a conflict by choosing to keep local edits.
    var onKeepLocalEdits: ((String) -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @AppStorage(ShaleSettingsKeys.defaultViewMode) private var defaultViewModeRaw = ShaleViewMode.split.rawValue
    @AppStorage(ShaleSettingsKeys.showOutlineByDefault) private var showOutlineByDefault = true
    @AppStorage(ShaleSettingsKeys.toolbarModeStyle) private var toolbarModeStyleRaw = ToolbarModeStyle.compactIcons.rawValue
    @AppStorage(ShaleSettingsKeys.showFormattingBarByDefault) private var showFormattingBarByDefault = false
    @AppStorage(ShaleSettingsKeys.showWordCountFooter) private var showWordCountFooter = true
    @AppStorage(ShaleSettingsKeys.showSectionCollapseChevrons) private var showSectionCollapseChevrons = true
    @AppStorage(ShaleSettingsKeys.repairStreamingMarkdown) private var repairStreamingMarkdown = true
    @AppStorage(ShaleSettingsKeys.editorTheme) private var themeName = ShaleTheme.system.rawValue
    @AppStorage(ShaleSettingsKeys.editorFontSize) private var editorFontSize = 15.0
    @AppStorage(ShaleSettingsKeys.contentPadding) private var contentPadding = 24.0
    @AppStorage(ShaleSettingsKeys.readingWidth) private var readingWidthRaw = ReadingWidthPreset.full.rawValue
    @AppStorage(ShaleSettingsKeys.lineSpacing) private var lineSpacingRaw = LineSpacingPreset.comfortable.rawValue
    @AppStorage(ShaleSettingsKeys.previewStyle) private var previewStyleRaw = PreviewStylePreset.gitHub.rawValue
    @AppStorage(ShaleSettingsKeys.hideInactiveSyntaxMarkers) private var hideInactiveSyntaxMarkers = true
    @AppStorage(ShaleSettingsKeys.highlightCodeFencesInline) private var highlightCodeFencesInline = true
    @AppStorage(ShaleSettingsKeys.showDiagramsDrawerInInline) private var showDiagramsDrawerInInline = true
    @AppStorage(ShaleSettingsKeys.autoLinkPastedURLs) private var autoLinkPastedURLs = true
    @AppStorage(ShaleSettingsKeys.externalReloadBehavior) private var externalReloadBehaviorRaw = ExternalReloadBehavior.autoWhenClean.rawValue
    @AppStorage(ShaleSettingsKeys.floatByDefault) private var floatByDefault = false
    @AppStorage(ShaleSettingsKeys.translucentWhenFloating) private var translucentWhenFloating = true
    @AppStorage(ShaleSettingsKeys.windowTransparency) private var windowTransparency = 0.0
    @AppStorage(ShaleSettingsKeys.vibrancyMaterial) private var vibrancyMaterialRaw = WindowVibrancyStyle.hud.rawValue
    @AppStorage(ShaleSettingsKeys.hideTitleBar) private var hideTitleBar = false
    @AppStorage(ShaleSettingsKeys.titleBarStyle) private var titleBarStyleRaw = TitleBarStyle.softBlur.rawValue
    @AppStorage(ShaleSettingsKeys.showPinButtonInToolbar) private var showPinButtonInToolbar = true

    @State private var viewMode: ShaleViewMode = .split
    @State private var lastEditMode: ShaleViewMode = .inline
    @State private var didApplyInitialDefaults = false
    @State private var showSettingsSheet = false
    @State private var writingMode: ShaleWritingMode = .normal
    #if os(iOS)
    @State private var dismissingKeyboardScreen: UIScreen?
    #endif
    @State private var preZenColumns: NavigationSplitViewVisibility?
    @State private var editorConnection = EditorConnection()
    @State private var selectedHeadingID: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var showCompactOutline = false
    @State private var waitForOutlineDismissal = false
    @State private var compactColumn: NavigationSplitViewColumn = .detail
    @State private var detailWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var navigation = OutlineNavigation()
    @State private var outlineSourceRevision: UInt64 = 0

    @State private var find = DocumentFind()
    @State private var showFind = false
    @State private var findFocusRequest = UUID()
    #if os(iOS)
    /// Whether the find form is on screen, so other presentations can wait for its compact sheet to close.
    @State private var isFindVisible = false
    @State private var afterFindDismissal: (() -> Void)?
    #endif
    @State private var showConflictAlert = false
    @State private var needsConflictPrompt = false
    @State private var editorAccess = SourceEditorAccess()
    @State private var editorFocusRequest: UUID?
    @State private var reveal: SourceReveal?
    @State private var replacementMessage: String?
    /// What the last replacement changed, shown until the text changes again.
    @State private var replacementReport: (version: DocumentSourceVersion, message: String)?
    @State private var showCommandPalette = false
    @State private var pendingCommand: (command: DocumentCommand, version: DocumentSourceVersion)?
    @State private var restoreEditorFocus = false
    @State private var editorSelection = NSRange(location: 0, length: 0)
    @State private var export: DocumentExport?
    @State private var isExporting = false
    @State private var isRendering = false
    @State private var shareExport: DocumentExport?
    @State private var actionError: String?
    @State private var inlineEditorAccess = InlineEditorAccess()
    @State private var showFormattingBar = false
    @State private var fileWatcher = DocumentFileWatcher()
    @State private var isFloating = false
    @State private var snapTopRightRequest: UUID?
    @State private var showRichDrawer = true
    @State private var inlineEditorPaneHeight: CGFloat?
    @State private var collapseAllPreviewToken: UUID?
    @State private var expandAllPreviewToken: UUID?
    @State private var collapsedSectionIDs: Set<String> = []

    private var canRunDocumentAction: Bool {
        !isRendering && export == nil && shareExport == nil && actionError == nil
    }

    private var sourceVersion: DocumentSourceVersion {
        DocumentSourceVersion(documentID: document.identity, revision: document.sourceRevision)
    }

    private var outlineSourceVersion: OutlineNavigation.SourceVersion {
        .init(documentID: document.identity, revision: outlineSourceRevision)
    }

    private var headings: [OutlineHeading] {
        OutlineParser.parse(document.text)
    }

    private var navigationToken: UUID? {
        waitForOutlineDismissal ? nil : navigation.request?.token
    }

    private var documentTitle: String {
        TitleExtractor.extractTitle(from: document.text, fileURL: fileURL)
    }

    private var activeTheme: ShaleTheme {
        ShaleTheme.resolve(themeName)
    }

    private var palette: EditorPalette {
        activeTheme.palette(dark: colorScheme == .dark, highContrast: contrast == .increased)
    }

    private var toolbarModeStyle: ToolbarModeStyle {
        ToolbarModeStyle(rawValue: toolbarModeStyleRaw) ?? .compactIcons
    }

    private var maxReadingWidth: CGFloat? {
        (ReadingWidthPreset(rawValue: readingWidthRaw) ?? .full).maxWidth
    }

    private var lineSpacingPoints: CGFloat {
        (LineSpacingPreset(rawValue: lineSpacingRaw) ?? .comfortable).points
    }

    private var previewStyle: PreviewStylePreset {
        PreviewStylePreset(rawValue: previewStyleRaw) ?? .gitHub
    }

    private var externalReloadBehavior: ExternalReloadBehavior {
        ExternalReloadBehavior(rawValue: externalReloadBehaviorRaw) ?? .autoWhenClean
    }

    private var vibrancyStyle: WindowVibrancyStyle {
        WindowVibrancyStyle(rawValue: vibrancyMaterialRaw) ?? .hud
    }

    private var titleBarStyle: TitleBarStyle {
        TitleBarStyle(rawValue: titleBarStyleRaw) ?? .softBlur
    }

    private var effectiveTransparency: Double {
        if windowTransparency > 0.01 { return min(0.85, windowTransparency) }
        #if os(macOS)
        if isFloating && translucentWhenFloating { return 0.25 }
        #endif
        return 0.0
    }

    private var isWindowTransparent: Bool {
        #if os(macOS)
        return effectiveTransparency > 0.01
        #else
        return false
        #endif
    }

    private var isChromeHidden: Bool {
        writingMode == .zen || hideTitleBar
    }

    /// Zen keeps a minimal toolbar; only the macOS "Hide Title Bar" setting removes it.
    private var isToolbarHidden: Bool {
        #if os(macOS)
        return hideTitleBar
        #else
        return false
        #endif
    }

    private var canShowBothPanes: Bool {
        let sizeClass: LayoutSizeClass = horizontalSizeClass == .compact ? .compact : .regular
        return LayoutPolicy.showsSplitPanes(
            availableWidth: detailWidth,
            horizontalSizeClass: sizeClass
        )
    }

    private var hasConflict: Bool {
        fileWatcher.conflictDiskText != nil
    }

    private var isPresentingExportOrError: Bool {
        isExporting || shareExport != nil || actionError != nil
    }

    private var isPresentingModal: Bool {
        showCommandPalette || showSettingsSheet || showCompactOutline || isPresentingExportOrError
    }

    private var defaultColumnVisibility: NavigationSplitViewVisibility {
        guard showOutlineByDefault, sidebarFitsAlongsideDetail else { return .detailOnly }
        // `.all` keeps the outline visible on iPad portrait and resizable regular-width contexts.
        return .all
    }

    /// Narrow regular-width containers (Duo panes, slim Stage Manager windows) default to the detail alone.
    private var sidebarFitsAlongsideDetail: Bool {
        #if os(iOS)
        let sizeClass: LayoutSizeClass = horizontalSizeClass == .compact ? .compact : .regular
        // Compact collapses on its own, so keep the existing `.all` there.
        return sizeClass == .compact || LayoutPolicy.showsSidebarAlongsideDetail(
            containerWidth: containerWidth, horizontalSizeClass: sizeClass
        )
        #else
        return true
        #endif
    }

    /// The inline editor folds on macOS only, so elsewhere its menu items stay disabled.
    private var canFoldInline: Bool {
        #if os(macOS)
        return viewMode == .inline
        #else
        return false
        #endif
    }

    private var foldCodeBlocksAction: (() -> Void)? {
        guard canFoldInline else { return nil }
        return { inlineEditorAccess.foldAllCodeBlocks() }
    }

    private var openAction: (() -> Void)? {
        guard let onOpenDocument else { return nil }
        return { runAfterFind(onOpenDocument) }
    }

    private var toggleFoldAction: (() -> Void)? {
        if canFoldInline { return { inlineEditorAccess.toggleFoldAtSelection() } }
        if viewMode == .preview || viewMode == .split { return { collapseAllPreviewToken = UUID() } }
        return nil
    }

    private var unfoldAllAction: (() -> Void)? {
        if canFoldInline { return { inlineEditorAccess.unfoldAll() } }
        if viewMode == .preview || viewMode == .split { return { expandAllPreviewToken = UUID() } }
        return nil
    }

    private var inlineEditorOptions: InlineEditorOptions {
        InlineEditorOptions(
            fontSize: editorFontSize,
            contentPadding: contentPadding,
            maxReadingWidth: maxReadingWidth,
            lineSpacing: lineSpacingPoints,
            hideInactiveSyntaxMarkers: hideInactiveSyntaxMarkers,
            highlightCodeFences: highlightCodeFencesInline,
            autoLinkPastedURLs: autoLinkPastedURLs,
            isTransparent: isWindowTransparent
        )
    }

    private var isWritingModePickerDisabled: Bool {
        #if os(iOS)
        // Presenting the menu during keyboard dismissal can interrupt UIKit's layout transition.
        if dismissingKeyboardScreen != nil { return true }
        #endif
        return viewMode == .preview
    }

    private var themeSelection: Binding<ShaleTheme> {
        Binding(get: { activeTheme }, set: { themeName = $0.rawValue })
    }

    private var writingModeSelection: Binding<ShaleWritingMode> {
        Binding(get: { writingMode }, set: { setWritingMode($0) })
    }

    private var layoutSelection: Binding<ShaleViewMode> {
        Binding(get: { viewMode }, set: { layout in
            if writingMode == .zen { setWritingMode(.normal) }
            if layout != .preview { lastEditMode = layout }
            viewMode = layout
        })
    }

    #if !os(macOS)
    @ViewBuilder
    private func iosModePicker(canSplit: Bool, modes: [ShaleViewMode]) -> some View {
        switch toolbarModeStyle {
        case .hidden:
            EmptyView()
        case .toggle:
            minimalModeToggleButton
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("shale.viewModePicker")
        case .menu:
            Picker("View Mode", selection: mobileLayoutSelection(canSplit: canSplit)) {
                ForEach(modes) { mode in
                    Label(mode.rawValue, systemImage: mode.systemImage).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("shale.viewModePicker")
        case .segmented:
            Picker("View Mode", selection: mobileLayoutSelection(canSplit: canSplit)) {
                ForEach(modes) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("shale.viewModePicker")
        case .compactIcons:
            Picker("View Mode", selection: mobileLayoutSelection(canSplit: canSplit)) {
                ForEach(modes) { mode in
                    Image(systemName: mode.systemImage)
                        .accessibilityLabel(mode.rawValue)
                        .tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("shale.viewModePicker")
        }
    }

    private func mobileLayoutSelection(canSplit: Bool) -> Binding<ShaleViewMode> {
        Binding(
            get: {
                if !canSplit && viewMode == .split {
                    return .edit
                }
                return viewMode
            },
            set: { layout in
                layoutSelection.wrappedValue = layout
            }
        )
    }
    #endif

    private func setWritingMode(_ mode: ShaleWritingMode) {
        // Leaving a mode always works: Preview must not trap a window in Zen.
        guard mode != writingMode, mode == .normal || viewMode != .preview else { return }
        if mode == .zen {
            preZenColumns = columnVisibility
            columnVisibility = .detailOnly
        } else if let previous = preZenColumns {
            columnVisibility = previous
            preZenColumns = nil
        }
        writingMode = mode
    }

    private func applyDefaultColumnVisibility() {
        if writingMode == .zen {
            preZenColumns = defaultColumnVisibility
        } else {
            columnVisibility = defaultColumnVisibility
        }
    }

    var body: some View {
        workspaceFocusedValues(workspaceConflict(workspaceLifecycle(workspaceCore)))
            .floatingWindowBehavior(
                isFloating: isFloating,
                isTransparent: isWindowTransparent,
                hideTitleBar: hideTitleBar,
                titleBarStyle: titleBarStyle,
                isCleanRelativeToDisk: fileWatcher.isClean(currentText: document.text, hasFile: fileURL != nil),
                snapTopRightRequest: snapTopRightRequest
            )
    }

    @ViewBuilder
    private func workspaceFocusedValues<Content: View>(_ content: Content) -> some View {
        workspaceWindowFocusedValues(workspaceDocumentFocusedValues(content))
    }

    @ViewBuilder
    private func workspaceDocumentFocusedValues<Content: View>(_ content: Content) -> some View {
        content
            .focusedSceneValue(\.documentActions, FocusedDocumentActions(
                canRun: canRunDocumentAction,
                run: perform
            ))
            .focusedSceneValue(\.shaleViewMode, layoutSelection)
            .focusedSceneValue(\.shaleWritingMode, viewMode == .preview ? nil : writingModeSelection)
            .focusedSceneValue(\.shaleFindAction, openFind)
            .focusedSceneValue(\.shaleFindStepAction, showFind ? { moveFind($0) } : nil)
            #if os(iOS)
            // View-level fallback so Cmd-F reaches openFind() even when UITextView is first responder
            // before @FocusedValue propagates to the scene CommandMenu on iPadOS.
            .background {
                Button("") { openFind() }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            #endif
            .focusedSceneValue(\.shaleCommandPaletteAction, openPalette)
            .focusedSceneValue(\.shaleInlineFormatAction, viewMode == .inline && isEditable ? { inlineEditorAccess.applyFormat($0) } : nil)
            .focusedSceneValue(\.shaleToggleFormattingBar, viewMode == .inline ? { showFormattingBar.toggle() } : nil)
    }

    @ViewBuilder
    private func workspaceWindowFocusedValues<Content: View>(_ content: Content) -> some View {
        content
            .focusedSceneValue(\.shaleToggleFloatingAction, { isFloating.toggle() })
            .focusedSceneValue(\.shaleSnapTopRightAction, snapTopRightAction)
            .focusedSceneValue(\.shaleToggleFoldAction, toggleFoldAction)
            .focusedSceneValue(\.shaleFoldCodeBlocksAction, foldCodeBlocksAction)
            .focusedSceneValue(\.shaleUnfoldAllAction, unfoldAllAction)
            .focusedSceneValue(\.shaleToggleTitleBarAction, { hideTitleBar.toggle() })
            .focusedSceneValue(\.shaleToggleSidebarAction, toggleSidebarAction)
            .focusedSceneValue(\.shaleSaveAction, onSaveDocument == nil ? nil : { saveDocument() })
            .focusedSceneValue(\.shaleOpenAction, openAction)
            .onChange(of: savedText) {
                // Our own write is not an external change; keep it from raising a conflict.
                if let savedText { fileWatcher.recordSavedOrLoaded(text: savedText) }
            }
            .onChange(of: externalConflictDiskText) {
                if let externalConflictDiskText {
                    fileWatcher.reportConflict(diskText: externalConflictDiskText)
                }
            }
            .onChange(of: hasConflict) { _, hasConflict in
                onExternalConflictChange?(hasConflict)
                needsConflictPrompt = hasConflict
                if hasConflict {
                    promptForConflictIfNeeded()
                } else {
                    showConflictAlert = false
                }
            }
    }

    private func snapTopRightAction() {
        isFloating = true
        snapTopRightRequest = UUID()
    }

    private func toggleSidebarAction() {
        #if os(iOS)
        // Per window here, like the toolbar buttons, so other windows keep their own layout.
        if horizontalSizeClass == .compact {
            presentCompactOutline()
        } else if writingMode != .zen {
            toggleSidebarColumn()
        }
        #else
        withAnimation(reduceMotion ? nil : .default) {
            showOutlineByDefault.toggle()
            applyDefaultColumnVisibility()
        }
        #endif
    }

    #if os(iOS)
    private func presentCompactOutline() {
        guard !isPresentingModal else { return }
        runAfterFind {
            waitForOutlineDismissal = true
            showCompactOutline = true
        }
    }

    private func toggleSidebarColumn() {
        withAnimation(reduceMotion ? nil : .default) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }
    #endif

    @ViewBuilder
    private var workspaceCore: some View {
        Group {
            if showsOutline {
                adaptiveWorkspace
            } else {
                // The presenter supplies the navigation container and its Done item.
                #if os(iOS)
                iosDetailContent
                #else
                macDetailContent
                #endif
            }
        }
        .overlay(alignment: .topTrailing) {
            DocumentShareAnchor(export: shareExport) { error in
                shareExport = nil
                if let error { report(error) }
            }
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .fileExporter(
            isPresented: $isExporting,
            item: export,
            contentTypes: export.map { [$0.format.contentType] } ?? [],
            defaultFilename: export?.basename,
            onCompletion: { result in
                export = nil
                if case let .failure(error) = result { report(error) }
            },
            onCancellation: { export = nil }
        )
        .alert("Document Action Failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { event in
            guard let window = event.object as? UIWindow,
                  let editor = editorConnection.mobileEditor,
                  editor.window === window, editor.isFirstResponder else { return }
            EditorConnection.recordKeyboardOwner(editor)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { event in
            guard let screen = event.object as? UIScreen, editorConnection.ownsKeyboard(on: screen) else { return }
            dismissingKeyboardScreen = screen
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { event in
            guard let screen = event.object as? UIScreen, dismissingKeyboardScreen === screen else { return }
            dismissingKeyboardScreen = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { event in
            guard let screen = event.object as? UIScreen, dismissingKeyboardScreen === screen else { return }
            dismissingKeyboardScreen = nil
        }
        #endif
    }

    @ViewBuilder
    private func workspaceLifecycle<Content: View>(_ content: Content) -> some View {
        content
            .onAppear {
                if !didApplyInitialDefaults {
                    didApplyInitialDefaults = true
                    viewMode = ShaleViewMode(rawValue: defaultViewModeRaw) ?? .split
                    applyDefaultColumnVisibility()
                    showFormattingBar = showFormattingBarByDefault
                    #if os(macOS)
                    isFloating = floatByDefault
                    #endif
                }
                configureFileWatcher()
            }
            .onDisappear {
                fileWatcher.disconnect()
                OwnWriteLedger.shared.forget(document.identity)
            }
            .onChange(of: externalReloadBehaviorRaw) {
                configureFileWatcher()
            }
            .onChange(of: showOutlineByDefault) {
                applyDefaultColumnVisibility()
            }
            .onChange(of: defaultViewModeRaw) {
                if let mode = ShaleViewMode(rawValue: defaultViewModeRaw) {
                    layoutSelection.wrappedValue = mode
                }
            }
            .onChange(of: showFormattingBarByDefault) {
                showFormattingBar = showFormattingBarByDefault
            }
            #if os(macOS)
            .onChange(of: floatByDefault) {
                isFloating = floatByDefault
            }
            #endif
            .sheet(isPresented: $showSettingsSheet, onDismiss: promptForConflictIfNeeded) {
                ShaleSettingsView()
                    .presentationSizing(.form)
            }
            .onChange(of: find.options) {
                if showFind { refreshFind() }
            }
            .onChange(of: sourceVersion) { old, new in
                // A window can move on to another document without closing.
                if old.documentID != new.documentID { OwnWriteLedger.shared.forget(old.documentID) }
                replacementMessage = nil
                outlineSourceRevision &+= 1
                navigation.sourceDidChange(to: outlineSourceVersion)
                if showFind, !find.isCurrent(for: sourceVersion), !find.hasRequest(for: sourceVersion) {
                    refreshFind(startingAt: find.range?.location ?? 0, switchToEditor: false)
                } else if !showFind {
                    reveal = nil
                    selectedHeadingID = nil
                }
            }
            .onChange(of: navigationToken) {
                revealOutlineInEditorIfNeeded()
            }
            .onChange(of: viewMode) {
                revealOutlineInEditorIfNeeded()
            }
            .onChange(of: fileURL) {
                closeFind()
                find = DocumentFind()
                navigation.sourceDidChange(to: outlineSourceVersion)
                selectedHeadingID = nil
                collapsedSectionIDs = []
                editorFocusRequest = nil
                pendingCommand = nil
                showCompactOutline = false
                waitForOutlineDismissal = false
                restoreEditorFocus = false
                showCommandPalette = false
                configureFileWatcher()
            }
            .sheet(isPresented: $showCommandPalette, onDismiss: finishPalette) {
                let version = sourceVersion
                DocumentCommandPalette(headings: headings, sourceVersion: version, choose: { command in
                    pendingCommand = (command, version)
                    showCommandPalette = false
                }, dismiss: { showCommandPalette = false })
                .presentationSizing(.form)
            }
    }

    private func workspaceConflict<Content: View>(_ content: Content) -> some View {
        content
            .alert("File Changed on Disk", isPresented: $showConflictAlert) {
                Button("Keep Local Edits", action: keepLocalEdits)
                    .accessibilityIdentifier("shale.conflictBanner.keepLocal")
                Button("Reload from Disk", role: .destructive, action: reloadFromDisk)
                    .accessibilityIdentifier("shale.conflictBanner.reloadFromDisk")
                // Deciding later relies on the toolbar's conflict menu.
                if !isToolbarHidden {
                    Button("Decide Later", role: .cancel) {}
                }
            } message: {
                Text("This file was changed outside Shale. Keep the version in the editor, or discard it and reload the version on disk.")
            }
            .onChange(of: isPresentingExportOrError) { _, isPresenting in
                if !isPresenting { promptForConflictIfNeeded() }
            }
            .onChange(of: isToolbarHidden) { _, isHidden in
                guard isHidden, hasConflict else { return }
                needsConflictPrompt = true
                promptForConflictIfNeeded()
            }
    }

    private func promptForConflictIfNeeded() {
        guard needsConflictPrompt, hasConflict, !isPresentingModal else { return }
        needsConflictPrompt = false
        runAfterFind { showConflictAlert = hasConflict }
    }

    private func keepLocalEdits() {
        let diskText = fileWatcher.conflictDiskText
        fileWatcher.keepLocalEdits()
        if let diskText { onKeepLocalEdits?(diskText) }
    }

    private func reloadFromDisk() {
        fileWatcher.acceptDiskReload()
    }

    private func saveDocument() {
        guard let onSaveDocument else { return }
        // Saving an untitled document presents a file picker.
        if fileURL == nil {
            runAfterFind(onSaveDocument)
        } else {
            onSaveDocument()
        }
    }

    /// In compact width Find is a sheet, and UIKit can't present anything else until it has closed.
    private func runAfterFind(_ action: @escaping () -> Void) {
        #if os(iOS)
        if showFind, findUsesSheet {
            if isFindVisible { afterFindDismissal = action }
            closeFind()
            if isFindVisible { return }
        }
        #endif
        action()
    }

    @ViewBuilder
    private var adaptiveWorkspace: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
            outline { compactColumn = .detail }
                .accessibilityIdentifier("shale.outlineSidebar")
                .navigationTitle("Outline")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                // iOS 26 drops the system toggle once the sidebar is hidden, so the detail has its own.
                .toolbar(removing: .sidebarToggle)
                #endif
                .navigationSplitViewColumnWidth(min: 180, ideal: 240)
        } detail: {
            #if os(macOS)
            macDetailContent
            #else
            iosDetailContent
            #endif
        }
        #if os(macOS)
        .windowContainerTransparency(isWindowTransparent)
        #else
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .onChange(of: sidebarFitsAlongsideDetail) { applyDefaultColumnVisibility() }
        .onChange(of: horizontalSizeClass) { _, sizeClass in
            // Unfolding iPhone Duo or widening a window brings the sidebar, which replaces the sheet.
            if sizeClass != .compact { showCompactOutline = false }
        }
        .sheet(isPresented: $showCompactOutline, onDismiss: {
            waitForOutlineDismissal = false
            revealOutlineInEditorIfNeeded()
            promptForConflictIfNeeded()
        }) {
            NavigationStack {
                outline { showCompactOutline = false }
                    .navigationTitle("Outline")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        #if compiler(>=6.4)
                        if #available(iOS 27.1, *) {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done", systemImage: "checkmark") { showCompactOutline = false }
                            }
                        } else {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showCompactOutline = false }
                            }
                        }
                        #else
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showCompactOutline = false }
                        }
                        #endif
                    }
                    .disablingVerticalToolbar()
            }
            .presentationDragIndicator(.visible)
        }
        #endif
    }

    private var conflictMenu: some View {
        Menu {
            Button("Keep Local Edits", action: keepLocalEdits)
            Button("Reload from Disk", role: .destructive, action: reloadFromDisk)
        } label: {
            Label("File Changed on Disk", systemImage: "exclamationmark.triangle.fill")
        }
        .accessibilityIdentifier("shale.conflictMenu")
        .help("This file changed on disk while it was open")
    }

    private var exitZenButton: some View {
        Button("Exit Zen", systemImage: "arrow.down.right.and.arrow.up.left") {
            setWritingMode(.normal)
        }
        .help("Exit Zen (Esc)")
    }

    /// Toolbar items shared by both platforms: leaving Zen, resolving a conflict, and formatting.
    @ToolbarContentBuilder
    private var contextToolbarItems: some ToolbarContent {
        if hasConflict {
            #if os(iOS) && compiler(>=6.4)
            if #available(iOS 27, *) {
                ToolbarItem(placement: .topBarPinnedTrailing) {
                    conflictMenu
                }
            } else {
                ToolbarItem(placement: .primaryAction) {
                    conflictMenu
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                conflictMenu
            }
            #endif
        }
        if writingMode == .zen {
            #if os(iOS) && compiler(>=6.4)
            if #available(iOS 27, *) {
                ToolbarItem(placement: .topBarPinnedTrailing) {
                    exitZenButton
                }
            } else {
                ToolbarItem(placement: .primaryAction) {
                    exitZenButton
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                exitZenButton
            }
            #endif
        } else if viewMode == .inline, showFormattingBar, isEditable {
            #if os(iOS) && compiler(>=6.4)
            if #available(iOS 27, *) {
                ToolbarItem(placement: .primaryAction) {
                    InlineFormatMenu(access: inlineEditorAccess)
                        .disabled(showFind)
                }
                .visibilityPriority(.high)
            } else {
                ToolbarItem(placement: .primaryAction) {
                    InlineFormatMenu(access: inlineEditorAccess)
                        .disabled(showFind)
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                InlineFormatMenu(access: inlineEditorAccess)
                    .disabled(showFind)
            }
            #endif
        }
    }

    #if os(iOS)
    private var outlineToolbarButton: some View {
        Button("Outline", systemImage: "list.bullet.indent") {
            presentCompactOutline()
        }
        .accessibilityIdentifier("shale.outlineButton")
    }

    private var sidebarToolbarButton: some View {
        Button(
            columnVisibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar",
            systemImage: "sidebar.leading"
        ) {
            toggleSidebarColumn()
        }
        .accessibilityIdentifier("shale.sidebarButton")
    }

    private var iosModePickerView: some View {
        iosModePicker(
            canSplit: canShowBothPanes,
            modes: canShowBothPanes ? ShaleViewMode.allCases : [.preview, .inline, .edit]
        )
    }

    /// Only the single-symbol `.toggle` button fits cleanly in a fixed-width vertical bar.
    private var modePickerRequiresHorizontalBar: Bool {
        toolbarModeStyle != .toggle
    }

    @ToolbarContentBuilder
    private var iosOutlineToggleToolbarItem: some ToolbarContent {
        if showsOutline, horizontalSizeClass == .compact {
            #if compiler(>=6.4)
            if #available(iOS 27, *) {
                ToolbarItem(placement: .topBarLeading) {
                    outlineToolbarButton
                }
                .visibilityPriority(.high)
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    outlineToolbarButton
                }
            }
            #else
            ToolbarItem(placement: .topBarLeading) {
                outlineToolbarButton
            }
            #endif
        }
        if showsOutline, horizontalSizeClass != .compact {
            #if compiler(>=6.4)
            if #available(iOS 27, *) {
                ToolbarItem(placement: .topBarLeading) {
                    sidebarToolbarButton
                }
                .visibilityPriority(.high)
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    sidebarToolbarButton
                }
            }
            #else
            ToolbarItem(placement: .topBarLeading) {
                sidebarToolbarButton
            }
            #endif
        }
    }

    private var iosDetailContent: some View {
        Group {
            if showsOutline {
                NavigationStack {
                    iosDetailScreen
                }
                .inspector(isPresented: findPresented(inSheet: false)) { findInspector }
            } else {
                // The presenter supplies the NavigationStack and its Done item.
                iosDetailScreen
                    .inspector(isPresented: findPresented(inSheet: false)) { findInspector }
            }
        }
        .sheet(isPresented: findPresented(inSheet: true)) { compactFindSheet }
    }

    private var iosDetailScreen: some View {
        detail
            .navigationTitle(documentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .hidingNavigationTitle(writingMode == .zen)
            .navigationBarBackButtonHidden(horizontalSizeClass == .compact)
            .toolbarBackgroundVisibility(writingMode == .zen ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if writingMode != .zen {
                    iosOutlineToggleToolbarItem
                    if toolbarModeStyle != .hidden {
                        #if compiler(>=6.4)
                        if #available(iOS 27.1, *) {
                            if modePickerRequiresHorizontalBar {
                                ToolbarItem(placement: .principal) {
                                    iosModePickerView
                                }
                                .axisBehavior(.horizontalOnly)
                            } else {
                                ToolbarItem(placement: .principal) {
                                    iosModePickerView
                                }
                            }
                        } else {
                            ToolbarItem(placement: .principal) {
                                iosModePickerView
                            }
                        }
                        #else
                        ToolbarItem(placement: .principal) {
                            iosModePickerView
                        }
                        #endif
                    }
                }
                contextToolbarItems
                if writingMode != .zen {
                    #if compiler(>=6.4)
                    if #available(iOS 27, *) {
                        ToolbarOverflowMenu {
                            moreActionsMenuContent
                        }
                    } else {
                        ToolbarItem(placement: .primaryAction) {
                            moreActionsMenu
                        }
                    }
                    #else
                    ToolbarItem(placement: .primaryAction) {
                        moreActionsMenu
                    }
                    #endif
                }
            }
    }

    private var moreActionsMenu: some View {
        Menu {
            moreActionsMenuContent
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
    }

    @ViewBuilder
    private var moreActionsMenuContent: some View {
        Button("Find & Replace…", systemImage: "magnifyingglass", action: openFind)
        Button("Command Palette…", systemImage: "command", action: openPalette)
        Divider()
        if viewMode != .preview {
            Picker("Writing Mode", selection: writingModeSelection) {
                ForEach(ShaleWritingMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .disabled(isWritingModePickerDisabled)
        }
        Picker("Theme", selection: themeSelection) {
            ForEach(ShaleTheme.allCases) { theme in
                Text(theme.rawValue).tag(theme)
            }
        }
        if onNewDocument != nil || onOpenDocument != nil || onSaveDocument != nil {
            Divider()
            if onSaveDocument != nil {
                Button(fileURL == nil ? "Save…" : "Save", systemImage: "square.and.arrow.down", action: saveDocument)
            }
            if let onNewDocument {
                Button("New Document", systemImage: "doc.badge.plus") { runAfterFind(onNewDocument) }
            }
            if let onOpenDocument {
                Button("Open File…", systemImage: "folder") { runAfterFind(onOpenDocument) }
            }
            if let recentFiles, !recentFiles.files.entries.isEmpty {
                Menu("Open Recent", systemImage: "clock") {
                    ForEach(recentFiles.files.entries) { recent in
                        Button(recentFiles.files.title(for: recent)) {
                            runAfterFind { recentFiles.open(recent) }
                        }
                    }
                    Divider()
                    Button("Clear Recents", systemImage: "trash", role: .destructive, action: recentFiles.clear)
                }
            }
        }
        Divider()
        Menu("Share & Export") {
            documentActionButtons
        }
        .disabled(!canRunDocumentAction)
        Divider()
        Button("Settings…", systemImage: "gearshape") {
            runAfterFind { showSettingsSheet = true }
        }
    }
    #endif

    #if os(macOS)
    private var macDetailContent: some View {
        NavigationStack {
            macDetailScreen
        }
        .inspector(isPresented: findPresented(inSheet: false)) { findInspector }
    }

    private var macDetailScreen: some View {
        detail
            .navigationTitle(documentTitle)
            .toolbar {
                if !isToolbarHidden {
                    contextToolbarItems
                }
                if !isChromeHidden {
                    if toolbarModeStyle == .compactIcons || toolbarModeStyle == .segmented || toolbarModeStyle == .menu {
                        ToolbarItem(placement: .principal) {
                            modePicker
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        if toolbarModeStyle == .toggle {
                            minimalModeToggleButton
                        }
                        if showPinButtonInToolbar {
                            Button {
                                isFloating.toggle()
                            } label: {
                                Label(
                                    isFloating ? "Unpin Window" : "Float Above Windows",
                                    systemImage: isFloating ? "pin.fill" : "pin"
                                )
                            }
                            .accessibilityIdentifier("shale.pinButton")
                            .help(isFloating ? "Stop floating above other windows (⌥⌘F)" : "Float above other windows (⌥⌘F)")
                        }
                        moreActionsMenu
                    }
                }
            }
            .toolbarVisibility(isToolbarHidden ? .hidden : .automatic, for: .windowToolbar)
            .shaleTitleBarStyle(
                titleBarStyle,
                isChromeHidden: isChromeHidden,
                solidBackground: activeTheme.usesNativeBackground ? nil : palette.surface
            )
    }
    #endif

    private func outline(afterActivation: @escaping () -> Void = {}) -> some View {
        List(headings) { heading in
            Button {
                closeFind()
                navigation.activate(heading, in: outlineSourceVersion)
                selectedHeadingID = heading.id
                afterActivation()
            } label: {
                Text(heading.title)
                    .font(heading.level == 1 ? .headline : .body)
                    .padding(.leading, CGFloat(heading.level - 1) * 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shale.outlineHeading.\(heading.slug)")
            .listRowBackground(selectedHeadingID == heading.id ? Color.accentColor.opacity(0.16) : Color.clear)
            .accessibilityAddTraits(selectedHeadingID == heading.id ? .isSelected : [])
        }
        .scrollContentBackground(.hidden)
    }

    private var findUsesSheet: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    /// Find is presented once, by the container that suits the current width. A size-class change
    /// swaps containers, so only a dismissal of the active one closes Find.
    private func findPresented(inSheet: Bool) -> Binding<Bool> {
        Binding(
            get: { showFind && findUsesSheet == inSheet },
            set: { if !$0, findUsesSheet == inSheet { closeFind() } }
        )
    }

    #if os(iOS)
    /// Short enough in iPhone landscape to leave part of the document visible.
    private var compactFindHeight: CGFloat {
        verticalSizeClass == .compact ? 180 : 200
    }
    #endif

    /// Space kept clear under the document so matches aren't hidden behind the compact find sheet.
    private var findSheetInset: CGFloat {
        #if os(iOS)
        // The sheet floats a little above the bottom edge, or above the keyboard.
        return showFind && findUsesSheet ? compactFindHeight + 48 : 0
        #else
        return 0
        #endif
    }

    private var findForm: some View {
        DocumentFindForm(
            find: find, version: sourceVersion, focusRequest: findFocusRequest,
            message: replacementMessage
                ?? (replacementReport?.version == sourceVersion ? replacementReport?.message : nil),
            move: moveFind, replace: replace, close: closeFind
        )
    }

    private var findInspector: some View {
        findForm
            .inspectorColumnWidth(min: 240, ideal: 280, max: 400)
    }

    #if os(iOS)
    private var compactFindSheet: some View {
        findForm
            // A taller detent would let the keyboard expand the sheet over the matches.
            .presentationDetents([.height(compactFindHeight)])
            .presentationBackgroundInteraction(.enabled)
            .onAppear { isFindVisible = true }
            .onDisappear {
                isFindVisible = false
                let action = afterFindDismissal
                afterFindDismissal = nil
                action?()
            }
    }
    #endif

    private var detail: some View {
        workspaceView(showBothPanes: canShowBothPanes)
            .padding(.bottom, findSheetInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
            .foregroundStyle(palette.foreground)
            .background {
                #if os(macOS)
                if isWindowTransparent {
                    ZStack {
                        VisualEffectBackdrop(style: vibrancyStyle)
                        if !activeTheme.usesNativeBackground {
                            palette.surface.opacity(1.0 - effectiveTransparency)
                        }
                    }
                    .ignoresSafeArea()
                } else if activeTheme.usesNativeBackground {
                    Color.clear
                } else {
                    palette.surface
                }
                #else
                activeTheme.usesNativeBackground ? Color.clear : palette.surface
                #endif
            }
    }

    @ViewBuilder
    private var minimalModeToggleButton: some View {
        if viewMode == .preview {
            Button {
                layoutSelection.wrappedValue = lastEditMode
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .help("Edit (\(lastEditMode.rawValue))")
        } else {
            Button {
                layoutSelection.wrappedValue = .preview
            } label: {
                Label("Preview", systemImage: "eye")
            }
            .help("Preview (⌘1)")
        }
    }

    #if os(macOS)
    @ViewBuilder
    private var modePicker: some View {
        switch toolbarModeStyle {
        case .toggle:
            minimalModeToggleButton
        case .hidden:
            EmptyView()
        case .compactIcons:
            ViewThatFits(in: .horizontal) {
                compactIconModePicker
                modeMenuPicker
            }
        case .segmented:
            ViewThatFits(in: .horizontal) {
                segmentedModePicker
                modeMenuPicker
            }
        case .menu:
            modeMenuPicker
        }
    }

    private var compactIconModePicker: some View {
        Picker("Mode", selection: layoutSelection) {
            Label("Preview", systemImage: "eye")
                .labelStyle(.iconOnly)
                .help("Preview (⌘1)")
                .tag(ShaleViewMode.preview)
            Label("Inline", systemImage: "doc.richtext")
                .labelStyle(.iconOnly)
                .help("Inline Editor (⌘4)")
                .tag(ShaleViewMode.inline)
            Label("Edit", systemImage: "pencil")
                .labelStyle(.iconOnly)
                .help("Edit Source (⌘2)")
                .tag(ShaleViewMode.edit)
            Label("Split", systemImage: "rectangle.split.2x1")
                .labelStyle(.iconOnly)
                .help("Split View (⌘3)")
                .tag(ShaleViewMode.split)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var segmentedModePicker: some View {
        Picker("Mode", selection: layoutSelection) {
            ForEach(ShaleViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var modeMenuPicker: some View {
        Picker("Mode", selection: layoutSelection) {
            ForEach(ShaleViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }

    private var moreActionsMenu: some View {
        Menu {
            Picker("View Mode", selection: layoutSelection) {
                ForEach(ShaleViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Divider()
            Button("Find & Replace…", systemImage: "magnifyingglass", action: openFind)
            Button("Command Palette…", systemImage: "command", action: openPalette)
            Divider()
            if viewMode != .preview {
                Picker("Writing Mode", selection: writingModeSelection) {
                    ForEach(ShaleWritingMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }
            Picker("Theme", selection: themeSelection) {
                ForEach(ShaleTheme.allCases) { theme in
                    Text(theme.rawValue).tag(theme)
                }
            }
            Divider()
            if viewMode == .inline {
                Button("Toggle Fold at Cursor", systemImage: "chevron.up.chevron.down") {
                    inlineEditorAccess.toggleFoldAtSelection()
                }
                Button("Fold All Code Blocks") {
                    inlineEditorAccess.foldAllCodeBlocks()
                }
                Button("Unfold All") {
                    inlineEditorAccess.unfoldAll()
                }
                Divider()
            } else if viewMode == .preview || viewMode == .split {
                Button("Collapse All Sections", systemImage: "rectangle.compress.vertical") {
                    collapseAllPreviewToken = UUID()
                }
                Button("Expand All Sections", systemImage: "rectangle.expand.vertical") {
                    expandAllPreviewToken = UUID()
                }
                Divider()
            }
            Button(showOutlineByDefault ? "Hide Outline Sidebar" : "Show Outline Sidebar", systemImage: "sidebar.left") {
                toggleSidebarAction()
            }
            Divider()
            Menu("Share & Export") {
                documentActionButtons
            }
            .disabled(!canRunDocumentAction)
            Divider()
            Button("Reload Config", systemImage: "arrow.clockwise") {
                ShaleConfigStore.shared.reloadFromDisk()
            }
            Button("Settings…", systemImage: "gearshape") {
                openSettings()
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("Document actions, themes, and settings")
    }
    #endif

    private func openFind() {
        editorAccess.resignFocus()
        inlineEditorAccess.resignFocus()
        showFind = true
        findFocusRequest = UUID()
        refreshFind(startingAt: find.range?.location ?? 0, switchToEditor: false)
    }

    private func closeFind() {
        showFind = false
        find.invalidate()
        reveal = nil
        replacementMessage = nil
        replacementReport = nil
    }

    private func refreshFind(startingAt offset: Int = 0, switchToEditor: Bool = true) {
        let version = sourceVersion
        reveal = nil
        replacementMessage = nil
        find.refresh(source: document.text, version: version, startingAt: offset, isCurrent: {
            showFind && sourceVersion == version
        }, onResult: {
            revealMatch(switchToEditor: switchToEditor)
        })
    }

    private func moveFind(_ offset: Int) {
        guard showFind, find.isCurrent(for: sourceVersion) else { return }
        find.move(by: offset, version: sourceVersion)
        revealMatch()
    }

    private func revealMatch(switchToEditor: Bool = true) {
        reveal = find.range.map { SourceReveal(source: document.text, range: $0) }
        if reveal != nil, switchToEditor { showEditor() }
    }

    private func replace(_ all: Bool) {
        guard showFind, find.canReplace(for: sourceVersion) else { return }
        let source = document.text
        guard !editorAccess.displays(source) else {
            replace(all, in: source)
            return
        }
        showEditor()
        let version = sourceVersion
        Task {
            // The editor appears on a later pass when it was hidden.
            for _ in 0..<40 where !editorAccess.displays(source) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard showFind, sourceVersion == version else { return }
            guard editorAccess.displays(source) else {
                let message = "Show the editor and finish typing before replacing."
                replacementMessage = message
                AccessibilityNotification.Announcement(message).post()
                return
            }
            replace(all, in: source)
        }
    }

    private func replace(_ all: Bool, in source: String) {
        let count = all ? find.matchCount : 1
        guard let edit = find.edit(source: source, version: sourceVersion, all: all) else { return }
        // FileDocument registers undo for this one binding change.
        document.text = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        refreshFind(startingAt: edit.range.location + edit.replacement.utf16.count)
        let message = count == 1 ? "Replaced 1 match" : "Replaced \(count) matches"
        replacementReport = (sourceVersion, message)
        // Posted here, so that VoiceOver also hears a result that reads the same as the last one.
        AccessibilityNotification.Announcement(message).post()
    }

    private func showEditor() {
        if viewMode == .preview { viewMode = .edit }
    }

    private func jump(to heading: OutlineHeading) {
        closeFind()
        navigation.activate(heading, in: outlineSourceVersion)
        selectedHeadingID = heading.id
    }

    private func revealOutlineInEditorIfNeeded() {
        guard let token = navigationToken, viewMode != .preview else { return }
        consume(token, in: .editor) { target in
            reveal = SourceReveal(source: document.text, range: target.sourceRange)
            return true
        }
    }

    private func consume(
        _ token: UUID, in pane: OutlineNavigation.Pane, whenReady: (OutlineTarget) -> Bool
    ) {
        _ = navigation.consume(token, in: pane, source: outlineSourceVersion, markdown: document.text, whenReady: whenReady)
    }

    private func openPalette() {
        restoreEditorFocus = editorAccess.isFocused || inlineEditorAccess.isFocused
        runAfterFind {
            editorAccess.setInputEnabled(false)
            pendingCommand = nil
            showCommandPalette = true
        }
    }

    private func finishPalette() {
        editorAccess.setInputEnabled(true)
        defer {
            pendingCommand = nil
            restoreEditorFocus = false
            promptForConflictIfNeeded()
        }
        guard let pendingCommand, pendingCommand.version.documentID == sourceVersion.documentID else {
            restorePaletteFocus()
            return
        }
        switch pendingCommand.command {
        case .mode(let mode):
            layoutSelection.wrappedValue = mode
        case .heading(let heading, let version):
            if version == sourceVersion { jump(to: heading) }
            else { restorePaletteFocus() }
        case .focusEditor:
            showEditor()
            editorFocusRequest = UUID()
        case .find: openFind()
        case .toggleFloating:
            isFloating.toggle()
        case .openSettings:
            #if os(macOS)
            openSettings()
            #else
            showSettingsSheet = true
            #endif
        case .printDocument:
            perform(.print)
        }
    }

    private func restorePaletteFocus() {
        if restoreEditorFocus, viewMode != .preview {
            editorFocusRequest = UUID()
        } else if showFind {
            findFocusRequest = UUID()
        }
    }

    private var documentActionButtons: some View {
        ForEach(DocumentAction.allCases, id: \.self) { action in
            if action == .copyFormatted { Divider() }
            Button(action.title) { perform(action) }
        }
    }

    private func perform(_ action: DocumentAction) {
        guard canRunDocumentAction else { return }
        let snapshot = MarkdownExportSnapshot(markdown: document.text, fileURL: fileURL)
        switch action {
        case .copyMarkdown:
            DocumentClipboard.write(text: snapshot.markdown)
        case .copyFormatted:
            do {
                let text = try MarkdownRichTextRenderer.render(MarkdownExportDocument(snapshot: snapshot))
                DocumentClipboard.write(text: text.plainText, rtf: text.rtf)
            } catch {
                report(error)
            }
        case .print:
            runAfterFind { render(snapshot, as: .pdf, share: true, printing: true) }
        case .savePDF, .sharePDF:
            runAfterFind { render(snapshot, as: .pdf, share: action == .sharePDF) }
        case .saveHTML, .shareHTML:
            runAfterFind { render(snapshot, as: .html, share: action == .shareHTML) }
        }
    }

    private func render(
        _ snapshot: MarkdownExportSnapshot, as format: DocumentExportFormat, share: Bool, printing: Bool = false
    ) {
        isRendering = true
        Task {
            defer { isRendering = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try format.render(MarkdownExportDocument(snapshot: snapshot))
                }.value
                let result = DocumentExport(
                    data: data, format: format, basename: snapshot.basename, isForPrinting: printing
                )
                if share {
                    shareExport = result
                } else {
                    export = result
                    isExporting = true
                }
            } catch {
                report(error)
            }
        }
    }

    private func report(_ error: Error) {
        if (error as NSError).code == NSUserCancelledError, (error as NSError).domain == NSCocoaErrorDomain {
            return
        }
        actionError = error.localizedDescription
    }

    @ViewBuilder
    private func workspaceView(showBothPanes: Bool) -> some View {
        let showsEditor = viewMode != .preview
        let showsSplitPreview = viewMode == .split && showBothPanes && writingMode != .zen

        HStack(spacing: 0) {
            if showsEditor {
                editorPane
            }
            if showsSplitPreview {
                Divider()
            }
            if showsSplitPreview || !showsEditor {
                previewPane
                    .accessibilityIdentifier("shale.previewPane")
            }
        }
        .background {
            // Escape has to work even when the toolbar holding Exit Zen is hidden.
            if writingMode == .zen, !showFind {
                Button("Exit Zen") { setWritingMode(.normal) }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func configureFileWatcher() {
        guard externalReloadBehavior != .off else {
            fileWatcher.stop()
            return
        }
        fileWatcher.configure(
            url: fileURL,
            initialText: document.text,
            alwaysAsk: externalReloadBehavior == .alwaysAsk,
            currentText: { document.text },
            documentID: { document.identity },
            onReload: { newText in
                onExternalReload?(newText)
                document.text = newText
            }
        )
    }

    @ViewBuilder
    private var editorPane: some View {
        if viewMode == .inline && !showFind {
            VStack(spacing: 0) {
                InlineMarkdownEditor(
                    text: $document.text,
                    isEditable: isEditable,
                    access: inlineEditorAccess,
                    palette: palette,
                    isDark: colorScheme == .dark,
                    options: inlineEditorOptions,
                    focusRequest: editorFocusRequest
                )
                .accessibilityIdentifier("shale.inlineEditor")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showDiagramsDrawerInInline && (document.text.contains("$") || document.text.localizedCaseInsensitiveContains("mermaid")) {
                    InlineRichDrawer(
                        markdown: document.text,
                        isExpanded: $showRichDrawer,
                        availableHeight: inlineEditorPaneHeight
                    )
                }
                if showWordCountFooter {
                    Divider()
                    InlineEditorFooter(
                        text: document.text,
                        showFormattingBar: $showFormattingBar,
                        isEditable: isEditable
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inlineEditorPaneHeight = $0 }
        } else if !isEditable {
            MarkdownEditor(text: $document.text, selection: $editorSelection, isEditable: false, maxReadingWidth: maxReadingWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if writingMode == .normal || showFind {
            SourceEditor(
                text: $document.text, access: editorAccess,
                reveal: showFind && !find.isCurrent(for: sourceVersion) ? nil : reveal,
                highlight: showFind, focusRequest: editorFocusRequest,
                contentPadding: contentPadding,
                maxReadingWidth: maxReadingWidth,
                fontSize: editorFontSize,
                palette: palette
            )
            .accessibilityIdentifier("shale.sourceEditor")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                if showFind, find.isCurrent(for: sourceVersion) {
                    revealMatch(switchToEditor: false)
                }
            }
        } else {
            NativeMarkdownEditor(
                text: $document.text, isEditing: true, connection: editorConnection,
                mode: writingMode, palette: palette, highContrast: contrast == .increased,
                maxReadingWidth: maxReadingWidth
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var previewPane: some View {
        if showsOutline {
            OutlinePreview(
                markdown: document.text,
                headings: headings,
                token: navigationToken,
                fontSize: editorFontSize,
                previewStyle: previewStyle,
                contentPadding: contentPadding,
                maxReadingWidth: maxReadingWidth,
                isEditable: isEditable,
                showsCollapseChevrons: showSectionCollapseChevrons,
                repairStreamingMarkdown: repairStreamingMarkdown,
                titleBarStyle: titleBarStyle,
                collapseAllToken: collapseAllPreviewToken,
                expandAllToken: expandAllPreviewToken,
                collapsedSectionIDs: $collapsedSectionIDs,
                toggleTask: {
                    if isEditable {
                        document.text = TaskListEditor.toggleTask(in: document.text, at: $0)
                    }
                },
                reveal: { token, scroll in
                    consume(token, in: .preview) { scroll($0.heading.id) }
                }
            )
        } else {
            ScrollView {
                WikiPreview(text: document.text, fileURL: fileURL)
                    .padding(contentPadding)
                    .frame(maxWidth: maxReadingWidth ?? .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .scrollContentBackground(.hidden)
        }
    }
}


private struct InlineRichDrawer: View {
    let markdown: String
    @Binding var isExpanded: Bool
    var availableHeight: CGFloat? = nil
    @State private var richBlocks: [PreviewBlock] = []

    private var drawerMaxHeight: CGFloat {
        guard let availableHeight else { return 240 }
        return min(240, max(0, floor(availableHeight * 0.35)))
    }

    var body: some View {
        Group {
            if !richBlocks.isEmpty {
                Divider()
                DisclosureGroup(isExpanded: $isExpanded) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(richBlocks.enumerated()), id: \.offset) { _, block in
                                switch block {
                                case .mermaid(let body, _):
                                    MermaidView(body)
                                        .padding(10)
                                        .frame(maxWidth: .infinity)
                                        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                                case .displayMath(let body, _):
                                    StructuredText(markdown: "$$\(body)$$", syntaxExtensions: [.math])
                                        .textual.structuredTextStyle(.gitHub)
                                        .textual.textSelection(.enabled)
                                default:
                                    EmptyView()
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .scrollContentBackground(.hidden)
                    .frame(maxHeight: drawerMaxHeight)
                } label: {
                    Text("Diagrams & Math (\(richBlocks.count))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .shaleGlassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
        }
        .task(id: markdown) {
            let source = markdown
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let parsed = await Task.detached(priority: .userInitiated) {
                PreviewParser.parse(source).filter {
                    switch $0 {
                    case .mermaid, .displayMath: true
                    default: false
                    }
                }
            }.value
            guard !Task.isCancelled else { return }
            richBlocks = parsed
        }
    }
}

#if os(iOS)
extension View {
    /// Disables the vertical bar on iOS 27.1+ for sheets with a lone action or horizontal search field.
    @ViewBuilder
    func disablingVerticalToolbar() -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private extension View {
    /// Hides the visual title while keeping the navigation title for back-button identity.
    @ViewBuilder
    func hidingNavigationTitle(_ hide: Bool) -> some View {
        if hide {
            toolbar(removing: .title)
        } else {
            self
        }
    }
}
#endif

#if os(macOS)
private extension View {
    @ViewBuilder
    func windowContainerTransparency(_ isTransparent: Bool) -> some View {
        if #available(macOS 15.0, *), isTransparent {
            self.containerBackground(.clear, for: .window)
        } else {
            self
        }
    }

    @ViewBuilder
    func shaleTitleBarStyle(
        _ style: TitleBarStyle,
        isChromeHidden: Bool,
        solidBackground: Color?
    ) -> some View {
        if isChromeHidden {
            self.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            switch style {
            case .softBlur:
                self.toolbarBackgroundVisibility(.automatic, for: .windowToolbar)
            case .frosted:
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    self.toolbarBackgroundVisibility(.automatic, for: .windowToolbar)
                } else {
                    self
                        .toolbarBackground(.regularMaterial, for: .windowToolbar)
                        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
                }
                #else
                self
                    .toolbarBackground(.regularMaterial, for: .windowToolbar)
                    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
                #endif
            case .solid:
                self
                    .toolbarBackground(
                        solidBackground ?? Color(nsColor: .windowBackgroundColor),
                        for: .windowToolbar
                    )
                    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
            case .transparent:
                self.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            }
        }
    }
}
#endif
