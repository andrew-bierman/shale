import SwiftUI
import UniformTypeIdentifiers
import ShaleCore

/// Tracks document identities only while an editor is visible or a sibling is opening.
@MainActor @Observable
final class DocumentEditors {
    static let shared = DocumentEditors()

    private var owners: [URL: [UUID]] = [:]
    @ObservationIgnored private var urlsByOwner: [UUID: Set<URL>] = [:]

    func register(_ owner: UUID, at url: URL) {
        let key = WikiLinkResolver.canonicalURL(url)
        if !owners[key, default: []].contains(owner) {
            owners[key, default: []].append(owner)
            urlsByOwner[owner, default: []].insert(key)
        }
    }

    func unregister(_ owner: UUID) {
        guard let keys = urlsByOwner.removeValue(forKey: owner) else { return }
        for key in keys {
            owners[key]?.removeAll { $0 == owner }
            if owners[key]?.isEmpty == true { owners[key] = nil }
        }
    }

    func isOpen(_ url: URL) -> Bool {
        owners[WikiLinkResolver.canonicalURL(url)]?.isEmpty == false
    }

    func canWrite(_ owner: UUID, at url: URL?) -> Bool {
        guard let url else { return true }
        return owners[WikiLinkResolver.canonicalURL(url)]?.first == owner
    }
}

struct DocumentWorkspace: View {
    @Binding var document: MarkdownDocument
    let fileURL: URL?
    var savedText: String? = nil
    var externalConflictDiskText: String? = nil
    var onNewDocument: (() -> Void)? = nil
    var onOpenDocument: (() -> Void)? = nil
    var recentFiles: RecentFilesMenu? = nil
    var onSaveDocument: (() -> Void)? = nil
    var onExternalReload: ((String) -> Void)? = nil
    var onExternalConflictChange: ((Bool) -> Void)? = nil
    var onKeepLocalEdits: ((String) -> Void)? = nil
    var startsBlank = false

    @State private var owner = UUID()

    var body: some View {
        ContentView(
            document: $document,
            fileURL: fileURL,
            isEditable: DocumentEditors.shared.canWrite(owner, at: fileURL),
            startsBlank: startsBlank,
            savedText: savedText,
            externalConflictDiskText: externalConflictDiskText,
            onNewDocument: onNewDocument,
            onOpenDocument: onOpenDocument,
            recentFiles: recentFiles,
            onSaveDocument: onSaveDocument,
            onExternalReload: onExternalReload,
            onExternalConflictChange: onExternalConflictChange,
            onKeepLocalEdits: onKeepLocalEdits
        )
            .onChange(of: fileURL, initial: true) { _, url in
                DocumentEditors.shared.unregister(owner)
                if let url { DocumentEditors.shared.register(owner, at: url) }
            }
            .onDisappear { DocumentEditors.shared.unregister(owner) }
    }
}

struct WikiPreview: View {
    let text: String
    let fileURL: URL?

    #if os(macOS)
    @Environment(\.openDocument) private var openDocument
    #else
    @State private var sibling: OpenMarkdownSibling?
    @State private var requestedFolderFor: String?
    @State private var pickingFolder = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opening = false
    @State private var error: String?

    var body: some View {
        let preview = rendered()
        Text(preview.text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                if opening {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Opening…")
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .shaleGlassSurface(in: Capsule())
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .identity : .opacity)
                    .accessibilityIdentifier("shale.wikiPreview.openingIndicator")
                    .accessibilityLabel("Opening linked document")
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: opening)
            .environment(\.openURL, OpenURLAction { url in
                guard let target = preview.links[url] else { return .systemAction }
                beginOpening(target)
                return .handled
            })
            .alert("Wiki Link", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                #if os(iOS)
                if requestedFolderFor != nil {
                    Button("Choose Containing Folder") { pickingFolder = true }
                        .accessibilityIdentifier("shale.wikiPreview.chooseFolderButton")
                }
                #endif
                Button("OK", role: .cancel) {
                    #if os(iOS)
                    requestedFolderFor = nil
                    #endif
                }
            } message: {
                Text(error ?? "")
            }
            #if os(iOS)
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                guard let target = requestedFolderFor else { return }
                requestedFolderFor = nil
                switch result {
                case .success(let url):
                    beginOpening(target, folder: url)
                case .failure(let failure):
                    error = failure.localizedDescription
                }
            }
            .sheet(item: $sibling) { active in
                SiblingWorkspace(sibling: active) { sibling = nil }
                    .interactiveDismissDisabled()
            }
            #endif
    }

    private func rendered() -> (text: AttributedString, links: [URL: String]) {
        guard text.utf8.contains(UInt8(ascii: "[")) else {
            let plain = try? AttributedString(
                markdown: text,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
            return (plain ?? AttributedString(text), [:])
        }
        let tokens = WikiLink.parse(text)
        guard !tokens.isEmpty else {
            let plain = try? AttributedString(
                markdown: text,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
            return (plain ?? AttributedString(text), [:])
        }

        var links: [URL: String] = Dictionary(minimumCapacity: tokens.count)
        let markdown = NSMutableString(string: text)
        for (index, token) in tokens.enumerated().reversed() {
            guard let url = URL(string: "shale-preview://wiki/\(index)") else { continue }
            links[url] = token.target
            let escaped = Self.escapeMarkdownLinkLabel(token.target)
            markdown.replaceCharacters(in: token.range, with: "[\(escaped)](\(url.absoluteString))")
        }
        let rendered = try? AttributedString(
            markdown: markdown as String,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
        return (rendered ?? AttributedString(text), links)
    }

    /// Escapes ASCII punctuation for Markdown link labels in a single pass, returning `target` unchanged when none is present.
    private static func escapeMarkdownLinkLabel(_ target: String) -> String {
        var needsEscape = false
        for character in target where character.isASCII && character.isPunctuation {
            needsEscape = true
            break
        }
        guard needsEscape else { return target }
        var output = ""
        output.reserveCapacity(target.utf8.count + 8)
        for character in target {
            if character.isASCII && character.isPunctuation {
                output.append("\\")
            }
            output.append(character)
        }
        return output
    }

    private func beginOpening(_ token: String, folder: URL? = nil) {
        guard !opening else { return }
        opening = true
        Task { @MainActor in
            defer { opening = false }
            #if os(iOS)
            let scope = folder.map(FileAccessScope.init)
            #endif
            switch WikiLinkResolver.resolve(token, from: fileURL, folder: folder) {
            case .found(let url):
                guard !DocumentEditors.shared.isOpen(url) else {
                    error = "This document is already open."
                    return
                }
                #if os(macOS)
                let owner = UUID()
                DocumentEditors.shared.register(owner, at: url)
                defer { DocumentEditors.shared.unregister(owner) }
                do {
                    try await openDocument(at: url)
                } catch let failure {
                    error = failure.localizedDescription
                }
                #else
                let active = OpenMarkdownSibling(url: url, scope: scope)
                DocumentEditors.shared.register(active.id, at: url)
                if await active.file.openForEditing() {
                    active.document = active.file.markdown
                    sibling = active
                } else {
                    DocumentEditors.shared.unregister(active.id)
                    explainAccessFailure(token, using: folder)
                }
                #endif
            case .unsaved:
                error = "Save this document before opening a sibling link."
            case .invalid:
                error = "Use a Markdown filename from this document’s folder."
            case .missing:
                error = "No sibling Markdown file matches “\(token)”."
            case .ambiguous:
                error = "More than one file matches “\(token)”. Include the Markdown extension."
            case .inaccessible:
                explainAccessFailure(token, using: folder)
            }
        }
    }

    private func explainAccessFailure(_ token: String, using folder: URL?) {
        #if os(iOS)
        requestedFolderFor = folder == nil ? token : nil
        #endif
        error = folder == nil
            ? "Shale couldn’t access this sibling Markdown file."
            : "Shale couldn’t access the file from the selected folder. Choose the folder containing the current document."
    }
}

#if os(iOS)
@MainActor @Observable
private final class OpenMarkdownSibling: Identifiable {
    let id = UUID()
    let file: MarkdownFile
    private let scope: FileAccessScope?
    var document = MarkdownDocument() {
        didSet {
            if !document.text.utf16.elementsEqual(file.markdown.text.utf16) { file.markdown = document }
        }
    }

    init(url: URL, scope: FileAccessScope?) {
        self.scope = scope
        file = MarkdownFile(fileURL: url)
    }
}

private struct SiblingWorkspace: View {
    let sibling: OpenMarkdownSibling
    let didClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var closing = false
    @State private var saveFailed = false
    @State private var conflictUnresolved = false

    var body: some View {
        NavigationStack {
            ContentView(
                document: Binding(get: { sibling.document }, set: { sibling.document = $0 }),
                fileURL: sibling.file.fileURL,
                isEditable: !closing,
                showsOutline: false,
                onExternalConflictChange: { sibling.file.isAutosaveSuspended = $0 }
            )
            .disabled(closing)
            .navigationTitle(sibling.file.fileURL.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                #if compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark", action: saveAndClose)
                            .disabled(closing)
                            .accessibilityIdentifier("shale.wikiPreview.doneButton")
                            .accessibilityLabel("Done")
                            .accessibilityHint("Save changes and close this sibling document")
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: saveAndClose)
                            .disabled(closing)
                            .accessibilityIdentifier("shale.wikiPreview.doneButton")
                            .accessibilityLabel("Done")
                            .accessibilityHint("Save changes and close this sibling document")
                    }
                }
                #else
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: saveAndClose)
                        .disabled(closing)
                        .accessibilityIdentifier("shale.wikiPreview.doneButton")
                        .accessibilityLabel("Done")
                        .accessibilityHint("Save changes and close this sibling document")
                }
                #endif
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: closing)
        .alert("Couldn’t Save", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your changes are still in the editor. Select Done to try saving again.")
        }
        .alert("File Changed on Disk", isPresented: $conflictUnresolved) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose which version to keep from the warning menu in the toolbar, then select Done.")
        }
    }

    private func saveAndClose() {
        // Suspended means an external change is unresolved, and closing would overwrite it.
        guard !sibling.file.isAutosaveSuspended else {
            conflictUnresolved = true
            return
        }
        closing = true
        Task { @MainActor in
            defer { closing = false }
            if await sibling.file.saveAndClose() {
                DocumentEditors.shared.unregister(sibling.id)
                didClose()
            } else {
                saveFailed = true
            }
        }
    }
}
#endif
