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
        if let testDirectory {
            try? FileManager.default.removeItem(at: testDirectory)
        }
        testDirectory = nil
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

        // Allow DocumentFileWatcher's 150ms debounce to settle lastDiskText after Cmd-S before external write.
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
        let toggleCandidates: [XCUIElement] = [
            app.switches["Show Word & Character Count Footer"],
            app.checkBoxes["Show Word & Character Count Footer"],
            app.switches["shale.settings.showWordCountFooter"],
            app.checkBoxes["shale.settings.showWordCountFooter"],
            app.descendants(matching: .any)["shale.settings.showWordCountFooter"]
        ]
        var foundToggle: XCUIElement?
        _ = waitForCondition(timeout: 5.0) {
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

        // Opt-Cmd-B hides and restores title bar
        app.typeKey("b", modifierFlags: [.command, .option])
        XCTAssertEqual(app.state, .runningForeground)
        app.typeKey("b", modifierFlags: [.command, .option])
        XCTAssertEqual(app.state, .runningForeground)

        // Opt-Cmd-S toggles outline sidebar
        let outlineSidebar = app.descendants(matching: .any)["shale.outlineSidebar"]
        XCTAssertTrue(outlineSidebar.waitForExistence(timeout: 3))
        app.typeKey("s", modifierFlags: [.command, .option])
        XCTAssertTrue(waitForCondition(timeout: 3.0) { !outlineSidebar.exists })
        app.typeKey("s", modifierFlags: [.command, .option])
        XCTAssertTrue(outlineSidebar.waitForExistence(timeout: 3))

        let diagramHeading = app.buttons["shale.outlineHeading.diagram"]
        XCTAssertTrue(diagramHeading.waitForExistence(timeout: 3))
        diagramHeading.click()
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testS7StreamingRepairExternalAppend() throws {
        let (app, fixtureURL, _) = try launchMacApp()

        XCTAssertTrue(app.staticTexts["Note"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Local deterministic fixture content requires no network access."].waitForExistence(timeout: 5))

        let appended = try String(contentsOf: fixtureURL, encoding: .utf8) + "\n\n```swift\nlet streamingLine = 42"
        try Data(appended.utf8).write(to: fixtureURL, options: .atomic)

        let repairedPreviewStillIntact = waitForCondition(timeout: 5.0) {
            app.staticTexts["Note"].exists
                && app.staticTexts["Local deterministic fixture content requires no network access."].exists
                && app.webViews.count == 0
        }
        XCTAssertTrue(repairedPreviewStillIntact, "Appending an unclosed code fence should not break earlier preview segments.")
    }
    #endif

    #if os(iOS)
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
    func testS10iOSLaunchNoAutoDocPickerAndIconOnlyDefaultUI() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        // Must open directly into the document workspace without auto-presenting the document browser/picker
        XCTAssertFalse(
            app.buttons["Create Document"].waitForExistence(timeout: 1.5),
            "iOS launch must not auto-open the document picker/browser."
        )
        XCTAssertFalse(app.otherElements["Browse View"].exists)
        XCTAssertFalse(app.tabBars["DOC.browsingModeTabBar"].exists)

        let sourceEditor = app.textViews["shale.sourceEditor"]
        XCTAssertTrue(
            sourceEditor.waitForExistence(timeout: 5),
            "Document workspace editor should be immediately visible on iOS launch."
        )

        // Default UI mode switcher should be icon-only (accessible via labels, without visible text segments)
        let modePicker = app.descendants(matching: .any)["shale.viewModePicker"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5), "View mode picker should exist on iOS.")
        XCTAssertTrue(app.buttons["Preview"].exists, "Preview mode button should be accessible.")
        XCTAssertTrue(app.buttons["Inline"].exists, "Inline mode button should be accessible.")
        XCTAssertTrue(app.buttons["Edit"].exists, "Edit mode button should be accessible.")
        XCTAssertTrue(app.buttons["shale.outlineButton"].exists, "Icon-only Outline button should exist.")
    }

    @MainActor
    func testS11iOSScrollingInEditInlineAndPreview() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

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
    #endif
}
