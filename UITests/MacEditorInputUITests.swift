#if os(macOS)
import XCTest

/// A macOS editor must take a click and typing without the app locking up (issue #82).
///
/// Before the fix, the first click or key press in any editor started a SwiftUI update loop that
/// never ended: the app stopped answering and its memory grew until it was killed.
final class MacEditorInputUITests: XCTestCase {
    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/shale/e2e-tests", isDirectory: true)
        let dir = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        testDirectory = dir
    }

    override func tearDownWithError() throws {
        if let testDirectory { try? FileManager.default.removeItem(at: testDirectory) }
        testDirectory = nil
    }

    @MainActor
    private func waitForCondition(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    /// Opens the fixture in `mode`, clicks in the editor, types, saves, and checks the file.
    @MainActor
    private func clickTypeAndSave(mode: String) throws {
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        let configURL = dir.appendingPathComponent("config.json")
        try Data("# Input Fixture\n\nAlpha line.\n".utf8).write(to: fixtureURL, options: .atomic)
        try Data("{\"defaultViewMode\":\"\(mode)\"}".utf8).write(to: configURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configURL.path
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "Shale should launch into the foreground.")

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "An editor should be visible in \(mode) mode.")
        XCTAssertTrue(
            waitForCondition(timeout: 15) { (editor.value as? String)?.contains("Alpha line.") == true },
            "The fixture should load into the \(mode) editor."
        )

        editor.click()
        app.typeText("zq")
        XCTAssertTrue(
            waitForCondition(timeout: 15) { (editor.value as? String)?.contains("zq") == true },
            "Typed text should appear in the \(mode) editor."
        )

        // The menu commands still reach the window: they read the same focused values the fix moved.
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(
            waitForCondition(timeout: 15) {
                ((try? String(contentsOf: fixtureURL, encoding: .utf8)) ?? "").contains("zq")
            },
            "Cmd-S should save the typed text to the file."
        )
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(
            app.descendants(matching: .any)["shale.previewPane"].waitForExistence(timeout: 10),
            "Cmd-1 should switch to Preview."
        )
        XCTAssertEqual(app.state, .runningForeground)
        app.terminate()
    }

    @MainActor func testEditModeTakesClickAndTyping() throws { try clickTypeAndSave(mode: "Edit") }
    @MainActor func testInlineModeTakesClickAndTyping() throws { try clickTypeAndSave(mode: "Inline") }
}
#endif
