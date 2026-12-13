import SwiftUI
import VellumCore
#if os(iOS)
import UIKit
#endif

enum VellumViewMode: String, CaseIterable, Identifiable, Sendable {
    case preview = "Preview"
    case edit = "Edit"
    case split = "Split"

    var id: String { rawValue }
}

enum VellumWritingMode: String, CaseIterable, Identifiable, Sendable {
    case normal = "Normal"
    case focus = "Focus"
    case typewriter = "Typewriter"
    case zen = "Zen"

    var id: Self { self }
}

private struct VellumWritingModeKey: FocusedValueKey {
    typealias Value = Binding<VellumWritingMode>
}

private struct VellumViewModeKey: FocusedValueKey {
    typealias Value = Binding<VellumViewMode>
}

private struct VellumFindActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct VellumCommandPaletteActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var vellumWritingMode: Binding<VellumWritingMode>? {
        get { self[VellumWritingModeKey.self] }
        set { self[VellumWritingModeKey.self] = newValue }
    }

    var vellumViewMode: Binding<VellumViewMode>? {
        get { self[VellumViewModeKey.self] }
        set { self[VellumViewModeKey.self] = newValue }
    }

    var vellumFindAction: (() -> Void)? {
        get { self[VellumFindActionKey.self] }
        set { self[VellumFindActionKey.self] = newValue }
    }

    var vellumCommandPaletteAction: (() -> Void)? {
        get { self[VellumCommandPaletteActionKey.self] }
        set { self[VellumCommandPaletteActionKey.self] = newValue }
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

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("editorTheme") private var themeName = VellumTheme.system.rawValue
    @State private var viewMode: VellumViewMode = .split
    @State private var writingMode: VellumWritingMode = .normal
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

    private var palette: EditorPalette {
        (VellumTheme(rawValue: themeName) ?? .system)
            .palette(dark: colorScheme == .dark, highContrast: contrast == .increased)
    }

    private var isWritingModePickerDisabled: Bool {
        #if os(iOS)
        // Presenting the menu during keyboard dismissal can interrupt UIKit's layout transition.
        if dismissingKeyboardScreen != nil { return true }
        #endif
        return viewMode == .preview
    }

    private var themeSelection: Binding<VellumTheme> {
        Binding(get: { VellumTheme(rawValue: themeName) ?? .system }, set: { themeName = $0.rawValue })
    }

    private var writingModeSelection: Binding<VellumWritingMode> {
        Binding(get: { writingMode }, set: setWritingMode)
    }

    private var layoutSelection: Binding<VellumViewMode> {
        Binding(get: { viewMode }, set: { layout in
            if writingMode == .zen { setWritingMode(.normal) }
            viewMode = layout
        })
    }

    private func setWritingMode(_ mode: VellumWritingMode) {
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
            .focusedSceneValue(\.documentActions, FocusedDocumentActions(
                canRun: canRunDocumentAction,
                run: perform
            ))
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
            .focusedSceneValue(\.vellumViewMode, layoutSelection)
            .focusedSceneValue(\.vellumWritingMode, viewMode == .preview ? nil : writingModeSelection)
            .focusedSceneValue(\.vellumFindAction, openFind)
            .focusedSceneValue(\.vellumCommandPaletteAction, openPalette)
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
                editorFocusRequest = nil
                pendingCommand = nil
                showCompactOutline = false
                waitForOutlineDismissal = false
                restoreEditorFocus = false
                showCommandPalette = false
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
        NavigationSplitView(columnVisibility: $columnVisibility) {
            outline()
                .navigationTitle("Outline")
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 360)
        } detail: {
            detail
                .frame(minWidth: 320)
                .navigationTitle(documentTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    if writingMode != .zen {
                        ToolbarItem(placement: .principal) {
                            modePicker.frame(maxWidth: 260)
                        }
                        ToolbarItemGroup(placement: .primaryAction) {
                            writingModePicker
                            themePicker
                            documentActions
                        }
                    }
                }
                .toolbarVisibility(writingMode == .zen ? .hidden : .automatic, for: .windowToolbar)
        }
        #else
        GeometryReader { geometry in
            let maxWidth = min(360, floor(geometry.size.width - 321))
            if horizontalSizeClass != .compact, maxWidth > 180, writingMode != .zen {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Outline")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding([.horizontal, .top], 16)
                        outline()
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
                    .frame(width: min(outlineWidth, maxWidth))
                    Divider()
                    mobileDetail(compact: false)
                }
            } else {
                mobileDetail(compact: true)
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

    #if !os(macOS)
    private func mobileDetail(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if writingMode != .zen {
                HStack {
                    if compact {
                        Button {
                            waitForOutlineDismissal = true
                            showCompactOutline = true
                        } label: {
                            Label("Outline", systemImage: "list.bullet.indent")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                    Spacer(minLength: 0)
                    modePicker
                    Spacer(minLength: 0)
                    writingModePicker
                    themePicker
                    documentActions
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()
            }
            detail
        }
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
            .listRowBackground(selectedHeadingID == heading.id ? Color.accentColor.opacity(0.16) : Color.clear)
            .accessibilityAddTraits(selectedHeadingID == heading.id ? .isSelected : [])
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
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
        .background(palette.surface)
        .tint(palette.link)
    }

    private var modePicker: some View {
        Picker("Mode", selection: layoutSelection) {
            ForEach(VellumViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 260)
    }

    private var writingModePicker: some View {
        Picker("Writing Mode", selection: writingModeSelection) {
            ForEach(VellumWritingMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.menu)
        .disabled(isWritingModePickerDisabled)
    }

    private var themePicker: some View {
        Picker("Theme", selection: themeSelection) {
            ForEach(VellumTheme.allCases) { theme in
                Text(theme.rawValue).tag(theme)
            }
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private var documentActions: some View {
        documentAction("Find & Replace", icon: "magnifyingglass", action: openFind)
        documentAction("Command Palette", icon: "command", action: openPalette)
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
        restoreEditorFocus = editorAccess.isFocused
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

    @ViewBuilder
    private var editorPane: some View {
        if !isEditable {
            MarkdownEditor(text: $document.text, selection: $editorSelection, isEditable: false)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if writingMode == .normal || showFind {
            SourceEditor(
                text: $document.text, access: editorAccess,
                reveal: showFind && !find.isCurrent(for: sourceVersion) ? nil : reveal,
                highlight: showFind, focusRequest: editorFocusRequest
            )
            .padding(12)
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
            if document.text.contains("$") || document.text.localizedCaseInsensitiveContains("mermaid") {
                PreviewBody(markdown: document.text)
            } else {
                OutlinePreview(
                    markdown: document.text,
                    headings: headings,
                    token: navigationToken,
                    toggleTask: {
                        if isEditable {
                            document.text = TaskListEditor.toggleTask(in: document.text, at: $0)
                        }
                    },
                    reveal: { token, scroll in
                        consume(token, in: .preview) { scroll($0.heading.id) }
                    }
                )
            }
        } else {
            ScrollView {
                WikiPreview(text: document.text, fileURL: fileURL)
                    .padding(16)
            }
        }
    }
}


private struct PreviewBody: View {
    let markdown: String

    @State private var richBlocks: [PreviewBlock]?

    var body: some View {
        Group {
            if let richBlocks {
                RichPreview(blocks: richBlocks) { nativePreview }
            } else {
                nativePreview
            }
        }
        .task(id: markdown) {
            let source = markdown
            // Ordinary documents stay on the native path without initializing WebKit.
            guard source.contains("$") || source.localizedCaseInsensitiveContains("mermaid") else {
                richBlocks = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let blocks = await Task.detached(priority: .userInitiated) { PreviewParser.parse(source) }.value
            guard !Task.isCancelled else { return }
            richBlocks = blocks.contains(where: \.containsRichContent) ? blocks : nil
        }
    }

    private var nativePreview: some View {
        nativeText
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nativeText: Text {
        if let attributed = try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(markdown)
    }
}
