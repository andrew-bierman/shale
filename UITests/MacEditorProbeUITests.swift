#if os(macOS)
import XCTest

/// Temporary probes for issue #82: which configuration lets a macOS editor take a click and typing
/// without the app locking up. Each probe launches with a different `SHALE_PROBE` flag.
final class MacEditorProbeUITests: XCTestCase {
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
    private func probe(mode: String, flags: String) throws {
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        let configURL = dir.appendingPathComponent("config.json")
        try Data("# Probe Fixture\n\nAlpha line.\n".utf8).write(to: fixtureURL, options: .atomic)
        try Data("{\"defaultViewMode\":\"\(mode)\"}".utf8).write(to: configURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configURL.path
        app.launchEnvironment["SHALE_PROBE"] = flags
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "An editor should be visible in \(mode) mode.")
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, (editor.value as? String)?.contains("Alpha line.") != true {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual((editor.value as? String)?.contains("Alpha line."), true, "The fixture should load.")

        editor.click()
        app.typeText("zq")
        let typed = Date().addingTimeInterval(15)
        while Date() < typed, (editor.value as? String)?.contains("zq") != true {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(
            (editor.value as? String)?.contains("zq"), true,
            "PROBE mode=\(mode) flags=[\(flags)]: typed text should appear."
        )
        app.terminate()
    }

    @MainActor func testProbe1EditBaseline() throws { try probe(mode: "Edit", flags: "") }
    @MainActor func testProbe2InlineBaseline() throws { try probe(mode: "Inline", flags: "") }
    @MainActor func testProbe3InlineNoFocusedValues() throws { try probe(mode: "Inline", flags: "noFocusedValues") }
    @MainActor func testProbe4InlineGuardSetters() throws { try probe(mode: "Inline", flags: "guardSetters") }
    @MainActor func testProbe5InlineNoFindForm() throws { try probe(mode: "Inline", flags: "noFindForm") }
    @MainActor func testProbe6EditNoFocusedValues() throws { try probe(mode: "Edit", flags: "noFocusedValues") }
}
#endif
