import XCTest

#if os(iOS)
/// A config file that cannot be parsed is left alone, and Settings says why, on iPhone and iPad.
final class IOSConfigStatusUITests: XCTestCase {
    private static let statusIdentifier = "shale.settings.configStatus"
    private static let toggleIdentifier = "shale.settings.autoLinkPastedURLs"
    private static let malformedConfig = Data("{ broken".utf8)

    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let baseCacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseCacheDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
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
    private func waitForCondition(timeout: TimeInterval = 5.0, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    /// Drags a finger up the screen along the column `x`, scrolling whatever is under it toward its end.
    @MainActor
    private func dragUp(in app: XCUIApplication, x: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        let height = app.frame.height
        let start = origin.withOffset(CGVector(dx: x, dy: height * 0.70))
        let end = origin.withOffset(CGVector(dx: x, dy: height * 0.38))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Opens Settings from the More menu: directly when "Settings…" is on screen, otherwise through the
    /// Command Palette, which sits at the top of the menu. The menu lists every theme, so on a phone
    /// "Settings…" can start below the visible part of it, and dragging outside the menu dismisses it.
    @MainActor
    private func openSettings(in app: XCUIApplication) -> XCUIElement {
        let more = app.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "The More menu should be in the navigation bar.")
        more.tap()

        let settingsBar = app.navigationBars["Settings"]
        let settingsItem = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Settings")).firstMatch
        let paletteItem = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Command Palette")).firstMatch
        let menuOpened = waitForCondition(timeout: 5.0) { settingsItem.exists || paletteItem.exists }
        XCTAssertTrue(menuOpened, "The More menu should open. Hierarchy: \(app.debugDescription.prefix(6000))")

        if settingsItem.exists && settingsItem.isHittable {
            settingsItem.tap()
        } else {
            XCTAssertTrue(paletteItem.exists, "The More menu should offer the Command Palette.")
            paletteItem.tap()
            let query = app.textFields["command-palette-query"]
            XCTAssertTrue(query.waitForExistence(timeout: 8), "The Command Palette should open.")
            query.tap()
            query.typeText("Settings")
            let command = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Settings")).firstMatch
            XCTAssertTrue(command.waitForExistence(timeout: 5), "The Command Palette should offer Settings.")
            command.tap()
        }

        XCTAssertTrue(
            settingsBar.waitForExistence(timeout: 10),
            "Settings should open as a sheet. Hierarchy: \(app.debugDescription.prefix(6000))"
        )
        return settingsBar
    }

    /// Taps the switch at the trailing edge of a toggle row and waits for its value to change.
    @MainActor
    private func flip(_ toggle: XCUIElement, in app: XCUIApplication) -> Bool {
        let before = toggle.value as? String
        let frame = toggle.frame
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: frame.maxX - 25, dy: frame.midY))
            .tap()
        if waitForCondition(timeout: 3.0, condition: { (toggle.value as? String) != before }) {
            return true
        }
        toggle.tap()
        return waitForCondition(timeout: 3.0) { (toggle.value as? String) != before }
    }

    @MainActor
    func testMalformedConfigIsReportedInSettingsAndLeftUntouched() throws {
        let dir = try XCTUnwrap(testDirectory)
        let configURL = dir.appendingPathComponent("config.json")
        let malformed = Self.malformedConfig
        try malformed.write(to: configURL, options: .atomic)

        // The More menu belongs to a document, so launch into one: with no file, and nothing to
        // restore, Shale shows the welcome screen.
        let documentURL = dir.appendingPathComponent("notes.md")
        try Data("# Notes\n".utf8).write(to: documentURL, options: .atomic)

        // No SHALE_RESET_CONFIG here: a reset is the one path that overwrites the file.
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configURL.path
        app.launchEnvironment["SHALE_OPEN_FILE"] = documentURL.path
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Shale should launch into the foreground.")

        let settingsBar = openSettings(in: app)
        XCTAssertEqual(try Data(contentsOf: configURL), malformed, "Launching must not rewrite a malformed config file.")

        // The status is the footer of the last section, below the fold on a phone. Drag along the
        // row labels (varying the column) so that a slider thumb cannot swallow every drag.
        let status = app.descendants(matching: .any).matching(identifier: Self.statusIdentifier).firstMatch
        let sheetFrame = settingsBar.frame
        let columns: [CGFloat] = [0.15, 0.10, 0.20]
        for attempt in 0..<12 {
            if status.exists && status.isHittable { break }
            dragUp(in: app, x: sheetFrame.minX + sheetFrame.width * columns[attempt % columns.count])
        }
        let messageShown = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "not valid JSON"))
            .firstMatch
            .exists
        XCTAssertTrue(
            status.waitForExistence(timeout: 3),
            "Settings should show the config status on iOS (message visible without identifier: \(messageShown))."
        )
        XCTAssertTrue(
            status.label.localizedCaseInsensitiveContains("not valid JSON"),
            "The status should say why the config file is ignored, got '\(status.label)'."
        )

        // Changing a setting while the file is malformed must not write it either.
        let toggle = app.switches.matching(identifier: Self.toggleIdentifier).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "The Auto-Link toggle should sit just above the status.")
        XCTAssertTrue(flip(toggle, in: app), "Tapping the toggle should change the setting.")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(
            try Data(contentsOf: configURL),
            malformed,
            "Changing a setting must not overwrite a malformed config file."
        )
        XCTAssertTrue(status.exists, "The status should stay visible while the file is still malformed.")

        // Put the setting back so later tests see the state this one started from.
        XCTAssertTrue(flip(toggle, in: app), "Tapping the toggle again should restore the setting.")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(try Data(contentsOf: configURL), malformed, "Restoring the setting must not write the file.")
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }
}
#endif
