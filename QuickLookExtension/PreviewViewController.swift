import Cocoa
import Quartz
import SwiftUI
import ShaleCore

@MainActor
final class PreviewViewController: NSViewController, QLPreviewingController {
    private var hostingController: NSHostingController<OutlinePreview>?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let markdown = MarkdownText.decodeForDisplay(try Data(contentsOf: url))
        let headings = OutlineParser.parse(markdown)
        let preview = OutlinePreview(
            markdown: markdown,
            headings: headings,
            token: nil,
            fontSize: 14,
            previewStyle: .gitHub,
            contentPadding: 24,
            maxReadingWidth: nil,
            isEditable: false,
            toggleTask: { _ in },
            reveal: { _, _ in }
        )

        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()

        let hosting = NSHostingController(rootView: preview)
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hostingController = hosting
    }
}
