import SwiftUI
import UniformTypeIdentifiers
import ShaleCore

/// Tracks document identities only while an editor is visible or a sibling is opening.
@MainActor @Observable
final class DocumentEditors {
    static let shared = DocumentEditors()

    private var owners: [URL: [UUID]] = [:]

    func register(_ owner: UUID, at url: URL) {
        let key = WikiLinkResolver.canonicalURL(url)
        if !owners[key, default: []].contains(owner) { owners[key, default: []].append(owner) }
    }

    func unregister(_ owner: UUID) {
        for key in Array(owners.keys) {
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
    var onNewDocument: (() -> Void)? = nil
    var onOpenDocument: (() -> Void)? = nil

    @State private var owner = UUID()

    var body: some View {
        ContentView(
            document: $document,
            fileURL: fileURL,
            isEditable: DocumentEditors.shared.canWrite(owner, at: fileURL),
            onNewDocument: onNewDocument,
            onOpenDocument: onOpenDocument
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
    @State private var opening = false
    @State private var error: String?

    var body: some View {
        let preview = rendered()
        Text(preview.text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                guard let target = preview.links[url] else { return .systemAction }
                beginOpening(target)
                return .handled
            })
            .alert("Wiki Link", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                #if os(iOS)
                if requestedFolderFor != nil {
                    Button("Choose Containing Folder") { pickingFolder = true }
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
        var links: [URL: String] = [:]
        let markdown = NSMutableString(string: text)
        for token in WikiLink.parse(text).reversed() {
            let id = UUID().uuidString
            guard let url = URL(string: "shale-preview://wiki/\(id)") else { continue }
            links[url] = token.target
            let escaped = token.target.map { character in
                character.isASCII && character.isPunctuation ? "\\" + String(character) : String(character)
            }.joined()
            markdown.replaceCharacters(in: token.range, with: "[\(escaped)](\(url.absoluteString))")
        }
        let rendered = try? AttributedString(
            markdown: markdown as String,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
        return (rendered ?? AttributedString(text), links)
    }

    private func beginOpening(_ token: String, folder: URL? = nil) {
        guard !opening else { return }
        opening = true
        Task { @MainActor in
            defer { opening = false }
            let scope = folder.map(FolderScope.init)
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

private final class FolderScope {
    let url: URL
    private let didStartAccess: Bool

    init(_ url: URL) {
        self.url = url
        didStartAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStartAccess { url.stopAccessingSecurityScopedResource() }
    }
}

#if os(iOS)
import UIKit
import os

private final class SiblingMarkdownFile: UIDocument {
    // UIDocument loads and serializes on its coordinated I/O queue.
    private let contents = OSAllocatedUnfairLock(initialState: MarkdownDocument())

    var markdown: MarkdownDocument {
        get { contents.withLock { $0 } }
        set {
            contents.withLock { $0 = newValue }
            updateChangeCount(.done)
        }
    }

    @MainActor
    func openForEditing() async -> Bool {
        await withCheckedContinuation { continuation in
            open(completionHandler: { continuation.resume(returning: $0) })
        }
    }

    @MainActor
    func saveAndClose() async -> Bool {
        await withCheckedContinuation { continuation in
            close(completionHandler: { continuation.resume(returning: $0) })
        }
    }

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard let data = contents as? Data else { throw CocoaError(.fileReadCorruptFile) }
        let document = try MarkdownDocument(utf8Data: data)
        self.contents.withLock { $0 = document }
    }

    override func contents(forType typeName: String) throws -> Any {
        contents.withLock { $0.utf8Data }
    }
}

@MainActor @Observable
private final class OpenMarkdownSibling: Identifiable {
    let id = UUID()
    let file: SiblingMarkdownFile
    private let scope: FolderScope?
    var document = MarkdownDocument() {
        didSet {
            if !document.text.utf16.elementsEqual(file.markdown.text.utf16) { file.markdown = document }
        }
    }

    init(url: URL, scope: FolderScope?) {
        self.scope = scope
        file = SiblingMarkdownFile(fileURL: url)
    }
}

private struct SiblingWorkspace: View {
    let sibling: OpenMarkdownSibling
    let didClose: () -> Void

    @State private var closing = false
    @State private var saveFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Done") {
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
                .disabled(closing)
            }
            .padding(12)
            ContentView(
                document: Binding(get: { sibling.document }, set: { sibling.document = $0 }),
                fileURL: sibling.file.fileURL,
                isEditable: !closing,
                showsOutline: false
            )
            .disabled(closing)
        }
        .alert("Couldn’t Save", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your changes are still in the editor. Select Done to try saving again.")
        }
    }
}
#endif
