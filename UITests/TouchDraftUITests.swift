#if os(iOS)
import XCTest

/// Untitled text, recent files and window restore on iPhone and iPad, by touch only.
///
/// Named to sort after `ShaleUITests`: see `TouchAppFollowupUITests`.
final class TouchDraftUITests: XCTestCase {
    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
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

    // MARK: - Helpers

    /// `reset` starts with no config, drafts or recents. Leave it off to relaunch with what the
    /// last launch left behind.
    @MainActor
    private func launch(reset: Bool = false, opening file: URL? = nil, blank: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        if reset { app.launchEnvironment["SHALE_RESET_CONFIG"] = "1" }
        if let file { app.launchEnvironment["SHALE_OPEN_FILE"] = file.path }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "Shale should launch into the foreground.")
        // A clean launch with no file lands on the welcome screen.
        if (reset && file == nil) || blank {
            tap(app.buttons["shale.welcome.new"], "The welcome screen should offer New Document.")
        }
        return app
    }

    /// Sends the app to the background first, as the system does before it terminates one.
    @MainActor
    private func terminate(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        _ = app.wait(for: .runningBackground, timeout: 10)
        pause(2)
        app.terminate()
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

    private func fixture(_ name: String, _ text: String) throws -> URL {
        let file = try XCTUnwrap(testDirectory).appendingPathComponent(name)
        try Data(text.utf8).write(to: file, options: .atomic)
        return file
    }

    private func marker(_ name: String) -> String {
        "\(name)\(UUID().uuidString.prefix(6))"
    }

    @MainActor
    private func editor(in app: XCUIApplication) -> XCUIElement {
        let editor = app.textViews["shale.sourceEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "Source editor should be visible.")
        return editor
    }

    @MainActor
    private func text(of editor: XCUIElement) -> String {
        (editor.value as? String) ?? ""
    }

    @MainActor
    private func assertEditor(in app: XCUIApplication, contains expected: String, _ message: String) {
        let editor = editor(in: app)
        XCTAssertTrue(
            eventually { text(of: editor).contains(expected) },
            "\(message) Editor: \(text(of: editor)). On screen: \(onScreen(in: app))"
        )
    }

    /// What a failed load left showing: an alert with the app's reason, or a menu still open.
    @MainActor
    private func onScreen(in app: XCUIApplication) -> String {
        let alert = app.alerts.firstMatch
        if alert.exists { return alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ") }
        return app.collectionViews.firstMatch.exists ? "a menu is still open" : "no alert or menu"
    }

    @MainActor
    private func type(_ string: String, in app: XCUIApplication) {
        let editor = editor(in: app)
        editor.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { editor.tap() }
        app.typeText(string)
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ message: String) {
        XCTAssertTrue(eventually { element.exists && element.isHittable }, message)
        element.tap()
    }

    @MainActor
    private func openMore(in app: XCUIApplication) {
        tap(app.navigationBars.buttons["More"], "The More menu should be in the navigation bar.")
    }

    @MainActor
    private func chooseFromMore(_ title: String, in app: XCUIApplication) {
        openMore(in: app)
        // On iPhone the file commands sit below the fold of the menu, so scroll as a user would.
        _ = app.buttons["Find & Replace…"].waitForExistence(timeout: 5)
        let item = app.buttons[title]
        for _ in 0..<3 where !(item.exists && item.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        tap(item, "The More menu should offer \(title).")
    }

    @MainActor
    private func openRecent(_ name: String, in app: XCUIApplication) {
        chooseFromMore("Open Recent", in: app)
        tap(app.buttons[name], "Open Recent should list \(name).")
    }

    @MainActor
    private func assertLeaveDialog(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 10), "Leaving untitled text should ask first.")
        XCTAssertTrue(app.buttons["Save…"].exists, "The question should offer Save.")
    }

    /// On iPad the question is a popover with no Cancel button: tapping outside it cancels.
    @MainActor
    private func cancelLeaveDialog(in app: XCUIApplication) {
        let cancel = app.buttons["Cancel"]
        if cancel.exists {
            cancel.tap()
        } else {
            app.otherElements["PopoverDismissRegion"].firstMatch.tap()
        }
        XCTAssertTrue(eventually { !app.buttons["Discard"].exists }, "Cancel should close the question.")
    }

    /// Confirms the system file exporter.
    @MainActor
    private func saveWithExporter(in app: XCUIApplication) {
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "Move", "Export"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "Save should present the system file exporter.")
        tap(save, "The exporter's save button should be tappable.")
        XCTAssertTrue(eventually(20) { !save.exists }, "The exporter should close after saving.")
    }

    /// Relaunches and checks that the window came back without asking about a leftover draft.
    @MainActor
    private func assertNoDraftAfterRelaunch(_ app: XCUIApplication, shows expected: String) -> XCUIApplication {
        terminate(app)
        let relaunched = launch()
        assertEditor(in: relaunched, contains: expected, "The window should return to its file.")
        XCTAssertFalse(relaunched.buttons["Discard"].waitForExistence(timeout: 3), "No draft should be left.")
        return relaunched
    }

    // MARK: - Untitled text

    @MainActor
    func testCancelKeepsUntitledTextAndDiscardSurvivesRelaunch() throws {
        var app = launch(reset: true)
        let typed = marker("KeepMe")
        type(typed, in: app)

        chooseFromMore("New Document", in: app)
        assertLeaveDialog(in: app)
        cancelLeaveDialog(in: app)
        assertEditor(in: app, contains: typed, "Cancel must leave the text alone.")

        chooseFromMore("New Document", in: app)
        assertLeaveDialog(in: app)
        app.buttons["Discard"].tap()
        XCTAssertTrue(eventually { !text(of: editor(in: app)).contains(typed) }, "Discard should give a blank page.")

        terminate(app)
        app = launch(blank: true)
        pause(2)
        XCTAssertEqual(text(of: editor(in: app)), "", "Discarded text must not come back.")
    }

    @MainActor
    func testUntitledTextSurvivesRelaunchAndSavingItLeavesNoDraft() throws {
        var app = launch(reset: true)
        let typed = marker("Draft")
        // The heading names the saved file.
        type("# \(typed)", in: app)
        terminate(app)

        app = launch()
        assertEditor(in: app, contains: typed, "Untitled text should survive termination.")

        chooseFromMore("Save…", in: app)
        saveWithExporter(in: app)
        // Checked before anything else blanks the editor, which would remove a leftover draft.
        app = assertNoDraftAfterRelaunch(app, shows: typed)
        openMore(in: app)
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "The text should now belong to a file.")
        app.buttons["New Document"].tap()
        XCTAssertFalse(app.buttons["Discard"].waitForExistence(timeout: 2), "A saved file needs no question.")
        XCTAssertTrue(eventually { text(of: editor(in: app)).isEmpty }, "New Document should give a blank page.")

        terminate(app)
        app = launch(blank: true)
        pause(2)
        XCTAssertEqual(text(of: editor(in: app)), "", "Saved text must not also be kept as a draft.")

        chooseFromMore("Open Recent", in: app)
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", typed))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 10), "The saved file should be a recent file.")
        XCTAssertEqual(saved.count, 1, "The text is saved once.")
        saved.firstMatch.tap()
        assertEditor(in: app, contains: typed, "The saved file should hold the text.")
    }

    @MainActor
    func testOpeningAFileWhileADraftExistsAsksFirst() throws {
        let file = try fixture("other.md", "# Other File\n")
        var app = launch(reset: true)
        let typed = marker("Unsaved")
        type(typed, in: app)
        terminate(app)

        app = launch(opening: file)
        assertLeaveDialog(in: app)
        cancelLeaveDialog(in: app)
        assertEditor(in: app, contains: typed, "Cancel must keep the draft in the editor.")
        terminate(app)

        app = launch(opening: file)
        assertLeaveDialog(in: app)
        app.buttons["Discard"].tap()
        assertEditor(in: app, contains: "# Other File", "Discard should open the file.")
        XCTAssertFalse(diskText(file).contains(typed), "The discarded text must not reach the opened file.")
        app = assertNoDraftAfterRelaunch(app, shows: "# Other File")
    }

    @MainActor
    func testSavingFromTheQuestionSavesAndThenOpensTheFile() throws {
        let file = try fixture("next.md", "# Next File\n")
        var app = launch(reset: true)
        let typed = marker("Asked")
        type("# \(typed)", in: app)
        terminate(app)

        app = launch(opening: file)
        assertLeaveDialog(in: app)
        app.buttons["Save…"].tap()
        saveWithExporter(in: app)
        assertEditor(in: app, contains: "# Next File", "The waiting file should open after the save.")
        app = assertNoDraftAfterRelaunch(app, shows: "# Next File")

        chooseFromMore("Open Recent", in: app)
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", typed)).firstMatch
        tap(saved, "The saved text should be a recent file.")
        assertEditor(in: app, contains: typed, "The saved file should hold the text.")
    }

    // MARK: - Recent files and window restore

    @MainActor
    func testRecentFilesReopenInPlaceRestoreAndClear() throws {
        let first = try fixture("first.md", "# First File\n")
        let second = try fixture("second.md", "# Second File\n")
        var app = launch(reset: true, opening: first)
        assertEditor(in: app, contains: "# First File", "The first file should open.")
        terminate(app)
        app = launch(opening: second)
        assertEditor(in: app, contains: "# Second File", "The second file should open.")

        openRecent("first.md", in: app)
        assertEditor(in: app, contains: "# First File", "Open Recent should reopen the first file.")
        let edit = marker("Edited")
        type(edit, in: app)
        XCTAssertTrue(eventually { diskText(first).contains(edit) }, "A reopened file is edited in place.")

        terminate(app)
        app = launch()
        assertEditor(in: app, contains: edit, "A relaunch should return to the open file.")

        try FileManager.default.removeItem(at: second)
        openRecent("second.md", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "A missing recent file should be reported.")
        XCTAssertTrue(
            alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "second.md")).firstMatch.exists,
            "The message should name the file."
        )
        alert.buttons["OK"].tap()
        assertEditor(in: app, contains: edit, "The current document must be left alone.")

        chooseFromMore("Open Recent", in: app)
        XCTAssertTrue(app.buttons["first.md"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["second.md"].exists, "The missing file's row should be gone.")
        tap(app.buttons["Clear Recents"], "Open Recent should offer Clear Recents.")

        openMore(in: app)
        XCTAssertTrue(app.buttons["New Document"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Open Recent"].exists, "Clearing should empty the menu.")
        XCTAssertTrue(diskText(first).contains(edit), "Clearing recents leaves files alone.")
    }
}
#endif
