import SwiftUI
import ShaleCore

/// A file the welcome screen can reopen.
struct WelcomeRecent: Identifiable {
    let id: String
    let name: String
    let folder: String
    let open: () -> Void
}

/// What Shale shows at launch when there is no document to show: New, Open and recent files.
struct WelcomeView: View {
    let recents: [WelcomeRecent]
    let newDocument: () -> Void
    let openDocument: () -> Void

    private static let tagline = "Read and write Markdown files."

    var body: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                    .accessibilityHidden(true)
                Text("Shale")
                    .font(.largeTitle.bold())
                Text(Self.tagline)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 12)
                VStack(spacing: 8) {
                    newButton
                        .keyboardShortcut(.defaultAction)
                    openButton
                }
                .controlSize(.large)
                .buttonStyle(.bordered)
            }
            .padding(32)
            .frame(width: 320)
            .frame(maxHeight: .infinity)

            Divider()

            Group {
                if recents.isEmpty {
                    ContentUnavailableView(
                        "No Recent Documents",
                        systemImage: "clock",
                        description: Text("Files you open appear here.")
                    )
                } else {
                    List {
                        Section("Recent") { recentRows }
                    }
                }
            }
            .frame(width: 320)
        }
        .frame(height: 400)
        #else
        NavigationStack {
            List {
                Section {
                    newButton
                    openButton
                } footer: {
                    Text("\(Self.tagline) Open one from Files or iCloud Drive, or start a new one.")
                }
                if !recents.isEmpty {
                    Section("Recent") { recentRows }
                }
            }
            .navigationTitle("Shale")
        }
        #endif
    }

    private var newButton: some View {
        Button(action: newDocument) {
            Label("New Document", systemImage: "square.and.pencil")
                #if os(macOS)
                .frame(maxWidth: .infinity)
                #endif
        }
        .accessibilityIdentifier("shale.welcome.new")
        #if os(iOS)
        .keyboardShortcut("n", modifiers: .command)
        #endif
    }

    private var openButton: some View {
        Button(action: openDocument) {
            Label("Open…", systemImage: "folder")
                #if os(macOS)
                .frame(maxWidth: .infinity)
                #endif
        }
        .accessibilityIdentifier("shale.welcome.open")
        #if os(iOS)
        .keyboardShortcut("o", modifiers: .command)
        #endif
    }

    private var recentRows: some View {
        ForEach(recents) { recent in
            Button(action: recent.open) {
                Label {
                    VStack(alignment: .leading) {
                        Text(recent.name)
                            .foregroundStyle(.primary)
                        Text(recent.folder)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "doc.text")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            #if os(macOS)
            .buttonStyle(.plain)
            #endif
        }
    }
}

#if os(macOS)
/// The welcome window: the same screen, driven by the system document controller.
struct MacWelcomeWindow: View {
    static let id = "welcome"

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var recentURLs: [URL] = []

    var body: some View {
        WelcomeView(
            recents: recentURLs.map { url in
                WelcomeRecent(
                    id: url.path,
                    name: url.lastPathComponent,
                    folder: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
                ) {
                    NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                        if let error { NSApp.presentError(error) }
                    }
                }
            },
            newDocument: { NSDocumentController.shared.newDocument(nil) },
            openDocument: { NSDocumentController.shared.openDocument(nil) }
        )
        .onAppear {
            recentURLs = NSDocumentController.shared.recentDocumentURLs
            ShaleAppDelegate.showWelcome = { openWindow(id: Self.id) }
            // A file opened at launch, from Finder or restored by the system, needs no welcome.
            let launchFile = ProcessInfo.processInfo.environment["SHALE_OPEN_FILE"] ?? ""
            if !launchFile.isEmpty || !NSDocumentController.shared.documents.isEmpty {
                dismissWindow(id: Self.id)
            }
        }
    }
}
#endif
