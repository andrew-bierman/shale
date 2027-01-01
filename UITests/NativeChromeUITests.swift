import XCTest

/// Covers the system-provided chrome: navigation bars, toolbar menus, sheets, the find inspector and alerts.
final class NativeChromeUITests: XCTestCase {
    private static let chromeFixture = """
    # Chrome Fixture

    The first needle is here.

    ## Middle Section

    The second needle is here.

    ## Last Section

    Closing words.
    """

    private var workDirectory: URL?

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
        workDirectory = directory
    }

    override func tearDownWithError() throws {
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        if let workDirectory {
            try? FileManager.default.removeItem(at: workDirectory)
        }
        workDirectory = nil
    }

    // MARK: - Helpers

    /// Launches into a fixture file. `config` holds only the keys that differ from the defaults.
    @MainActor
    private func launchChrome(
        text: String = chromeFixture,
        config: String
    ) throws -> (app: XCUIApplication, file: URL) {
        let directory = try XCTUnwrap(workDirectory)
        let file = directory.appendingPathComponent("chrome.md")
        let configFile = directory.appendingPathComponent("config.json")
        try Data(text.utf8).write(to: file, options: .atomic)
        try Data(config.utf8).write(to: configFile, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configFile.path
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Shale should launch into the foreground.")
        return (app, file)
    }

    @MainActor
    private func eventually(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    private func contents(of file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    @MainActor
    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    #if os(iOS)
    @MainActor
    private func loadedEditor(
        _ identifier: String = "shale.sourceEditor", containing text: String, in app: XCUIApplication
    ) -> XCUIElement {
        let editor = app.textViews[identifier]
        XCTAssertTrue(editor.waitForExistence(timeout: 8), "\(identifier) should be visible.")
        XCTAssertTrue(
            eventually(8) { (editor.value as? String)?.contains(text) == true },
            "The fixture should load into \(identifier)."
        )
        return editor
    }

    @MainActor
    private func tapWhenReady(_ element: XCUIElement, _ message: String) {
        XCTAssertTrue(eventually { element.exists && element.isHittable }, message)
        element.tap()
    }

    @MainActor
    private func chooseFromMore(_ title: String, in app: XCUIApplication) {
        tapWhenReady(app.navigationBars.buttons["More"], "The More menu should be in the navigation bar.")
        tapWhenReady(app.buttons[title], "The More menu should offer \(title).")
    }

    @MainActor
    private func type(_ text: String, into element: XCUIElement, app: XCUIApplication) {
        element.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { element.tap() }
        app.typeText(text)
    }

    /// Makes a local edit and an external edit collide.
    ///
    /// Autosave can win the race and make the external write a clean reload, so this retries.
    /// Returns the local text that never reached the disk.
    @MainActor
    private func provokeConflict(editor: XCUIElement, file: URL, app: XCUIApplication) throws -> String {
        for attempt in 1...3 {
            let local = "Local\(attempt)"
            type(local + " ", into: editor, app: app)
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("\n\n## External \(attempt)\n".utf8))
            try handle.close()
            if app.alerts.firstMatch.waitForExistence(timeout: 5) { return local }
        }
        XCTFail("Colliding local and external edits should show the conflict alert.")
        return ""
    }

    // MARK: - Navigation bar

    @MainActor
    func testN1iPhoneModePickerSitsInNavigationBar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Compact width is covered on iPhone.")
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = loadedEditor(containing: "Chrome Fixture", in: app)

        let bar = app.navigationBars.firstMatch
        for mode in ["Preview", "Inline", "Edit"] {
            XCTAssertTrue(bar.buttons[mode].waitForExistence(timeout: 5), "\(mode) should be in the navigation bar.")
        }
        XCTAssertFalse(app.buttons["Split"].exists, "Compact width should not offer Split.")

        tapWhenReady(bar.buttons["Preview"], "The mode picker should be tappable.")
        XCTAssertTrue(eventually { !editor.exists }, "The navigation bar picker should switch modes.")
    }

    @MainActor
    func testN2iPhoneOutlineSheetHasNavigationBarAndDismisses() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The outline is a sheet in compact width.")
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = loadedEditor(containing: "Chrome Fixture", in: app)
        let outlineButton = app.buttons["shale.outlineButton"]
        let sheetBar = app.navigationBars["Outline"]

        tapWhenReady(outlineButton, "The Outline button should be in the toolbar.")
        XCTAssertTrue(sheetBar.waitForExistence(timeout: 5), "The outline sheet should have a navigation bar.")
        tapWhenReady(sheetBar.buttons["Done"], "The outline navigation bar should hold Done.")
        XCTAssertTrue(eventually { !sheetBar.exists }, "Done should dismiss the outline.")

        tapWhenReady(outlineButton, "The Outline button should work again.")
        XCTAssertTrue(sheetBar.waitForExistence(timeout: 5))
        tapWhenReady(app.buttons["shale.outlineHeading.last-section"], "The sheet should list the headings.")
        XCTAssertTrue(eventually { !sheetBar.exists }, "Choosing a heading should dismiss the outline.")
        XCTAssertTrue(eventually { editor.isHittable }, "The document should be usable after the outline closes.")
    }

    @MainActor
    func testN3iPadSidebarCollapsesAndRestores() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The sidebar needs regular width.")
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = loadedEditor(containing: "Chrome Fixture", in: app)
        let heading = app.buttons["shale.outlineHeading.middle-section"]

        XCTAssertTrue(app.navigationBars["Outline"].waitForExistence(timeout: 5), "The sidebar should be titled Outline.")
        // `isHittable` records a failure of its own for a row that has slid off screen, so ask for
        // it only while the row's frame is on screen.
        let isShown = {
            guard heading.exists else { return false }
            let frame = heading.frame
            return !frame.isEmpty && app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
                && heading.isHittable
        }
        XCTAssertTrue(eventually { isShown() }, "The sidebar should list the headings.")

        let toggle = app.buttons["shale.sidebarButton"]
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'")).count, 1,
            "There should be one sidebar button, not Shale's and the system's."
        )
        tapWhenReady(toggle, "The sidebar button should be available.")
        XCTAssertTrue(eventually { !isShown() }, "The sidebar should collapse.")
        XCTAssertTrue(editor.isHittable, "The document should stay visible without the sidebar.")

        tapWhenReady(toggle, "The sidebar button should stay available while the sidebar is collapsed.")
        XCTAssertTrue(eventually { isShown() }, "The sidebar should come back.")
    }

    // MARK: - Find and palette

    @MainActor
    func testN4FindOpensFromMoreStepsThroughMatchesAndCloses() throws {
        let (app, file) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = loadedEditor(containing: "Chrome Fixture", in: app)

        chooseFromMore("Find & Replace…", in: app)
        let query = app.textFields["document-find-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5), "Find should show its query field.")
        // No tap: Find has to take keyboard focus by itself.
        XCTAssertTrue(
            eventually(10) { (query.value(forKey: "hasKeyboardFocus") as? Bool) == true },
            "Find should focus its query field when it opens."
        )
        app.typeText("needle")

        let status = app.staticTexts["document-find-status"]
        XCTAssertTrue(eventually { status.exists && status.label == "1 of 2" }, "Find should report the first of two matches.")
        tapWhenReady(app.buttons["Next match"], "Next match should be tappable.")
        XCTAssertTrue(eventually { status.label == "2 of 2" }, "Next match should advance.")

        tapWhenReady(app.buttons["Close Find"], "Find should offer a close button.")
        XCTAssertTrue(eventually { !query.exists }, "Closing Find should remove the form.")
        XCTAssertTrue(eventually { editor.exists && editor.isHittable }, "The editor should be usable after Find closes.")
        XCTAssertEqual(contents(of: file), Self.chromeFixture, "Searching must not edit the document.")
    }

    @MainActor
    func testN5PaletteHasNavigationBarAndRunsCommands() throws {
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = loadedEditor(containing: "Chrome Fixture", in: app)
        let paletteBar = app.navigationBars["Command Palette"]
        let query = app.textFields["command-palette-query"]

        chooseFromMore("Command Palette…", in: app)
        XCTAssertTrue(query.waitForExistence(timeout: 5), "The palette should show its query field.")
        XCTAssertTrue(paletteBar.exists, "The palette should have a navigation bar.")
        tapWhenReady(paletteBar.buttons["Done"], "The palette navigation bar should hold Done.")
        XCTAssertTrue(eventually { !query.exists }, "Done should dismiss the palette.")
        XCTAssertTrue(editor.exists, "Dismissing the palette should not change the mode.")

        chooseFromMore("Command Palette…", in: app)
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        type("Preview Only", into: query, app: app)
        tapWhenReady(app.buttons["Preview Only"], "The palette should list the matching command.")
        XCTAssertTrue(eventually { !query.exists }, "Choosing a command should dismiss the palette.")
        XCTAssertTrue(eventually { !editor.exists }, "Preview Only should leave the source editor.")
    }

    // MARK: - Conflicts

    @MainActor
    func testN6DecideLaterKeepsDiskIntactAndLeavesConflictMenu() throws {
        let (app, file) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = loadedEditor(containing: "Chrome Fixture", in: app)
        let conflictMenu = identified("shale.conflictMenu", in: app)
        XCTAssertFalse(conflictMenu.exists, "The conflict menu should only appear during a conflict.")

        let localText = try provokeConflict(editor: editor, file: file, app: app)
        let external = contents(of: file)
        XCTAssertFalse(external.contains(localText), "The conflicting local edit should not be on disk.")

        tapWhenReady(app.alerts.buttons["Decide Later"], "The conflict alert should offer Decide Later.")
        XCTAssertTrue(eventually { !app.alerts.firstMatch.exists }, "Decide Later should dismiss the alert.")
        XCTAssertTrue(conflictMenu.waitForExistence(timeout: 5), "An unresolved conflict should stay in the toolbar.")

        // Outlast the 800ms autosave delay to prove that nothing is written.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(contents(of: file), external, "An unresolved conflict must not overwrite the file.")
        XCTAssertTrue((editor.value as? String)?.contains(localText) == true, "Local edits should stay in the editor.")

        // UIDocument saves by itself when the app leaves the foreground. That must not bypass the conflict.
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(contents(of: file), external, "Backgrounding must not overwrite a conflicting file.")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        // A tap during the return animation can be lost.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))

        tapWhenReady(conflictMenu, "The conflict menu should be tappable.")
        tapWhenReady(app.buttons["Reload from Disk"], "The conflict menu should offer Reload from Disk.")
        XCTAssertTrue(
            eventually { (editor.value as? String)?.contains(localText) == false },
            "Reloading should discard the local edit."
        )
        XCTAssertTrue((editor.value as? String)?.contains("## External") == true, "Reloading should show the disk text.")
        XCTAssertTrue(eventually { !conflictMenu.exists }, "Resolving the conflict should remove the menu.")
        XCTAssertEqual(contents(of: file), external, "Reloading must not rewrite the file.")
    }

    // MARK: - Editing

    @MainActor
    func testN7FormatMenuIsOptInAndAppliesBold() throws {
        let (app, file) = try launchChrome(text: "Plain words\n", config: #"{"defaultViewMode":"Inline"}"#)
        let editor = loadedEditor("shale.inlineEditor", containing: "Plain words", in: app)
        let formatMenu = identified("shale.formatMenu", in: app)
        XCTAssertFalse(formatMenu.exists, "The Format menu should be off by default.")

        tapWhenReady(app.buttons["Show Format Menu"], "The footer should offer the Format menu.")
        XCTAssertTrue(formatMenu.waitForExistence(timeout: 5), "The Format menu should appear in the toolbar.")

        editor.tap()
        tapWhenReady(formatMenu, "The Format menu should be tappable.")
        tapWhenReady(app.buttons["Bold"], "The Format menu should offer Bold.")
        app.typeText("now")
        XCTAssertTrue(
            eventually(10) { contents(of: file).contains("**now**") },
            "Text typed after Bold should be saved as bold, got \(contents(of: file).debugDescription)."
        )

        tapWhenReady(app.navigationBars.buttons["Edit"], "The mode picker should stay available.")
        XCTAssertTrue(eventually { !formatMenu.exists }, "The Format menu belongs to the inline editor only.")
    }

    @MainActor
    func testN8ZenHidesToolbarItemsAndExitRestoresThem() throws {
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        _ = loadedEditor(containing: "Chrome Fixture", in: app)
        let more = app.navigationBars.buttons["More"]
        let preview = app.navigationBars.buttons["Preview"]
        let exitZen = app.navigationBars.buttons["Exit Zen"]
        XCTAssertTrue(preview.exists)
        XCTAssertFalse(exitZen.exists)

        chooseFromMore("Zen", in: app)
        XCTAssertTrue(exitZen.waitForExistence(timeout: 5), "Zen should keep a way out in the navigation bar.")
        XCTAssertTrue(
            eventually { !more.exists && !preview.exists && !app.buttons["shale.outlineButton"].exists
                && !app.buttons["shale.sidebarButton"].exists },
            "Zen should hide the other toolbar items."
        )
        XCTAssertTrue(app.textViews.firstMatch.exists, "Zen should keep the editor on screen.")

        tapWhenReady(exitZen, "Exit Zen should be tappable.")
        XCTAssertTrue(eventually { more.exists && preview.exists }, "Leaving Zen should restore the toolbar.")
        XCTAssertFalse(exitZen.exists)
        _ = loadedEditor(containing: "Chrome Fixture", in: app)
    }
    @MainActor
    func testN12ReplaceAllFromPreviewTakesOneTap() throws {
        let (app, file) = try launchChrome(config: #"{"defaultViewMode":"Preview"}"#)

        chooseFromMore("Find & Replace…", in: app)
        let query = app.textFields["document-find-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5), "Find should show its query field.")
        type("needle", into: query, app: app)
        let status = app.staticTexts["document-find-status"]
        XCTAssertTrue(eventually(10) { status.exists && status.label == "1 of 2" })

        // Typing a query shows the editor. Go back to Preview and reopen Find, which keeps the query.
        tapWhenReady(app.buttons["Close Find"], "Find should offer a close button.")
        tapWhenReady(app.navigationBars.buttons["Preview"], "The mode picker should offer Preview.")
        XCTAssertTrue(eventually { !app.textViews["shale.sourceEditor"].exists }, "Preview should hide the editor.")
        chooseFromMore("Find & Replace…", in: app)
        XCTAssertTrue(eventually(10) { status.exists && status.label == "1 of 2" })

        // The compact Find sheet is short: bring each row into view before using it.
        let scrollTo = { (element: XCUIElement) in
            for _ in 0..<6 where !(element.exists && element.isHittable) {
                app.collectionViews.firstMatch.swipeUp()
            }
        }
        let replacement = app.textFields["Replace with"]
        scrollTo(replacement)
        type("thread", into: replacement, app: app)
        let replaceAll = app.buttons["Replace All"]
        scrollTo(replaceAll)
        tapWhenReady(replaceAll, "Replace All should be tappable from Preview.")

        let report = app.staticTexts["Replaced 2 matches"]
        scrollTo(report)
        XCTAssertTrue(report.waitForExistence(timeout: 10), "It should report the count.")
        XCTAssertTrue(
            eventually(10) { !self.contents(of: file).contains("needle") && self.contents(of: file).contains("thread") },
            "Both replacements should autosave: \(contents(of: file))"
        )
    }
    #endif

    #if os(macOS)
    @MainActor
    func testN10MacFindStepsAndReplacesFromPreview() throws {
        let (app, file) = try launchChrome(config: #"{"defaultViewMode":"Preview"}"#)
        let editor = identified("shale.sourceEditor", in: app)
        // The identifier lands on a wrapper with no value, so the text is read from the text view.
        let textView = app.textViews.firstMatch
        let editorText = { textView.exists ? textView.value as? String ?? "" : "" }

        app.typeKey("f", modifierFlags: .command)
        let query = app.textFields["document-find-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 8), "Cmd-F should open Find.")
        query.click()
        app.typeText("needle")
        let status = app.staticTexts["document-find-status"]
        let shows = { (text: String) in
            self.eventually { status.exists && (status.label == text || status.value as? String == text) }
        }
        XCTAssertTrue(shows("1 of 2"))
        app.typeKey("g", modifierFlags: .command)
        XCTAssertTrue(shows("2 of 2"), "Cmd-G should step forward.")
        app.typeKey("g", modifierFlags: .command)
        XCTAssertTrue(shows("1 of 2"), "Cmd-G should wrap to the first match.")
        app.typeKey("g", modifierFlags: [.command, .shift])
        XCTAssertTrue(shows("2 of 2"), "Shift-Cmd-G should step back.")

        // Typing a query shows the editor. Go back to Preview and reopen Find, which keeps the query.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(eventually { !query.exists })
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(eventually { !editor.exists }, "Preview should hide the editor.")
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        XCTAssertTrue(eventually { status.exists }, "The query should still be searched.")

        let replacement = app.textFields["Replace with"]
        replacement.click()
        app.typeText("thread")
        app.buttons["Replace All"].click()
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label == %@ OR value == %@", "Replaced 2 matches", "Replaced 2 matches")
            ).firstMatch.waitForExistence(timeout: 10),
            "One click from Preview should replace and report the count."
        )
        XCTAssertTrue(
            eventually { editorText().contains("thread") && !editorText().contains("needle") },
            "Both matches should be replaced."
        )
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(
            eventually { self.contents(of: file).components(separatedBy: "thread").count == 3 },
            "Both replacements should reach the disk: \(contents(of: file))"
        )

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(eventually { !query.exists })
        // Closing Find leaves no particular focus, so go back to the text as a user would.
        textView.click()
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(
            eventually { editorText().components(separatedBy: "needle").count == 3 },
            "One undo should restore both matches. Editor: \(editorText())"
        )
    }

    @MainActor
    func testN11MacRegexTemplateAndLiteralReplacement() throws {
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        // The identifier lands on a wrapper with no value, so the text is read from the text view.
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertTrue(eventually(8) { (editor.value as? String)?.contains("needle") == true }, "The fixture should load.")
        let toggle = { (identifier: String) in
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }

        app.typeKey("f", modifierFlags: .command)
        let query = app.textFields["document-find-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        toggle("document-find-regex").click()
        query.click()
        app.typeText("(")
        let status = app.staticTexts["document-find-status"]
        let invalid = "Invalid regular expression"
        XCTAssertTrue(eventually { status.exists && (status.label == invalid || status.value as? String == invalid) })
        XCTAssertTrue(eventually { !app.buttons["Replace"].isEnabled && !app.buttons["Replace All"].isEnabled },
                      "An invalid pattern should disable both buttons.")

        app.typeKey("a", modifierFlags: .command)
        app.typeText("(need)le")
        let replacement = app.textFields["Replace with"]
        replacement.click()
        app.typeText("$1$1")
        XCTAssertTrue(eventually { app.buttons["Replace"].isEnabled })
        app.buttons["Replace"].click()
        XCTAssertTrue(eventually { (editor.value as? String)?.contains("needneed") == true },
                      "$1 should insert the captured text.")

        toggle("document-find-literal").click()
        XCTAssertTrue(eventually { app.buttons["Replace All"].isEnabled })
        app.buttons["Replace All"].click()
        XCTAssertTrue(eventually { (editor.value as? String)?.contains("$1$1") == true },
                      "A literal replacement should be inserted as typed.")
    }

    @MainActor
    func testN9MacFindInspectorAndPalette() throws {
        let (app, _) = try launchChrome(config: #"{"defaultViewMode":"Edit"}"#)
        let editor = identified("shale.sourceEditor", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))

        app.typeKey("f", modifierFlags: .command)
        let findQuery = app.textFields["document-find-query"]
        XCTAssertTrue(findQuery.waitForExistence(timeout: 5), "Cmd-F should open Find.")
        findQuery.click()
        app.typeText("needle")
        let status = app.staticTexts["document-find-status"]
        XCTAssertTrue(
            eventually { status.exists && (status.label == "1 of 2" || status.value as? String == "1 of 2") },
            "Find should report the first of two matches."
        )
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(eventually { !findQuery.exists }, "Escape should close Find.")

        app.typeKey("p", modifierFlags: [.command, .shift])
        let paletteQuery = app.textFields["command-palette-query"]
        XCTAssertTrue(paletteQuery.waitForExistence(timeout: 5), "Shift-Cmd-P should open the palette.")
        paletteQuery.click()
        app.typeText("Preview Only\r")
        XCTAssertTrue(eventually { !paletteQuery.exists }, "Return should run the selected command.")
        XCTAssertTrue(eventually { !editor.exists }, "Preview Only should leave the source editor.")
    }
    #endif
}
