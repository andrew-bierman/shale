import XCTest

final class ShaleUITests: XCTestCase {
    @MainActor
    func testPureNativeLaunchAndPlatformFlows() throws {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 10),
            "Shale should launch into the foreground."
        )
        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView.")

        #if os(macOS)
        if app.windows.count == 0 {
            app.typeKey("n", modifierFlags: .command)
        }

        let hasWindowOrDocumentState =
            app.windows.firstMatch.waitForExistence(timeout: 5)
            || app.sheets.firstMatch.exists
            || app.dialogs.firstMatch.exists
        XCTAssertTrue(hasWindowOrDocumentState, "Expected an active window or document-open state on macOS.")

        if app.windows.count > 0 {
            // S2: Exercise view mode shortcuts (Preview, Edit, Split, Inline)
            app.typeKey("1", modifierFlags: .command)
            app.typeKey("2", modifierFlags: .command)
            app.typeKey("3", modifierFlags: .command)
            app.typeKey("4", modifierFlags: .command)

            // S6: Exercise Outline Sidebar toggle (Opt+Cmd+S)
            app.typeKey("s", modifierFlags: [.command, .option])
            app.typeKey("s", modifierFlags: [.command, .option])
        }

        XCTAssertEqual(app.webViews.count, 0, "Shale must remain pure native without WKWebView after mode switches.")
        XCTAssertEqual(app.state, .runningForeground, "Shale should remain running in the foreground on macOS.")
        #endif

        #if os(iOS)
        // S9: Exercise orientation changes on iOS Simulator and verify native stability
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
        #endif
    }
}
