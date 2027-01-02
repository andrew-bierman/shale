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
        expect("a **bol**", in: editor, "Backspace should take the last bold letter, not a symbol.")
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

    @MainActor
    func testCuttingTakesTheHiddenSymbolsToo() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("a **bold** c")
        for _ in 0..<2 { app.typeKey(.leftArrow, modifierFlags: []) }
        for _ in 0..<4 { app.typeKey(.leftArrow, modifierFlags: .shift) }
        app.typeKey("x", modifierFlags: .command)
        expect("a  c", in: editor, "Cutting a bold word should not leave its symbols behind.")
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

    @MainActor
    func testALinksAddressCanBeChanged() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("see [map](https://a.com)")
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey("k", modifierFlags: .command)
        let address = app.sheets.textFields.firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Command-K in a link should show its address.")
        XCTAssertEqual(address.value as? String, "https://a.com")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("https://b.com\n")
        expect("see [map](https://b.com)", in: editor, "The new address should be saved.")
        app.typeText("s")
        expect("see [maps](https://b.com)", in: editor, "The cursor should return to the link's text.")
        discard(app)
    }

    @MainActor
    func testAFileIsSavedAsItWas() throws {
        // Spacing, markers and line endings that a rewrite would tidy up.
        let text = "Title\n===\n\n*  one\n+ __two__ and _three_\r\n\n\n#   Four   \n* * *\nlast **line**"
        let file = try XCTUnwrap(testDirectory).appendingPathComponent("kept.md")
        try Data(text.utf8).write(to: file, options: .atomic)
        let config = try XCTUnwrap(testDirectory).appendingPathComponent("config.json")
        try Data(#"{"defaultViewMode":"Inline","showMarkdownSymbols":"Never"}"#.utf8).write(to: config, options: .atomic)
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
        app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("s")
        app.typeKey("s", modifierFlags: .command)
        let expected = [text + "s", String(text.dropLast(2)) + "s**"]
        let deadline = Date().addingTimeInterval(8)
        var saved = ""
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            saved = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
        } while !expected.contains(saved) && Date() < deadline
        XCTAssertTrue(expected.contains(saved), "Only the typed letter should change, got \(saved.debugDescription).")
    }
    #endif

    @MainActor
    private func discard(_ app: XCUIApplication) {
        #if os(macOS)
        // Close the note without keeping it, so nothing is left for a later launch to recover.
        app.typeKey("w", modifierFlags: .command)
        let delete = app.buttons["DontSaveButton"]
        if delete.waitForExistence(timeout: 5) { delete.click() }
        #endif
    }
}
