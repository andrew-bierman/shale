import Cocoa
import Quartz
import SwiftUI
import ShaleCore

@MainActor
private final class AdaptivePreviewRootView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyAdaptiveBackground()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        applyAdaptiveBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAdaptiveBackground()
    }

    override func layout() {
        super.layout()
        applyAdaptiveBackground()
    }

    private func applyAdaptiveBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        }
    }
}

@MainActor
final class PreviewViewController: NSViewController, QLPreviewingController {
    /// How much of a file is shown. More than this would make Finder wait on synchronous SwiftUI layout.
    nonisolated static let byteLimit = 128 * 1024

    struct PreparedPreview: Equatable, Sendable {
        let markdown: String
        let wasTruncated: Bool
        let isLossyEncoding: Bool
        let fileByteCount: Int?
    }

    private var hostingController: NSHostingController<OutlinePreview>?
    /// The text behind the preview on screen, notices included.
    private(set) var shownMarkdown = ""
    /// Whether the most recently prepared file exceeded `byteLimit` and was truncated.
    private(set) var wasTruncated = false

    override func loadView() {
        view = AdaptivePreviewRootView(frame: NSRect(x: 0, y: 0, width: 720, height: 640))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let prepared = try Self.prepareMarkdown(of: url)
        shownMarkdown = prepared.markdown
        wasTruncated = prepared.wasTruncated
        let headings = OutlineParser.parse(prepared.markdown)
        let previewStyle = Self.resolvePreviewStyle(configData: Self.loadUserConfigData())
        let preview = OutlinePreview(
            markdown: prepared.markdown,
            headings: headings,
            token: nil,
            fontSize: 14,
            previewStyle: previewStyle,
            contentPadding: 24,
            maxReadingWidth: nil,
            isEditable: false,
            repairStreamingMarkdown: prepared.wasTruncated,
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

    /// Resolves the Quick Look preview style preset from optional `config.json` bytes.
    nonisolated static func resolvePreviewStyle(configData: Data?) -> PreviewStylePreset {
        guard let configData,
              let config = try? ShaleConfig.decode(configData) else {
            return .gitHub
        }
        return PreviewStylePreset(rawValue: config.sanitized().previewStyle) ?? .gitHub
    }

    private nonisolated static func loadUserConfigData() -> Data? {
        let configURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/shale/config.json")
        return try? Data(contentsOf: configURL)
    }

    /// The file's text, or as much of it as can be shown, with notices and truncation metadata.
    nonisolated static func prepareMarkdown(of url: URL) throws -> PreparedPreview {
        let fileByteCount = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = try handle.read(upToCount: byteLimit + 1) ?? Data()
        var notices: [String] = []
        var truncated = false
        // A UTF-16 file says so with its byte order mark and reads correctly.
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if data.count > byteLimit {
            data = cut(data, isUTF16: isUTF16)
            truncated = true
            notices.append("Only the first part of this large file is shown.")
        }

        let decoded = MarkdownText.decodeForDisplayWithValidity(data)
        let lossy = !isUTF16 && !decoded.isValidUTF8
        if lossy {
            notices.append("This file is not valid UTF-8, so some characters may look wrong.")
        }
        let markdown = notices.isEmpty ? decoded.text : "*\(notices.joined(separator: " "))*\n\n" + decoded.text
        return PreparedPreview(
            markdown: markdown,
            wasTruncated: truncated,
            isLossyEncoding: lossy,
            fileByteCount: fileByteCount
        )
    }

    /// The first `byteLimit` bytes, cut so that no character is left in halves.
    private nonisolated static func cut(_ data: Data, isUTF16: Bool) -> Data {
        let head = Data(data.prefix(byteLimit))
        if isUTF16 {
            // The limit is even, so only a surrogate pair can be split.
            let highByte = head[head.count - (head[0] == 0xFE ? 2 : 1)]
            return (0xD8...0xDB).contains(highByte) ? Data(head.dropLast(2)) : head
        }
        if let lineBreak = head.lastIndex(of: UInt8(ascii: "\n")) {
            return Data(head.prefix(through: lineBreak))
        }
        // One very long line: drop the bytes of a character the limit fell inside in O(1).
        return MarkdownText.trimIncompleteTrailingUTF8(head)
    }
}
