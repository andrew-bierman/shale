import ShaleCore
import SwiftUI
import XCTest
@testable import Shale

/// Each way the system can change the text, on the real text view with its symbols hidden: no
/// half of a symbol may be left showing, and undo must bring the note back exactly as it was.
@MainActor
final class HiddenSymbolEditTests: XCTestCase {
    #if os(macOS)
    private typealias TextView = InlineMacTextView
    #else
    private typealias TextView = InlineMobileTextView
    #endif

    /// Keeps what the editor reports, as the document would.
    private final class Saved { var text = "" }

    private let note = "a **bold** and [my link](https://x.com) end\n# T **big** one\n> `code` *soft*\n"
        + "```swift\nlet one\nlet two\n```\n| x | yes |\n|---|---|\n| 1 | 2 |\n"

    private func open(
        _ text: String, _ selection: NSRange, colorsCode: Bool = true
    ) throws -> (view: TextView, saved: Saved, close: () -> Void) {
        let saved = Saved()
        saved.text = text
        let coordinator = InlineMarkdownEditor.Coordinator(
            text: Binding(get: { saved.text }, set: { saved.text = $0 })
        )
        let frame = CGRect(x: 0, y: 0, width: 360, height: 500)
        let palette = ShaleTheme.system.palette(dark: false, highContrast: false)
        #if os(macOS)
        let view = TextView(frame: frame)
        view.allowsUndo = true
        view.string = text
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        #else
        let view = TextView(textKit1Frame: frame)
        view.smartInsertDeleteType = .no
        view.text = text
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        window.makeKeyAndVisible()
        #endif
        view.useFormattedGlyphs()
        view.acceptText()
        view.delegate = coordinator
        view.configure(palette: palette, isDark: false, options: InlineEditorOptions(symbols: .never, highlightCodeFences: colorsCode))
        view.applyInlineStyling()
        #if os(macOS)
        window.makeFirstResponder(view)
        view.setSelectedRange(selection)
        #else
        view.becomeFirstResponder()
        view.selectedRange = selection
        #endif
        // The text view only holds its delegate weakly.
        return (view, saved, {
            withExtendedLifetime(coordinator) {}
            #if os(macOS)
            window.orderOut(nil)
            #else
            window.isHidden = true
            #endif
        })
    }

    private func text(of view: TextView) -> String {
        #if os(macOS)
        view.string
        #else
        view.text
        #endif
    }

    private func visible(_ source: String) -> String {
        let text = NSMutableString(string: source), document = FormattedDocument(source)
        // A checkbox is drawn over its `[ ]`.
        let drawn = document.hiddenRanges + document.checkboxes.map(\.range)
        for range in drawn.sorted(by: { $0.location > $1.location }) { text.deleteCharacters(in: range) }
        return text as String
    }

    /// Runs one edit on every selection that starts or ends at a place worth trying.
    private func check(
        _ name: String, selecting: Bool = true, line: UInt = #line, _ edit: (TextView) -> Void
    ) throws {
        let source = note as NSString
        func range(_ text: String) -> NSRange { source.range(of: text) }
        let bold = range("bold"), link = range("my link"), big = range("big"), code = range("code"), soft = range("soft")
        let first = range("let one"), second = range("let two"), cell = range("yes")
        let selections = selecting
            ? [
                bold, NSRange(location: bold.location + 2, length: 2), NSRange(location: bold.location + 2, length: 8),
                link, NSUnionRange(range("and"), NSRange(location: link.location, length: 2)),
                big, code, soft, NSUnionRange(NSRange(location: bold.location + 1, length: 1), big),
                NSUnionRange(NSRange(location: big.location + 1, length: 1), NSRange(location: soft.location, length: 2)),
                first, NSUnionRange(soft, first), NSUnionRange(NSRange(location: first.location + 2, length: 1), second),
                NSUnionRange(second, cell), cell,
            ]
            : [bold, link, big, code, soft, first, second, cell].flatMap {
                [$0.location, $0.location + 1, NSMaxRange($0)].map { NSRange(location: $0, length: 0) }
            }
        var changes = 0
        for selection in selections {
            let (view, saved, close) = try open(note, selection)
            edit(view)
            #if os(iOS)
            // UIKit pastes a moment later.
            let deadline = Date().addingTimeInterval(name.hasPrefix("Paste") ? 5 : 0)
            while text(of: view) == note, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            #endif
            let after = text(of: view), place = "\(name) at \(selection)"
            if after != note { changes += 1 }
            // Code and table rows show the symbols of Markdown pasted into them.
            let showsPasted = name.hasPrefix("Paste \"*")
                && !FormattedEditing.takesLinks(in: FormattedDocument(note), selection: selection)
            XCTAssertFalse(
                !showsPasted && visible(after).contains { "*`[]()".contains($0) },
                "\(place) left a symbol: \(after.debugDescription)", line: line
            )
            XCTAssertEqual(saved.text, after, "\(place) should reach the document.", line: line)
            let undo = try XCTUnwrap(view.undoManager)
            var steps = 0
            while undo.canUndo, steps < 10 { undo.undo(); steps += 1 }
            XCTAssertEqual(text(of: view), note, "Undo should bring the note back after \(place).", line: line)
            XCTAssertEqual(saved.text, note, "Undo should reach the document after \(place).", line: line)
            while undo.canRedo, steps > 0 { undo.redo(); steps -= 1 }
            XCTAssertEqual(text(of: view), after, "Redo should repeat \(place).", line: line)
            close()
        }
        XCTAssertGreaterThan(changes, 0, "\(name) should change the text.", line: line)
    }

    func testAnAddressPastedOverPartOfCodeIsPasted() throws {
        let (view, saved, close) = try open("`code`", NSRange(location: 2, length: 2))
        defer { close() }
        copy("https://x.com")
        view.paste(nil)
        let deadline = Date().addingTimeInterval(10)
        while text(of: view) == "`code`", Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(text(of: view), "`chttps://x.come`")
        XCTAssertEqual(saved.text, "`chttps://x.come`")
    }

    func testTextThatOnlyDiffersInHowAccentsAreWrittenIsReadAgain() throws {
        let (view, _, close) = try open("\u{E9} **b**", NSRange(location: 0, length: 0))
        defer { close() }
        #if os(macOS)
        view.string = "e\u{301} **b**"
        #else
        view.text = "e\u{301} **b**"
        #endif
        view.acceptText()
        view.applyInlineStyling()
        #if os(macOS)
        view.setSelectedRange(NSRange(location: 6, length: 0))
        view.deleteBackward(nil)
        #else
        view.selectedRange = NSRange(location: 6, length: 0)
        view.deleteBackward()
        #endif
        XCTAssertTrue(text(of: view).utf16.elementsEqual("e\u{301} ".utf16), text(of: view).debugDescription)
    }

    /// Counts changes to the text or its styling.
    private final class StylingCount: NSObject {
        private(set) var changes = 0

        init(_ storage: NSTextStorage?) {
            super.init()
            NotificationCenter.default.addObserver(
                self, selector: #selector(changed), name: NSTextStorage.didProcessEditingNotification, object: storage
            )
        }

        @objc private func changed() { changes += 1 }

        func during(_ action: () -> Void) -> Int {
            let before = changes
            action()
            return changes - before
        }
    }

    private func moveCursor(in view: TextView, to text: String) {
        let range = NSRange(location: (self.text(of: view) as NSString).range(of: text).location, length: 0)
        #if os(macOS)
        view.setSelectedRange(range)
        #else
        view.selectedRange = range
        #endif
    }

    /// Lets the styling that waits for iOS's edit menu happen. Work on the main actor runs in order,
    /// so this does not depend on how fast the machine is.
    private func settle() {
        #if os(iOS)
        let turn = expectation(description: "Waiting work is done")
        Task { @MainActor in turn.fulfill() }
        wait(for: [turn], timeout: 30)
        #endif
    }

    func testMovingOnlyTheCursorDoesNotRestyle() throws {
        let (view, _, close) = try open(note, NSRange(location: 0, length: 0), colorsCode: false)
        defer { close() }
        settle()
        let count = StylingCount(view.textStorage)
        for word in ["bold", "my link", "big", "code", "soft", "end"] {
            XCTAssertEqual(count.during { moveCursor(in: view, to: word); settle() }, 0, "Moving to \(word) restyled the text.")
        }
        // Showing the symbols of the cursor's line does need it, which also shows that the count works.
        view.configure(
            palette: ShaleTheme.system.palette(dark: false, highContrast: false), isDark: false,
            options: InlineEditorOptions(symbols: .activeLine, highlightCodeFences: false)
        )
        view.applyInlineStyling()
        XCTAssertGreaterThan(count.during { moveCursor(in: view, to: "big"); settle() }, 0)
    }

    #if os(iOS)
    private final class MenuAnimation: NSObject, UIEditMenuInteractionAnimating {
        private var completions: [() -> Void] = []
        func addAnimations(_ animations: @escaping () -> Void) {}
        func addCompletion(_ completion: @escaping () -> Void) { completions.append(completion) }
        func finish() { completions.forEach { $0() } }
    }

    /// Styling while the selection changes, or while the edit menu opens or closes, can crash iOS.
    func testMovingTheCursorStylesOnlyOnceTheEditMenuRests() throws {
        for symbols in [MarkdownSymbols.never, .activeLine] {
            let (view, _, close) = try open("start\n\n| one | two |\n|---|---|\n| three | four |\n\n**end**\n", NSRange(location: 0, length: 0))
            defer { close() }
            view.configure(
                palette: ShaleTheme.system.palette(dark: false, highContrast: false), isDark: false,
                options: InlineEditorOptions(symbols: symbols)
            )
            view.applyInlineStyling()
            settle()
            let count = StylingCount(view.textStorage)
            XCTAssertEqual(count.during { moveCursor(in: view, to: "one") }, 0, "\(symbols) styled during the change.")
            XCTAssertGreaterThan(count.during { settle() }, 0, "\(symbols) should style after the change.")

            let delegate = try XCTUnwrap(view.delegate)
            let opening = MenuAnimation(), closing = MenuAnimation()
            delegate.textView?(view, willPresentEditMenuWith: opening)
            XCTAssertEqual(count.during { moveCursor(in: view, to: "end"); settle() }, 0, "\(symbols) styled as the menu opened.")
            delegate.textView?(view, willDismissEditMenuWith: closing)
            XCTAssertEqual(count.during { opening.finish(); settle() }, 0, "\(symbols) styled as the menu closed.")
            XCTAssertGreaterThan(count.during { closing.finish(); settle() }, 0, "\(symbols) should style once the menu rests.")

            delegate.textView?(view, willPresentEditMenuWith: MenuAnimation())
            XCTAssertGreaterThan(count.during { view.insertText("x") }, 0, "Typing should not wait.")
        }
    }

    /// The same with iOS's own menu, as quick taps would do it.
    func testMovingTheCursorAsTheEditMenuOpensAndCloses() throws {
        let (view, _, close) = try open(
            "start\n\n| one | two |\n|---|---|\n| three | four |\n" + String(repeating: "line\n", count: 60), NSRange(location: 0, length: 0)
        )
        defer { close() }
        settle()
        let menu = try XCTUnwrap(view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        for round in 0..<20 {
            moveCursor(in: view, to: round.isMultiple(of: 2) ? "one" : "start")
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: 80, y: 60)))
            RunLoop.current.run(until: Date().addingTimeInterval(Double(round % 5) * 0.06))
            moveCursor(in: view, to: round.isMultiple(of: 2) ? "start" : "one")
            if round.isMultiple(of: 3) { menu.dismissMenu() }
        }
        menu.dismissMenu()
        moveCursor(in: view, to: "one")
        let count = StylingCount(view.textStorage)
        let deadline = Date().addingTimeInterval(3)
        while count.changes == 0, Date() < deadline { settle() }
        XCTAssertGreaterThan(count.changes, 0, "The text should be styled once the menu is gone.")
    }
    #endif

    func testOnlyOpeningOrClosingABlockRestyles() throws {
        let (view, _, close) = try open(
            "start\nmiddle\n\n| one | two |\n|---|---|\n| three | four |\n\n> quote\n\n```swift\nlet a = 1\nlet b = 2\n```\nend\n",
            NSRange(location: 0, length: 0), colorsCode: false
        )
        defer { close() }
        settle()
        let count = StylingCount(view.textStorage)
        // A table shows its plain text while the cursor is in it.
        for (word, restyles) in [
            ("middle", false), ("one", true), ("four", false), ("quote", true), ("let a", false), ("let b", false), ("end", false),
        ] {
            XCTAssertEqual(count.during { moveCursor(in: view, to: word); settle() } > 0, restyles, "Moving to \(word)")
        }
    }

    func testOnlyMovingTheCursorByDeletingIsNothingToUndo() throws {
        let note = "```\na\n```\nend"
        let (view, _, close) = try open(note, NSRange(location: 10, length: 0))
        defer { close() }
        #if os(macOS)
        view.deleteBackward(nil)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 5, length: 0))
        #else
        view.deleteBackward()
        XCTAssertEqual(view.selectedRange, NSRange(location: 5, length: 0))
        #endif
        XCTAssertEqual(text(of: view), note)
        XCTAssertFalse(try XCTUnwrap(view.undoManager).canUndo)
    }

    func testATableCellWithCodeInALinksAddressIsDrawn() throws {
        let note = "| a | b |\n|---|---|\n| [a](`u`) | `c`**d** |\n\nend\n"
        let (view, _, close) = try open(note, NSRange(location: (note as NSString).length, length: 0))
        defer { close() }
        XCTAssertEqual(text(of: view), note)
    }

    func testStylesSwitchedOnAreForgottenWhenTypingElsewhere() throws {
        let (view, _, close) = try open("hello ", NSRange(location: 6, length: 0))
        defer { close() }
        view.applyFormat(.bold)
        moveCursor(in: view, to: "hello")
        for letter in "abcdefg" {
            #if os(macOS)
            view.insertText(String(letter), replacementRange: view.selectedRange())
            #else
            view.insertText(String(letter))
            #endif
        }
        XCTAssertEqual(text(of: view), "abcdefghello ")
    }

    func testStylesSwitchedOnForComposedTextStayWithTheCursor() throws {
        func compose(_ text: String, in view: TextView) {
            #if os(macOS)
            let none = NSRange(location: NSNotFound, length: 0)
            view.setMarkedText(text, selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
            view.insertText(text, replacementRange: none)
            #else
            view.setMarkedText(text, selectedRange: NSRange(location: 1, length: 0))
            view.unmarkText()
            #endif
        }
        for (moves, expected) in [(false, "\u{597D}**\u{597D}**\u{597D}"), (true, "\u{597D}\u{597D}\u{597D}")] {
            let (view, saved, close) = try open("\u{597D}\u{597D}", NSRange(location: 1, length: 0))
            defer { close() }
            view.applyFormat(.bold)
            #if os(macOS)
            if moves { view.setSelectedRange(NSRange(location: 2, length: 0)) }
            #else
            if moves { view.selectedRange = NSRange(location: 2, length: 0) }
            #endif
            compose("\u{597D}", in: view)
            XCTAssertEqual(text(of: view), expected)
            XCTAssertEqual(saved.text, expected)
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    func testCut() throws { try check("Cut") { $0.cut(nil) } }

    func testPaste() throws {
        for text in ["plain", "two\nlines", "https://y.com/a", "**ld**", "*a* [t](https://z.com)"] {
            copy(text)
            try check("Paste \(text.debugDescription)") { $0.paste(nil) }
        }
        copy("plain")
        try check("Paste at the cursor", selecting: false) { $0.paste(nil) }
    }

    func testAnAddressPastedIntoCodeStaysAsItIs() throws {
        let code = "```\nlet a\n```\n"
        copy("https://y.com/a")
        for selection in [NSRange(location: 8, length: 0), NSRange(location: 8, length: 1)] {
            let (view, _, close) = try open(code, selection)
            view.paste(nil)
            let deadline = Date().addingTimeInterval(10)
            while text(of: view) == code, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(text(of: view), selection.length == 0
                ? "```\nlet https://y.com/aa\n```\n" : "```\nlet https://y.com/a\n```\n")
            close()
        }
    }

    func testFormatCommands() throws {
        for action in MarkdownFormatAction.allCases where action != .link && action != .codeBlock {
            try check("\(action)") { $0.applyFormat(action) }
        }
    }

    #if os(macOS)
    func testTypingAndInputMethods() throws {
        for text in ["x", " ", "\u{1F389}"] {
            try check("Typing") { $0.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            try check("Typing", selecting: false) {
                $0.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        // Corrections, dictation and the emoji picker name the text they replace.
        try check("Replacing a word", selecting: false) { view in
            let word = view.selectionRange(forProposedRange: view.selectedRange(), granularity: .selectByWord)
            view.insertText("fixed", replacementRange: word)
        }
    }

    func testDeletingAndMovingByKey() throws {
        let commands: [(String, (InlineMacTextView) -> Void)] = [
            ("Delete", { $0.deleteBackward(nil) }), ("Forward Delete", { $0.deleteForward(nil) }),
            ("Option-Delete", { $0.deleteWordBackward(nil) }), ("Option-Forward Delete", { $0.deleteWordForward(nil) }),
            ("Command-Delete", { $0.deleteToBeginningOfLine(nil) }), ("To end of line", { $0.deleteToEndOfLine(nil) }),
            ("Control-K", { $0.deleteToEndOfParagraph(nil) }),
            ("To start of paragraph", { $0.deleteToBeginningOfParagraph(nil) }),
            ("Control-T", { $0.transpose(nil) }), ("Return", { $0.insertNewline(nil) }), ("Tab", { $0.insertTab(nil) }),
            ("Upper case", { $0.uppercaseWord(nil) }), ("Capitals", { $0.capitalizeWord(nil) }),
        ]
        for (name, command) in commands {
            try check(name, selecting: false) { view in
                command(view)
                // Some of these do nothing at some places.
                if name == "Control-T" || name == "Capitals" { view.insertText("x", replacementRange: view.selectedRange()) }
            }
        }
        try check("Delete a selection") { $0.deleteBackward(nil) }
        try check("Cut and yank") { $0.deleteToEndOfParagraph(nil); $0.yank(nil) }
    }

    func testComposing() throws {
        let none = NSRange(location: NSNotFound, length: 0)
        for selecting in [true, false] {
            try check("Composing", selecting: selecting) { view in
                for text in ["n", "ni"] {
                    view.setMarkedText(text, selectedRange: NSRange(location: text.count, length: 0), replacementRange: none)
                }
                view.insertText("\u{4F60}", replacementRange: none)
            }
        }
    }

    func testSymbolsShownKeepSeveralSelections() throws {
        let (view, _, close) = try open("one\ntwo\n", NSRange(location: 0, length: 0))
        let two = [NSValue(range: NSRange(location: 0, length: 1)), NSValue(range: NSRange(location: 4, length: 1))]
        view.selectedRanges = two
        XCTAssertEqual(view.selectedRanges.count, 1)
        view.configure(
            palette: ShaleTheme.system.palette(dark: false, highContrast: false), isDark: false,
            options: InlineEditorOptions(symbols: .always)
        )
        view.selectedRanges = two
        XCTAssertEqual(view.selectedRanges, two)
        close()
    }

    func testDroppingMovedText() throws {
        for (word, target) in [("bold", "end"), ("end", "bold"), ("my link", "one"), ("soft", "a **")] {
            let source = note as NSString
            let (view, saved, close) = try open(note, source.range(of: word))
            let drop = Drop(view: view, offset: NSMaxRange(source.range(of: target)))
            XCTAssertNotEqual(view.draggingEntered(drop), [])
            _ = view.draggingUpdated(drop)
            if view.prepareForDragOperation(drop), view.performDragOperation(drop) { view.concludeDragOperation(drop) }
            let after = text(of: view)
            print("DROP \(word) on \(target): \(after.debugDescription)")
            XCTAssertNotEqual(after, note)
            XCTAssertFalse(visible(after).contains { "*`[]()".contains($0) }, after)
            XCTAssertEqual(saved.text, after)
            while view.undoManager?.canUndo == true { view.undoManager?.undo() }
            XCTAssertEqual(text(of: view), note)
            close()
        }
    }

    /// Text dragged within the editor.
    private final class Drop: NSObject, NSDraggingInfo {
        private let view: NSTextView, point: NSPoint
        let draggingPasteboard = NSPasteboard(name: .init("shale.test.drag"))

        @MainActor init(view: NSTextView, offset: Int) {
            self.view = view
            let glyph = view.layoutManager!.glyphIndexForCharacter(at: offset)
            let rect = view.layoutManager!.boundingRect(
                forGlyphRange: NSRange(location: glyph, length: 1), in: view.textContainer!
            )
            let origin = view.textContainerOrigin
            point = view.convert(NSPoint(x: rect.minX + origin.x + 1, y: rect.midY + origin.y), to: nil)
            _ = view.writeSelection(to: draggingPasteboard, types: [.string])
        }

        var draggingDestinationWindow: NSWindow? { view.window }
        var draggingSourceOperationMask: NSDragOperation { [.move, .copy, .generic] }
        var draggingLocation: NSPoint { point }
        var draggedImageLocation: NSPoint { point }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { view }
        var draggingSequenceNumber: Int { 7 }
        var draggingFormation = NSDraggingFormation.none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(
            options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
            searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {}
    }
    #else
    func testTyping() throws {
        for text in ["x", " ", "\n", "\u{1F389}"] {
            try check("Typing") { $0.insertText(text) }
            try check("Typing", selecting: false) { $0.insertText(text) }
        }
    }

    func testDraggedTextIsMarkdown() throws {
        let (view, _, close) = try open(note, NSRange(location: 0, length: 0))
        defer { close() }
        let item = try XCTUnwrap(view.dragItems(for: NSRange(location: 6, length: 11)).first)
        let loaded = expectation(description: "dragged text")
        item.itemProvider.loadObject(ofClass: NSString.self) { object, _ in
            XCTAssertEqual(object as? String, "**ld** and [m](https://x.com)")
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 5)
    }

    func testDelete() throws {
        try check("Delete", selecting: false) { $0.deleteBackward() }
        try check("Delete a selection") { $0.deleteBackward() }
    }

    func testComposing() throws {
        for selecting in [true, false] {
            try check("Composing", selecting: selecting) { view in
                for text in ["n", "ni", "\u{4F60}"] {
                    view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
                }
                view.unmarkText()
            }
        }
    }

    /// Corrections, suggestions and dictation name the text they replace.
    func testReplacing() throws {
        for text in ["fixed", "", "two words"] {
            try check("Replacing a selection") { $0.replace($0.selectedTextRange!, withText: text) }
            try check("Replacing a word", selecting: false) { view in
                let cursor = view.selectedTextRange!.start
                let backward = UITextDirection(rawValue: UITextStorageDirection.backward.rawValue)
                let word = view.tokenizer.rangeEnclosingPosition(cursor, with: .word, inDirection: backward)
                    ?? view.textRange(from: cursor, to: cursor)!
                view.replace(word, withText: text)
            }
        }
    }

    /// Option-Delete and Command-Delete ask the delegate about the word or line, then replace it.
    func testDeletingAWordOrALine() throws {
        for unit in [UITextGranularity.word, .line] {
            try check("Deleting a \(unit == .word ? "word" : "line")", selecting: false) { view in
                let cursor = view.selectedTextRange!.start
                let backward = UITextDirection(rawValue: UITextStorageDirection.backward.rawValue)
                guard let start = view.tokenizer.position(from: cursor, toBoundary: unit, inDirection: backward),
                      let range = view.textRange(from: start, to: cursor) else { return }
                view.replace(range, withText: "")
            }
        }
    }
    #endif
}
