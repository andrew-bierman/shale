import XCTest

final class ZFastTapProbe: XCTestCase {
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


    private var hits = 0

    /// Taps all over the note, each `gap` seconds after the last, then reads the text once.
    @MainActor
    private func burst(_ mode: String, menu: Bool, kind: String, gap: Double) throws {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let clean = XCUIApplication()
        clean.launchEnvironment["SHALE_RESET_CONFIG"] = "1"
        clean.launch()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        clean.terminate()
        let config = directory.appendingPathComponent("config.json"), file = directory.appendingPathComponent("p.md")
        try Data("{\"defaultViewMode\":\"Inline\",\"showMarkdownSymbols\":\"\(mode)\"}".utf8).write(to: config)
        try Data(Self.blocks.utf8).write(to: file)
        let app = XCUIApplication()
        app.launchEnvironment["SHALE_CONFIG_PATH"] = config.path
        app.launchEnvironment["SHALE_OPEN_FILE"] = file.path
        app.launchEnvironment["PROBE_NO_MENU"] = menu ? "0" : "1"
        let log = (ProcessInfo.processInfo.environment["PROBE_DIR"] ?? NSTemporaryDirectory()) + "/\(mode)-\(Int(Date().timeIntervalSince1970))"
        app.launchEnvironment["PROBE_LOG"] = log
        app.launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        let box = editor.frame
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 70, dy: 24)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let keyboard = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : 874
        // The bar of suggestions sits above the keys.
        let bottom = min(box.minY + 440, keyboard - 60)
        let text = Self.blocks
        XCTAssertEqual(editor.value as? String, text)
        var taps: [[NSNumber]] = [], at = 0.0
        for x in [70.0, 150, 110, 42] {
            for y in stride(from: Double(box.minY) + 24, to: Double(bottom), by: 12) {
                for _ in 0..<(kind == "double" ? 2 : kind == "triple" ? 3 : 1) {
                    taps.append([NSNumber(value: Double(box.minX) + x), NSNumber(value: y), NSNumber(value: at)])
                    at += kind == "single" ? gap : 0.1
                }
                if kind != "single" { at += gap }
            }
        }
        let sent = (NSClassFromString("FastTaps") as AnyObject).perform(NSSelectorFromString("send:"), with: taps)?
            .takeUnretainedValue() as? NSNumber
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard app.state == .runningForeground else {
            print("PROBE \(mode) menu=\(menu) \(kind) CRASHED state=\(app.state.rawValue)")
            return
        }
        let now = editor.value as? String ?? ""
        let same = now.replacingOccurrences(of: "- [ ] packed", with: "- [x] packed") == text
        print("PROBE \(mode) menu=\(menu) \(kind) gap=\(gap) taps=\(taps.count) in \(Int(at))s to y<\(Int(bottom)) sent=\(sent?.boolValue ?? false) \(same ? "SAME" : "CHANGED: \(now.debugDescription)")")
        if !same {
            hits += 1
            func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
            func value() -> String { editor.value as? String ?? "" }
            func isBack() -> Bool { value().replacingOccurrences(of: "- [ ] packed", with: "- [x] packed") == text }
            var shots = 0
            func step(_ name: String) {
                shots += 1
                try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(log)-\(shots)-\(name).png"))
                print("PROBE   \(name): back=\(isBack()) length=\(value().utf16.count) keyboard=\(app.keyboards.firstMatch.exists)")
            }
            func swipe() {
                _ = (NSClassFromString("FastTaps") as AnyObject).perform(NSSelectorFromString("swipeLeft3:"), with: [NSNumber(value: 250)])
                wait(1.5)
            }
            wait(2); step("start")
            if hits % 2 == 1 { swipe(); step("three-fingers") }
            app.typeKey("z", modifierFlags: .command); wait(0.5); app.typeKey("z", modifierFlags: .command); wait(0.5); step("command-z")
            app.typeKey("q", modifierFlags: []); wait(1); step("hardware-q")
            editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: 24)).tap(); wait(1.5); step("tapped")
            app.typeKey("q", modifierFlags: []); wait(1); step("hardware-q-after-tap")
            if app.keyboards.keys["q"].exists { app.keyboards.keys["q"].tap(); wait(1); step("screen-q") }
            app.typeKey("z", modifierFlags: .command); wait(0.5); app.typeKey("z", modifierFlags: .command); wait(0.5); step("command-z-again")
            swipe(); swipe(); step("three-fingers-again")
            FileManager.default.createFile(atPath: log + ".undo", contents: nil); wait(2.5); step("undo-called")
        }
        app.terminate()
    }

    @MainActor func testSingles() throws {
        for _ in 0..<60 where hits < 2 { try burst("Always", menu: false, kind: "single", gap: 0.15) }
    }

    @MainActor func testBurst() throws {
        for mode in ["Never", "Always"] {
            for menu in [false, true] {
                for (kind, gap) in [("single", 0.15), ("double", 0.25), ("triple", 0.25)] {
                    try burst(mode, menu: menu, kind: kind, gap: gap)
                }
            }
        }
    }
}
