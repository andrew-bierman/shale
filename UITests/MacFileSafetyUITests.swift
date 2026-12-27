#if os(macOS)
import XCTest

/// Shale's own saves raise no conflict, and a real outside change ends with exactly the chosen text.
final class MacFileSafetyUITests: XCTestCase {
    private static let fixtureMarkdown = "# Safety Fixture\n\nAlpha line.\n"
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

    // MARK: - Helpers

    @MainActor
    private func launch(watchDebounceMS: Int? = nil) throws -> (app: XCUIApplication, file: URL, editor: XCUIElement) {
        let dir = try XCTUnwrap(testDirectory)
        let file = dir.appendingPathComponent("safety.md")
        let config = dir.appendingPathComponent("config.json")
        try Data(Self.fixtureMarkdown.utf8).write(to: file, options: .atomic)
        try Data(#"{"defaultViewMode":"Edit"}"#.utf8).write(to: config, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
        if let watchDebounceMS { app.launchEnvironment["SHALE_WATCH_DEBOUNCE_MS"] = String(watchDebounceMS) }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "Shale should launch into the foreground.")

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "The source editor should be visible.")
        XCTAssertTrue(
            eventually(15) { text(of: editor).contains("Alpha line.") },
            "The fixture should load into the editor."
        )
        editor.click()
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: .command)
        return (app, file, editor)
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            pause(0.1)
        }
        return condition()
    }

    private func diskText(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    @MainActor
    private func text(of editor: XCUIElement) -> String {
        (editor.value as? String) ?? ""
    }

    @MainActor
    private func keepLocalButton(in app: XCUIApplication) -> XCUIElement {
        app.windows.buttons.matching(
            NSPredicate(format: "identifier == %@ OR title == %@ OR label == %@",
                        "shale.conflictBanner.keepLocal", "Keep Local Edits", "Keep Local Edits")
        ).firstMatch
    }

    private func appendExternally(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    /// `NSDocument` may ask on its own about a file changed by another application. One choice
    /// must be enough.
    @MainActor
    private func saveAcceptingSystemSheet(in app: XCUIApplication) {
        app.typeKey("s", modifierFlags: .command)
        let saveAnyway = app.windows.buttons["Save Anyway"].firstMatch
        if saveAnyway.waitForExistence(timeout: 3) {
            saveAnyway.click()
            XCTAssertTrue(eventually { !saveAnyway.exists }, "One choice should settle the system's question.")
        }
    }

    /// Types an edit and writes to the file from outside, and returns both texts once Shale asks.
    @MainActor
    private func provokeConflict(
        app: XCUIApplication, file: URL, editor: XCUIElement
    ) throws -> (local: String, external: String) {
        app.typeText("localedit")
        XCTAssertTrue(eventually { text(of: editor).contains("localedit") }, "The edit should be in the editor.")
        let local = text(of: editor)
        XCTAssertFalse(diskText(file).contains("localedit"), "The edit should not be saved yet.")
        try appendExternally("\nOutside line.\n", to: file)
        let external = diskText(file)
        XCTAssertTrue(
            keepLocalButton(in: app).waitForExistence(timeout: 10),
            "An outside change during unsaved edits should raise the conflict."
        )
        return (local, external)
    }

    // MARK: - Settings

    /// The file wins at launch, so a setting changed from a menu has to reach it without Settings open.
    @MainActor
    func testMenuSettingChangeReachesConfigFile() throws {
        let (app, _, _) = try launch()
        let config = try XCTUnwrap(testDirectory).appendingPathComponent("config.json")
        XCTAssertFalse(diskText(config).contains("showOutlineByDefault"), "Launching must not rewrite the config file.")

        app.typeKey("s", modifierFlags: [.command, .option])
        XCTAssertTrue(
            eventually { diskText(config).contains(#""showOutlineByDefault" : false"#) },
            "Hiding the outline should be saved: \(diskText(config))"
        )
        app.typeKey("s", modifierFlags: [.command, .option])
        XCTAssertTrue(eventually { diskText(config).contains(#""showOutlineByDefault" : true"#) })
    }

    // MARK: - Own saves

    @MainActor
    func testSavingAndTypingOnRaisesNoConflict() throws {
        // The watcher looks two seconds after a save, when more typing is certainly in the editor.
        let (app, file, editor) = try launch(watchDebounceMS: 2000)
        var typed = ""
        for round in 1...10 {
            app.typeText("s\(round) ")
            app.typeKey("s", modifierFlags: .command)
            app.typeText("t\(round) ")
            typed += "s\(round) t\(round) "
            // Longer than the debounce above, so the watcher has looked at the save.
            pause(2.5)
            XCTAssertFalse(keepLocalButton(in: app).exists, "Round \(round): Shale's own save is not an outside change.")
            XCTAssertFalse(app.buttons["Save Anyway"].exists, "Round \(round): no system question either.")
        }
        XCTAssertTrue(text(of: editor).contains(typed), "No typing should be lost: \(text(of: editor))")
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(eventually { diskText(file).contains(typed) }, "The next save should hold all of the text.")
        XCTAssertEqual(diskText(file), text(of: editor))
    }

    // MARK: - Outside changes

    @MainActor
    func testKeepLocalEditsThenSaveLeavesTheLocalText() throws {
        let (app, file, editor) = try launch()
        let texts = try provokeConflict(app: app, file: file, editor: editor)

        keepLocalButton(in: app).click()
        XCTAssertTrue(eventually { !keepLocalButton(in: app).exists }, "The choice should close the question.")
        saveAcceptingSystemSheet(in: app)

        XCTAssertTrue(eventually { diskText(file) == texts.local }, "Disk should hold the local text: \(diskText(file))")
        XCTAssertEqual(text(of: editor), texts.local)
    }

    @MainActor
    func testReloadFromDiskLeavesTheOutsideText() throws {
        let (app, file, editor) = try launch()
        let texts = try provokeConflict(app: app, file: file, editor: editor)

        app.windows.buttons.matching(
            NSPredicate(format: "identifier == %@ OR title == %@", "shale.conflictBanner.reloadFromDisk", "Reload from Disk")
        ).firstMatch.click()
        XCTAssertTrue(eventually { text(of: editor) == texts.external }, "The editor should show the disk text.")
        saveAcceptingSystemSheet(in: app)
        pause(1)

        XCTAssertEqual(diskText(file), texts.external)
        XCTAssertEqual(text(of: editor), texts.external)
    }

    @MainActor
    func testDecideLaterLeavesTheChoiceInTheToolbar() throws {
        let (app, file, editor) = try launch()
        let texts = try provokeConflict(app: app, file: file, editor: editor)

        app.windows.buttons["Decide Later"].firstMatch.click()
        XCTAssertTrue(eventually { !keepLocalButton(in: app).exists }, "Decide Later should close the question.")
        XCTAssertEqual(diskText(file), texts.external, "Nothing is written while undecided.")

        let menu = app.descendants(matching: .any)["shale.conflictMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "An unresolved conflict should stay in the toolbar.")
        menu.click()
        app.menuItems["Reload from Disk"].click()

        XCTAssertTrue(eventually { text(of: editor) == texts.external }, "The editor should show the disk text.")
        XCTAssertTrue(eventually { !menu.exists }, "Resolving the conflict should remove the menu.")
        XCTAssertEqual(diskText(file), texts.external)
    }
}
#endif
