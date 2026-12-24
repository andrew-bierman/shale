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
}

enum DocumentAction: Hashable, CaseIterable {
    case savePDF
    case saveHTML
    case sharePDF
    case shareHTML
    case copyFormatted
    case copyMarkdown

    var title: String {
        switch self {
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
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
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
    @State private var windowWidth: CGFloat = 900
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
    @State private var outlineWidth = 240.0
    @State private var navigation = OutlineNavigation()
    @State private var outlineSourceRevision: UInt64 = 0

    @State private var find = DocumentFind()
    @State private var showFind = false
    @State private var findFocusRequest = UUID()
    @State private var editorAccess = SourceEditorAccess()
    @State private var editorFocusRequest: UUID?
    @State private var reveal: SourceReveal?
    @State private var replacementMessage: String?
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

    private var toggleFoldAction: (() -> Void)? {
        if viewMode == .inline { return { inlineEditorAccess.toggleFoldAtSelection() } }
        if viewMode == .preview || viewMode == .split { return { collapseAllPreviewToken = UUID() } }
        return nil
    }

    private var unfoldAllAction: (() -> Void)? {
        if viewMode == .inline { return { inlineEditorAccess.unfoldAll() } }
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
        guard mode != writingMode, viewMode != .preview else { return }
        if mode == .zen {
            preZenColumns = columnVisibility
            columnVisibility = .detailOnly
        } else if let previous = preZenColumns {
            columnVisibility = previous
            preZenColumns = nil
        }
        writingMode = mode
    }

    var body: some View {
        workspaceFocusedValues(workspaceLifecycle(workspaceCore))
            .floatingWindowBehavior(
                isFloating: isFloating,
                isTransparent: isWindowTransparent,
                hideTitleBar: hideTitleBar,
                titleBarStyle: titleBarStyle,
                isCleanRelativeToDisk: fileWatcher.isClean(currentText: document.text),
                snapTopRightRequest: snapTopRightRequest
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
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
            .focusedSceneValue(\.shaleFoldCodeBlocksAction, viewMode == .inline ? { inlineEditorAccess.foldAllCodeBlocks() } : nil)
            .focusedSceneValue(\.shaleUnfoldAllAction, unfoldAllAction)
            .focusedSceneValue(\.shaleToggleTitleBarAction, { hideTitleBar.toggle() })
            .focusedSceneValue(\.shaleToggleSidebarAction, toggleSidebarAction)
            .focusedSceneValue(\.shaleSaveAction, onSaveDocument)
            .onChange(of: savedText) {
                // Our own write is not an external change; keep it from raising a conflict.
                if let savedText { fileWatcher.recordSavedOrLoaded(text: savedText) }
            }
            .onChange(of: externalConflictDiskText) {
                if let externalConflictDiskText {
                    fileWatcher.reportConflict(diskText: externalConflictDiskText)
                }
            }
            .onChange(of: fileWatcher.conflictDiskText != nil) { _, hasConflict in
                onExternalConflictChange?(hasConflict)
            }
    }

    private func snapTopRightAction() {
        isFloating = true
        snapTopRightRequest = UUID()
    }

    private func toggleSidebarAction() {
        withAnimation {
            showOutlineByDefault.toggle()
            columnVisibility = showOutlineByDefault ? .automatic : .detailOnly
        }
    }

    @ViewBuilder
    private var workspaceCore: some View {
        Group {
            if showsOutline {
                adaptiveWorkspace
            } else {
                VStack(spacing: 0) {
                    modePicker
                        .padding(.horizontal, 12)
                    detail
                }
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
                    columnVisibility = showOutlineByDefault ? .automatic : .detailOnly
                    showFormattingBar = showFormattingBarByDefault
                    #if os(macOS)
                    isFloating = floatByDefault
                    #endif
                }
                configureFileWatcher()
            }
            .onDisappear {
                fileWatcher.stop()
            }
            .onChange(of: externalReloadBehaviorRaw) {
                configureFileWatcher()
            }
            .onChange(of: showOutlineByDefault) {
                columnVisibility = showOutlineByDefault ? .automatic : .detailOnly
            }
            .onChange(of: defaultViewModeRaw) {
                if let mode = ShaleViewMode(rawValue: defaultViewModeRaw) {
                    viewMode = mode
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
            .sheet(isPresented: $showSettingsSheet) {
                ShaleSettingsView()
            }
            .onChange(of: find.options) {
                if showFind { refreshFind() }
            }
            .onChange(of: sourceVersion) {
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
            }
    }

    @ViewBuilder
    private var adaptiveWorkspace: some View {
        #if os(macOS)
        Group {
            if showOutlineByDefault {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    outline()
                        .accessibilityIdentifier("shale.outlineSidebar")
                        .navigationTitle("Outline")
                        .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 360)
                } detail: {
                    macDetailContent
                }
            } else {
                macDetailContent
            }
        }
        .windowContainerTransparency(isWindowTransparent)
        #else
        GeometryReader { geometry in
            let maxWidth = min(360, floor(geometry.size.width - 321))
            let showsInlineSidebar = horizontalSizeClass != .compact && maxWidth > 180 && writingMode != .zen && showOutlineByDefault
            let sidebarWidth = showsInlineSidebar ? min(outlineWidth, maxWidth) : 0
            let detailWidth = max(0, geometry.size.width - sidebarWidth - (showsInlineSidebar ? 1 : 0))
            let canSplit = detailWidth >= 500
            let modes: [ShaleViewMode] = canSplit ? ShaleViewMode.allCases : [.preview, .inline, .edit]
            let usesPrincipalModePicker = horizontalSizeClass != .compact && UIDevice.current.userInterfaceIdiom != .phone

            HStack(spacing: 0) {
                if showsInlineSidebar {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Outline")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding([.horizontal, .top], 16)
                        outline()
                            .accessibilityIdentifier("shale.outlineSidebar")
                        Slider(
                            value: Binding(
                                get: { min(outlineWidth, maxWidth) },
                                set: { outlineWidth = $0 }
                            ),
                            in: 180...maxWidth
                        )
                        .accessibilityLabel("Outline width")
                        .accessibilityValue("\(Int(min(outlineWidth, maxWidth))) points")
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                    .frame(width: sidebarWidth)
                    Divider()
                }

                detail
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if writingMode != .zen, !usesPrincipalModePicker, toolbarModeStyle != .hidden {
                            iosModePicker(canSplit: canSplit, modes: modes)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity)
                                .background(.bar)
                        }
                    }
                    .toolbar {
                        if writingMode != .zen {
                            if !showsInlineSidebar {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button {
                                        waitForOutlineDismissal = true
                                        showCompactOutline = true
                                    } label: {
                                        Label("Outline", systemImage: "list.bullet.indent")
                                    }
                                    .accessibilityIdentifier("shale.outlineButton")
                                }
                            }
                            if usesPrincipalModePicker {
                                ToolbarItem(placement: .principal) {
                                    iosModePicker(canSplit: canSplit, modes: modes)
                                }
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Menu {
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
                                        if let onSaveDocument {
                                            Button(fileURL == nil ? "Save…" : "Save", systemImage: "square.and.arrow.down", action: onSaveDocument)
                                        }
                                        if let onNewDocument {
                                            Button("New Document", systemImage: "doc.badge.plus", action: onNewDocument)
                                        }
                                        if let onOpenDocument {
                                            Button("Open File…", systemImage: "folder", action: onOpenDocument)
                                        }
                                    }
                                    Divider()
                                    Menu("Share & Export") {
                                        documentActionButtons
                                    }
                                    .disabled(!canRunDocumentAction)
                                    Divider()
                                    Button("Settings…", systemImage: "gearshape") {
                                        showSettingsSheet = true
                                    }
                                } label: {
                                    Label("More", systemImage: "ellipsis.circle")
                                }
                            }
                        }
                    }
            }
        }
        .navigationTitle(documentTitle)
        .toolbarVisibility(writingMode == .zen ? .hidden : .automatic, for: .navigationBar)
        .sheet(isPresented: $showCompactOutline, onDismiss: {
            waitForOutlineDismissal = false
            revealOutlineInEditorIfNeeded()
        }) {
            VStack(spacing: 0) {
                HStack {
                    Text("Outline")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { showCompactOutline = false }
                }
                .padding(16)
                outline { showCompactOutline = false }
            }
            .presentationDragIndicator(.visible)
        }
        #endif
    }

    #if os(macOS)
    private var macDetailContent: some View {
        detail
            .frame(minWidth: 320)
            .navigationTitle(documentTitle)
            .toolbar {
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
            .toolbarVisibility(isChromeHidden ? .hidden : .automatic, for: .windowToolbar)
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

    private var detail: some View {
        VStack(spacing: 0) {
            if fileWatcher.conflictDiskText != nil {
                HStack(spacing: 12) {
                    Label("This file changed on disk while you have unsaved edits.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("shale.conflictBanner")
                    Spacer()
                    Button("Keep Local Edits") {
                        let diskText = fileWatcher.conflictDiskText
                        fileWatcher.keepLocalEdits()
                        if let diskText { onKeepLocalEdits?(diskText) }
                    }
                    .accessibilityIdentifier("shale.conflictBanner.keepLocal")
                    Button("Reload from Disk") {
                        fileWatcher.acceptDiskReload()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("shale.conflictBanner.reloadFromDisk")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
                Divider()
            }
            if viewMode == .inline && showFormattingBar && isEditable {
                InlineFormattingBar(access: inlineEditorAccess)
                Divider()
            }
            if showFind {
                DocumentFindBar(
                    find: find, version: sourceVersion, focusRequest: findFocusRequest, move: moveFind,
                    replace: replace, close: closeFind
                )
                if let replacementMessage {
                    Text(replacementMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                }
                Divider()
            }
            GeometryReader { geometry in
                workspaceView(showBothPanes: geometry.size.width >= 500)
            }
        }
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

    @ViewBuilder
    private var modePicker: some View {
        let effectiveStyle: ToolbarModeStyle = windowWidth < 560 && toolbarModeStyle != .toggle && toolbarModeStyle != .hidden
            ? .menu
            : toolbarModeStyle
        switch effectiveStyle {
        case .toggle:
            minimalModeToggleButton
        case .hidden:
            EmptyView()
        case .compactIcons:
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
        case .segmented:
            Picker("Mode", selection: layoutSelection) {
                ForEach(ShaleViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        case .menu:
            Picker("Mode", selection: layoutSelection) {
                ForEach(ShaleViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    #if os(macOS)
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

    private var writingModePicker: some View {
        Picker("Writing Mode", selection: writingModeSelection) {
            ForEach(ShaleWritingMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.menu)
        .disabled(isWritingModePickerDisabled)
    }

    private var themePicker: some View {
        Picker("Theme", selection: themeSelection) {
            ForEach(ShaleTheme.allCases) { theme in
                Text(theme.rawValue).tag(theme)
            }
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private var documentActions: some View {
        documentAction("Find & Replace", icon: "magnifyingglass", action: openFind)
        documentAction("Command Palette", icon: "command", action: openPalette)
        #if !os(macOS)
        documentAction("Settings", icon: "gearshape", action: { showSettingsSheet = true })
        #endif
        Menu {
            documentActionButtons
        } label: {
            Label("Share and Copy", systemImage: "square.and.arrow.up")
                #if !os(macOS)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                #endif
        }
        .disabled(!canRunDocumentAction)
    }

    private func documentAction(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                #if !os(macOS)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                #endif
        }
    }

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
        guard editorAccess.displays(source) else {
            replacementMessage = "Show the editor and finish typing before replacing."
            showEditor()
            return
        }
        guard let edit = find.edit(source: source, version: sourceVersion, all: all) else { return }
        // FileDocument registers undo for this one binding change.
        document.text = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        refreshFind(startingAt: edit.range.location + edit.replacement.utf16.count)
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
        editorAccess.setInputEnabled(false)
        pendingCommand = nil
        showCommandPalette = true
    }

    private func finishPalette() {
        editorAccess.setInputEnabled(true)
        defer {
            pendingCommand = nil
            restoreEditorFocus = false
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
        case .savePDF, .sharePDF:
            render(snapshot, as: .pdf, share: action == .sharePDF)
        case .saveHTML, .shareHTML:
            render(snapshot, as: .html, share: action == .shareHTML)
        }
    }

    private func render(_ snapshot: MarkdownExportSnapshot, as format: DocumentExportFormat, share: Bool) {
        isRendering = true
        Task {
            defer { isRendering = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try format.render(MarkdownExportDocument(snapshot: snapshot))
                }.value
                let result = DocumentExport(data: data, format: format, basename: snapshot.basename)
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
        .safeAreaInset(edge: .top, alignment: .trailing, spacing: 0) {
            if writingMode == .zen {
                Button("Exit Zen", systemImage: "arrow.down.right.and.arrow.up.left") {
                    setWritingMode(.normal)
                }
                .keyboardShortcut(.escape, modifiers: [])
                .padding(8)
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
            MarkdownEditor(text: $document.text, selection: $editorSelection, isEditable: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if writingMode == .normal || showFind {
            SourceEditor(
                text: $document.text, access: editorAccess,
                reveal: showFind && !find.isCurrent(for: sourceVersion) ? nil : reveal,
                highlight: showFind, focusRequest: editorFocusRequest,
                contentPadding: contentPadding,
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
                mode: writingMode, palette: palette, highContrast: contrast == .increased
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
                VStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.semibold))
                            Text("Diagrams & Math (\(richBlocks.count))")
                                .font(.caption.weight(.medium))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    if isExpanded {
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
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                        }
                        .scrollContentBackground(.hidden)
                        .frame(maxHeight: drawerMaxHeight)
                    }
                }
                .background(.bar)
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
                self
                    .toolbarBackground(.regularMaterial, for: .windowToolbar)
                    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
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
