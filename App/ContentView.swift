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
    @State private var showFindAlert = false
    @State private var showCommandPalette = false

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
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(headings, selection: $selectedHeadingID) { heading in
                Text(heading.title)
                    .font(heading.level == 1 ? .headline : .body)
                    .padding(.leading, CGFloat(max(0, heading.level - 1)) * 12)
                    .tag(heading.id)
            }
            .navigationTitle("Outline")
        } detail: {
            workspaceView
                .navigationTitle(documentTitle)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Picker("Mode", selection: $viewMode) {
                            ForEach(VellumViewMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 260)
                    }
                }
        }
        .focusedSceneValue(\.vellumViewMode, $viewMode)
        .focusedSceneValue(\.vellumFindAction) {
            showFindAlert = true
        }
        .focusedSceneValue(\.vellumCommandPaletteAction) {
            showCommandPalette = true
        }
        .alert("Find & Replace", isPresented: $showFindAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Find & Replace (⌘F) is tracked in the Vellum backlog.")
        }
        .alert("Command Palette", isPresented: $showCommandPalette) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Command Palette (⌘⇧P) is tracked in the Vellum backlog.")
        }
    }

    @ViewBuilder
    private var workspaceView: some View {
        switch viewMode {
        case .preview:
            previewPane
        case .edit:
            editorPane
        case .split:
            if horizontalSizeClass == .compact {
                editorPane
            } else {
                HStack(spacing: 0) {
                    editorPane
                    Divider()
                    previewPane
                }
            }
        }
    }

    private var editorPane: some View {
        TextEditor(text: $document.text)
            .font(.system(.body, design: .monospaced))
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
