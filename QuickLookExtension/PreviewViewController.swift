import Cocoa
import Quartz
import SwiftUI
import ShaleCore

@MainActor
final class PreviewViewController: NSViewController, QLPreviewingController {
    /// How much of a file is shown. More than this would make Finder wait on synchronous SwiftUI layout.
    static let byteLimit = 128 * 1024

    private var hostingController: NSHostingController<OutlinePreview>?
    /// The text behind the preview on screen, notices included.
    private(set) var shownMarkdown = ""

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let markdown = try Self.markdown(of: url)
        shownMarkdown = markdown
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
            repairStreamingMarkdown: false,
            chunksLongMarkdown: true,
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

    /// The file's text, or as much of it as can be shown, with a line saying what was changed.
    private static func markdown(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = try handle.read(upToCount: byteLimit + 1) ?? Data()
        var notices: [String] = []
        if data.count > byteLimit {
            data = data.prefix(byteLimit)
            if let lineBreak = data.lastIndex(of: UInt8(ascii: "\n")) {
                data = data.prefix(through: lineBreak)
            }
            notices.append("Only the first part of this large file is shown.")
        }

        var text: String
        switch SaveDiskState.decoding(data) {
        case .text(let decoded):
            text = decoded
        case .undecodable(let lossy):
            text = lossy
            notices.append("This file is not valid UTF-8, so some characters may look wrong.")
        case .missing, .unverifiable:
            text = ""
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard !notices.isEmpty else { return text }
        return "*\(notices.joined(separator: " "))*\n\n" + text
    }
}
