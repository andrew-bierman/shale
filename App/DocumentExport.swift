import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import ShaleCore
import MermaidRender
import PDFKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum DocumentExportFormat: Sendable {
    case pdf
    case html

    var contentType: UTType { self == .pdf ? .pdf : .html }
    var fileExtension: String { self == .pdf ? "pdf" : "html" }

    func render(_ document: MarkdownExportDocument) throws -> Data {
        switch self {
        case .pdf: try MarkdownPDFRenderer.render(document, figures: Self.figures(for: document))
        case .html: MarkdownHTMLRenderer.render(document)
        }
    }

    /// The document's diagrams drawn light, for white paper. One that cannot be drawn has no entry.
    private static func figures(for document: MarkdownExportDocument) -> [String: Data] {
        document.mermaidSources.reduce(into: [:]) { figures, source in
            figures[source] = MermaidRenderer.pdfData(source: source, theme: DiagramTheme(prefersDark: false))
        }
    }
}

/// Opens the system print screen, from the window that asked, on the same pages a PDF export holds.
@MainActor
enum DocumentPrinter {
    #if os(macOS)
    static func present(_ data: Data, title: String, in window: NSWindow) throws {
        let info = NSPrintInfo.shared
        guard let document = PDFDocument(data: data),
              let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)
        else { throw CocoaError(.fileReadCorruptFile) }
        operation.jobTitle = title
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
    #else
    static func present(_ data: Data, title: String, from view: UIView) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = data
        if UIDevice.current.userInterfaceIdiom == .pad {
            // iPad anchors the print screen to a place.
            controller.present(from: view.bounds, in: view, animated: true)
        } else {
            controller.present(animated: true)
        }
    }
    #endif
}

struct DocumentExport: Transferable {
    let data: Data
    let format: DocumentExportFormat
    let basename: String
    /// Send these pages to the printer instead of the share sheet.
    var isForPrinting = false

    var filename: String { "\(basename).\(format.fileExtension)" }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .exportingCondition { $0.format == .pdf }
        DataRepresentation(exportedContentType: .html) { $0.data }
            .exportingCondition { $0.format == .html }
    }
}

enum DocumentClipboard {
    @MainActor
    static func write(text: String, rtf: Data? = nil) {
        #if os(macOS)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let rtf { item.setData(rtf, forType: .rtf) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        #else
        var item: [String: Any] = [UTType.utf8PlainText.identifier: text]
        if let rtf { item[UTType.rtf.identifier] = rtf }
        UIPasteboard.general.items = [item]
        #endif
    }
}

final class DocumentShareFile {
    private let directory: URL
    let url: URL

    init(data: Data, filename: String) throws {
        guard !filename.isEmpty,
              filename != ".",
              filename != "..",
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(":"),
              !filename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let directory = URL.cachesDirectory
            .appending(path: "ShaleShare", directoryHint: .isDirectory)
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let candidateURL = directory.appending(path: filename, directoryHint: .notDirectory)
        guard candidateURL.standardizedFileURL.deletingLastPathComponent() == directory.standardizedFileURL else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        self.url = candidateURL
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            remove()
            throw error
        }
    }

    deinit { remove() }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

#if os(macOS)
struct DocumentShareAnchor: NSViewRepresentable {
    let export: DocumentExport?
    let onCompletion: (Error?) -> Void

    func makeNSView(context: Context) -> NSView { NSView() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        guard let export, coordinator.onCompletion == nil else { return }
        coordinator.onCompletion = onCompletion
        DispatchQueue.main.async { [weak view] in
            coordinator.present(export, from: view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency NSSharingServicePickerDelegate, NSSharingServiceDelegate {
        private var file: DocumentShareFile?
        var onCompletion: ((Error?) -> Void)?
        private var picker: NSSharingServicePicker?
        private var service: NSSharingService?
        // A sharing service can finish after SwiftUI removes the anchor view.
        private var activeTransfer: Coordinator?

        func present(_ export: DocumentExport, from view: NSView?) {
            guard let view, let window = view.window, window.isVisible else {
                finish(nil)
                return
            }
            do {
                if export.isForPrinting {
                    try DocumentPrinter.present(export.data, title: export.basename, in: window)
                    finish(nil)
                    return
                }
                let file = try DocumentShareFile(data: export.data, filename: export.filename)
                self.file = file
                let picker = NSSharingServicePicker(items: [file.url])
                self.picker = picker
                picker.delegate = self
                activeTransfer = self
                picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
            } catch {
                finish(error)
            }
        }

        func sharingServicePicker(
            _ sharingServicePicker: NSSharingServicePicker,
            delegateFor sharingService: NSSharingService
        ) -> (any NSSharingServiceDelegate)? {
            self.service = sharingService
            return self
        }

        func sharingServicePicker(
            _ sharingServicePicker: NSSharingServicePicker,
            didChoose service: NSSharingService?
        ) {
            if service == nil { finish(nil) }
        }

        func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
            finish(nil)
        }

        func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
            finish(error)
        }

        private func finish(_ error: Error?) {
            file?.remove()
            file = nil
            picker = nil
            service = nil
            let completion = onCompletion
            onCompletion = nil
            activeTransfer = nil
            completion?(error)
        }
    }
}
#else
struct DocumentShareAnchor: UIViewControllerRepresentable {
    let export: DocumentExport?
    let onCompletion: (Error?) -> Void

    func makeUIViewController(context: Context) -> Anchor { Anchor() }

    func updateUIViewController(_ anchor: Anchor, context: Context) {
        guard let export, !anchor.isSharing else { return }
        anchor.isSharing = true
        DispatchQueue.main.async { [weak anchor] in
            anchor?.presentShare(export, onCompletion: onCompletion)
        }
    }

    final class Anchor: UIViewController {
        var isSharing = false

        func presentShare(_ export: DocumentExport, onCompletion: @escaping (Error?) -> Void) {
            guard viewIfLoaded?.window != nil, !isBeingDismissed else {
                isSharing = false
                onCompletion(nil)
                return
            }
            guard presentedViewController == nil else {
                isSharing = false
                onCompletion(CocoaError(.fileWriteUnknown))
                return
            }
            if export.isForPrinting {
                DocumentPrinter.present(export.data, title: export.basename, from: view)
                isSharing = false
                onCompletion(nil)
                return
            }
            do {
                let file = try DocumentShareFile(data: export.data, filename: export.filename)
                let activity = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
                activity.popoverPresentationController?.sourceView = view
                activity.popoverPresentationController?.sourceRect = view.bounds
                activity.completionWithItemsHandler = { [weak self] _, _, _, error in
                    file.remove()
                    self?.isSharing = false
                    onCompletion(error)
                }
                present(activity, animated: true)
            } catch {
                isSharing = false
                onCompletion(error)
            }
        }
    }
}
#endif
