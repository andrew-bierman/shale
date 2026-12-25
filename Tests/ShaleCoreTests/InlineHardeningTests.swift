import Foundation
import Testing
@testable import ShaleCore

@Suite("Inline Markdown hardening")
struct InlineHardeningTests {
    private func styleRuns(_ source: String) -> [InlineStyleRun] {
        InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))
    }

    private func ranges(of kind: InlineStyleKind, in source: String) -> [NSRange] {
        styleRuns(source).filter { $0.kind == kind }.map(\.range)
    }

    // MARK: - MarkdownFormatter

    @Test("Italic on bold text adds italic instead of downgrading bold, and toggles back")
    func italicDoesNotConsumeBoldMarkers() {
        let bold = "**bold**"
        let on = MarkdownFormatter.apply(.italic, to: bold, selection: NSRange(location: 2, length: 4))
        #expect(on.applying(to: bold) == "***bold***")
        #expect(on.selection == NSRange(location: 7, length: 0))

        let both = "***bold***"
        let italicOff = MarkdownFormatter.apply(.italic, to: both, selection: NSRange(location: 3, length: 4))
        #expect(italicOff.applying(to: both) == "**bold**")
        let boldOff = MarkdownFormatter.apply(.bold, to: both, selection: NSRange(location: 3, length: 4))
        #expect(boldOff.applying(to: both) == "*bold*")

        // Selection that includes the markers.
        let wholeBold = MarkdownFormatter.apply(.italic, to: bold, selection: NSRange(location: 0, length: 8))
        #expect(wholeBold.applying(to: bold) == "***bold***")
        let wholeItalic = MarkdownFormatter.apply(.italic, to: "*bold*", selection: NSRange(location: 0, length: 6))
        #expect(wholeItalic.applying(to: "*bold*") == "bold")
        #expect(wholeItalic.selection == NSRange(location: 4, length: 0))
    }

    @Test("Toggling an inline delimiter at an empty caret twice restores text and caret")
    func emptyCaretToggleIsIdempotent() {
        let actions: [MarkdownFormatAction] = [.bold, .italic, .strikethrough, .inlineCode]
        for action in actions {
            let on = MarkdownFormatter.apply(action, to: "ab", selection: NSRange(location: 1, length: 0))
            let wrapped = on.applying(to: "ab") ?? ""
            let off = MarkdownFormatter.apply(action, to: wrapped, selection: on.selection)
            #expect(off.applying(to: wrapped) == "ab")
            #expect(off.selection == NSRange(location: 1, length: 0))
        }
    }

    @Test("Out-of-range, negative, and overflowing selections are clamped")
    func selectionsAreClamped() {
        let past = MarkdownFormatter.apply(.bold, to: "hi", selection: NSRange(location: 99, length: 5))
        #expect(past.applying(to: "hi") == "hi****")
        #expect(past.selection == NSRange(location: 4, length: 0))

        let notFound = MarkdownFormatter.apply(.bold, to: "hi", selection: NSRange(location: NSNotFound, length: 0))
        #expect(notFound.applying(to: "hi") == "hi****")

        let negative = MarkdownFormatter.apply(.bold, to: "hi", selection: NSRange(location: -3, length: -1))
        #expect(negative.applying(to: "hi") == "****hi")
        #expect(negative.selection == NSRange(location: 2, length: 0))

        let overflow = MarkdownFormatter.apply(.bold, to: "hi", selection: NSRange(location: 1, length: Int.max))
        #expect(overflow.applying(to: "hi") == "h**i**")
        #expect(overflow.selection == NSRange(location: 4, length: 0))
    }

    @Test("Every action yields an applicable edit with an in-bounds caret on edge-case sources")
    func everyActionProducesApplicableEdit() {
        let sources = [
            "", "a", "😀", "e\u{301}", "a\r\nb", "\r\n", "\n", "*", "**", "***", "``", "~~~~",
            "- [ ] x\n", "# h", "```\ncode\n```",
        ]
        for source in sources {
            let total = source.utf16.count
            let selections = [
                NSRange(location: 0, length: 0),
                NSRange(location: total, length: 0),
                NSRange(location: 0, length: total),
                NSRange(location: total + 10, length: 5),
                NSRange(location: -5, length: -5),
            ]
            for action in MarkdownFormatAction.allCases {
                for selection in selections {
                    let edit = MarkdownFormatter.apply(action, to: source, selection: selection)
                    let result = edit.applying(to: source)
                    #expect(result != nil)
                    #expect(edit.selection.location >= 0)
                    #expect(edit.selection.location <= (result ?? "").utf16.count)
                }
            }
        }
    }

    @Test("Empty source produces the bare markers")
    func emptySource() {
        let empty = NSRange(location: 0, length: 0)
        #expect(MarkdownFormatter.apply(.bold, to: "", selection: empty).applying(to: "") == "****")
        #expect(MarkdownFormatter.apply(.link, to: "", selection: empty).applying(to: "") == "[](url)")
        #expect(MarkdownFormatter.apply(.codeBlock, to: "", selection: empty).applying(to: "") == "```\n\n```")
        #expect(MarkdownFormatter.apply(.heading(1), to: "", selection: empty).applying(to: "") == "# ")
        #expect(MarkdownFormatter.apply(.taskList, to: "", selection: empty).applying(to: "") == "- [ ] ")
    }

    @Test("Wraps and unwraps selections made of surrogate pairs and combining marks")
    func emojiAndCombiningSelections() {
        let source = "a 😀 b"
        let on = MarkdownFormatter.apply(.bold, to: source, selection: NSRange(location: 2, length: 2))
        #expect(on.applying(to: source) == "a **😀** b")
        #expect(on.selection == NSRange(location: 6, length: 0))
        let wrapped = "a **😀** b"
        let off = MarkdownFormatter.apply(.bold, to: wrapped, selection: NSRange(location: 4, length: 2))
        #expect(off.applying(to: wrapped) == source)

        let accented = "e\u{301}"
        let italic = MarkdownFormatter.apply(.italic, to: accented, selection: NSRange(location: 0, length: 2))
        #expect(italic.applying(to: accented) == "*e\u{301}*")
        let wrappedAccent = "*e\u{301}*"
        let plain = MarkdownFormatter.apply(.italic, to: wrappedAccent, selection: NSRange(location: 0, length: 4))
        #expect(plain.applying(to: wrappedAccent) == accented)
        #expect(plain.selection == NSRange(location: 2, length: 0))
    }

    @Test("Line-based actions split CRLF lines and keep the caret on the edited line")
    func crlfLineActions() {
        let source = "Plan\r\nnext"
        let heading = MarkdownFormatter.apply(.heading(2), to: source, selection: NSRange(location: 0, length: 0))
        #expect(heading.applying(to: source) == "## Plan\r\nnext")
        #expect(heading.selection == NSRange(location: 7, length: 0))

        let two = "a\r\nb"
        let bullets = MarkdownFormatter.apply(.bulletList, to: two, selection: NSRange(location: 0, length: 4))
        #expect(bullets.applying(to: two) == "- a\r\n- b")
        #expect(bullets.selection == NSRange(location: 8, length: 0))

        let bulleted = "- a\r\n- b"
        let plain = MarkdownFormatter.apply(.bulletList, to: bulleted, selection: NSRange(location: 0, length: 8))
        #expect(plain.applying(to: bulleted) == two)

        let numbered = MarkdownFormatter.apply(.numberedList, to: two, selection: NSRange(location: 0, length: 4))
        #expect(numbered.applying(to: two) == "1. a\r\n2. b")
    }

    @Test("Code block wrapping preserves the document's line terminator")
    func codeBlockLineTerminators() {
        let crlf = "caf\u{E9}\r\nnext"
        let wrappedCRLF = MarkdownFormatter.apply(.codeBlock, to: crlf, selection: NSRange(location: 0, length: 0))
        #expect(wrappedCRLF.applying(to: crlf) == "```\r\ncaf\u{E9}\r\n```\r\nnext")
        #expect(wrappedCRLF.selection == NSRange(location: 9, length: 0))

        let lf = "let x\nnext"
        let wrappedLF = MarkdownFormatter.apply(.codeBlock, to: lf, selection: NSRange(location: 0, length: 0))
        #expect(wrappedLF.applying(to: lf) == "```\nlet x\n```\nnext")
        #expect(wrappedLF.selection == NSRange(location: 9, length: 0))

        let last = MarkdownFormatter.apply(.codeBlock, to: "abc", selection: NSRange(location: 1, length: 0))
        #expect(last.applying(to: "abc") == "```\nabc\n```")
        #expect(last.selection == NSRange(location: 7, length: 0))
    }

    @Test("Task list toggle recognises checked tasks and converts plain bullets")
    func taskListToggle() {
        let checked = MarkdownFormatter.apply(.taskList, to: "- [x] Done", selection: NSRange(location: 0, length: 0))
        #expect(checked.applying(to: "- [x] Done") == "Done")
        #expect(checked.selection == NSRange(location: 4, length: 0))

        let bullet = MarkdownFormatter.apply(.taskList, to: "- Item", selection: NSRange(location: 0, length: 0))
        #expect(bullet.applying(to: "- Item") == "- [ ] Item")

        let off = MarkdownFormatter.apply(.taskList, to: "- [ ] Item", selection: NSRange(location: 0, length: 0))
        #expect(off.applying(to: "- [ ] Item") == "Item")

        let mixed = "- [ ] a\nb"
        let all = MarkdownFormatter.apply(.taskList, to: mixed, selection: NSRange(location: 0, length: 9))
        #expect(all.applying(to: mixed) == "- [ ] a\n- [ ] b")
    }

    @Test("URL paste ignores text containing whitespace but trims the edges")
    func pasteURLRejectsWhitespace() {
        let selection = NSRange(location: 0, length: 4)
        #expect(MarkdownFormatter.pasteURL("https://example.com/a b", into: "docs", selection: selection) == nil)
        #expect(MarkdownFormatter.pasteURL("https://example.com\nmore text", into: "docs", selection: selection) == nil)
        let trimmed = MarkdownFormatter.pasteURL("  https://example.com/x\n", into: "docs", selection: selection)
        #expect(trimmed?.applying(to: "docs") == "[docs](https://example.com/x)")
    }

    // MARK: - InlineMarkdownStyler

    @Test("Triple markers style content as bold and italic with every marker covered")
    func tripleMarkers() {
        for source in ["***x***", "___x___"] {
            #expect(ranges(of: .bold, in: source) == [NSRange(location: 2, length: 2)])
            #expect(ranges(of: .italic, in: source) == [NSRange(location: 3, length: 3)])
            let markers = ranges(of: .syntaxMarker(hidden: false), in: source)
            #expect(markers.count == 4)
            #expect(markers.contains(NSRange(location: 0, length: 2)))
            #expect(markers.contains(NSRange(location: 2, length: 1)))
            #expect(markers.contains(NSRange(location: 4, length: 2)))
            #expect(markers.contains(NSRange(location: 6, length: 1)))
        }
    }

    @Test("Nested emphasis with different markers")
    func nestedEmphasis() {
        #expect(ranges(of: .bold, in: "**_x_**") == [NSRange(location: 2, length: 3)])
        #expect(ranges(of: .italic, in: "**_x_**") == [NSRange(location: 3, length: 1)])
    }

    @Test("Code spans and backslash escapes keep markers literal")
    func codeSpansAndEscapes() {
        let code = "`**a**` *b*"
        #expect(ranges(of: .bold, in: code).isEmpty)
        #expect(ranges(of: .inlineCode, in: code) == [NSRange(location: 1, length: 5)])
        #expect(ranges(of: .italic, in: code) == [NSRange(location: 9, length: 1)])

        let escaped = "\\*a\\* **b**"
        #expect(ranges(of: .italic, in: escaped).isEmpty)
        #expect(ranges(of: .bold, in: escaped) == [NSRange(location: 8, length: 1)])
    }

    @Test("Empty and unbalanced markers produce no runs")
    func emptyAndUnbalancedMarkers() {
        #expect(styleRuns("a **** b").isEmpty)
        #expect(styleRuns("a *b *c *d").isEmpty)
        #expect(styleRuns("a **b **c").isEmpty)
        #expect(ranges(of: .italic, in: "*a* *b") == [NSRange(location: 1, length: 1)])
        #expect(ranges(of: .italic, in: "a * b *c*") == [NSRange(location: 7, length: 1)])
    }

    @Test("Double underscores inside a word are not bold")
    func intrawordDoubleUnderscore() {
        #expect(styleRuns("snake__case__name").isEmpty)
        #expect(ranges(of: .bold, in: "__init__ runs") == [NSRange(location: 2, length: 4)])
    }

    @Test("Link destinations are not scanned for emphasis, labels still are")
    func linkDestinationsAreLiteral() {
        let source = "[a](http://x/__init__.py)"
        #expect(ranges(of: .bold, in: source).isEmpty)
        #expect(ranges(of: .italic, in: source).isEmpty)
        #expect(ranges(of: .link(url: "http://x/__init__.py"), in: source) == [NSRange(location: 1, length: 1)])

        #expect(ranges(of: .bold, in: "[**b**](u)") == [NSRange(location: 3, length: 1)])
    }

    @Test("CRLF line endings keep UTF-16 offsets aligned")
    func crlfOffsets() {
        let source = "**a**\r\n*b*"
        #expect(ranges(of: .bold, in: source) == [NSRange(location: 2, length: 1)])
        #expect(ranges(of: .italic, in: source) == [NSRange(location: 8, length: 1)])
    }

    @Test("Runs stay in bounds, non-empty, and on character boundaries for hostile input")
    func runInvariants() {
        let sources = [
            "", "*", "**", "***", "****", "`", "``", "[", "[](", "[a](", "![a](b)", "\\", "\\*",
            "# ", "#", "> ", ">", "- ", "- [ ] ", "- [x]", "1. ", "|", "|-|", "a|b\n-|-\n|",
            "```", "```\n", "~~~\ncode", "***x***", "**_x_**", "*a **b** c*",
            "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} **\u{1F44D}\u{1F3FD}** _e\u{301}_ `\u{1F680}`",
            "**a\r\n**b", "line\r\n\r\n# h\r\n", "\u{2028}*x*\u{2029}", "`*`*`*`", "~~a~~~",
            "_ _ _", "* * *", "[a](b(c)d) [e](f", "\\[a](b)", "**a**\n", "\n\n\n",
        ]
        for source in sources {
            let total = source.utf16.count
            let selections = [
                NSRange(location: 0, length: 0),
                NSRange(location: total, length: 0),
                NSRange(location: 0, length: total),
                NSRange(location: total + 10, length: 5),
                NSRange(location: NSNotFound, length: 0),
                NSRange(location: -5, length: -5),
                NSRange(location: 0, length: Int.max),
            ]
            for selection in selections {
                for run in InlineMarkdownStyler.styleRuns(in: source, activeSelection: selection) {
                    #expect(run.range.location >= 0)
                    #expect(run.range.length > 0)
                    #expect(NSMaxRange(run.range) <= total)
                    #expect(Range(run.range, in: source) != nil)
                }
            }
        }
    }

    @Test("A long line of unmatched openers is handled without styling anything")
    func manyUnmatchedOpeners() {
        let source = String(repeating: "*a ", count: 5_000)
        #expect(styleRuns(source).isEmpty)
    }

    @Test("Code fence extraction handles CRLF, unclosed, and empty fences")
    func codeFenceEdgeCases() {
        let crlf = "```swift\r\nlet x = 1\r\nlet y = 2\r\n```\r\n"
        let blocks = InlineMarkdownStyler.codeFenceBlocks(in: crlf)
        #expect(blocks.count == 1)
        #expect(blocks.first?.language == "swift")
        #expect(blocks.first?.source == "let x = 1\r\nlet y = 2")
        #expect(blocks.first?.bodyRange == NSRange(location: 10, length: 20))

        let unclosed = InlineMarkdownStyler.codeFenceBlocks(in: "```\ncode")
        #expect(unclosed.count == 1)
        #expect(unclosed.first?.language == nil)
        #expect(unclosed.first?.source == "code")
        #expect(unclosed.first?.bodyRange == NSRange(location: 4, length: 4))

        #expect(InlineMarkdownStyler.codeFenceBlocks(in: "```\n```").isEmpty)
        #expect(InlineMarkdownStyler.codeFenceBlocks(in: "").isEmpty)
    }
}
