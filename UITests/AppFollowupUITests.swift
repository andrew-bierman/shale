import XCTest

// UI coverage for three App-side fixes whose policy code is unit tested in ShaleCoreTests:
//   1. iOS saves read the disk first and never overwrite a file that changed underneath them.
//   2. A config.json that exists but does not parse is never overwritten at launch or on a setting change.
//   3. Inline-editor formatting on iOS goes through UITextInput, so it registers undo.

#if os(iOS)
/// Named to sort after `ShaleUITests`: XCTest runs classes alphabetically. In CI, hardware keys sent
/// by a second iPad test in one simulator session were not delivered, in either order, so testS13
/// (which has no other way to send its shortcuts) runs first. The cause was not found.
final class TouchAppFollowupUITests: XCTestCase {
    /// Short on purpose: it fits on one screen, so a tap in the middle of an editor lands below the
    /// text and puts the caret at the end. It holds no `*` and no `z`, which the tests search for.
    private static let fixtureMarkdown = "# Shale E2E Fixture\n\nAlpha bravo charlie delta.\n"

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
        XCUIDevice.shared.orientation = .portrait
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

    /// Launches into `fixture.md` in the test directory, the way opening a file in place does.
    @MainActor
    private func launchIOSApp(
        fixtureContent: String = fixtureMarkdown
    ) throws -> (app: XCUIApplication, fixtureURL: URL) {
        XCUIDevice.shared.orientation = .portrait
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        try Data(fixtureContent.utf8).write(to: fixtureURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "Shale should launch into the foreground.")
        return (app, fixtureURL)
    }

    /// Leaves the default Inline view for the raw source, beside the preview where there is room.
    @MainActor
    private func showSource(in app: XCUIApplication) {
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "The mode picker should offer Edit.")
        let split = app.buttons["Split"].firstMatch
        (split.exists ? split : edit).tap()
    }

    /// Waits for the source editor to show the fixture, which loads just after the window appears.
    @MainActor
    private func loadedSourceEditor(in app: XCUIApplication) -> XCUIElement {
        showSource(in: app)
        let sourceEditor = app.textViews["shale.sourceEditor"]
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 15), "Source editor should be visible.")
        XCTAssertTrue(
            waitForCondition(timeout: 15.0) { (sourceEditor.value as? String)?.contains("Shale E2E Fixture") == true },
            "The file named by SHALE_OPEN_FILE should load into the editor."
        )
        return sourceEditor
    }

    private func diskText(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private func appendExternally(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    @MainActor
    private func focusAndType(_ text: String, in editor: XCUIElement, app: XCUIApplication) {
        editor.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2.0) {
            editor.tap()
        }
        app.typeText(text)
    }

    // MARK: - A. Inline formatting registers undo

    /// Opens the fixture in Inline mode, shows the Format menu, puts the caret in the editor and
    /// chooses Bold and types a letter. That is the first and only edit, so it is the only action on the undo stack.
    @MainActor
    private func applyBoldInInlineEditor() throws -> (
        app: XCUIApplication, fixtureURL: URL, editor: XCUIElement, textBeforeBold: String
    ) {
        let (app, fixtureURL) = try launchIOSApp()
        _ = loadedSourceEditor(in: app)

        let inlineButton = app.buttons["Inline"]
        XCTAssertTrue(inlineButton.waitForExistence(timeout: 10), "The mode picker should offer Inline.")
        inlineButton.tap()
        let inlineEditor = app.textViews["shale.inlineEditor"]
        XCTAssertTrue(inlineEditor.waitForExistence(timeout: 15), "Inline editor should be visible.")
        XCTAssertTrue(
            waitForCondition(timeout: 15.0) { (inlineEditor.value as? String)?.contains("Shale E2E Fixture") == true },
            "The inline editor should show the opened file."
        )

        // The Format menu is off after a config reset; the footer button adds it to the toolbar.
        let showMenuButton = app.buttons["Show Format Menu"].firstMatch
        XCTAssertTrue(showMenuButton.waitForExistence(timeout: 10), "The inline footer should offer the Format menu.")
        showMenuButton.tap()
        let formatMenu = app.buttons["shale.formatMenu"].firstMatch
        XCTAssertTrue(formatMenu.waitForExistence(timeout: 10), "The Format menu should appear in the toolbar.")

        inlineEditor.tap()
        let textBeforeBold = try XCTUnwrap(inlineEditor.value as? String, "The inline editor should expose its text.")
        XCTAssertFalse(textBeforeBold.contains("**"), "The fixture must not hold bold markers before Bold is applied.")

        formatMenu.tap()
        let boldButton = app.buttons["Bold"].firstMatch
        XCTAssertTrue(boldButton.waitForExistence(timeout: 10), "The Format menu should offer Bold.")
        boldButton.tap()
        // With nothing selected, Bold adds no markers until there is text to put in them.
        app.typeText("x")
        XCTAssertTrue(
            waitForCondition(timeout: 15.0) { (inlineEditor.value as? String)?.contains("**x**") == true },
            "Text typed after Bold should be bold."
        )
        let textAfterBold = (inlineEditor.value as? String) ?? ""
        XCTAssertEqual(
            textAfterBold.replacingOccurrences(of: "**x**", with: ""),
            textBeforeBold,
            "Bold should add only the typed letter and its markers."
        )
        return (app, fixtureURL, inlineEditor, textBeforeBold)
    }

    /// iPad only: undo is tapped on the keyboard's shortcut bar, with hardware Cmd-Z as the fallback.
    /// iPhone has no undo control the test can reach (shake and three-finger gestures cannot be
    /// synthesized).
    @MainActor
    func testInlineBoldCanBeUndone() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Undo is driven from the iPad keyboard's shortcut bar.")
        let (app, fixtureURL, inlineEditor, textBeforeBold) = try applyBoldInInlineEditor()

        // Let the bold text reach the file first, so the file going back to the fixture below
        // shows that the undo reached the document and not only the text view.
        XCTAssertTrue(
            waitForCondition(timeout: 15.0) { diskText(fixtureURL).contains("**") },
            "The Bold edit should autosave to the opened file."
        )

        // Prefer the keyboard's own Undo button. Without one, send hardware Cmd-Z.
        let undoButton = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Undo")).firstMatch
        let usedUndoButton = undoButton.exists && undoButton.isHittable
        if usedUndoButton {
            undoButton.tap()
        } else {
            app.typeKey("z", modifierFlags: .command)
        }

        if !waitForCondition(timeout: 15.0, condition: { (inlineEditor.value as? String) == textBeforeBold }) {
            // Hardware keys may not reach this test (see the class comment). Cmd-1 tells the two
            // cases apart: if it does not switch to Preview either, the keys never arrived and
            // this run cannot judge undo.
            var keysArrive = usedUndoButton
            if !usedUndoButton {
                app.typeKey("1", modifierFlags: .command)
                keysArrive = waitForCondition(timeout: 5.0) { !inlineEditor.exists }
            }
            let buttons = app.buttons.allElementsBoundByIndex.map { $0.label }
            try XCTSkipUnless(
                keysArrive,
                "The simulator is not delivering hardware keys to this test, so undo could not be sent. Buttons: \(buttons)"
            )
            XCTFail("Undo should remove Bold and restore the text from before it. Buttons: \(buttons)")
        }
        XCTAssertTrue(
            waitForCondition(timeout: 15.0) { diskText(fixtureURL) == Self.fixtureMarkdown },
            "The undone text should autosave, returning the file to the fixture."
        )
        XCTAssertEqual(
            inlineEditor.value as? String,
            textBeforeBold,
            "The editor should still show the undone text after the save."
        )
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - B. A save never overwrites newer disk content

    /// What this proves: an external write is taken into the editor and is still on disk seconds
    /// later, both when the document is fully saved (part 1) and when it has pending "typed then
    /// removed" edits, i.e. an autosave is scheduled but the text equals the saved text (part 2).
    ///
    /// What it does not prove: that the save path's own disk check (`SaveDecision.adoptDisk`) ran.
    /// That branch is reached only when the autosave fires inside the file watcher's 150 ms
    /// debounce, which a UI test cannot time. In part 2 the watcher normally wins and cancels the
    /// pending save; the save-path check decides only if the external write happens to land in the
    /// last 150 ms before the autosave. Either way the outcome asserted here must hold. The branch
    /// itself is covered by SavePolicyTests.
    @MainActor
    func testExternalWriteIsKeptAndNeverOverwrittenBySave() throws {
        let (app, fixtureURL) = try launchIOSApp()
        let sourceEditor = loadedSourceEditor(in: app)
        let keepLocalButton = app.buttons["shale.conflictBanner.keepLocal"]

        focusAndType("ShaleAutosaveMarker", in: sourceEditor, app: app)
        XCTAssertTrue(
            waitForCondition(timeout: 15.0) { diskText(fixtureURL).contains("ShaleAutosaveMarker") },
            "Edits should autosave in place to the opened file."
        )

        // Part 1: saved document. Let the file watcher settle on the saved text first.
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        try appendExternally("\n\n## External Heading One\n", to: fixtureURL)
        let externalOne = diskText(fixtureURL)
        XCTAssertTrue(externalOne.contains("External Heading One"), "The external write should be on disk.")

        XCTAssertTrue(
            waitForCondition(timeout: 15.0) {
                (sourceEditor.value as? String)?.contains("External Heading One") == true
            },
            "An external write should load into the editor once local edits are saved."
        )
        XCTAssertFalse(keepLocalButton.exists, "A saved document must take the disk text without a conflict.")
        // Several autosave delays (800 ms each) later, the external text must still be the file.
        RunLoop.current.run(until: Date().addingTimeInterval(3.0))
        XCTAssertEqual(diskText(fixtureURL), externalOne, "No save may overwrite the external text.")

        // Part 2: type a character and delete it in one burst. The document is marked edited and an
        // autosave is scheduled, but the text equals what is on disk. Then write externally at once.
        focusAndType("z" + XCUIKeyboardKey.delete.rawValue, in: sourceEditor, app: app)
        try appendExternally("\n\n## External Heading Two\n", to: fixtureURL)
        let externalTwo = diskText(fixtureURL)
        XCTAssertTrue(externalTwo.contains("External Heading Two"), "The second external write should be on disk.")

        XCTAssertTrue(
            waitForCondition(timeout: 15.0) {
                (sourceEditor.value as? String)?.contains("External Heading Two") == true
            },
            "An external write should load into an editor whose text equals the saved text."
        )
        XCTAssertFalse(keepLocalButton.exists, "Typed-then-removed text is not a local edit and must not raise a conflict.")
        RunLoop.current.run(until: Date().addingTimeInterval(3.0))
        XCTAssertEqual(
            diskText(fixtureURL),
            externalTwo,
            "The pending autosave must not overwrite the external text with the older editor text."
        )
        XCTAssertFalse(
            ((sourceEditor.value as? String) ?? "").lowercased().contains("z"),
            "The typed-then-removed character should not be in the editor."
        )
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }
}
#endif

#if os(macOS)
final class MacConfigHoldUITests: XCTestCase {
    private static let fixtureMarkdown = "# Shale Config Hold Fixture\n\nBody text.\n"
    private static let malformedConfig = "{ broken"

    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let baseCacheDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/shale/e2e-tests", isDirectory: true)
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

    /// Launches with a config.json that exists but is not valid JSON.
    @MainActor
    private func launchMacAppWithMalformedConfig() throws -> (app: XCUIApplication, configURL: URL) {
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        let configURL = dir.appendingPathComponent("config.json")
        try Data(Self.fixtureMarkdown.utf8).write(to: fixtureURL, options: .atomic)
        try Data(Self.malformedConfig.utf8).write(to: configURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configURL.path
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "Shale should launch with a malformed config.json.")
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15), "Expected document window on macOS.")
        return (app, configURL)
    }

    @MainActor
    private func openSettings(in app: XCUIApplication) {
        app.typeKey(",", modifierFlags: .command)
        if !app.windows.element(boundBy: 1).waitForExistence(timeout: 3) {
            app.menuBars.menuBarItems["Shale"].click()
            let settingsMenuItem = app.menuItems["Settings…"]
            if settingsMenuItem.waitForExistence(timeout: 3) {
                settingsMenuItem.click()
            }
        }
    }

    /// The General tab's word-count footer toggle, the control testS5 uses to change a setting.
    @MainActor
    private func wordCountFooterToggle(in app: XCUIApplication) throws -> XCUIElement {
        let toggleCandidates: [XCUIElement] = [
            app.switches["Show Word & Character Count Footer"],
            app.checkBoxes["Show Word & Character Count Footer"],
            app.switches["shale.settings.showWordCountFooter"],
            app.checkBoxes["shale.settings.showWordCountFooter"],
            app.descendants(matching: .any)["shale.settings.showWordCountFooter"]
        ]
        var foundToggle: XCUIElement?
        _ = waitForCondition(timeout: 10.0) {
            for candidate in toggleCandidates where candidate.exists {
                foundToggle = candidate
                return true
            }
            return false
        }
        return try XCTUnwrap(foundToggle, "Settings should expose showWordCountFooter toggle.")
    }

    private func configBytes(_ url: URL) -> Data? {
        try? Data(contentsOf: url)
    }

    /// True once config.json is a full config written by the app. The files this test writes itself
    /// never hold a `defaultViewMode` key.
    private func appWroteConfig(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return json["defaultViewMode"] != nil && json["showWordCountFooter"] is Bool
    }

    @MainActor
    func testMalformedConfigIsNotOverwrittenAtLaunchOrOnSettingsChange() throws {
        let malformed = Data(Self.malformedConfig.utf8)
        let (app, configURL) = try launchMacAppWithMalformedConfig()

        // Launch: the store reads the file before any window appears and must leave it alone.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(configBytes(configURL), malformed, "Launching must not overwrite a malformed config.json.")

        openSettings(in: app)
        let toggle = try wordCountFooterToggle(in: app)
        let initialValue = String(describing: toggle.value)

        // Two setting changes (off, then back on), each of which would rewrite a healthy config.json.
        toggle.click()
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        XCTAssertEqual(configBytes(configURL), malformed, "Changing a setting must not overwrite a malformed config.json.")
        toggle.click()
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        XCTAssertEqual(configBytes(configURL), malformed, "A second setting change must not overwrite a malformed config.json.")

        // Control: once the file parses again, the same toggle writes it. Without this the checks
        // above would also pass if the app simply could not write to this path, or if the clicks
        // did not change a setting. The first click after the repair may be spent on loading the
        // repaired file (the file wins), so allow a few.
        try Data(#"{"showWordCountFooter":true}"#.utf8).write(to: configURL, options: .atomic)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        var wroteConfig = false
        var attempts = 0
        while !wroteConfig && attempts < 3 {
            attempts += 1
            toggle.click()
            wroteConfig = waitForCondition(timeout: 5.0) { appWroteConfig(configURL) }
        }
        XCTAssertTrue(wroteConfig, "Once config.json parses again, a setting change should write it.")
        // Leave the preference as it was found: on a developer's Mac this is their real setting.
        if String(describing: toggle.value) != initialValue {
            toggle.click()
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// The Files & Window tab reports why the config file is being left alone. Skips when the
    /// Settings tab cannot be found by label, which depends on how macOS exposes the tab bar.
    @MainActor
    func testMalformedConfigIsReportedInSettings() throws {
        let malformed = Data(Self.malformedConfig.utf8)
        let (app, configURL) = try launchMacAppWithMalformedConfig()

        openSettings(in: app)
        _ = try wordCountFooterToggle(in: app)

        let tabCandidates: [XCUIElement] = [
            app.toolbars.buttons["Files & Window"].firstMatch,
            app.radioButtons["Files & Window"].firstMatch,
            app.buttons["Files & Window"].firstMatch
        ]
        var foundTab: XCUIElement?
        _ = waitForCondition(timeout: 5.0) {
            for candidate in tabCandidates where candidate.exists {
                foundTab = candidate
                return true
            }
            return false
        }
        guard let filesWindowTab = foundTab else {
            throw XCTSkip("Could not find the Files & Window settings tab by label.")
        }
        filesWindowTab.click()

        let statusPredicate = NSPredicate(format: "label CONTAINS[c] 'not valid JSON' OR value CONTAINS[c] 'not valid JSON'")
        XCTAssertTrue(
            app.staticTexts.matching(statusPredicate).firstMatch.waitForExistence(timeout: 10),
            "Settings should say that config.json is not valid JSON and is not being saved to."
        )
        XCTAssertEqual(configBytes(configURL), malformed, "Showing the status must not overwrite config.json.")
    }
}
#endif
