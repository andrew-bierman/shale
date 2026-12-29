import ShaleCore
import SwiftUI

struct MinimalModeToggleButton: View {
    let viewMode: ShaleViewMode
    let lastEditMode: ShaleViewMode
    let layoutSelection: Binding<ShaleViewMode>

    var body: some View {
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
}

#if os(macOS)
struct MacModePicker: View {
    let toolbarModeStyle: ToolbarModeStyle
    let viewMode: ShaleViewMode
    let lastEditMode: ShaleViewMode
    let layoutSelection: Binding<ShaleViewMode>

    var body: some View {
        switch toolbarModeStyle {
        case .toggle:
            MinimalModeToggleButton(
                viewMode: viewMode,
                lastEditMode: lastEditMode,
                layoutSelection: layoutSelection
            )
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
}

struct MacMoreActionsMenu<DocumentActions: View>: View {
    let viewMode: ShaleViewMode
    let showOutlineByDefault: Bool
    let canRunDocumentAction: Bool
    let layoutSelection: Binding<ShaleViewMode>
    let writingModeSelection: Binding<ShaleWritingMode>
    let themeSelection: Binding<ShaleTheme>
    let openFind: () -> Void
    let openPalette: () -> Void
    let toggleFoldAtSelection: () -> Void
    let foldAllCodeBlocks: () -> Void
    let unfoldAll: () -> Void
    let collapseAllPreview: () -> Void
    let expandAllPreview: () -> Void
    let toggleSidebar: () -> Void
    let openSettings: () -> Void
    @ViewBuilder let documentActionButtons: () -> DocumentActions

    var body: some View {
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
                Button("Toggle Fold at Cursor", systemImage: "chevron.up.chevron.down", action: toggleFoldAtSelection)
                Button("Fold All Code Blocks", action: foldAllCodeBlocks)
                Button("Unfold All", action: unfoldAll)
                Divider()
            } else if viewMode == .preview || viewMode == .split {
                Button("Collapse All Sections", systemImage: "rectangle.compress.vertical", action: collapseAllPreview)
                Button("Expand All Sections", systemImage: "rectangle.expand.vertical", action: expandAllPreview)
                Divider()
            }
            Button(showOutlineByDefault ? "Hide Outline Sidebar" : "Show Outline Sidebar", systemImage: "sidebar.left", action: toggleSidebar)
            Divider()
            Menu("Share & Export") {
                documentActionButtons()
            }
            .disabled(!canRunDocumentAction)
            Divider()
            Button("Reload Config", systemImage: "arrow.clockwise") {
                ShaleConfigStore.shared.reloadFromDisk()
            }
            Button("Settings…", systemImage: "gearshape", action: openSettings)
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("Document actions, themes, and settings")
    }
}
#endif
