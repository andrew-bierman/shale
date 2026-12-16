import Foundation
import Testing
@testable import ShaleCore

@Suite("MarkdownFormatter")
struct InlineMarkdownFormattingTests {
    @Test("Toggles bold delimiters around selection and unwraps when already wrapped")
    func toggleBoldWrapAndUnwrap() {
        let source = "hello world"
        let wrappedEdit = MarkdownFormatter.apply(.bold, to: source, selection: NSRange(location: 6, length: 5))
        let wrapped = wrappedEdit.applying(to: source)
        #expect(wrapped == "hello **world**")

        let unwrappedEdit = MarkdownFormatter.apply(.bold, to: wrapped!, selection: NSRange(location: 8, length: 5))
        #expect(unwrappedEdit.applying(to: wrapped!) == "hello world")
    }

    @Test("Applies heading levels and strips back to plain text")
    func toggleHeadings() {
        let source = "Plan"
        let h2 = MarkdownFormatter.apply(.heading(2), to: source, selection: NSRange(location: 0, length: 0))
        #expect(h2.applying(to: source) == "## Plan")

        let h1 = MarkdownFormatter.apply(.heading(1), to: "## Plan", selection: NSRange(location: 3, length: 0))
        #expect(h1.applying(to: "## Plan") == "# Plan")

        let plain = MarkdownFormatter.apply(.heading(0), to: "# Plan", selection: NSRange(location: 2, length: 0))
        #expect(plain.applying(to: "# Plan") == "Plan")
    }

    @Test("Toggles task list and numbered list prefixes")
    func toggleLists() {
        let source = "First\nSecond"
        let numbered = MarkdownFormatter.apply(.numberedList, to: source, selection: NSRange(location: 0, length: source.utf16.count))
        #expect(numbered.applying(to: source) == "1. First\n2. Second")

        let unnumbered = MarkdownFormatter.apply(.numberedList, to: "1. First\n2. Second", selection: NSRange(location: 0, length: 18))
        #expect(unnumbered.applying(to: "1. First\n2. Second") == "First\nSecond")

        let task = MarkdownFormatter.apply(.taskList, to: "Item", selection: NSRange(location: 0, length: 0))
        #expect(task.applying(to: "Item") == "- [ ] Item")
    }

    @Test("Wraps selected text as Markdown link when pasting an HTTP(S) URL")
    func pasteURLWrapsSelection() {
        let source = "Read the docs here"
        let selection = NSRange(location: 9, length: 4) // "docs"
        let edit = MarkdownFormatter.pasteURL("https://tinycast.dev/docs", into: source, selection: selection)
        #expect(edit?.applying(to: source) == "Read the [docs](https://tinycast.dev/docs) here")

        // Non-URL text or empty selection should not intercept paste
        #expect(MarkdownFormatter.pasteURL("not a url", into: source, selection: selection) == nil)
        #expect(MarkdownFormatter.pasteURL("https://tinycast.dev", into: source, selection: NSRange(location: 0, length: 0)) == nil)
    }
}
