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

    /// A launch with a reset clears the drafts of earlier tests.
    @MainActor
    private func clearDrafts() {
        #if os(iOS)
        let clean = XCUIApplication()
        clean.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        clean.launch()
        XCTAssertTrue(clean.buttons["shale.welcome.new"].waitForExistence(timeout: 15))
        clean.terminate()
        #endif
    }

    @MainActor
    private func openBlankNote() throws -> (app: XCUIApplication, editor: XCUIElement) {
        clearDrafts()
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

    // MARK: Blocks

    /// One of each block, with spacing and line endings that a rewrite would tidy up.
    private static let blocks = """
        > A quote\r
        >> deeper

        ```swift
        let total = 50

          indented()
        ```

        | Item |Cost|
        |---|--:|
        | **Camp** | $50 |
        |Gas|  $80 |

        - [x] packed
        ---
        ~~~
        plain
        ~~~
        The end [map](https://a.com)

        """

    @MainActor
    private func openFile(_ text: String) throws -> (app: XCUIApplication, editor: XCUIElement, file: URL) {
        let directory = try XCTUnwrap(testDirectory)
        let file = directory.appendingPathComponent("blocks.md")
        try Data(text.utf8).write(to: file, options: .atomic)
        let config = directory.appendingPathComponent("config.json")
        try Data(#"{"defaultViewMode":"Inline","showMarkdownSymbols":"Never"}"#.utf8).write(to: config, options: .atomic)
        clearDrafts()
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
        app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        expect(text, in: editor, "The file should open as it is.")
        return (app, editor, file)
    }

    /// Clicks or taps every 12 points down the page, near the start of the lines and further in.
    @MainActor
    private func pressEverywhere(_ editor: XCUIElement, in app: XCUIApplication, height: CGFloat) {
        for columns in [[CGFloat(70), 150], [150, 70]] {
            for (index, y) in stride(from: CGFloat(24), to: height, by: 12).enumerated() {
                #if os(iOS)
                // Two quick taps select a word, and the menu over it would take the next tap.
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                if app.menuItems.firstMatch.exists { app.typeKey(.leftArrow, modifierFlags: []) }
                #endif
                press(editor, x: columns[index % 2], y: y)
            }
        }
    }

    /// The simulator drops the first Command shortcut after a launch. An arrow key wakes it up.
    @MainActor
    private func wakeKeyboard(_ app: XCUIApplication) {
        #if os(iOS)
        app.typeKey(.leftArrow, modifierFlags: [])
        #endif
    }

    @MainActor
    private func press(_ editor: XCUIElement, x: CGFloat, y: CGFloat) {
        let point = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        #if os(macOS)
        point.click()
        #else
        point.tap()
        #endif
    }

    @MainActor
    func testClickingATableCellPutsTheCursorInIt() throws {
        let (app, editor, _) = try openFile("| a | b |\n|---|---|\n| 1 | 2 |\n\nend\n")
        press(editor, x: 42, y: 66)
        app.typeText("x")
        expect("| a | b |\n|---|---|\n| 1x | 2 |\n\nend\n", in: editor, "Typing should go after the cell's text.")
        backspace(in: app)
        expect("| a | b |\n|---|---|\n| 1 | 2 |\n\nend\n", in: editor, "One click should not select anything.")
        discard(app)
    }

    @MainActor
    func testClickingThroughEveryBlockLeavesTheFileAlone() throws {
        let text = Self.blocks
        let (app, editor, file) = try openFile(text)
        pressEverywhere(editor, in: app, height: 460)
        wakeKeyboard(app)
        // The checkbox is the one thing here that a click is meant to change.
        XCTAssertEqual(
            (editor.value as? String)?.replacingOccurrences(of: "- [ ] packed", with: "- [x] packed"), text,
            "Clicking should not change the text."
        )
        if (editor.value as? String) != text { app.typeKey("z", modifierFlags: .command) }

        // A letter typed and taken back makes the app write the file.
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("x")
        expect(text + "x", in: editor, "The cursor should reach the end of the text.")
        try waitForFile(file, toBe: text + "x", app)
        backspace(in: app)
        try waitForFile(file, toBe: text, app)
        discard(app)
    }

    @MainActor
    private func waitForFile(_ file: URL, toBe text: String, _ app: XCUIApplication, line: UInt = #line) throws {
        app.typeKey("s", modifierFlags: .command)
        let deadline = Date().addingTimeInterval(15)
        while try Data(contentsOf: file) != Data(text.utf8), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(try Data(contentsOf: file), Data(text.utf8), "The saved file should match, byte for byte.", line: line)
    }

    @MainActor
    func testSelectAllCopyUndoAndFindWorkAcrossBlocks() throws {
        let text = Self.blocks
        let (app, editor, _) = try openFile(text)
        press(editor, x: 150, y: 30)
        wakeKeyboard(app)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("c", modifierFlags: .command)
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey("v", modifierFlags: .command)
        allowPaste()
        expect(text + text, in: editor, "Everything copied should be everything in the file.")
        app.typeKey("z", modifierFlags: .command)
        expect(text, in: editor, "Undo should take the paste back.")
        app.typeKey("a", modifierFlags: .command)
        backspace(in: app)
        expect("", in: editor, "Deleting everything should take the hidden symbols too.")
        app.typeKey("z", modifierFlags: .command)
        expect(text, in: editor, "Undo should bring every block back.")

        app.typeKey("f", modifierFlags: .command)
        let query = app.textFields["document-find-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 8), "Command-F should open Find.")
        let status = app.staticTexts["document-find-status"]
        for word in ["deeper", "indented", "$80", "plain"] {
            app.typeKey("a", modifierFlags: .command)
            app.typeText(word)
            let deadline = Date().addingTimeInterval(5)
            func label() -> String { status.exists ? [status.label, status.value as? String ?? ""].joined() : "" }
            while !label().contains("1 of 1"), Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            XCTAssertTrue(label().contains("1 of 1"), "Find should see \(word) in its block, got \(label()).")
        }
        app.buttons["Close Find"].firstMatch.press(forDuration: 0.05)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        expect(text, in: app.textViews.firstMatch, "Find should leave the text alone.")
        discard(app)
    }

    @MainActor
    private func allowPaste() {
        #if os(iOS)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        #endif
    }

    @MainActor
    func testTypingACodeBlockAndATable() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("```swift\nlet a\nlet b")
        expect("```swift\nlet a\nlet b\n```", in: editor, "The block should be closed as soon as it is opened.")
        wakeKeyboard(app)
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("| a | b |\n| - | - |\n| 1 | 2 |\nend")
        let text = "```swift\nlet a\nlet b\n```\n| a | b |\n| - | - |\n| 1 | 2 |\nend"
        expect(text, in: editor, "Text typed after the block should go under it.")
        // Into the table, which shows its plain text, and out again.
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeText("x")
        XCTAssertEqual((editor.value as? String)?.count, text.count + 1)
        backspace(in: app)
        expect(text, in: editor, "Typing in the table and taking it back should leave it as it was.")
        discard(app)
    }

    #if os(iOS)
    @MainActor
    func testTappingACheckboxChecksIt() throws {
        let (app, editor, _) = try openFile("- [ ] one\n- [x] two\n")
        let origin = editor.coordinate(withNormalizedOffset: .zero)
        let first = origin.withOffset(CGVector(dx: 36, dy: 30))
        first.tap()
        expect("- [x] one\n- [x] two\n", in: editor, "A tap should check the box.")
        first.tap()
        expect("- [ ] one\n- [x] two\n", in: editor, "Another tap should clear it.")
        // A tap on the words places the cursor.
        origin.withOffset(CGVector(dx: 62, dy: 30)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5) || app.toolbars.firstMatch.exists)
        expect("- [ ] one\n- [x] two\n", in: editor, "A tap beside the box should leave it alone.")
    }

    /// The space under a code block holds its hidden closing fence.
    @MainActor
    func testADoubleTapUnderACodeBlockSelectsNothing() throws {
        let (app, editor, _) = try openFile(Self.blocks)
        let under = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 70, dy: 192))
        under.tap()
        wakeKeyboard(app)
        under.doubleTap()
        app.typeKey("x", modifierFlags: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        expect(Self.blocks, in: editor, "There is nothing there to cut.")
    }

    @MainActor
    func testALinksAddressCanBeChangedByTouch() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("[map](https://a.com)")
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey("k", modifierFlags: .command)
        let address = app.alerts.textFields.firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Command-K in a link should show its address.")
        XCTAssertEqual(address.value as? String, "https://a.com")
        address.tap()
        backspace(in: app, 13)
        app.typeText("https://b.com")
        app.alerts.buttons["Save"].tap()
        expect("[map](https://b.com)", in: editor, "The new address should be saved.")
    }

    @MainActor
    func testAKeyboardsArrowsStopOnceForEachLetter() throws {
        let (app, editor) = try openBlankNote()
        app.typeText("a **b** c")
        for _ in 0..<3 { app.typeKey(.leftArrow, modifierFlags: []) }
        app.typeText("x")
        expect("a x**b** c", in: editor, "The cursor should not stick on the hidden symbols.")
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: .shift)
        app.typeText("y")
        expect("a x**b**yc", in: editor, "Shift and an arrow should select one letter.")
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
