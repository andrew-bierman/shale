import SwiftUI
import VellumCore

enum VellumViewMode: String, CaseIterable, Identifiable, Sendable {
    case preview = "Preview"
    case edit = "Edit"
    case split = "Split"

    var id: String { rawValue }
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

struct ContentView: View {
    @Binding var document: MarkdownDocument
    let fileURL: URL?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var viewMode: VellumViewMode = .split
    @State private var selectedHeadingID: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var compactColumn: NavigationSplitViewColumn = .detail
    @State private var showCompactOutline = false
    @State private var pendingOutlineHeading: OutlineHeading?
    @State private var find = DocumentFind()
    @State private var showFind = false
    @State private var findFocusRequest = UUID()
    @State private var editorAccess = SourceEditorAccess()
    @State private var editorFocusRequest: UUID?
    @State private var reveal: SourceReveal?
    @State private var replacementMessage: String?
    @State private var showCommandPalette = false
    @State private var pendingCommand: DocumentCommand?
    @State private var restoreEditorFocus = false

    private struct SourceText: Equatable {
        let value: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.value.utf16.elementsEqual(rhs.value.utf16)
        }
    }

    private var headings: [OutlineHeading] {
        OutlineParser.parse(document.text)
    }

    private var tasks: [TaskListItem] {
        TaskListEditor.parse(document.text)
    }

    private var alerts: [GitHubAlert] {
        AlertParser.parse(document.text)
    }

    private var documentTitle: String {
        TitleExtractor.extractTitle(from: document.text, fileURL: fileURL)
    }

    var body: some View {
        workspaceNavigation
        .focusedSceneValue(\.vellumViewMode, $viewMode)
        .focusedSceneValue(\.vellumFindAction, openFind)
        .focusedSceneValue(\.vellumCommandPaletteAction, openPalette)
        .onChange(of: find.options) {
            if showFind { refreshFind() }
        }
        .onChange(of: SourceText(value: document.text)) {
            replacementMessage = nil
            if showFind, !find.result.matchesSource(document.text) {
                refreshFind(startingAt: find.range?.location ?? 0, switchToEditor: false)
            } else if !showFind {
                reveal = nil
                selectedHeadingID = nil
            }
        }
        .onChange(of: fileURL) {
            closeFind()
            find = DocumentFind()
            selectedHeadingID = nil
            editorFocusRequest = nil
            pendingCommand = nil
            pendingOutlineHeading = nil
            showCompactOutline = false
            restoreEditorFocus = false
            showCommandPalette = false
        }
        .sheet(isPresented: $showCommandPalette, onDismiss: finishPalette) {
            DocumentCommandPalette(headings: headings, choose: { command in
                pendingCommand = command
                showCommandPalette = false
            }, dismiss: { showCommandPalette = false })
        }
    }

    @ViewBuilder
    private var workspaceNavigation: some View {
        #if os(macOS)
        splitWorkspace
        #else
        if horizontalSizeClass == .compact {
            detail
                .navigationTitle(documentTitle)
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showCompactOutline, onDismiss: {
                    if let pendingOutlineHeading { jump(to: pendingOutlineHeading) }
                    pendingOutlineHeading = nil
                }) {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Outline").font(.headline)
                            Spacer()
                            Button("Done") { showCompactOutline = false }
                        }
                        .padding(16)
                        outline { heading in
                            pendingOutlineHeading = heading
                            showCompactOutline = false
                        }
                    }
                    .presentationDragIndicator(.visible)
                }
        } else {
            splitWorkspace
        }
        #endif
    }

    private var splitWorkspace: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
            outline(activate: jump)
                .navigationTitle("Outline")
        } detail: {
            detail
                .navigationTitle(documentTitle)
                #if os(macOS)
                .toolbar {
                    ToolbarItem(placement: .principal) { modePicker }
                    ToolbarItemGroup(placement: .primaryAction) { documentActions }
                }
                #else
                .navigationBarTitleDisplayMode(.inline)
                #endif
        }
    }

    private func outline(activate: @escaping (OutlineHeading) -> Void) -> some View {
        List(headings) { heading in
            Button { activate(heading) } label: {
                Text(heading.title)
                    .font(heading.level == 1 ? .headline : .body)
                    .padding(.leading, CGFloat(heading.level - 1) * 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selectedHeadingID == heading.id ? .isSelected : [])
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            #if !os(macOS)
            HStack(spacing: 10) {
                if horizontalSizeClass == .compact {
                    documentAction("Outline", icon: "list.bullet.indent") {
                        showCompactOutline = true
                    }
                }
                modePicker
                Spacer(minLength: 0)
                documentActions
            }
            .padding(.horizontal, 12)
            Divider()
            #endif
            if showFind {
                DocumentFindBar(
                    find: find, focusRequest: findFocusRequest, move: moveFind,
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
            workspaceView
        }
    }

    private var modePicker: some View {
        Picker("Mode", selection: $viewMode) {
            ForEach(VellumViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 260)
    }

    @ViewBuilder
    private var documentActions: some View {
        documentAction("Find & Replace", icon: "magnifyingglass", action: openFind)
        documentAction("Command Palette", icon: "command", action: openPalette)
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
        compactColumn = .detail
        showFind = true
        findFocusRequest = UUID()
        refreshFind(startingAt: find.range?.location ?? 0, switchToEditor: false)
    }

    private func closeFind() {
        showFind = false
        reveal = nil
        replacementMessage = nil
    }

    private func refreshFind(startingAt offset: Int = 0, switchToEditor: Bool = true) {
        find.refresh(source: document.text, startingAt: offset)
        replacementMessage = nil
        revealMatch(switchToEditor: switchToEditor)
    }

    private func moveFind(_ offset: Int) {
        if !find.result.matchesSource(document.text) {
            refreshFind()
            return
        }
        find.move(by: offset)
        revealMatch()
    }

    private func revealMatch(switchToEditor: Bool = true) {
        reveal = find.range.map { SourceReveal(source: document.text, range: $0) }
        if reveal != nil, switchToEditor { showEditor() }
    }

    private func replace(_ all: Bool) {
        let source = document.text
        guard editorAccess.displays(source) else {
            replacementMessage = "Show the editor and finish typing before replacing."
            showEditor()
            return
        }
        guard let edit = find.edit(source: source, all: all) else { return }
        // FileDocument registers undo for this one binding change.
        document.text = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        refreshFind(startingAt: edit.range.location + edit.replacement.utf16.count)
    }

    private func showEditor() {
        if viewMode == .preview { viewMode = .edit }
        compactColumn = .detail
    }

    private func jump(to heading: OutlineHeading) {
        let source = document.text
        guard headings.contains(heading) else { return }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let index = heading.lineNumber - 1
        guard lines.indices.contains(index) else { return }
        let start = lines.prefix(index).reduce(0) { $0 + $1.utf16.count + 1 }
        closeFind()
        selectedHeadingID = heading.id
        reveal = SourceReveal(source: source, range: NSRange(location: start, length: lines[index].utf16.count))
        showEditor()
    }

    private func openPalette() {
        restoreEditorFocus = editorAccess.isFocused
        pendingCommand = nil
        showCommandPalette = true
    }

    private func finishPalette() {
        defer {
            pendingCommand = nil
            restoreEditorFocus = false
        }
        switch pendingCommand {
        case .mode(let mode):
            viewMode = mode
            compactColumn = .detail
        case .heading(let heading): jump(to: heading)
        case .focusEditor:
            showEditor()
            editorFocusRequest = UUID()
        case .find: openFind()
        case nil:
            if showFind { findFocusRequest = UUID() }
            else if restoreEditorFocus { editorFocusRequest = UUID() }
        }
    }

    @ViewBuilder
    private var workspaceView: some View {
        let splitPanes = viewMode == .split && horizontalSizeClass != .compact
        HStack(spacing: 0) {
            if viewMode != .preview {
                editorPane
            }
            if splitPanes { Divider() }
            if viewMode == .preview || splitPanes {
                previewPane
            }
        }
    }

    private var editorPane: some View {
        SourceEditor(
            text: $document.text, access: editorAccess, reveal: reveal,
            highlight: showFind, focusRequest: editorFocusRequest
        )
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
            if showFind, find.result.matchesSource(document.text) {
                revealMatch(switchToEditor: false)
            }
        }
    }

    private var previewPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !alerts.isEmpty {
                    ForEach(alerts) { alert in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: alert.kind.systemImageName)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(alert.kind.displayTitle)
                                    .font(.headline)
                                Text(alert.body)
                                    .font(.subheadline)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                if !tasks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tasks")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(tasks) { task in
                            Button {
                                document.text = TaskListEditor.toggleTask(in: document.text, at: task.index)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: task.isChecked ? "checkmark.square.fill" : "square")
                                    Text(task.text)
                                        .strikethrough(task.isChecked)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 6)
                }

                if let attributed = try? AttributedString(
                    markdown: document.text,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                ) {
                    Text(attributed)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(document.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
