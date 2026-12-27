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
        // A UTF-16 file says so with its byte order mark and reads correctly.
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if data.count > byteLimit {
            data = cut(data, isUTF16: isUTF16)
            notices.append("Only the first part of this large file is shown.")
        }

        let text = MarkdownText.decodeForDisplay(data)
        if !isUTF16, MarkdownText.decode(data) == nil {
            notices.append("This file is not valid UTF-8, so some characters may look wrong.")
        }
        guard !notices.isEmpty else { return text }
        return "*\(notices.joined(separator: " "))*\n\n" + text
    }

    /// The first `byteLimit` bytes, cut so that no character is left in halves.
    private static func cut(_ data: Data, isUTF16: Bool) -> Data {
        let head = Data(data.prefix(byteLimit))
        if isUTF16 {
            // The limit is even, so only a surrogate pair can be split.
            let highByte = head[head.count - (head[0] == 0xFE ? 2 : 1)]
            return (0xD8...0xDB).contains(highByte) ? Data(head.dropLast(2)) : head
        }
        if let lineBreak = head.lastIndex(of: UInt8(ascii: "\n")) {
            return Data(head.prefix(through: lineBreak))
        }
        // One very long line: drop the bytes of a character the limit fell inside.
        for count in 0...3 where MarkdownText.decode(Data(head.dropLast(count))) != nil {
            return Data(head.dropLast(count))
        }
        return head
    }
}
