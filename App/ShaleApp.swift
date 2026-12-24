import SwiftUI
import ShaleCore
#if os(macOS)
import AppKit
#endif

#if os(macOS)
@MainActor
final class ShaleAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        guard let path = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"], !path.isEmpty else {
            return true
        }
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let path = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"], !path.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        Task { @MainActor in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
        }
    }
}
#endif

@main
struct ShaleApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(ShaleAppDelegate.self) private var appDelegate
    #endif
    @FocusedValue(\.documentActions) private var documentActions
    @FocusedValue(\.shaleViewMode) private var viewMode
    @FocusedValue(\.shaleWritingMode) private var writingMode
    @FocusedValue(\.shaleFindAction) private var findAction
    @FocusedValue(\.shaleCommandPaletteAction) private var commandPaletteAction
    @FocusedValue(\.shaleInlineFormatAction) private var inlineFormatAction
    @FocusedValue(\.shaleToggleFormattingBar) private var toggleFormattingBar
    @FocusedValue(\.shaleToggleFloatingAction) private var toggleFloatingAction
    @FocusedValue(\.shaleSnapTopRightAction) private var snapTopRightAction
    @FocusedValue(\.shaleToggleFoldAction) private var toggleFoldAction
    @FocusedValue(\.shaleFoldCodeBlocksAction) private var foldCodeBlocksAction
    @FocusedValue(\.shaleUnfoldAllAction) private var unfoldAllAction
    @FocusedValue(\.shaleToggleTitleBarAction) private var toggleTitleBarAction
    @FocusedValue(\.shaleToggleSidebarAction) private var toggleSidebarAction

    init() {
        ShaleConfigStore.shared.start()
    }

    @SceneBuilder
    private var primaryScene: some Scene {
        #if os(macOS)
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentWorkspace(document: file.$document, fileURL: file.fileURL)
        }
        #else
        WindowGroup {
            IOSDocumentRootView()
        }
        #endif
    }

    var body: some Scene {
        primaryScene
        .commands {
            #if os(macOS)
            CommandGroup(after: .saveItem) {
                ForEach(DocumentAction.allCases, id: \.self) { action in
                    if action == .copyFormatted { Divider() }
                    Button(action.title) { documentActions?.run(action) }
                        .disabled(documentActions?.canRun != true)
                }
                Divider()
                Button("Reload Config") {
                    ShaleConfigStore.shared.reloadFromDisk()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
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

                Button("Inline Editor") {
                    viewMode?.wrappedValue = .inline
                }
                .keyboardShortcut("4", modifiers: .command)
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

                #if os(macOS)
                Button("Float Above Windows") {
                    toggleFloatingAction?()
                }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(toggleFloatingAction == nil)

                Button("Snap to Top-Right") {
                    snapTopRightAction?()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(snapTopRightAction == nil)

                Button("Toggle Title Bar") {
                    toggleTitleBarAction?()
                }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(toggleTitleBarAction == nil)

                Button("Toggle Outline Sidebar") {
                    toggleSidebarAction?()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(toggleSidebarAction == nil)

                Divider()
                #endif

                Button("Command Palette…") {
                    commandPaletteAction?()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(commandPaletteAction == nil)

                Divider()

                Button("Fold / Collapse") {
                    toggleFoldAction?()
                }
                .keyboardShortcut("[", modifiers: [.command, .option])
                .disabled(toggleFoldAction == nil)

                Button("Fold All Code Blocks") {
                    foldCodeBlocksAction?()
                }
                .disabled(foldCodeBlocksAction == nil)

                Button("Unfold / Expand All") {
                    unfoldAllAction?()
                }
                .keyboardShortcut("]", modifiers: [.command, .option])
                .disabled(unfoldAllAction == nil)
            }

            CommandMenu("Format") {
                Button("Bold") { inlineFormatAction?(.bold) }
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(inlineFormatAction == nil)
                Button("Italic") { inlineFormatAction?(.italic) }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(inlineFormatAction == nil)
                Button("Strikethrough") { inlineFormatAction?(.strikethrough) }
                    .keyboardShortcut("x", modifiers: [.command, .shift])
                    .disabled(inlineFormatAction == nil)
                Button("Inline Code") { inlineFormatAction?(.inlineCode) }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(inlineFormatAction == nil)
                Button("Link") { inlineFormatAction?(.link) }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(inlineFormatAction == nil)
                Button("Quote") { inlineFormatAction?(.blockquote) }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(inlineFormatAction == nil)

                Divider()

                Button("Heading 1") { inlineFormatAction?(.heading(1)) }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                    .disabled(inlineFormatAction == nil)
                Button("Heading 2") { inlineFormatAction?(.heading(2)) }
                    .keyboardShortcut("2", modifiers: [.command, .option])
                    .disabled(inlineFormatAction == nil)
                Button("Heading 3") { inlineFormatAction?(.heading(3)) }
                    .keyboardShortcut("3", modifiers: [.command, .option])
                    .disabled(inlineFormatAction == nil)
                Button("Plain Text") { inlineFormatAction?(.heading(0)) }
                    .keyboardShortcut("0", modifiers: [.command, .option])
                    .disabled(inlineFormatAction == nil)

                Divider()

                Button("Toggle Formatting Bar") { toggleFormattingBar?() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                    .disabled(toggleFormattingBar == nil)
            }
        }

        #if os(macOS)
        Settings {
            ShaleSettingsView()
        }
        #endif
    }
}

#if !os(macOS)
private struct IOSDocumentRootView: View {
    @State private var document: MarkdownDocument
    @State private var fileURL: URL?
    @State private var showOpenPicker = false
    @State private var openError: String?

    init() {
        if let path = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"],
           !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if let data = try? Data(contentsOf: url),
               let loaded = try? MarkdownDocument(utf8Data: data) {
                _document = State(initialValue: loaded)
                _fileURL = State(initialValue: url)
                return
            }
        }
        _document = State(initialValue: MarkdownDocument())
        _fileURL = State(initialValue: nil)
    }

    var body: some View {
        NavigationStack {
            DocumentWorkspace(
                document: $document,
                fileURL: fileURL,
                onNewDocument: {
                    document = MarkdownDocument()
                    fileURL = nil
                },
                onOpenDocument: {
                    showOpenPicker = true
                }
            )
            .navigationBarTitleDisplayMode(.inline)
        }
        .fileImporter(
            isPresented: $showOpenPicker,
            allowedContentTypes: MarkdownDocument.readableContentTypes
        ) { result in
            switch result {
            case .success(let url):
                openURL(url)
            case .failure(let error):
                openError = error.localizedDescription
            }
        }
        .onOpenURL { url in
            openURL(url)
        }
        .alert("Open Failed", isPresented: Binding(
            get: { openError != nil },
            set: { if !$0 { openError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(openError ?? "")
        }
    }

    private func openURL(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            document = try MarkdownDocument(utf8Data: data)
            fileURL = url
        } catch {
            openError = error.localizedDescription
        }
    }
}
#endif
