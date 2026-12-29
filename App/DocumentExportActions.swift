import ShaleCore
import SwiftUI

struct DocumentActionButtonsView: View {
    let onSelect: (DocumentAction) -> Void

    var body: some View {
        ForEach(DocumentAction.allCases, id: \.self) { action in
            if action == .copyFormatted { Divider() }
            Button(action.title) { onSelect(action) }
        }
    }
}

@MainActor
enum DocumentExportCoordinator {
    static func perform(
        _ action: DocumentAction,
        markdown: String,
        fileURL: URL?,
        runAfterFind: (@escaping () -> Void) -> Void,
        setRendering: @escaping (Bool) -> Void,
        onShare: @escaping (DocumentExport) -> Void,
        onExport: @escaping (DocumentExport) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        let snapshot = MarkdownExportSnapshot(markdown: markdown, fileURL: fileURL)
        switch action {
        case .copyMarkdown:
            DocumentClipboard.write(text: snapshot.markdown)
        case .copyFormatted:
            do {
                let text = try MarkdownRichTextRenderer.render(MarkdownExportDocument(snapshot: snapshot))
                DocumentClipboard.write(text: text.plainText, rtf: text.rtf)
            } catch {
                onError(error)
            }
        case .print:
            runAfterFind {
                render(
                    snapshot,
                    as: .pdf,
                    share: true,
                    printing: true,
                    setRendering: setRendering,
                    onShare: onShare,
                    onExport: onExport,
                    onError: onError
                )
            }
        case .savePDF, .sharePDF:
            runAfterFind {
                render(
                    snapshot,
                    as: .pdf,
                    share: action == .sharePDF,
                    setRendering: setRendering,
                    onShare: onShare,
                    onExport: onExport,
                    onError: onError
                )
            }
        case .saveHTML, .shareHTML:
            runAfterFind {
                render(
                    snapshot,
                    as: .html,
                    share: action == .shareHTML,
                    setRendering: setRendering,
                    onShare: onShare,
                    onExport: onExport,
                    onError: onError
                )
            }
        }
    }

    static func render(
        _ snapshot: MarkdownExportSnapshot,
        as format: DocumentExportFormat,
        share: Bool,
        printing: Bool = false,
        setRendering: @escaping (Bool) -> Void,
        onShare: @escaping (DocumentExport) -> Void,
        onExport: @escaping (DocumentExport) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        setRendering(true)
        Task {
            defer { setRendering(false) }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try format.render(MarkdownExportDocument(snapshot: snapshot))
                }.value
                let result = DocumentExport(
                    data: data, format: format, basename: snapshot.basename, isForPrinting: printing
                )
                if share {
                    onShare(result)
                } else {
                    onExport(result)
                }
            } catch {
                onError(error)
            }
        }
    }

    static func userFacingErrorMessage(for error: Error) -> String? {
        if (error as NSError).code == NSUserCancelledError, (error as NSError).domain == NSCocoaErrorDomain {
            return nil
        }
        return error.localizedDescription
    }
}
