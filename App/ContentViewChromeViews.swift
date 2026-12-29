import ShaleCore
import SwiftUI

struct OutlineSidebarList: View {
    let headings: [OutlineHeading]
    let selectedHeadingID: String?
    let onSelect: (OutlineHeading) -> Void

    var body: some View {
        List(headings) { heading in
            Button {
                onSelect(heading)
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
}

#if os(iOS)
struct IOSMoreActionsMenuContent<DocumentActions: View>: View {
    let viewMode: ShaleViewMode
    let isWritingModePickerDisabled: Bool
    let hasFileURL: Bool
    let canRunDocumentAction: Bool
    let writingModeSelection: Binding<ShaleWritingMode>
    let themeSelection: Binding<ShaleTheme>
    let hasDocumentLifecycleActions: Bool
    let onSaveDocument: (() -> Void)?
    let onNewDocument: (() -> Void)?
    let onOpenDocument: (() -> Void)?
    let recentFiles: RecentFilesStore?
    let openFind: () -> Void
    let openPalette: () -> Void
    let runAfterFind: (@escaping () -> Void) -> Void
    let openSettings: () -> Void
    @ViewBuilder let documentActionButtons: () -> DocumentActions

    var body: some View {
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
        if hasDocumentLifecycleActions {
            Divider()
            if let onSaveDocument {
                Button(hasFileURL ? "Save" : "Save…", systemImage: "square.and.arrow.down", action: onSaveDocument)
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
            documentActionButtons()
        }
        .disabled(!canRunDocumentAction)
        Divider()
        Button("Settings…", systemImage: "gearshape", action: openSettings)
    }
}
#endif
