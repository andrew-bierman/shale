import AppKit
import XCTest

/// The real Quick Look controller, given real files.
@MainActor
final class PreviewViewControllerTests: XCTestCase {
    private var directory: URL?

    override func setUp() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/shale/ql-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
    }

    override func tearDown() async throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = try XCTUnwrap(directory).appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func hostWindow(showing controller: NSViewController) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 1200),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.orderFrontRegardless()
        return window
    }

    /// Every label and value in the accessibility tree under `element`.
    private func accessibilityTexts(_ element: Any, depth: Int = 0) -> [String] {
        guard depth < 60, let object = element as? NSObject else { return [] }
        func read(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector) else { return nil }
            return object.perform(selector)?.takeUnretainedValue()
        }
        var texts = ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"]
            .compactMap { read($0) as? String }
        for child in read("accessibilityChildren") as? [Any] ?? [] {
            texts += accessibilityTexts(child, depth: depth + 1)
        }
        return texts
    }

    func testFixtureShowsItsHeadingAndTable() async throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/fixtures/e2e-fixture.md")
        let controller = PreviewViewController()
        let window = hostWindow(showing: controller)
        defer { window.close() }
        // SwiftUI builds its accessibility tree only once something asks for it.
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface"
        )

        try await controller.preparePreviewOfFile(at: fixture)

        var shown = ""
        let deadline = Date().addingTimeInterval(20)
        repeat {
            controller.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            shown = accessibilityTexts(controller.view).joined(separator: "\n")
        } while !(shown.contains("Feature Matrix") && shown.contains("Quick Look")) && Date() < deadline
        XCTAssertTrue(shown.contains("Shale E2E Fixture"), "The heading should be readable: \(shown)")
        XCTAssertTrue(shown.contains("Capability"), "The table header should be readable: \(shown)")
        XCTAssertTrue(shown.contains("Thumbnail & Preview"), "The table cells should be readable: \(shown)")
    }

    func testAwkwardFilesAllFinishInTime() async throws {
        let controller = PreviewViewController()
        let window = hostWindow(showing: controller)
        defer { window.close() }
        let large = String(repeating: "A line of ordinary text.\n", count: 220_000)
        let cases: [(name: String, data: Data, expected: String, notice: String?)] = [
            ("latin1.md", Data([0x43, 0x61, 0x66, 0xE9]), "Caf", "not valid UTF-8"),
            ("bom.md", Data([0xEF, 0xBB, 0xBF]) + Data("# Marked".utf8), "# Marked", nil),
            ("empty.md", Data(), "", nil),
            ("large.md", Data(large.utf8), "A line of ordinary text.", "Only the first part")
        ]
        for item in cases {
            let url = try file(item.name, item.data)
            let start = Date()
            try await controller.preparePreviewOfFile(at: url)
            controller.view.layoutSubtreeIfNeeded()
            XCTAssertLessThan(Date().timeIntervalSince(start), 10, "\(item.name) took too long.")
            let shown = controller.shownMarkdown
            if let notice = item.notice {
                XCTAssertTrue(shown.contains(notice), "\(item.name) should say what changed.")
                XCTAssertTrue(shown.contains(item.expected), "\(item.name) should show its text.")
            } else {
                XCTAssertEqual(shown, item.expected, item.name)
            }
        }
        XCTAssertLessThan(controller.shownMarkdown.utf8.count, PreviewViewController.byteLimit + 200)
        XCTAssertTrue(controller.shownMarkdown.hasSuffix("A line of ordinary text.\n"), "Cut at a line break.")
    }

    func testALargeFileIsNeverCutInsideACharacter() async throws {
        let controller = PreviewViewController()
        let oneLine = "a" + String(repeating: "é", count: 100_000)
        try await controller.preparePreviewOfFile(at: try file("oneline.md", Data(oneLine.utf8)))
        XCTAssertTrue(controller.shownMarkdown.hasSuffix("éé"), "The text is still read as UTF-8.")
        XCTAssertFalse(controller.shownMarkdown.contains("not valid UTF-8"))

        // Two bytes of byte order mark, then four to a character: the limit falls inside a pair.
        let wide = String(repeating: "🪶", count: 40_000)
        for (mark, encoding) in [([0xFF, 0xFE], String.Encoding.utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian)] {
            let data = Data(mark.map { UInt8($0) }) + (try XCTUnwrap(wide.data(using: encoding)))
            try await controller.preparePreviewOfFile(at: try file("wide.md", data))
            XCTAssertTrue(controller.shownMarkdown.hasSuffix("🪶🪶"), "The text is still read as UTF-16.")
            XCTAssertFalse(controller.shownMarkdown.contains("not valid UTF-8"))
        }
    }

    func testASecondFileReplacesTheFirstPreview() async throws {
        let controller = PreviewViewController()
        try await controller.preparePreviewOfFile(at: try file("first.md", Data("# First".utf8)))
        try await controller.preparePreviewOfFile(at: try file("second.md", Data("# Second".utf8)))

        XCTAssertEqual(controller.shownMarkdown, "# Second")
        XCTAssertEqual(controller.view.subviews.count, 1)
        XCTAssertEqual(controller.children.count, 1)
    }
}
