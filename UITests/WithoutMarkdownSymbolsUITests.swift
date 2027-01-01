import XCTest

/// Settings > Editor > Show Markdown Symbols: Never. The text view's value is the Markdown that
/// would be saved, so these check the file as well as the keys.
///
/// Named to sort after `ShaleUITests`: see `TouchAppFollowupUITests`.
final class WithoutMarkdownSymbolsUITests: XCTestCase {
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
    private func openBlankNote() throws -> (app: XCUIApplication, editor: XCUIElement) {
        #if os(iOS)
        // A launch with a reset clears the drafts of earlier tests.
        let clean = XCUIApplication()
        clean.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        clean.launch()
        XCTAssertTrue(clean.buttons["shale.welcome.new"].waitForExistence(timeout: 15))
        clean.terminate()
        #endif
        let config = try XCTUnwrap(testDirectory).appendingPathComponent("config.json")
        try Data(
            #"{"launchBehavior":"New Blank Note","defaultViewMode":"Inline","showMarkdownSymbols":"Never"}"#.utf8
        ).write(to: config, options: .atomic)
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "The blank note should open.")
        return (app, editor)
    }

    @MainActor
    private func expect(_ text: String, in editor: XCUIElement, _ message: String, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while (editor.value as? String) != text, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(editor.value as? String, text, message, line: line)
    }

    @MainActor
    private func backspace(in app: XCUIApplication, _ count: Int = 1) {
        for _ in 0..<count { app.typeText(XCUIKeyboardKey.delete.rawValue) }
    }

    @MainActor
    func testTypingAndDeletingKeepTheMarkdownWhole() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("a **bold** word")
        expect("a **bold** word", in: editor, "Typed Markdown should stay as typed.")
        backspace(in: app, 6)
        expect("a **bol** ".trimmingCharacters(in: .whitespaces), in: editor, "Backspace should take the last bold letter, not a symbol.")
        backspace(in: app, 3)
        expect("a ", in: editor, "The symbols should go with the last letter.")
        backspace(in: app, 2)

        app.typeText("# T")
        backspace(in: app)
        expect("# ", in: editor, "The heading should outlast its text.")
        backspace(in: app)
        expect("", in: editor, "Backspace at the start of a heading should take the heading away.")

        app.typeText("- one\n")
        expect("- one\n- ", in: editor, "Return should go on with the list.")
        backspace(in: app)
        expect("- one\n", in: editor, "Backspace at the start of an item should take the bullet away.")
        discard(app)
    }

    #if os(macOS)
    @MainActor
    func testArrowsShortcutsCopyAndUndo() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("a ")
        app.typeKey("b", modifierFlags: .command)
        app.typeText("b")
        app.typeKey("b", modifierFlags: .command)
        app.typeText(" c")
        expect("a **b** c", in: editor, "Command-B should switch bold on and off while typing.")

        // Left over "c", the space and "b": one press for each character a person sees.
        for _ in 0..<3 { app.typeKey(.leftArrow, modifierFlags: []) }
        app.typeText("x")
        expect("a x**b** c", in: editor, "The cursor should not stick on the hidden symbols.")
        app.typeKey("z", modifierFlags: .command)
        expect("a **b** c", in: editor, "Undo should take back the typing.")

        app.typeKey("a", modifierFlags: .command)
        app.typeKey("c", modifierFlags: .command)
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeText("\n")
        app.typeKey("v", modifierFlags: .command)
        expect("a **b** c\na **b** c", in: editor, "Copied text should be Markdown.")
        discard(app)
    }
    #endif

    @MainActor
    private func discard(_ app: XCUIApplication) {
        #if os(macOS)
        // Close the note without keeping it, so nothing is left for a later launch to recover.
        app.typeKey("w", modifierFlags: .command)
        let delete = app.buttons.matching(NSPredicate(format: "label IN %@", ["Delete", "Don’t Save"])).firstMatch
        if delete.waitForExistence(timeout: 5) { delete.click() }
        #endif
    }
}
