import Foundation
import Testing
@testable import ShaleCore

@Suite("InlineMarkdownFormatting Rich Toggles & TaskListEditor Batch Operations")
struct InlineFormattingAndTaskBatchTests {
    // MARK: - InlineMarkdownFormatting: Highlight, Inline/Display Math, Link Wrapping & Clear Formatting

    @Test("Highlight toggle wraps and unwraps ==markers== while preserving UTF-16 emoji offsets and whitespace")
    func highlightToggleUTF16AndWhitespace() throws {
        let source = "🚀 Launch key takeaway\u{0301} today"
        let ns = source as NSString
        let targetRange = ns.range(of: " key takeaway\u{0301} ")

        let wrappedEdit = MarkdownFormatter.apply(.highlight, to: source, selection: targetRange)
        let wrapped = try #require(wrappedEdit.applying(to: source))
        #expect(wrapped == "🚀 Launch ==key takeaway\u{0301}== today")

        // Unwrap when selection sits inside the `==...==` delimiters.
        let innerRange = (wrapped as NSString).range(of: "key takeaway\u{0301}")
        let unwrappedEdit = MarkdownFormatter.apply(.highlight, to: wrapped, selection: innerRange)
        #expect(unwrappedEdit.applying(to: wrapped) == source)

        // Unwrap when selection spans the `==...==` delimiters themselves.
        let outerRange = (wrapped as NSString).range(of: "==key takeaway\u{0301}==")
        let unwrappedOuter = MarkdownFormatter.apply(.highlight, to: wrapped, selection: outerRange)
        #expect(unwrappedOuter.applying(to: wrapped) == source)

        // Empty caret toggle is idempotent.
        let emptyOn = MarkdownFormatter.apply(.highlight, to: "ab", selection: NSRange(location: 1, length: 0))
        let emptyWrapped = try #require(emptyOn.applying(to: "ab"))
        #expect(emptyWrapped == "a====b")
        #expect(emptyOn.selection == NSRange(location: 3, length: 0))
        let emptyOff = MarkdownFormatter.apply(.highlight, to: emptyWrapped, selection: emptyOn.selection)
        #expect(emptyOff.applying(to: emptyWrapped) == "ab")
    }

    @Test("Inline math toggle wraps $...$ without corrupting $$...$$ display math, and displayMath toggles blocks")
    func inlineAndDisplayMathToggles() throws {
        let eq = "Compute E = mc^2 now"
        let range = (eq as NSString).range(of: "E = mc^2")
        let mathOn = MarkdownFormatter.apply(.inlineMath, to: eq, selection: range)
        let wrapped = try #require(mathOn.applying(to: eq))
        #expect(wrapped == "Compute $E = mc^2$ now")

        // Unwrap inline math from inner selection.
        let inner = (wrapped as NSString).range(of: "E = mc^2")
        let mathOff = MarkdownFormatter.apply(.inlineMath, to: wrapped, selection: inner)
        #expect(mathOff.applying(to: wrapped) == eq)

        // Inline math on `$$x + y$$` must NOT strip one `$` from display math delimiters.
        let displayInline = "$$x + y$$"
        let bodyRange = (displayInline as NSString).range(of: "x + y")
        let nested = MarkdownFormatter.apply(.inlineMath, to: displayInline, selection: bodyRange)
        #expect(nested.applying(to: displayInline) == "$$$x + y$$$")

        // Display math wraps and unwraps LF & CRLF lines cleanly.
        let crlfFormula = "intro\r\n\\int_0^1 x^2 dx\r\ntail"
        let formulaLoc = (crlfFormula as NSString).range(of: "\\int").location
        let blockOn = MarkdownFormatter.apply(.displayMath, to: crlfFormula, selection: NSRange(location: formulaLoc, length: 0))
        let blockWrapped = try #require(blockOn.applying(to: crlfFormula))
        #expect(blockWrapped == "intro\r\n$$\r\n\\int_0^1 x^2 dx\r\n$$\r\ntail")

        let fullMathRange = (blockWrapped as NSString).range(of: "$$\r\n\\int_0^1 x^2 dx\r\n$$")
        let blockOff = MarkdownFormatter.apply(.displayMath, to: blockWrapped, selection: fullMathRange)
        #expect(blockOff.applying(to: blockWrapped) == crlfFormula)
    }

    @Test("Link wrapping supports explicit destinations, toggles off existing links, and leaves images untouched")
    func linkWrappingAndUnwrapping() throws {
        let source = "Read 🧪 Shale Guide next"
        let sel = (source as NSString).range(of: "🧪 Shale Guide")

        let wrappedEdit = MarkdownFormatter.wrapLink(
            in: source,
            selection: sel,
            destination: "https://shale.app/docs(v2)"
        )
        let wrapped = try #require(wrappedEdit.applying(to: source))
        #expect(wrapped == "Read [🧪 Shale Guide](https://shale.app/docs(v2)) next")

        // Toggling `.link` while selecting the label unwraps the link back to plain text.
        let labelRange = (wrapped as NSString).range(of: "🧪 Shale Guide")
        let unwrappedFromLabel = MarkdownFormatter.apply(.link, to: wrapped, selection: labelRange)
        #expect(unwrappedFromLabel.applying(to: wrapped) == source)

        // Toggling `.link` while selecting the full `[label](url)` span also unwraps cleanly.
        let fullLinkRange = (wrapped as NSString).range(of: "[🧪 Shale Guide](https://shale.app/docs(v2))")
        let unwrappedFromFull = MarkdownFormatter.apply(.link, to: wrapped, selection: fullLinkRange)
        #expect(unwrappedFromFull.applying(to: wrapped) == source)

        // Empty caret with explicit destination places caret inside `[]` ready to type label.
        let emptyDest = MarkdownFormatter.wrapLink(
            in: "Go ",
            selection: NSRange(location: 3, length: 0),
            destination: "https://shale.app"
        )
        #expect(emptyDest.applying(to: "Go ") == "Go [](https://shale.app)")
        #expect(emptyDest.selection == NSRange(location: 4, length: 0))

        // Image syntax `![alt](src)` is not unwrapped by `.link`.
        let img = "![diagram](chart.png)"
        let imgEdit = MarkdownFormatter.apply(.link, to: img, selection: NSRange(location: 2, length: 7))
        #expect(imgEdit.applying(to: img) == "![[diagram](url)](chart.png)")
    }

    @Test("Clear formatting strips inline markers, links, WikiLinks, and block prefixes while keeping snake_case and emoji")
    func clearFormattingPreservesPlainContentAndUTF16() throws {
        let rich = "## 🚀 **Launch** ==plan== with `snake_case_id`, ~~old~~, $x_1$, [[Roadmap|Q4 Plan]], and [Docs](https://shale.app)"
        let fullRange = NSRange(location: 0, length: (rich as NSString).length)
        let clearedEdit = MarkdownFormatter.apply(.clearFormatting, to: rich, selection: fullRange)
        let cleared = try #require(clearedEdit.applying(to: rich))
        #expect(cleared == "🚀 Launch plan with snake_case_id, old, x_1, Q4 Plan, and Docs")

        // Selection inside immediately enclosing delimiters (`**Launch**`) strips the outer markers too.
        let launchInner = (rich as NSString).range(of: "Launch")
        let partial = MarkdownFormatter.apply(.clearFormatting, to: rich, selection: launchInner)
        let partialText = try #require(partial.applying(to: rich))
        #expect(partialText.hasPrefix("## 🚀 Launch ==plan=="))

        // Collapsed caret clears formatting on the active line only, leaving other lines and CRLF endings intact.
        let multi = "# Heading\r\n> - [x] **Ship** ==today==\r\nKeep *me*"
        let secondLineCaret = (multi as NSString).range(of: "Ship").location
        let lineCleared = MarkdownFormatter.apply(.clearFormatting, to: multi, selection: NSRange(location: secondLineCaret, length: 0))
        #expect(lineCleared.applying(to: multi) == "# Heading\r\nShip today\r\nKeep *me*")
    }

    @Test("Mid-surrogate and mid-CRLF UTF-16 selections snap safely without failing applying(to:)")
    func midSurrogateAndMidCRLFClamping() {
        let tricky = "😀\r\ne\u{0301}"
        // Offset 1 is mid-surrogate of 😀; offset 3 is mid-CRLF; offset 5 is mid-combining accent.
        for loc in 0...tricky.utf16.count {
            for len in 0...(tricky.utf16.count - loc) {
                for action in MarkdownFormatAction.allCases {
                    let edit = MarkdownFormatter.apply(action, to: tricky, selection: NSRange(location: loc, length: len))
                    let applied = edit.applying(to: tricky)
                    #expect(applied != nil, "Failed action \(action) at (\(loc), \(len))")
                }
            }
        }
    }

    // MARK: - TaskListEditor: Batch, Subtasks & Archive

    @Test("Batch check/uncheck updates targeted lines or ranges while ignoring fenced code and HTML comments")
    func batchSetTasksAndProgress() {
        let doc = [
            "# Sprint",
            "- [ ] Task A",
            "  * [x] Subtask A1",
            "<!-- - [ ] Comment decoy -->",
            "```md",
            "- [ ] Fence decoy",
            "```",
            "+ [ ] Task B"
        ].joined(separator: "\r\n")

        let initialProgress = TaskListEditor.progress(in: doc)
        #expect(initialProgress == TaskListProgress(total: 3, completed: 1))
        #expect(initialProgress.remaining == 2)

        // Batch check lines 2...8 (skipping fence & comment decoys, preserving CRLF and `*`/`+` markers).
        let rangeChecked = TaskListEditor.setTasks(in: doc, inLineRange: 2...8, checked: true)
        #expect(TaskListEditor.progress(in: rangeChecked) == TaskListProgress(total: 3, completed: 3))
        #expect(rangeChecked.contains("<!-- - [ ] Comment decoy -->"))
        #expect(rangeChecked.contains("- [ ] Fence decoy"))
        #expect(rangeChecked.contains("  * [x] Subtask A1\r\n"))
        #expect(rangeChecked.hasSuffix("+ [x] Task B"))

        // Batch uncheck specific line set.
        let partialUnchecked = TaskListEditor.setTasks(in: rangeChecked, onLines: [2, 8], checked: false)
        #expect(TaskListEditor.parse(partialUnchecked).map(\.isChecked) == [false, true, false])

        // Check all and uncheck all.
        let allChecked = TaskListEditor.setAllTasks(in: partialUnchecked, checked: true)
        #expect(TaskListEditor.progress(in: allChecked).fractionCompleted == 1.0)
        let allUnchecked = TaskListEditor.setAllTasks(in: allChecked, checked: false)
        #expect(TaskListEditor.progress(in: allUnchecked).completed == 0)
    }

    @Test("Subtask queries, addSubtask, cascading toggle, and bidirectional hierarchy sync handle nested trees")
    func subtaskHierarchyAndCascading() {
        let tree = """
        # Release
        - [ ] Ship v1.0
          - [x] Core engine
          - [ ] UI polish
            - [ ] Dark mode
        - [ ] Announce
        """

        let items = TaskListEditor.parse(tree)
        #expect(items.map(\.nestingDepth) == [0, 1, 1, 2, 0])
        #expect(TaskListEditor.subtasks(ofParentAt: 0, in: tree).map(\.text) == ["Core engine", "UI polish", "Dark mode"])
        #expect(TaskListEditor.subtasks(ofParentAt: 2, in: tree).map(\.text) == ["Dark mode"])
        #expect(TaskListEditor.subtasks(ofParentAt: 4, in: tree).isEmpty)

        // Append a subtask under "Ship v1.0" (inserts after its last descendant "Dark mode").
        let withAdded = TaskListEditor.addSubtask("Accessibility audit", underParentAt: 0, in: tree)
        #expect(TaskListEditor.subtasks(ofParentAt: 0, in: withAdded).map(\.text) == [
            "Core engine", "UI polish", "Dark mode", "Accessibility audit"
        ])

        // Toggle "Dark mode" (index 3 in `tree`) with hierarchy sync:
        // "Dark mode" becomes [x] -> parent "UI polish" becomes [x] -> root "Ship v1.0" (all children now [x]) becomes [x]!
        let syncedUp = TaskListEditor.toggleTaskSyncingHierarchy(in: tree, at: 3)
        #expect(TaskListEditor.parse(syncedUp).map(\.isChecked) == [true, true, true, true, false])

        // Unchecking "Core engine" (index 1) unchecks ancestor "Ship v1.0" while keeping "UI polish" & "Dark mode" checked!
        let syncedUncheck = TaskListEditor.toggleTaskSyncingHierarchy(in: syncedUp, at: 1)
        #expect(TaskListEditor.parse(syncedUncheck).map(\.isChecked) == [false, false, true, true, false])

        // Cascading toggle on root "Ship v1.0" checks the root and all 3 descendants together.
        let cascaded = TaskListEditor.toggleTaskCascading(in: tree, at: 0)
        #expect(TaskListEditor.parse(cascaded).map(\.isChecked) == [true, true, true, true, false])
    }

    @Test("archiveCompletedTasks moves completed task subtrees into ## Completed without duplicating existing archive entries")
    func archiveCompletedTasksCreatesAndAppendsCleanly() {
        let initial = """
        # Roadmap
        - [x] Setup repo
          - [x] Configure CI
        - [ ] Active work
          - [x] Partial child stays with open parent
        - [x] Ship beta
        """

        let firstArchive = TaskListEditor.archiveCompletedTasks(in: initial)
        let expectedFirst = """
        # Roadmap
        - [ ] Active work
          - [x] Partial child stays with open parent

        ## Completed
        - [x] Setup repo
          - [x] Configure CI
        - [x] Ship beta
        """
        #expect(firstArchive == expectedFirst)

        // Running archive again when nothing new is completed is an exact no-op (no duplicate heading or items).
        #expect(TaskListEditor.archiveCompletedTasks(in: firstArchive) == expectedFirst)

        // Completing "Active work" and archiving again appends cleanly to the existing `## Completed` section!
        let finishedAll = TaskListEditor.toggleTaskCascading(in: firstArchive, at: 0)
        let secondArchive = TaskListEditor.archiveCompletedTasks(in: finishedAll)
        let expectedSecond = """
        # Roadmap

        ## Completed
        - [x] Setup repo
          - [x] Configure CI
        - [x] Ship beta
        - [x] Active work
          - [x] Partial child stays with open parent
        """
        #expect(secondArchive == expectedSecond)
    }
}
