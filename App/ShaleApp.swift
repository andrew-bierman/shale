import SwiftUI
import ShaleCore

@main
struct ShaleApp: App {
    @FocusedValue(\.documentActions) private var documentActions
    @FocusedValue(\.shaleViewMode) private var viewMode
    @FocusedValue(\.shaleWritingMode) private var writingMode
    @FocusedValue(\.shaleFindAction) private var findAction
    @FocusedValue(\.shaleCommandPaletteAction) private var commandPaletteAction

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentWorkspace(document: file.$document, fileURL: file.fileURL)
        }
        .commands {
            #if os(macOS)
            CommandGroup(after: .saveItem) {
                ForEach(DocumentAction.allCases, id: \.self) { action in
                    if action == .copyFormatted { Divider() }
                    Button(action.title) { documentActions?.run(action) }
                        .disabled(documentActions?.canRun != true)
                }
            }
            #endif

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
                    ForEach(ShaleWritingMode.allCases) { mode in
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
