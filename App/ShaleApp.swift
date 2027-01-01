import SwiftUI
import UniformTypeIdentifiers
import ShaleCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if os(macOS)
@MainActor
final class ShaleAppDelegate: NSObject, NSApplicationDelegate {
    private var isPlainLaunch = false
    private var hasRestoredWindows = false
    private var isWaitingForRestoredWindows = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The welcome window takes the place of the Open panel `DocumentGroup` shows at launch.
        UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false])
        // `DocumentGroup` answers the launch event with an untitled document, and never asks
        // `applicationShouldOpenUntitledFile`, so take the event over.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleOpenApplication(_:reply:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenApplication)
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(didRestoreWindows),
            name: NSApplication.didFinishRestoringWindowsNotification, object: nil
        )
    }

    /// A launch with no file to open. It comes before `applicationDidFinishLaunching`.
    @objc private func handleOpenApplication(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        isPlainLaunch = true
    }

    @objc private func didRestoreWindows(_ notification: Notification) {
        hasRestoredWindows = true
        if isWaitingForRestoredWindows { showLaunchWindow() }
    }

    /// The welcome window or a blank note, as chosen in Settings, unless a document is already open.
    private func showLaunchWindow() {
        guard NSDocumentController.shared.documents.isEmpty else { return }
        switch LaunchBehavior.current {
        case .welcome: WelcomeWindow.show()
        case .blankNote: NSDocumentController.shared.newDocument(nil)
        }
    }

    /// A Dock click with nothing open. Left alone, `DocumentGroup` makes an empty untitled document.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag, NSDocumentController.shared.documents.isEmpty else { return true }
        showLaunchWindow()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let path = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"], !path.isEmpty else {
            // Not a default launch when a file is opening or windows are coming back. Neither kind of
            // document may be here yet, so a file is left to open and windows are waited for.
            if notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true {
                Task { @MainActor in showLaunchWindow() }
            } else if isPlainLaunch {
                if hasRestoredWindows { showLaunchWindow() } else { isWaitingForRestoredWindows = true }
            }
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

/// The menu commands, and the only place that reads the focused scene values.
///
/// These must not live on `ShaleApp`. A window publishes fresh closures for them on every body
/// pass, and a `@FocusedValue` on the `App` makes each change re-run `ShaleApp.body`, which rebuilds
/// the window content, which publishes fresh closures again. On macOS that loop never settles once
/// an editor has focus and the app stops responding (issue #82).
private struct ShaleCommands: Commands {
    @FocusedValue(\.documentActions) private var documentActions
    @FocusedValue(\.shaleViewMode) private var viewMode
    @FocusedValue(\.shaleWritingMode) private var writingMode
    @FocusedValue(\.shaleFindAction) private var findAction
    @FocusedValue(\.shaleFindStepAction) private var findStepAction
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
    @FocusedValue(\.shaleOpenAction) private var openAction

    @ViewBuilder
    private var findStepButtons: some View {
        Button("Find Next") { findStepAction?(1) }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(findStepAction == nil)
        Button("Find Previous") { findStepAction?(-1) }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(findStepAction == nil)
    }

    var body: some Commands {
        #if os(macOS)
        CommandGroup(before: .windowList) {
            Button("Welcome to Shale") { WelcomeWindow.show() }
        }
        CommandGroup(after: .saveItem) {
            ForEach(DocumentAction.allCases.filter { $0 != .print }, id: \.self) { action in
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
        CommandGroup(after: .newItem) {
            Button("Open…") {
                openAction?()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(openAction == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                saveAction?()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(saveAction == nil)
        }
        #endif

        CommandGroup(replacing: .printItem) {
            Button(DocumentAction.print.title) { documentActions?.run(.print) }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(documentActions?.canRun != true)
        }

        #if os(macOS)
        CommandGroup(after: .textEditing) {
            Button("Find & Replace…") {
                findAction?()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(findAction == nil)
            findStepButtons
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
            #endif

            Button("Toggle Outline Sidebar") {
                toggleSidebarAction?()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(toggleSidebarAction == nil)

            Divider()

            #if !os(macOS)
            Button("Find & Replace…") {
                findAction?()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(findAction == nil)
            findStepButtons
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
}

@main
struct ShaleApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(ShaleAppDelegate.self) private var appDelegate
    #endif
    init() {
        ShaleConfigStore.shared.start()
    }

    @SceneBuilder
    private var primaryScene: some Scene {
        #if os(macOS)
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            MacDocumentView(document: file.$document, fileURL: file.fileURL)
        }
        #else
        WindowGroup {
            IOSDocumentRootView()
        }
        #endif
    }

    var body: some Scene {
        primaryScene
        .commands { ShaleCommands() }

        #if os(macOS)
        Settings {
            ShaleSettingsView()
        }
        #endif
    }
}

#if os(macOS)
/// A document window. Showing one puts the welcome window away.
private struct MacDocumentView: View {
    @Binding var document: MarkdownDocument
    let fileURL: URL?

    var body: some View {
        DocumentWorkspace(
            document: $document,
            fileURL: fileURL,
            startsBlank: fileURL == nil && document.text.isEmpty
        )
        .onAppear { WelcomeWindow.close() }
    }
}
#endif

#if !os(macOS)
/// Extra running time after the app leaves the foreground. The system ends an app that still holds
/// it when the time is up, so it is also given back then.
@MainActor
private final class BackgroundTime {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(named name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

private struct IOSDocumentRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var session = IOSDocumentSession()
    /// Names this window's draft, so a restored window gets its own text back.
    @SceneStorage("shale.windowID") private var windowID = ""
    /// The file this window shows, as an encoded `RecentFile`.
    @SceneStorage("shale.openFile") private var storedFile: Data?
    @State private var showOpenPicker = false
    @State private var showSavePicker = false
    /// False until the window knows whether it has a draft or a file to come back to.
    @State private var isReady = false
    /// Set once this window has had something to edit, so emptying the text never leaves the editor.
    @State private var hasDocument = !(ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"] ?? "").isEmpty
    @State private var choseNewDocument = false

    private var showsWelcome: Bool {
        !hasDocument && session.fileURL == nil && session.openFile == nil && session.document.text.isEmpty
    }

    private var welcome: some View {
        WelcomeView(
            recents: RecentFilesStore.shared.files.orderedEntries.map { recent in
                WelcomeRecent(id: recent.id, name: recent.name, folder: recent.folder) {
                    Task { @MainActor in await session.openRecent(recent) }
                }
            },
            newDocument: startBlankNote,
            openDocument: { showOpenPicker = true }
        )
    }

    private var workspace: some View {
        DocumentWorkspace(
            document: $session.document,
            fileURL: session.fileURL,
            savedText: session.savedText,
            externalConflictDiskText: session.detectedConflictDiskText,
            onNewDocument: {
                Task { @MainActor in await session.requestNewDocument() }
            },
            onOpenDocument: {
                showOpenPicker = true
            },
            recentFiles: RecentFilesMenu(
                files: RecentFilesStore.shared.files,
                open: { recent in Task { @MainActor in await session.openRecent(recent) } },
                clear: { RecentFilesStore.shared.clear() }
            ),
            onSaveDocument: {
                if session.fileURL == nil {
                    session.pendingLeave = nil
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
            },
            startsBlank: choseNewDocument
        )
    }

    var body: some View {
        ZStack {
            if !isReady {
                Color.clear
            } else if showsWelcome {
                welcome
            } else {
                workspace
            }
        }
        .onChange(of: session.fileURL) { _, url in
            if url != nil { hasDocument = true }
        }
        .onChange(of: session.document.text.isEmpty) { _, isEmpty in
            if !isEmpty { hasDocument = true }
        }
        // An untitled document becomes file-backed at the location the user picks.
        .fileExporter(
            isPresented: $showSavePicker,
            document: session.document,
            contentType: .shaleMarkdown,
            defaultFilename: session.suggestedFilename
        ) { result in
            switch result {
            case .success(let url):
                Task { @MainActor in await session.didExportDraft(to: url) }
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
                Task { @MainActor in await session.requestOpen(url) }
            case .failure(let error):
                if !isUserCancelledError(error) {
                    session.errorMessage = error.localizedDescription
                }
            }
        }
        .onOpenURL { url in
            // The draft has to be back before the file can ask about it.
            prepareWindow()
            Task { @MainActor in await session.requestOpen(url) }
        }
        .confirmationDialog(
            "Save this document?",
            isPresented: $session.isAskingToLeave,
            titleVisibility: .visible,
            presenting: session.pendingLeave
        ) { action in
            Button("Save…") { showSavePicker = true }
            Button("Discard", role: .destructive) {
                Task { @MainActor in await session.discardDraft(andThen: action) }
            }
            Button("Cancel", role: .cancel) { session.pendingLeave = nil }
        } message: { _ in
            Text("“\(session.suggestedFilename)” has not been saved to a file.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                // UIDocument's own background save is off, so ask for the time to finish this one.
                let backgroundTime = BackgroundTime(named: "Save document")
                Task { @MainActor in
                    await session.save()
                    backgroundTime.end()
                }
            }
        }
        .onChange(of: session.openFile) { _, file in
            storedFile = file.flatMap { try? JSONEncoder().encode($0) }
            // The file this window was coming back to could not be reopened.
            if file == nil { skipWelcomeIfChosen() }
        }
        .task {
            prepareWindow()
            if !session.document.text.isEmpty { hasDocument = true }
            skipWelcomeIfChosen()
            isReady = true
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

    private func startBlankNote() {
        choseNewDocument = true
        hasDocument = true
    }

    /// Goes straight to a blank note when Settings asks for one and there is nothing to return to.
    private func skipWelcomeIfChosen() {
        if showsWelcome, LaunchBehavior.current == .blankNote { startBlankNote() }
    }

    private func prepareWindow() {
        // A reset also drops what scene storage held, so a later launch does not reopen it.
        if !session.isPrepared, ProcessInfo.processInfo.environment["SHALE_RESET_CONFIG"] == "1" {
            windowID = ""
            storedFile = nil
        }
        let stored = storedFile.flatMap { try? JSONDecoder().decode(RecentFile.self, from: $0) }
        let id = session.prepare(savedID: windowID, restoresFile: stored != nil).uuidString
        if windowID != id { windowID = id }
        session.restore(stored)
    }

    private func isUserCancelledError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }
}
#endif
