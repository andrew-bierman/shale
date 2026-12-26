import XCTest

/// The repo's end-to-end fixture, copied somewhere the app may write next to.
private func copyFixture(into directory: URL) throws -> URL {
    let source = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/fixtures/e2e-fixture.md")
    let copy = directory.appendingPathComponent("e2e-fixture.md")
    try Data(contentsOf: source).write(to: copy)
    return copy
}

private func makeTestDirectory() throws -> URL {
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
    return directory
}

@MainActor
private func launchFixture(in directory: URL) throws -> XCUIApplication {
    let file = try copyFixture(into: directory)
    let config = directory.appendingPathComponent("config.json")
    try Data(#"{"defaultViewMode":"Edit"}"#.utf8).write(to: config, options: .atomic)
    let app = XCUIApplication()
    app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
    app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "Shale should launch into the foreground.")
    let editor = app.textViews.firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 20), "The source editor should be visible.")
    let loaded = NSPredicate(format: "value CONTAINS %@", "Shale E2E Fixture")
    XCTAssertEqual(
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: editor)], timeout: 15),
        .completed, "The fixture should load."
    )
    return app
}

#if os(macOS)
import PDFKit

/// Exports and prints through the real panels, and reads what the app wrote.
final class ExportUITests: XCTestCase {
    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        testDirectory = try makeTestDirectory()
    }

    override func tearDownWithError() throws {
        if let testDirectory { try? FileManager.default.removeItem(at: testDirectory) }
        testDirectory = nil
    }

    private func files(in directory: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
    }

    @MainActor
    private func openSavePDFPanel(_ app: XCUIApplication) -> XCUIElement {
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuItems["Save as PDF…"].click()
        let panel = app.sheets.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 15), "Save as PDF should open the save panel.")
        return panel
    }

    @MainActor
    func testSavedPDFReadsLikeThePreview() throws {
        let directory = try XCTUnwrap(testDirectory)
        let app = try launchFixture(in: directory)
        let output = directory.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let panel = openSavePDFPanel(app)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(output.path + "\r")
        let save = panel.buttons["Save"].exists ? panel.buttons["Save"] : panel.buttons["Export"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "The panel should offer to save.")
        save.click()

        let deadline = Date().addingTimeInterval(20)
        while files(in: output).isEmpty, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let name = try XCTUnwrap(files(in: output).first { $0.hasSuffix(".pdf") }, "The app should write the PDF.")
        let pdf = try XCTUnwrap(PDFDocument(url: output.appendingPathComponent(name)))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

        for cell in ["Surface", "Capability", "Status", "Quick Look", "Ready"] {
            XCTAssertTrue(text.contains(cell), "The table should keep \(cell): \(text)")
        }
        XCTAssertTrue(lines.contains("Note"), "The alert should have its title: \(text)")
        XCTAssertFalse(text.contains("[!"), "No raw alert marker: \(text)")
        XCTAssertFalse(lines.contains { $0.hasPrefix("flowchart LR") }, "The diagram should be drawn: \(text)")
    }

    @MainActor
    func testCancellingTheSavePanelLeavesNoFileAndNoAlert() throws {
        let directory = try XCTUnwrap(testDirectory)
        let app = try launchFixture(in: directory)
        let before = files(in: directory)

        let panel = openSavePDFPanel(app)
        panel.buttons["Cancel"].click()

        XCTAssertTrue(panel.waitForNonExistence(timeout: 10), "Cancel should close the panel.")
        XCTAssertFalse(app.dialogs.firstMatch.exists, "Cancelling is not an error.")
        XCTAssertEqual(files(in: directory), before)
    }

    @MainActor
    func testCommandPOpensThePrintSheetAndCancelReturnsToTheEditor() throws {
        let directory = try XCTUnwrap(testDirectory)
        let app = try launchFixture(in: directory)

        app.typeKey("p", modifierFlags: .command)
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "Command-P should open the print sheet.")
        XCTAssertTrue(sheet.buttons["Cancel"].waitForExistence(timeout: 10))
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Cancel should close the print sheet.")

        let editor = app.textViews.firstMatch
        editor.click()
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: .command)
        app.typeText("stillusable")
        XCTAssertTrue((editor.value as? String)?.contains("stillusable") == true, "The editor should take typing.")
    }
}
#else
/// Sorts after `ShaleUITests`, so its relaunches cannot disturb the hardware keyboard tests.
final class TouchExportUITests: XCTestCase {
    private var testDirectory: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        testDirectory = try makeTestDirectory()
    }

    override func tearDownWithError() throws {
        if let testDirectory { try? FileManager.default.removeItem(at: testDirectory) }
        testDirectory = nil
    }

    @MainActor
    func testPrintShowsTheSystemPrintScreen() throws {
        let app = try launchFixture(in: try XCTUnwrap(testDirectory))

        let more = app.navigationBars.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        // On iPhone this sits below the fold of the menu, so scroll as a user would.
        _ = app.buttons["Find & Replace…"].waitForExistence(timeout: 5)
        let share = app.buttons["Share & Export"]
        for _ in 0..<3 where !(share.exists && share.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(share.waitForExistence(timeout: 5), "The More menu should offer Share & Export.")
        share.tap()
        let print = app.buttons["Print…"]
        XCTAssertTrue(print.waitForExistence(timeout: 5), "Share & Export should offer Print.")
        print.tap()

        let printScreen = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Printer' OR label CONTAINS[c] 'Copies'")
        ).firstMatch
        XCTAssertTrue(printScreen.waitForExistence(timeout: 20), "The system print screen should appear.")
    }
}
#endif
