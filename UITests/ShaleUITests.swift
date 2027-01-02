import XCTest

final class ShaleUITests: XCTestCase {
    private static let fixtureMarkdown = """
    # Shale E2E Fixture

    Deterministic fixture for end-to-end rendering and Quick Look verification.

    ## Feature Matrix

    | Surface | Capability | Status |
    | --- | --- | --- |
    | Editor | Source editing | Ready |
    | Preview | Rich Markdown | Ready |
    | Quick Look | Thumbnail & Preview | Ready |

    ## Code Sample

    ```swift
    struct ShaleFixture {
        let title: String = "Shale E2E Fixture"

        func summary() -> String {
            "\\(title) ready"
        }
    }
    ```

    ## Checklist

    - [ ] Verify unchecked task rendering in Preview
    - [x] Verify completed task contrast

    ## Callout

    > [!NOTE]
    > Local deterministic fixture content requires no network access.

    ## Diagram

    ```mermaid
    flowchart LR
        Source[Markdown Source] --> Parse[ShaleCore]
        Parse --> Preview[Preview Pane]
    ```
    """

    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let baseCacheDir: URL
        #if os(macOS)
        baseCacheDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/shale/e2e-tests", isDirectory: true)
        #else
        baseCacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        #endif
        let dir = baseCacheDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        testDirectory = dir
    }

    override func tearDownWithError() throws {
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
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

    #if os(macOS)
    @MainActor
    private func launchMacApp(
        fixtureContent: String = fixtureMarkdown,
        configJSON: String = #"{"defaultViewMode":"Preview"}"#
    ) throws -> (app: XCUIApplication, fixtureURL: URL, configURL: URL) {
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        let configURL = dir.appendingPathComponent("config.json")
        try Data(fixtureContent.utf8).write(to: fixtureURL, options: .atomic)
        try Data(configJSON.utf8).write(to: configURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launchEnvironment["SHALE_CONFIG_PATH"] = configURL.path
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Shale should launch into the foreground.")
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 8), "Expected document window on macOS.")
        return (app, fixtureURL, configURL)
    }

    @MainActor
    func testS1LaunchOpenFixtureAndVerifyPreview() throws {
        let (app, _, _) = try launchMacApp()

        let window = app.windows.firstMatch
        XCTAssertTrue(
            window.title.contains("fixture.md") || window.title.contains("Shale E2E Fixture"),
            "Expected window title to reflect fixture.md, got '\(window.title)'."
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["shale.previewPane"].waitForExistence(timeout: 5),
            "Preview pane should be visible."
        )
        XCTAssertTrue(app.staticTexts["Shale E2E Fixture"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Source editing"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.buttons["shale.codeBlock.copyButton"].waitForExistence(timeout: 5)
                || app.buttons["Copy"].exists,
            "Code block Copy button should be visible."
        )
        let swiftPredicate = NSPredicate(format: "label CONTAINS[c] 'swift' OR value CONTAINS[c] 'swift'")
        XCTAssertTrue(
            app.staticTexts["swift"].exists
                || app.descendants(matching: .any)["shale.codeBlock.language"].exists
                || app.descendants(matching: .any).matching(swiftPredicate).firstMatch.waitForExistence(timeout: 3),
            "Code block should display swift language or code."
        )

        let checkbox = app.buttons["shale.taskCheckbox.0"]
        XCTAssertTrue(checkbox.waitForExistence(timeout: 5))
        XCTAssertEqual(checkbox.label, "Incomplete task")

        XCTAssertTrue(app.staticTexts["Note"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Local deterministic fixture content requires no network access."].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["shale.mermaidDiagram"].waitForExistence(timeout: 5)
                || app.staticTexts["Markdown Source"].exists
                || app.staticTexts["Preview Pane"].exists
        )
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }

    @MainActor
    func testS1LaunchWithNoFileShowsOnlyTheWelcomeWindow() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Shale should launch into the foreground.")

        XCTAssertTrue(
            app.windows["Welcome to Shale"].waitForExistence(timeout: 8),
            "A launch with no file should show the welcome window."
        )
        XCTAssertFalse(
            app.windows["Untitled"].waitForExistence(timeout: 2),
            "A launch must not also make an untitled document."
        )
        XCTAssertEqual(app.windows.count, 1)
    }

    @MainActor
    func testS2ViewModeShortcuts() throws {
        let (app, _, _) = try launchMacApp()

        // Cmd-1: Preview
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["shale.previewPane"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["shale.sourceEditor"].exists)

        // Cmd-2: Source
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["shale.sourceEditor"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["shale.previewPane"].exists)

        // Cmd-3: Split
        app.typeKey("3", modifierFlags: .command)
        let sourceInSplit = app.descendants(matching: .any)["shale.sourceEditor"]
        let previewInSplit = app.descendants(matching: .any)["shale.previewPane"]
        XCTAssertTrue(sourceInSplit.waitForExistence(timeout: 3))
        XCTAssertTrue(previewInSplit.waitForExistence(timeout: 3))
        XCTAssertLessThan(sourceInSplit.frame.minX, previewInSplit.frame.minX)

        // Cmd-4: Inline editor
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["shale.inlineEditor"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }

    @MainActor
    func testS3EditSaveAndExternalReload() throws {
        let (app, fixtureURL, _) = try launchMacApp()

        app.typeKey("2", modifierFlags: .command)
        let sourceEditor = app.descendants(matching: .any)["shale.sourceEditor"]
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 5))
        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 5))
        textView.click()
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: .command)
        app.typeText("\n## Added by E2E\n")
        app.typeKey("s", modifierFlags: .command)

        let saved = waitForCondition(timeout: 5.0) {
            (try? String(contentsOf: fixtureURL, encoding: .utf8))?.contains("## Added by E2E") == true
        }
        XCTAssertTrue(saved, "Cmd-S should persist '## Added by E2E' to fixture.md on disk.")

        // An outside write inside the watcher's 150ms debounce hides the save from it, and Shale
        // then asks rather than guess. Let it see the save first.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        let updatedText = try String(contentsOf: fixtureURL, encoding: .utf8) + "\n## External Reload Heading\n"
        try Data(updatedText.utf8).write(to: fixtureURL, options: .atomic)

        let reloadedOutline = app.buttons["shale.outlineHeading.external-reload-heading"]
        XCTAssertTrue(
            reloadedOutline.waitForExistence(timeout: 6) || app.staticTexts["External Reload Heading"].exists,
            "External disk write should auto-reload when document is clean."
        )
    }

    @MainActor
    func testS4ChecklistToggleAndSave() throws {
        let (app, fixtureURL, _) = try launchMacApp()

        let checkbox = app.buttons["shale.taskCheckbox.0"]
        XCTAssertTrue(checkbox.waitForExistence(timeout: 5))
        XCTAssertEqual(checkbox.label, "Incomplete task")

        checkbox.click()
        XCTAssertTrue(
            waitForCondition(timeout: 3.0) { checkbox.label == "Completed task" },
            "Clicking checkbox in Preview should toggle label to Completed task."
        )

        app.typeKey("s", modifierFlags: .command)
        let saved = waitForCondition(timeout: 5.0) {
            (try? String(contentsOf: fixtureURL, encoding: .utf8))?.contains("- [x] Verify unchecked task rendering in Preview") == true
        }
        XCTAssertTrue(saved, "Cmd-S should persist toggled '- [x]' task to disk.")
    }

    @MainActor
    func testS5ConfigReloadAndSettingsSync() throws {
        let (app, _, configURL) = try launchMacApp(configJSON: #"{"defaultViewMode":"Preview"}"#)

        XCTAssertTrue(app.descendants(matching: .any)["shale.previewPane"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["shale.sourceEditor"].exists)

        try Data(#"{"defaultViewMode":"Split"}"#.utf8).write(to: configURL, options: .atomic)
        app.typeKey("r", modifierFlags: [.command, .shift])

        XCTAssertTrue(app.descendants(matching: .any)["shale.sourceEditor"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["shale.previewPane"].waitForExistence(timeout: 5))

        app.typeKey(",", modifierFlags: .command)
        if !app.windows.element(boundBy: 1).waitForExistence(timeout: 2) {
            app.menuBars.menuBarItems["Shale"].click()
            let settingsMenuItem = app.menuItems["Settings…"]
            if settingsMenuItem.waitForExistence(timeout: 2) {
                settingsMenuItem.click()
            }
        }
        // A previous test may have left Settings on another tab (macOS persists tab selection).
        let generalTabCandidates: [XCUIElement] = [
            app.toolbars.buttons["General"].firstMatch,
            app.radioButtons["General"].firstMatch,
            app.buttons["General"].firstMatch
        ]
        for tab in generalTabCandidates where tab.exists {
            tab.click()
            break
        }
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
        let toggleElement = try XCTUnwrap(foundToggle, "Settings should expose showWordCountFooter toggle.")
        toggleElement.click()

        let synced = waitForCondition(timeout: 5.0) {
            guard let data = try? Data(contentsOf: configURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let value = json["showWordCountFooter"] as? Bool else {
                return false
            }
            return value == false
        }
        XCTAssertTrue(synced, "Changing Settings toggle should update config.json on disk.")
    }

    @MainActor
    func testS6WindowControlsAndOutlineNavigation() throws {
        let (app, _, _) = try launchMacApp()

        let pinButton = app.buttons["shale.pinButton"]
        XCTAssertTrue(pinButton.waitForExistence(timeout: 5))
        let initialPinLabel = pinButton.label

        app.typeKey("f", modifierFlags: [.command, .option])
        XCTAssertTrue(
            waitForCondition(timeout: 3.0) { pinButton.label != initialPinLabel },
            "Opt-Cmd-F should toggle floating pin button state."
        )
        app.typeKey("f", modifierFlags: [.command, .option])

        // Opt-Cmd-B hides the title bar with its toolbar, and restores both
        app.typeKey("b", modifierFlags: [.command, .option])
        XCTAssertTrue(
            waitForCondition(timeout: 5.0) { !pinButton.exists || !pinButton.isHittable },
            "Opt-Cmd-B should hide the toolbar."
        )
        app.typeKey("b", modifierFlags: [.command, .option])
        XCTAssertTrue(
            waitForCondition(timeout: 5.0) { pinButton.exists && pinButton.isHittable },
            "Opt-Cmd-B should bring the toolbar back."
        )

        // Opt-Cmd-S toggles outline sidebar
        let outlineSidebar = app.descendants(matching: .any)["shale.outlineSidebar"]
        XCTAssertTrue(outlineSidebar.waitForExistence(timeout: 3))
        app.typeKey("s", modifierFlags: [.command, .option])
        XCTAssertTrue(waitForCondition(timeout: 3.0) { !outlineSidebar.exists })
        app.typeKey("s", modifierFlags: [.command, .option])
        XCTAssertTrue(outlineSidebar.waitForExistence(timeout: 3))

        let diagramHeading = app.buttons["shale.outlineHeading.diagram"]
        XCTAssertTrue(diagramHeading.waitForExistence(timeout: 3))
        XCTAssertFalse(diagramHeading.isSelected)
        diagramHeading.click()
        XCTAssertTrue(
            waitForCondition(timeout: 5.0) { diagramHeading.isSelected },
            "Choosing an outline heading should reach it."
        )
    }

    @MainActor
    func testS7StreamingRepairExternalAppend() throws {
        let (app, fixtureURL, _) = try launchMacApp()

        XCTAssertTrue(app.staticTexts["Note"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Local deterministic fixture content requires no network access."].waitForExistence(timeout: 5))

        let appended = try String(contentsOf: fixtureURL, encoding: .utf8) + "\n\n```swift\nlet streamingLine = 42"
        try Data(appended.utf8).write(to: fixtureURL, options: .atomic)

        // The appended code shows while its fence is still open.
        let previewPane = app.windows.firstMatch.descendants(matching: .any)["shale.previewPane"]
        let streamed = previewPane.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "streamingLine", "streamingLine")
        ).firstMatch
        XCTAssertTrue(streamed.waitForExistence(timeout: 10), "The unfinished code block should render the appended line.")
        XCTAssertTrue(
            app.staticTexts["Note"].exists
                && app.staticTexts["Local deterministic fixture content requires no network access."].exists,
            "Appending an unclosed code fence should not break earlier preview segments."
        )
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }
    #endif

    #if os(iOS)
    /// Launches into `fixture.md` in the test directory, the way opening a file in place does.
    @MainActor
    private func launchIOSApp(
        fixtureContent: String = fixtureMarkdown,
        orientation: UIDeviceOrientation = .portrait
    ) throws -> (app: XCUIApplication, fixtureURL: URL) {
        XCUIDevice.shared.orientation = orientation
        let dir = try XCTUnwrap(testDirectory)
        let fixtureURL = dir.appendingPathComponent("fixture.md")
        try Data(fixtureContent.utf8).write(to: fixtureURL, options: .atomic)

        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launchEnvironment["SHALE_OPEN_FILE"] = fixtureURL.path
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Shale should launch into the foreground.")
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
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 8), "Source editor should be visible.")
        XCTAssertTrue(
            waitForCondition(timeout: 8.0) { (sourceEditor.value as? String)?.contains("Shale E2E Fixture") == true },
            "The file named by SHALE_OPEN_FILE should load into the editor."
        )
        return sourceEditor
    }

    private func diskText(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    @MainActor
    private func previewIsVisible(in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any).matching(identifier: "shale.previewPane").firstMatch.exists
            || app.staticTexts["Feature Matrix"].exists
    }

    @MainActor
    func testS9iOSAndiPadOSDocumentAndRotation() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 10),
            "Shale should launch into the foreground on iOS/iPadOS."
        )
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
        XCTAssertTrue(
            app.windows.firstMatch.waitForExistence(timeout: 5),
            "Expected active window on iOS/iPadOS."
        )

        // S9: Exercise orientation changes on iPhone/iPad Simulator and verify native layout survives
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(app.state, .runningForeground, "Shale should remain running in landscapeLeft.")
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native in landscapeLeft.")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertEqual(app.state, .runningForeground, "Shale should remain running in portrait.")
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native in portrait.")
        XCTAssertTrue(
            app.windows.firstMatch.waitForExistence(timeout: 5),
            "Shale should remain responsive with an active window after rotation."
        )
    }

    @MainActor
    func testS10iOSLaunchShowsWelcomeAndIconOnlyDefaultUI() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        // Must open on the welcome screen without auto-presenting the document browser/picker
        XCTAssertFalse(
            app.buttons["Create Document"].waitForExistence(timeout: 1.5),
            "iOS launch must not auto-open the document picker/browser."
        )
        XCTAssertFalse(app.otherElements["Browse View"].exists)
        XCTAssertFalse(app.tabBars["DOC.browsingModeTabBar"].exists)

        XCTAssertTrue(app.buttons["shale.welcome.open"].waitForExistence(timeout: 5), "The welcome screen should offer Open.")
        app.buttons["shale.welcome.new"].tap()

        XCTAssertTrue(
            app.textViews["shale.inlineEditor"].waitForExistence(timeout: 5),
            "New Document should open the formatted editor."
        )
        XCTAssertFalse(app.textViews["shale.sourceEditor"].exists, "Raw Markdown should not be the default.")

        // Default UI mode switcher should be icon-only (accessible via labels, without visible text segments)
        let modePicker = app.descendants(matching: .any)["shale.viewModePicker"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5), "View mode picker should exist on iOS.")
        XCTAssertTrue(app.buttons["Preview"].exists, "Preview mode button should be accessible.")
        XCTAssertTrue(app.buttons["Inline"].exists, "Inline mode button should be accessible.")
        XCTAssertTrue(app.buttons["Edit"].exists, "Edit mode button should be accessible.")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertFalse(
                app.buttons["shale.outlineButton"].exists,
                "iPad regular width shows the inline outline instead of the compact Outline button."
            )
        } else {
            XCTAssertTrue(app.buttons["shale.outlineButton"].exists, "Icon-only Outline button should exist.")
        }
    }

    @MainActor
    func testS11iOSScrollingInEditInlineAndPreview() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        app.buttons["shale.welcome.new"].tap()
        showSource(in: app)
        let sourceEditor = app.textViews["shale.sourceEditor"]
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 5))

        let longMarkdown = (1...45)
            .map { "## Section \($0)\n\nParagraph \($0) with enough text to scroll on iPhone." }
            .joined(separator: "\n\n")
        UIPasteboard.general.string = longMarkdown

        sourceEditor.tap()
        sourceEditor.press(forDuration: 1.0)
        let pasteItem = app.menuItems["Paste"]
        XCTAssertTrue(pasteItem.waitForExistence(timeout: 5), "Paste menu should appear in source editor.")
        pasteItem.tap()

        // Edit mode scrolling
        sourceEditor.swipeDown()
        XCTAssertTrue(sourceEditor.isHittable)

        // Inline mode scrolling
        let inlineBtn = app.buttons["Inline"]
        XCTAssertTrue(inlineBtn.waitForExistence(timeout: 3))
        inlineBtn.tap()
        let inlineEditor = app.textViews["shale.inlineEditor"]
        XCTAssertTrue(inlineEditor.waitForExistence(timeout: 5))
        inlineEditor.swipeUp()
        XCTAssertTrue(inlineEditor.isHittable)

        // Preview mode scrolling
        let previewBtn = app.buttons["Preview"]
        XCTAssertTrue(previewBtn.waitForExistence(timeout: 3))
        previewBtn.tap()

        let section1 = app.staticTexts["Section 1"]
        XCTAssertTrue(section1.waitForExistence(timeout: 5))
        let initialY = section1.frame.minY

        let previewScroll = app.scrollViews.firstMatch
        XCTAssertTrue(previewScroll.waitForExistence(timeout: 3))
        previewScroll.swipeUp()
        previewScroll.swipeUp()

        let scrolledY = section1.frame.minY
        XCTAssertLessThan(
            scrolledY,
            initialY - 150,
            "Preview ScrollView must scroll upward (initialY=\(initialY), scrolledY=\(scrolledY))."
        )
    }

    @MainActor
    private func focusAndType(_ text: String, in editor: XCUIElement, app: XCUIApplication) {
        editor.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2.0) {
            editor.tap()
        }
        app.typeText(text)
    }

    @MainActor
    func testS12iOSAutosavesOpenedFileInPlaceAndReloadsExternalEdits() throws {
        let (app, fixtureURL) = try launchIOSApp()
        let sourceEditor = loadedSourceEditor(in: app)

        // Typing is written back to the opened file without any explicit save.
        focusAndType("ShaleAutosaveMarker", in: sourceEditor, app: app)
        XCTAssertTrue(
            waitForCondition(timeout: 10.0) { diskText(fixtureURL).contains("ShaleAutosaveMarker") },
            "Edits should autosave in place to the opened file."
        )
        let saved = diskText(fixtureURL)
        XCTAssertTrue(saved.contains("# Shale E2E Fixture"), "Autosave must keep the start of the document.")
        XCTAssertTrue(saved.contains("Parse --> Preview[Preview Pane]"), "Autosave must keep the end of the document.")

        // Let the file watcher settle on the saved text before an external writer appends.
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        let handle = try FileHandle(forWritingTo: fixtureURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n\n## External Reload Heading\n".utf8))
        try handle.close()
        let external = diskText(fixtureURL)

        XCTAssertTrue(
            waitForCondition(timeout: 10.0) {
                (sourceEditor.value as? String)?.contains("External Reload Heading") == true
            },
            "An external write should reload into the editor once local edits are saved."
        )
        XCTAssertFalse(
            app.buttons["Keep Local Edits"].exists,
            "A saved document must reload without raising a conflict."
        )

        // A reload is not an edit: the external text must not be overwritten by a stale autosave.
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        XCTAssertEqual(diskText(fixtureURL), external, "Reloading from disk must not rewrite the file.")

        // Local edits + an external disk change must raise the conflict alert and block autosave.
        focusAndType("Z ", in: sourceEditor, app: app)
        let conflictHandle = try FileHandle(forWritingTo: fixtureURL)
        try conflictHandle.seekToEnd()
        try conflictHandle.write(contentsOf: Data("\n\n## External Conflict Heading\n".utf8))
        try conflictHandle.close()
        let externalConflict = diskText(fixtureURL)
        XCTAssertTrue(externalConflict.contains("External Conflict Heading"), "FileHandle write should be on disk.")

        // UIKit may expose an alert button by its title rather than its SwiftUI identifier.
        let keepLocalButton = app.alerts.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "shale.conflictBanner.keepLocal", "Keep Local Edits")
        ).firstMatch
        XCTAssertTrue(
            keepLocalButton.waitForExistence(timeout: 5.0),
            "External disk edit while local edits are unsaved should show the conflict alert."
        )
        // Wait longer than the 800ms autosave delay to prove autosave does not clobber disk.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(
            diskText(fixtureURL),
            externalConflict,
            "Autosave must not overwrite an external change while the conflict alert is showing."
        )

        // Choosing Keep Local Edits resolves the conflict and persists the local edits.
        keepLocalButton.tap()
        XCTAssertTrue(
            waitForCondition(timeout: 10.0) {
                let text = diskText(fixtureURL)
                return text.contains("Z ") && !text.contains("External Conflict Heading")
            },
            "Keep Local Edits should persist local edits to disk."
        )
        XCTAssertFalse(keepLocalButton.exists, "Keep Local Edits should dismiss the conflict alert.")
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }

    @MainActor
    func testS13iPadHardwareKeyboardShortcutsSwitchModesAndSave() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Hardware keyboard shortcuts are covered on iPad.")
        let (app, fixtureURL) = try launchIOSApp(orientation: .landscapeLeft)
        let sourceEditor = loadedSourceEditor(in: app)
        let inlineEditor = app.textViews["shale.inlineEditor"]

        // Establish scene focus before sending hardware keyboard shortcuts.
        sourceEditor.tap()

        // Cmd-1: Preview
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(waitForCondition(timeout: 5.0) { !sourceEditor.exists }, "Cmd-1 should hide the source editor.")
        XCTAssertTrue(waitForCondition(timeout: 5.0) { previewIsVisible(in: app) }, "Cmd-1 should show the preview.")

        // Cmd-4: Inline editor
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(inlineEditor.waitForExistence(timeout: 5), "Cmd-4 should show the inline editor.")

        // Cmd-3: Split shows the editor beside the preview in regular width
        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 5), "Cmd-3 should show the source editor.")
        XCTAssertTrue(waitForCondition(timeout: 5.0) { previewIsVisible(in: app) }, "Cmd-3 should keep the preview visible.")

        // Cmd-2: Edit only, then Cmd-S saves in place
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 5), "Cmd-2 should show the source editor.")
        XCTAssertFalse(inlineEditor.exists, "Cmd-2 should leave the inline editor.")
        sourceEditor.tap()
        app.typeText("ShaleCommandSaveMarker")
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(
            waitForCondition(timeout: 10.0) { diskText(fixtureURL).contains("ShaleCommandSaveMarker") },
            "Cmd-S should persist edits to the opened file."
        )
        XCTAssertFalse(app.alerts.firstMatch.exists, "Saving an opened file should not raise an error.")
        XCTAssertEqual(app.state, .runningForeground)
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testS14iPadOutlineSidebarSplitViewAndRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The inline outline sidebar needs regular width.")
        let (app, _) = try launchIOSApp(orientation: .landscapeLeft)
        let sourceEditor = loadedSourceEditor(in: app)

        // Regular width keeps the outline inline, so the compact Outline button is not needed.
        let diagramHeading = app.buttons["shale.outlineHeading.diagram"]
        XCTAssertTrue(diagramHeading.waitForExistence(timeout: 8), "The inline outline should list the fixture headings.")
        XCTAssertFalse(app.buttons["shale.outlineButton"].exists, "iPad should not fall back to the compact Outline sheet.")

        // Split mode shows the editor beside the preview, and the picker offers it.
        XCTAssertTrue(app.descendants(matching: .any)["shale.viewModePicker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Split"].exists, "Regular width should offer Split mode.")
        XCTAssertTrue(waitForCondition(timeout: 5.0) { previewIsVisible(in: app) }, "Split should show the preview pane.")

        diagramHeading.tap()
        XCTAssertTrue(
            waitForCondition(timeout: 5.0) { diagramHeading.isSelected },
            "Choosing an outline heading should select it."
        )

        // Preview only, then back to Split, by touch.
        app.buttons["Preview"].tap()
        XCTAssertTrue(waitForCondition(timeout: 5.0) { !sourceEditor.exists }, "Preview mode should hide the source editor.")
        app.buttons["Split"].tap()
        XCTAssertTrue(sourceEditor.waitForExistence(timeout: 5), "Split mode should restore the source editor.")

        // Rotation keeps the document, the outline, and the editor.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(diagramHeading.waitForExistence(timeout: 5), "The outline should survive rotation to portrait.")
        XCTAssertTrue(
            waitForCondition(timeout: 5.0) { (sourceEditor.value as? String)?.contains("Shale E2E Fixture") == true },
            "The opened document should survive rotation."
        )
        XCTAssertTrue(sourceEditor.isHittable, "The source editor should remain interactive after rotation.")
        XCTAssertTrue(waitForCondition(timeout: 5.0) { previewIsVisible(in: app) }, "Split preview should survive rotation.")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")
    }
    #endif
}
