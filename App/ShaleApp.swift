import SwiftUI
import UniformTypeIdentifiers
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
    @FocusedValue(\.shaleSaveAction) private var saveAction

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
            #else
            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    saveAction?()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(saveAction == nil)
            }
            #endif

            #if os(macOS)
            CommandGroup(after: .textEditing) {
                Button("Find & Replace…") {
                    findAction?()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(findAction == nil)
            }
            #endif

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

                #if !os(macOS)
                Button("Find & Replace…") {
                    findAction?()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(findAction == nil)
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

                Button("Toggle Format Menu") { toggleFormattingBar?() }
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var session = IOSDocumentSession()
    @State private var showOpenPicker = false
    @State private var showSavePicker = false

    var body: some View {
        DocumentWorkspace(
            document: $session.document,
            fileURL: session.fileURL,
            savedText: session.savedText,
            externalConflictDiskText: session.detectedConflictDiskText,
            onNewDocument: {
                Task { @MainActor in await session.newDocument() }
            },
            onOpenDocument: {
                showOpenPicker = true
            },
            onSaveDocument: {
                if session.fileURL == nil {
                    showSavePicker = true
                } else {
                    Task { @MainActor in await session.save() }
                }
            },
            onExternalReload: { text in
                session.didReloadFromDisk(text)
            },
            onExternalConflictChange: { hasConflict in
                session.setExternalConflict(hasConflict)
            },
            onKeepLocalEdits: { diskText in
                session.didKeepLocalEdits(diskText: diskText)
            }
        )
        // An untitled document becomes file-backed at the location the user picks.
        .fileExporter(
            isPresented: $showSavePicker,
            document: session.document,
            contentType: .shaleMarkdown,
            defaultFilename: session.suggestedFilename
        ) { result in
            switch result {
            case .success(let url):
                Task { @MainActor in await session.open(url) }
            case .failure(let error):
                if !isUserCancelledError(error) {
                    session.errorMessage = error.localizedDescription
                }
            }
        }
        .fileImporter(
            isPresented: $showOpenPicker,
            allowedContentTypes: MarkdownDocument.readableContentTypes
        ) { result in
            switch result {
            case .success(let url):
                Task { @MainActor in await session.open(url) }
            case .failure(let error):
                if !isUserCancelledError(error) {
                    session.errorMessage = error.localizedDescription
                }
            }
        }
        .onOpenURL { url in
            Task { @MainActor in await session.open(url) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                // UIDocument's own background save is off, so ask for the time to finish this one.
                let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Save document")
                Task { @MainActor in
                    await session.save()
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
            }
        }
        .task {
            await session.openLaunchFile()
        }
        .alert("Document Error", isPresented: Binding(
            get: { session.errorMessage != nil },
            set: { if !$0 { session.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.errorMessage ?? "")
        }
    }

    private func isUserCancelledError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }
}
#endif
