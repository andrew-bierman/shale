#if os(macOS)
import XCTest

/// Undo in the inline editor after the file is replaced from outside the app.
///
/// Not run in CI. On the GitHub macOS runner the app stops responding in Inline mode as soon as the
/// editor takes a click or a key press (an endless SwiftUI layout pass on the main thread), so this
/// test has never reached its undo steps. Run it on a Mac.
final class MacInlineUndoUITests: XCTestCase {
    private static let originalText = "# Undo Fixture\n\nAlpha line.\n"
    /// Shorter than the original, so a typing undo entry recorded against the old buffer
    /// points past the end of this one.
    private static let externalText = "# Reloaded\n"
    private static let marker = "zqxj"

    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/shale/e2e-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        testDirectory = dir
    }

    override func tearDownWithError() throws {
        if let testDirectory {
            try? FileManager.default.removeItem(at: testDirectory)
        }
        testDirectory = nil
    }

    @MainActor
    private func waitForCondition(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    @MainActor
    private func launchInlineEditor() throws -> (app: XCUIApplication, fixtureURL: URL) {
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        let configURL = dir.appendingPathComponent("config.json")
        try Data(Self.originalText.utf8).write(to: fixtureURL, options: .atomic)
        try Data(#"{"defaultViewMode":"Inline"}"#.utf8).write(to: configURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configURL.path
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "Shale should launch into the foreground.")
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), "Expected document window on macOS.")
        return (app, fixtureURL)
    }

    /// The inline editor's text view: by its accessibility label, then by the identifier
    /// SwiftUI puts on the representable, then the only text view the inline mode shows.
    @MainActor
    private func inlineTextView(in app: XCUIApplication) -> XCUIElement {
        let labelled = app.textViews["Inline Markdown Editor"].firstMatch
        if labelled.exists { return labelled }
        let identified = app.textViews["shale.inlineEditor"].firstMatch
        if identified.exists { return identified }
        return app.textViews.firstMatch
    }

    @MainActor
    private func inlineEditorIsShowing(in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any)["shale.inlineEditor"].exists
            || app.textViews["Inline Markdown Editor"].exists
    }

    @MainActor
    private func editorText(in app: XCUIApplication) -> String? {
        inlineTextView(in: app).value as? String
    }

    /// Gives the inline editor keyboard focus through the Command Palette's "Focus Editor".
    /// A synthesized click is not used: on the CI runner the text view's mouse-down tracking
    /// never returns and the app stops answering accessibility queries.
    @MainActor
    private func focusInlineEditor(in app: XCUIApplication) {
        app.typeKey("p", modifierFlags: [.command, .shift])
        let query = app.textFields["command-palette-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 10), "Cmd-Shift-P should open the Command Palette.")
        app.typeText("Focus Editor")
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        XCTAssertTrue(
            waitForCondition(timeout: 10) { !query.exists },
            "Choosing Focus Editor should close the Command Palette."
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    private func diskText(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    @MainActor
    func testUndoAfterExternalReloadNeverSplicesStaleRanges() throws {
        let (app, fixtureURL) = try launchInlineEditor()
        let marker = Self.marker
        let externalText = Self.externalText

        if !app.textViews.firstMatch.waitForExistence(timeout: 10) {
            // The configured default mode did not apply; switch with the menu shortcut.
            app.typeKey("4", modifierFlags: .command)
        }
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "Inline editor should be visible.")
        XCTAssertTrue(
            waitForCondition(timeout: 20) { editorText(in: app)?.contains("Alpha line.") == true },
            "The file named by SHALE_OPEN_FILE should load into the inline editor."
        )
        if !inlineEditorIsShowing(in: app) {
            // A text view is showing but it is not the inline editor's.
            app.typeKey("4", modifierFlags: .command)
            XCTAssertTrue(
                waitForCondition(timeout: 20) { inlineEditorIsShowing(in: app) },
                "Cmd-4 should show the inline editor."
            )
        }

        // Type at the end of the document so the text view records typing undo.
        focusInlineEditor(in: app)
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: .command)
        app.typeText(marker)
        XCTAssertTrue(
            waitForCondition(timeout: 20) { editorText(in: app)?.contains(marker) == true },
            "Typed text should appear in the inline editor."
        )
        let typedText = try XCTUnwrap(editorText(in: app))
        XCTAssertEqual(
            typedText.components(separatedBy: marker).count, 2,
            "The marker should have been typed exactly once, got '\(typedText)'."
        )

        // Save, so the document is clean and an external change reloads instead of conflicting.
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(
            waitForCondition(timeout: 20) { diskText(fixtureURL) == typedText },
            "Cmd-S should persist the typed text to fixture.md on disk."
        )
        // Let the file watcher's debounce record the saved text as the disk baseline.
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))

        try Data(externalText.utf8).write(to: fixtureURL, options: .atomic)

        let reloadFromDisk = app.buttons["shale.conflictBanner.reloadFromDisk"]
        let reloaded = waitForCondition(timeout: 20) {
            if editorText(in: app) == externalText { return true }
            // If the watcher had not settled, the same replace is one click away.
            if reloadFromDisk.exists { reloadFromDisk.click() }
            return false
        }
        XCTAssertTrue(reloaded, "The external write should replace the inline editor's text.")

        // Every state undo or redo may legitimately show: the reloaded text, the typed text,
        // or the typed text with the marker partly or wholly undone. Anything else is a
        // stale range applied to the wrong buffer.
        var acceptable: Set<String> = [externalText, typedText]
        for length in 0..<marker.count {
            acceptable.insert(typedText.replacingOccurrences(of: marker, with: String(marker.prefix(length))))
        }

        focusInlineEditor(in: app)
        XCTAssertEqual(editorText(in: app), externalText, "Focusing the editor must not change its text.")

        for attempt in 1...(marker.count + 3) {
            app.typeKey("z", modifierFlags: .command)
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            XCTAssertEqual(app.state, .runningForeground, "Shale should survive undo \(attempt) after a reload.")
            let text = editorText(in: app) ?? "<no value>"
            XCTAssertTrue(
                acceptable.contains(text),
                "Undo \(attempt) after an external reload left a spliced buffer: '\(text)'."
            )
        }

        for attempt in 1...3 {
            app.typeKey("z", modifierFlags: [.command, .shift])
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            XCTAssertEqual(app.state, .runningForeground, "Shale should survive redo \(attempt) after a reload.")
            let text = editorText(in: app) ?? "<no value>"
            XCTAssertTrue(
                acceptable.contains(text),
                "Redo \(attempt) after an external reload left a spliced buffer: '\(text)'."
            )
        }

        app.terminate()
    }
}
#endif
