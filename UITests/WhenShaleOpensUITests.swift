import XCTest

/// Settings > General > When Shale Opens: the welcome window, or a new blank note.
///
/// Named to sort after `ShaleUITests`: see `TouchAppFollowupUITests`.
final class WhenShaleOpensUITests: XCTestCase {
    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let base: URL
        #if os(macOS)
        base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/shale/e2e-tests", isDirectory: true)
        #else
        base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        #endif
        let directory = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        testDirectory = directory
    }

    override func tearDownWithError() throws {
        if let testDirectory {
            try? FileManager.default.removeItem(at: testDirectory)
        }
        testDirectory = nil
    }

    @MainActor
    private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    private func write(_ text: String, to name: String) throws -> URL {
        let file = try XCTUnwrap(testDirectory).appendingPathComponent(name)
        try Data(text.utf8).write(to: file, options: .atomic)
        return file
    }

    /// The app set to open with a blank note, not launched yet. No `viewMode` leaves it unpicked.
    @MainActor
    private func blankNoteApp(viewMode: String? = nil) throws -> XCUIApplication {
        let view = viewMode.map { #","defaultViewMode":"\#($0)""# } ?? ""
        let config = try write(#"{"launchBehavior":"New Blank Note"\#(view)}"#, to: "config.json")
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
        return app
    }

    #if os(macOS)
    /// Undoes what a test typed and closes the note, so nothing is left for a later launch to recover.
    @MainActor
    private func discardNote(in app: XCUIApplication) {
        app.typeKey("w", modifierFlags: .command)
        let delete = app.buttons["DontSaveButton"]
        if delete.waitForExistence(timeout: 5) { delete.click() }
        XCTAssertTrue(eventually { !app.windows["Untitled"].exists }, "The note should close.")
    }

    @MainActor
    private func assertOnlyABlankNote(in app: XCUIApplication, _ moment: String) {
        XCTAssertTrue(app.windows["Untitled"].waitForExistence(timeout: 10), "\(moment) should give a blank note.")
        XCTAssertFalse(
            app.windows["Welcome to Shale"].waitForExistence(timeout: 2), "\(moment) should not show the welcome window."
        )
        XCTAssertEqual(app.windows.count, 1, "\(moment) should give one window.")
    }

    @MainActor
    func testLaunchGivesOneBlankNoteReadyForTyping() throws {
        let app = try blankNoteApp()
        app.launch()
        assertOnlyABlankNote(in: app, "A launch")
        let element = { app.descendants(matching: .any).matching(identifier: $0).firstMatch }
        XCTAssertTrue(element("shale.inlineEditor").exists, "With no view picked, the note should be formatted.")
        XCTAssertFalse(element("shale.sourceEditor").exists, "Raw Markdown should not be the default.")

        // No click first: the note has the cursor.
        app.typeText("first words")
        XCTAssertTrue(
            eventually { (app.textViews.firstMatch.value as? String) == "first words" },
            "Typing should reach the note, got \(String(describing: app.textViews.firstMatch.value))."
        )

        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Welcome to Shale"].click()
        XCTAssertTrue(
            app.windows["Welcome to Shale"].waitForExistence(timeout: 5),
            "The welcome window should stay reachable from the Window menu."
        )
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(eventually { !app.windows["Welcome to Shale"].exists })
        discardNote(in: app)
    }

    @MainActor
    func testDockClickWithNothingOpenGivesABlankNote() throws {
        let app = try blankNoteApp()
        app.launch()
        assertOnlyABlankNote(in: app, "A launch")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(eventually { app.windows.count == 0 }, "The blank note should close without a question.")

        XCUIApplication(bundleIdentifier: "com.apple.dock").dockItems["Shale"].firstMatch.click()
        assertOnlyABlankNote(in: app, "A Dock click")
    }

    @MainActor
    func testANoteThatComesBackGetsNoBlankNoteBesideIt() throws {
        let app = try blankNoteApp()
        app.launch()
        assertOnlyABlankNote(in: app, "A launch")
        app.typeText("unsaved words")
        // macOS keeps a copy of an unsaved note when its app loses focus.
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        app.terminate()

        app.launch()
        XCTAssertTrue(
            eventually { (app.textViews.firstMatch.value as? String) == "unsaved words" }, "The note should come back."
        )
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let windows = app.windows.count
        discardNote(in: app)
        XCTAssertEqual(windows, 1, "Only the note that came back should open.")
    }

    @MainActor
    func testOpeningAFileGivesNoBlankNote() throws {
        let file = try write("# Opened Directly\n", to: "direct.md")
        let app = try blankNoteApp()
        app.open(file)
        XCTAssertTrue(
            app.windows.matching(NSPredicate(format: "title BEGINSWITH 'direct'")).firstMatch.waitForExistence(timeout: 10),
            "The file should open."
        )
        XCTAssertFalse(app.windows["Untitled"].waitForExistence(timeout: 3), "No blank note should come with it.")
        XCTAssertEqual(app.windows.count, 1)
    }
    #else
    @MainActor
    func testLaunchGivesABlankNoteReadyForTyping() throws {
        // A first launch with a reset clears the drafts and the window state of earlier tests.
        let clean = XCUIApplication()
        clean.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        clean.launch()
        XCTAssertTrue(clean.buttons["shale.welcome.new"].waitForExistence(timeout: 15), "The default is the welcome screen.")
        clean.terminate()

        let app = try blankNoteApp()
        app.launch()
        let editor = app.textViews["shale.inlineEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "A launch should give a blank, formatted note.")
        XCTAssertFalse(app.textViews["shale.sourceEditor"].exists, "Raw Markdown should not be the default.")
        XCTAssertFalse(app.buttons["shale.welcome.new"].exists, "The welcome screen should be skipped.")
        XCTAssertEqual(editor.value as? String, "")

        // No tap first: the note has the cursor.
        XCTAssertTrue(
            eventually { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "The note should have the cursor."
        )
        app.typeText("first words")
        XCTAssertTrue(eventually { (editor.value as? String) == "first words" }, "Typing should reach the note.")
    }

    @MainActor
    func testOpeningAFileSkipsTheBlankNote() throws {
        let clean = XCUIApplication()
        clean.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        clean.launch()
        XCTAssertTrue(clean.buttons["shale.welcome.new"].waitForExistence(timeout: 15))
        clean.terminate()

        let file = try write("# Opened Directly\n", to: "direct.md")
        let app = try blankNoteApp(viewMode: "Preview")
        app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
        app.launch()
        XCTAssertTrue(app.staticTexts["Opened Directly"].waitForExistence(timeout: 15), "The file should open in Preview.")
        XCTAssertFalse(app.textViews["shale.sourceEditor"].exists, "A picked view should be kept.")
    }
    #endif
}
