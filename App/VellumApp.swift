import SwiftUI
import VellumCore

@main
struct VellumApp: App {
    @FocusedValue(\.vellumViewMode) private var viewMode
    @FocusedValue(\.vellumWritingMode) private var writingMode
    @FocusedValue(\.vellumFindAction) private var findAction
    @FocusedValue(\.vellumCommandPaletteAction) private var commandPaletteAction

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentWorkspace(document: file.$document, fileURL: file.fileURL)
        }
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Find & Replace…") {
                    findAction?()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(findAction == nil)
            }

            CommandMenu("View") {
                Button("Preview Only") {
                    viewMode?.wrappedValue = .preview
                }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(viewMode == nil)

                Button("Edit Only") {
                    viewMode?.wrappedValue = .edit
                }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(viewMode == nil)

                Button("Split View") {
                    viewMode?.wrappedValue = .split
                }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(viewMode == nil)

                Menu("Writing Mode") {
                    ForEach(VellumWritingMode.allCases) { mode in
                        Button(mode.rawValue) {
                            writingMode?.wrappedValue = mode
                        }
                    }
                }
                .disabled(writingMode == nil)

                Divider()

                Button("Command Palette…") {
                    commandPaletteAction?()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(commandPaletteAction == nil)
            }
        }
    }
}
