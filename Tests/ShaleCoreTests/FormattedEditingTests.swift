import Foundation
import Testing
@testable import ShaleCore

/// An editor with its Markdown symbols hidden, without the text view. `|` marks the cursor, and a
/// pair of them marks a selection.
private struct Editor {
    var source: String
    var selection: NSRange
    var typingStyles: Set<InlineTextStyle>?

    init(_ marked: String) {
        let parts = marked.components(separatedBy: "|")
        source = parts.joined()
        let start = parts[0].utf16.count
        selection = NSRange(location: start, length: parts.count > 2 ? parts[1].utf16.count : 0)
    }

    var document: FormattedDocument { FormattedDocument(source) }

    var marked: String {
        let text = NSMutableString(string: source)
        if selection.length > 0 { text.insert("|", at: NSMaxRange(selection)) }
        text.insert("|", at: selection.location)
        return text as String
    }

    /// What a person reads: no hidden symbols.
    var visible: String {
        let text = NSMutableString(string: source)
        for range in document.hiddenRanges.reversed() { text.deleteCharacters(in: range) }
        return text as String
    }

    /// Every whole symbol. A checkbox is drawn over its `[x]`. A table's row shows its symbols, but
    /// half of one is as wrong there as anywhere.
    static func symbolRanges(in text: String) -> [NSRange] {
        let document = FormattedDocument(text)
        let rows = document.lines.filter(\.isLiteral).flatMap { line in
            let row = document.text.substring(with: NSRange(location: line.location, length: line.end - line.location))
            guard row.contains("|") else { return [NSRange]() }
            return FormattedDocument(row).hiddenRanges
                .map { NSRange(location: $0.location + line.location, length: $0.length) }
        }
        return document.hiddenRanges + document.checkboxes.map(\.range) + rows
    }

    /// What a person reads of part of `text`.
    func reading(_ text: String, from start: Int = 0, upTo end: Int? = nil) -> String {
        let hidden = Self.symbolRanges(in: text)
        let units = Array(text.utf16)
        return String(decoding: (start..<(end ?? units.count)).filter { offset in
            !hidden.contains { NSLocationInRange(offset, $0) }
        }.map { units[$0] }, as: UTF16.self)
    }

    mutating func apply(_ result: FormattedEditing.Result) {
        if let edit = result.edit {
            source = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
            selection = edit.selection
        }
        typingStyles = result.typingStyles
    }

    mutating func replace(_ range: NSRange, with text: String) {
        if let result = FormattedEditing.replace(
            range, with: text, in: document, selection: selection, typingStyles: typingStyles
        ) {
            apply(result)
        } else {
            source = (source as NSString).replacingCharacters(in: range, with: text)
            selection = NSRange(location: range.location + text.utf16.count, length: 0)
            typingStyles = nil
        }
        selection = document.restingSelection(selection)
    }

    mutating func type(_ text: String) {
        for character in text { replace(selection, with: String(character)) }
    }

    mutating func backspace() {
        guard selection.length == 0 else { return replace(selection, with: "") }
        guard selection.location > 0 else { return }
        let range = (source as NSString).rangeOfComposedCharacterSequence(at: selection.location - 1)
        replace(range, with: "")
    }

    mutating func deleteForward() {
        guard selection.length == 0 else { return replace(selection, with: "") }
        guard selection.location < source.utf16.count else { return }
        replace((source as NSString).rangeOfComposedCharacterSequence(at: selection.location), with: "")
    }

    mutating func toggle(_ style: InlineTextStyle) {
        if let result = FormattedEditing.toggle(
            style, in: document, selection: selection, typingStyles: typingStyles
        ) { apply(result) }
    }

    mutating func moveRight() {
        selection = NSRange(location: document.offset(after: selection.location), length: 0)
        typingStyles = nil
    }

    mutating func moveLeft() {
        selection = NSRange(location: document.offset(before: selection.location), length: 0)
        typingStyles = nil
    }
}

private func edited(_ marked: String, _ change: (inout Editor) -> Void) -> String {
    var editor = Editor(marked)
    change(&editor)
    return editor.marked
}

@Suite("Editing with Markdown symbols hidden")
struct FormattedEditingTests {
    // MARK: Typing

    @Test("Typing Markdown turns into formatting", arguments: [
        ("**bold** next", "bold next"),
        ("*soft* next", "soft next"),
        ("~~gone~~ next", "gone next"),
        ("`code` next", "code next"),
        ("# Title", "Title"),
        ("### Title", "Title"),
        ("> Quote", "Quote"),
        ("a [link](https://x.com) b", "a link b"),
        ("- **a** b", "- a b"),
    ])
    func typingMarkdown(typed: String, visible: String) {
        var editor = Editor("|")
        editor.type(typed)
        #expect(editor.source == typed)
        #expect(editor.visible == visible)
        #expect(editor.selection.location == typed.utf16.count)
    }

    @Test("Typing inside and beside styled text", arguments: [
        ("**bo|ld**", "x", "**box|ld**"),
        ("**bold|**", "er", "**bolder|**"),
        ("**bold**|", " x", "**bold** x|"),
        ("**bold|**", " x", "**bold x|**"),
        ("**|bold**", "x", "**x|bold**"),
        ("**|bold**", " ", " |**bold**"),
        ("**a *b|***", "c", "**a *bc|***"),
        ("**a *b** c*|", "d", "**a *b** c*d|"),
        ("# |Title", "x", "# x|Title"),
        ("[la|bel](u)", "x", "[lax|bel](u)"),
    ])
    func typing(before: String, typed: String, after: String) {
        #expect(edited(before) { $0.type(typed) } == after)
    }

    @Test("Styles switched on for what is typed next")
    func typingStyles() {
        #expect(edited("a |") { $0.toggle(.bold); $0.type("b c"); $0.toggle(.bold); $0.type(" d") } == "a **b c** d|")
        #expect(edited("|") { $0.toggle(.bold); $0.toggle(.italic); $0.type("x") }.replacingOccurrences(of: "|", with: "") == "***x***")
        #expect(edited("|") { $0.toggle(.bold); $0.toggle(.bold); $0.type("x") } == "x|")
        #expect(edited("**bo|ld**") { $0.toggle(.bold); $0.type("x") } == "**bo**x|**ld**")
    }

    @Test("Code pasted into an empty line of a code block stays as it is", arguments: [
        "```\n|\n```", "```\n|", "```\na\n```\n\n```\n\n|\n```\nend",
    ])
    func pastingCode(note: String) {
        let code = "x = a**2 + b**2"
        #expect(edited(note) { $0.replace($0.selection, with: code) } == note.replacingOccurrences(of: "|", with: code + "|"))
        let editor = Editor(note)
        #expect(!FormattedEditing.takesLinks(in: editor.document, selection: editor.selection))
    }

    @Test("An empty line between two code blocks is not code")
    func emptyLineBetweenBlocks() {
        let editor = Editor("```\na\n```\n|\n```\nb\n```")
        #expect(FormattedEditing.takesLinks(in: editor.document, selection: editor.selection))
    }

    @Test("Composed text takes the styles switched on for it")
    func composingStyles() {
        let typing: (Set<InlineTextStyle>, Int) = ([.bold], 2)
        let result = FormattedEditing.repair(from: "a ", to: "a 你", typing: typing)
        #expect(result?.edit?.applying(to: "a 你") == "a **你**")
        let before = FormattedEditing.repair(from: "a あ", to: "a ああ", typing: typing)
        #expect(before?.edit?.applying(to: "a ああ") == "a **あ**あ")
        #expect(FormattedEditing.repair(from: "a b", to: "a b你", typing: typing) == nil)
    }

    @Test("Styles that cross are left as text, and links hold together")
    func crossingStyles() {
        func visible(_ text: String) -> String { Editor(text).visible }
        #expect(visible("**a *b** c*") == "a *b c*")
        #expect(visible("**a *b***") == "a b")
        #expect(visible("***a** b*") == "a b")
        #expect(visible("***a***") == "a")
        #expect(visible("*a [b* c](u)") == "*a b* c")
        #expect(visible("[terms*](u) apply*") == "terms* apply*")
        #expect(visible("~~a*~~ b*") == "a* b*")
        #expect(visible("__*a__ b*") == "*a b*")
        #expect(visible("**[a](`u`)**") == "a")
        #expect(edited("[terms*](u)| apply*") { $0.backspace() } == "[terms|](u) apply*")
        #expect(edited("__*a__ b*|") { $0.backspace() } == "__*a__ b|")
    }

    @Test("Two offsets look the same only with nothing to see between them")
    func looksSame() {
        for text in ["# a **b** [link](https://x.com) 👨‍👩‍👧é\n> `c`\n", "**a *b***\r\n- [ ] t", "```\nx\n```"] {
            let document = FormattedDocument(text)
            for first in 0...text.utf16.count {
                for second in first...text.utf16.count {
                    let index = document.lineIndex(at: first)
                    let units = document.units(of: document.lines[index])
                    let expected = index == document.lineIndex(at: second)
                        && FormattedDocument.unitIndex(at: first, in: units) == FormattedDocument.unitIndex(at: second, in: units)
                    #expect(document.looksSame(first, second) == expected, "\(text.debugDescription) \(first) \(second)")
                }
            }
        }
    }

    // MARK: Deleting

    @Test("Backspace", arguments: [
        ("**bold**|", "**bol|**"),
        ("**bold|**", "**bol|**"),
        ("**b|**", "|"),
        ("a **b**|", "a |"),
        ("**a b|**", "**a** |"),
        ("x**|bold**", "**|bold**"),
        ("# |Title", "|Title"),
        ("# |", "|"),
        ("- |item", "|item"),
        ("1. |item", "|item"),
        ("- [ ] |task", "|task"),
        ("> |quote", "|quote"),
        ("- |**bold**", "|**bold**"),
        ("one\n|two", "one|two"),
        ("one\n# |Two", "one\n|Two"),
        ("**a**\n|b", "**a**|b"),
        ("- \n|text", "- |text"),
        ("- one\n- [ ] \n|text", "- one\n- [ ] |text"),
        ("[label](https://x.com)|", "[labe|](https://x.com)"),
        ("[l](https://x.com)|", "|"),
        ("`c`|", "|"),
        ("👨‍👩‍👧**é**|", "👨‍👩‍👧|"),
        ("**a *b***|", "**a** |"),
        ("**a *b** c*|", "**a *b** c|"),
        ("**a *b|** c*", "**a *|** c*"),
    ])
    func backspace(before: String, after: String) {
        #expect(edited(before) { $0.backspace() } == after)
    }

    @Test("Forward delete", arguments: [
        ("a|**b**", "a|"),
        ("**bol|d**", "**bol|**"),
        ("**|bold**", "**|old**"),
        ("one|\n# Two", "one|Two"),
        ("one|\n- two", "one|two"),
        ("|\n# Two", "# |Two"),
        ("- |\ntwo", "- |two"),
    ])
    func forwardDelete(before: String, after: String) {
        #expect(edited(before) { $0.deleteForward() } == after)
    }

    @Test("Deleting a selection keeps the symbols in pairs", arguments: [
        ("a |b **c| d** e", "a | **d** e"),
        ("**a |b** c| d", "**a** | d"),
        ("**|bold|**", "|"),
        ("x |**bold**| y", "x | y"),
        ("[la|bel](u) a|b", "[la|](u)b"),
        ("# Ti|tle\n**b|old**", "# Ti|**old**"),
        ("|# Title\n|next", "|next"),
        ("**a|b|c**", "**a|c**"),
    ])
    func deleteSelection(before: String, after: String) {
        #expect(edited(before) { $0.backspace() } == after)
    }

    // MARK: Return

    @Test("Return", arguments: [
        ("# Title|", "# Title\n|"),
        ("# Ti|tle", "# Ti\n|tle"),
        ("# |Title", "\n# |Title"),
        ("- one|", "- one\n- |"),
        ("- one\n- |", "- one\n|"),
        ("- on|e", "- on\n- |e"),
        ("1. one|\n2. two", "1. one\n2. |\n3. two"),
        ("0. a|", "0. a\n1. |"),
        ("1. a\n1. b|\n1. c", "1. a\n1. b\n2. |\n1. c"),
        ("8. a|\n   more\n\n9. b\n10. c\n\nend", "8. a\n9. |\n   more\n\n10. b\n11. c\n\nend"),
        ("9223372036854775807. x|", "9223372036854775807. x\n|"),
        ("- [x] done|", "- [x] done\n- [ ] |"),
        ("> quote|", "> quote\n> |"),
        ("**bo|ld**", "**bo**\n**|ld**"),
        ("plain|", "plain\n|"),
    ])
    func returnKey(before: String, after: String) {
        #expect(edited(before) { $0.type("\n") } == after)
    }

    // MARK: Styles

    @Test("Bold on a selection", arguments: [
        ("a |word| b", "a **|word|** b"),
        ("a **|word|** b", "a |word| b"),
        ("**one |two| three**", "**one** |two| **three**"),
        ("|one **two**|", "**|one two|**"),
        ("a| word |b", "a **|word|** b"),
        ("|one\ntwo|", "**|one**\n**two|**"),
        ("# |Title|", "# **|Title|**"),
        ("*|soft|*", "***|soft|***"),
    ])
    func bold(before: String, after: String) {
        #expect(edited(before) { $0.toggle(.bold) } == after)
    }

    @Test("Bold, italic, strikethrough and code can be put on and taken off again", arguments: InlineTextStyle.allCases)
    func toggleTwice(style: InlineTextStyle) {
        var editor = Editor("some |plain words| here")
        editor.toggle(style)
        #expect(editor.visible == "some plain words here")
        #expect(editor.source != "some plain words here")
        editor.toggle(style)
        #expect(editor.marked == "some |plain words| here")
    }

    @Test("Styles do nothing in a code block")
    func codeBlock() {
        #expect(edited("```\n|code|\n```") { $0.toggle(.bold) } == "```\n|code|\n```")
    }

    // MARK: Links

    @Test("A link's address can be read, changed and removed")
    func links() throws {
        func set(_ marked: String, _ address: String) -> String {
            edited(marked) { editor in
                if let result = FormattedEditing.setLink(address, in: editor.document, selection: editor.selection) {
                    editor.apply(result)
                }
            }
        }
        let editor = Editor("see [the m|ap](https://a.com) ok")
        #expect(FormattedEditing.linkAddress(in: editor.document, selection: editor.selection) == "https://a.com")
        #expect(set("see [the m|ap](https://a.com) ok", "https://b.com") == "see [the map|](https://b.com) ok")
        #expect(set("see [the m|ap](https://a.com) ok", "") == "see the map| ok")
        #expect(set("see |the map| ok", "https://b.com") == "see [|the map|](https://b.com) ok")
        #expect(set("a `co|de` b", "https://b.com") == "a `code`[https://b.com](https://b.com)| b")
        #expect(set("see |", "https://b.com") == "see [https://b.com](https://b.com)|")
        #expect(FormattedEditing.linkAddress(in: Editor("a|b").document, selection: NSRange(location: 1, length: 0)) == nil)
    }

    // MARK: Copying

    @Test("Copied text is Markdown that stands on its own", arguments: [
        ("**some |bold| text**", "**bold**"),
        ("a |b **c| d**", "b **c**"),
        ("# |Title|", "Title"),
        ("|# Title\n|next", "# Title\n"),
        ("[a |link| here](u)", "[link](u)"),
        ("|plain| x", "plain"),
    ])
    func copying(marked: String, copied: String) {
        let editor = Editor(marked)
        #expect(FormattedEditing.markdown(in: editor.selection, of: editor.document) == copied)
    }

    // MARK: Moving

    @Test("Arrow keys stop once at each place on screen, both ways", arguments: [
        "a **b** c", "# T\n\n- **x** [y](https://z.com/a b)!", "***a***b", "> q\n> `c`", "- [ ] t\n1. n", "[l](u)[m](v)",
    ])
    func arrows(source: String) {
        var editor = Editor("|" + source)
        editor.selection.location = editor.document.cursorOffset(0)
        var rightward = [editor.selection.location]
        for _ in 0...source.utf16.count {
            let before = editor.selection.location
            editor.moveRight()
            guard editor.selection.location != before else { break }
            #expect(!editor.document.looksSame(before, editor.selection.location))
            rightward.append(editor.selection.location)
        }
        var leftward = [editor.selection.location]
        for _ in 0...source.utf16.count {
            let before = editor.selection.location
            editor.moveLeft()
            guard editor.selection.location != before else { break }
            leftward.append(editor.selection.location)
        }
        #expect(leftward.count == rightward.count)
        #expect(leftward.last == rightward.first)
    }

    @Test("The cursor never rests inside a hidden symbol")
    func resting() {
        let document = FormattedDocument("# A **bold** [link](https://example.com) end")
        for offset in 0...document.source.utf16.count {
            for place in [document.restingOffset(offset), document.cursorOffset(offset)] {
                #expect(!document.hiddenRanges.contains { $0.location < place && place < NSMaxRange($0) }, "offset \(offset)")
            }
        }
    }

    // MARK: Blocks

    @Test("Fences, quotes, tables and rules are found and hidden")
    func blocks() {
        let source = "> a\n> > b\n>> c\n\n```swift\nlet x\n\n```\n---\n| a | b |\n|:-:|--:|\n| 1 \\| 2 | `x|y` |\n"
        let document = FormattedDocument(source)
        func text(_ range: NSRange) -> String { (source as NSString).substring(with: range) }
        #expect(document.quotes.map { text($0.range) } == ["> a", "> > b\n>> c"])
        #expect(document.quotes.map(\.depth) == [1, 2])
        #expect(document.codeBlocks.map { text($0.range) } == ["```swift\nlet x\n\n```"])
        #expect(document.rules.map(text) == ["---"])
        #expect(document.tables.count == 1)
        #expect(document.tables.first?.alignments == [.center, .right])
        #expect(document.tables.first?.rows.map { $0.cells.map(\.text) } == [["a", "b"], ["1 \\| 2", "`x|y`"]])
        #expect(document.tables.first?.rows[0].cells.map { text(NSRange(location: $0.end - 1, length: 1)) } == ["a", "b"])
        let visible = NSMutableString(string: source)
        for range in document.hiddenRanges.reversed() { visible.deleteCharacters(in: range) }
        #expect(visible.hasPrefix("a\nb\nc\n\nswift\nlet x\n\n\n---\n|"))
    }

    @Test("A code block that is never closed runs to the end")
    func unclosed() {
        let document = FormattedDocument("a\n```\nb\n")
        #expect(document.codeBlocks.map(\.range) == [NSRange(location: 2, length: 6)])
        #expect(document.codeBlocks.first?.closing == nil)
    }

    @Test("A hidden closing fence cannot be selected by itself")
    func closingFenceSelection() {
        let document = FormattedDocument("```\nab\n```\n\nend")
        for range in [NSRange(location: 7, length: 3), NSRange(location: 8, length: 1)] {
            #expect(document.restingSelection(range).length == 0)
        }
        #expect(document.restingSelection(NSRange(location: 4, length: 2)) == NSRange(location: 4, length: 2))
    }

    /// Each case is the page width, the natural widths, the longest words and the result.
    @Test("Columns share the width they are given", arguments: [
        [[200], [50, 60], [20, 20], [50, 60]],
        [[200], [50, 500], [20, 40], [50, 150]],
        [[230], [300, 300, 30], [9, 9, 9], [100, 100, 30]],
        [[200], [120, 90, 400], [90, 30, 40], [90, 55, 55]],
        [[200], [300, 300], [300, 100], [150, 50]],
    ] as [[[CGFloat]]])
    func columns(sizes: [[CGFloat]]) {
        #expect(FormattedTable.columnWidths(natural: sizes[1], longestWord: sizes[2], total: sizes[0][0]) == sizes[3])
    }

    @Test("Typing a code block", arguments: [
        ("|\n# Next", "```", "```|\n\n```\n# Next"),
        ("|", "```swift\nlet a\nlet b", "```swift\nlet a\nlet b|\n```"),
        ("|", "```\na\n```", "```\na\n```|"),
        ("|\nend", "```\na\n```x", "```\na\n```\nx|end"),
        ("```\na\n```|", "\n", "```\na\n```\n|"),
        ("```\na\n```|", "b", "```\na\n```\nb|"),
        ("```|\na\n```", "`", "```|\na\n```"),
        ("```sw|\na\n```", "ift", "```swift|\na\n```"),
        ("```swift|\na\n```", "\n", "```swift\n|\na\n```"),
        ("```|swift\na\n```", "\n", "\n```|swift\na\n```"),
    ])
    func typingCode(before: String, typed: String, after: String) {
        #expect(edited(before) { $0.type(typed) } == after)
    }

    @Test("Backspace beside a code block or a rule", arguments: [
        ("```\n|\n```\nx", "|\nx"),
        ("```|\n\n```\nx", "|\nx"),
        ("```|swift\na\nb\n```\nx", "|a\nb\nx"),
        ("```swift\n|a\n```", "```swift|\na\n```"),
        ("```\na\n```\n|\nx", "```\na|\n```\nx"),
        ("```\na\n```\n|x", "```\na|\n```\nx"),
        ("```\na\n```\n**|x**", "```\na|\n```\n**x**"),
        ("```\na\n```|", "```\na|\n```"),
        ("```\na\n|b\n```", "```\na|b\n```"),
        ("a\n---\n|b", "a\n|b"),
    ])
    func backspaceAtFence(before: String, after: String) {
        #expect(edited(before) { $0.backspace() } == after)
    }

    @Test("Forward delete beside a code block", arguments: [
        ("```\na|\n```\nx", "```\na|\n```\nx"),
        ("a|\n```\nb\n```", "a|\n```\nb\n```"),
        ("|\n```\nb\n```", "```|\nb\n```"),
        ("```|\nb\n```", "```|\nb\n```"),
        ("**a|**\n```\nb\n```", "**a|**\n```\nb\n```"),
    ])
    func forwardDeleteAtFence(before: String, after: String) {
        #expect(edited(before) { $0.deleteForward() } == after)
    }

    @Test("Deleting a selection leaves a fence or takes the whole block", arguments: [
        ("one| two\n```\nco|de\n```", "one|\n```\nde\n```"),
        ("**one| two**\n```\nco|de\n```", "**one|**\n```\nde\n```"),
        ("|one\n```\nco|de\n```", "```|\nde\n```"),
        ("```\nco|de\n```\naf|ter", "```\nco|\n```\nter"),
        ("```\n|code\n```\naf|ter", "```\n|\n```\nter"),
        ("a|b\n```\ncode\n```\nc|d", "a|d"),
        ("|```\ncode\n```|\nx", "|\nx"),
        ("```|swift\ncode\n```|\nx", "|\nx"),
        ("```sw|ift\nco|de\n```", "```sw|\nde\n```"),
        ("a|b\n-|--\nc", "a|\nc"),
        ("```\na|a\n```\nmid\n```\nb|b\n```", "```\na|\n```\n```\nb\n```"),
        ("```\n|a\n|b\n```", "```\n|b\n```"),
    ])
    func deleteAcrossFences(before: String, after: String) {
        #expect(edited(before) { $0.backspace() } == after)
    }

    @Test("Typing over a selection that crosses a fence", arguments: [
        ("one| two\n```\nco|de\n```", "onex|\n```\nde\n```"),
        ("|```\nco|de\n```", "x|\n```\nde\n```"),
        ("```\nco|de\n```\naf|ter", "```\ncox|\n```\nter"),
        ("```\na\n```|\naf|ter", "```\na\n```\nx|ter"),
        ("```\na\n|```\naf|ter", "```\na\n```\nx|ter"),
        ("```\na\n|```\n|```\nb\n```\nrest", "```\na\n```\nx|\n```\nb\n```\nrest"),
        ("```\na\n```|\n|```\nb\n```\nrest", "```\na\n```\nx|\n```\nb\n```\nrest"),
        ("```\na\n```|\n|", "```\na\n```\nx|"),
        ("```\na\n```|\n```\nb|b\n```", "```\na\n```\nx|\n```\nb\n```"),
    ])
    func replaceAcrossFences(before: String, after: String) {
        #expect(edited(before) { $0.type("x") } == after)
    }

    @Test("The cursor passes over the end of a code block")
    func passingOver() {
        var editor = Editor("```\na|\n```\nb")
        editor.moveRight()
        #expect(editor.marked == "```\na\n```\n|b")
        editor.moveLeft()
        #expect(editor.marked == "```\na|\n```\nb")
        #expect(editor.document.restingOffset(7, from: 5) == 10)
        #expect(editor.document.restingOffset(7, from: 10) == 5)
    }

    @Test("Random editing never leaves half a code block", arguments: 1...60)
    func randomFences(seed: Int) {
        var random = Random(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
        for sample in ["One **bold**\n\n```swift\nlet a\n\nlet b\n```\n\nTwo\n```\nx\n```", "```\r\na\r\n```\r\nend\r\n---\r\n"] {
            var editor = Editor("|" + sample)
            for step in 0..<50 {
                let length = editor.source.utf16.count
                func whole(_ offset: Int) -> Int {
                    offset >= length ? length : (editor.source as NSString).rangeOfComposedCharacterSequence(at: offset).location
                }
                let start = whole(Int.random(in: 0...length, using: &random))
                let end = Bool.random(using: &random) ? start : max(start, whole(start + Int.random(in: 0...20, using: &random)))
                editor.selection = editor.document.restingSelection(NSRange(location: start, length: end - start))
                let before = editor
                switch Int.random(in: 0..<5, using: &random) {
                case 0: editor.type("w")
                case 1: editor.type("\n")
                case 2: editor.deleteForward()
                default: editor.backspace()
                }
                #expect(
                    editor.document.codeBlocks.allSatisfy { $0.closing != nil },
                    "seed \(seed) step \(step): \(before.marked.debugDescription) -> \(editor.marked.debugDescription)"
                )
            }
        }
    }

    @Test("Upper case and swapped letters keep their symbols")
    func lettersInPlace() {
        #expect(edited("a **|bold**") { $0.replace(NSRange(location: 2, length: 8), with: "**BOLD**") } == "a **BOLD**|")
        func transposed(_ marked: String) -> String {
            edited(marked) { editor in
                if let result = FormattedEditing.transpose(at: editor.selection.location, in: editor.document) { editor.apply(result) }
            }
        }
        #expect(transposed("a **|bold**") == "ab |**old**")
        #expect(transposed("a **bo|ld**") == "a **blo|d**")
        #expect(transposed("|ab") == "|ab")
    }

    // MARK: Everything at once

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }

    private static let samples = [
        "# Weekend\n\nWe leave **Friday after work** and *get back* late.\n\n- Tent\n- **Stove** with `two` cans\n",
        "A [campground map](https://example.com/a_b) and ~~old~~ **new *mixed* text** here.\r\n\r\n> A **quote**\r\n",
        "- [ ] one\n- [x] **two**\n\n1. first\n2. *second*\n\n```swift\nlet a = \"**no**\"\n```\n\n| a | b |\n| --- | --- |\n| 1 | **2** |\n",
        "Emoji 👩‍🚀 **bold 🎉** é_x_ __under__ 2 * 3 * 4 `a*b*` end",
    ]

    /// Long runs of random keys. Deleting must remove only what was selected or one visible
    /// character, and no edit may touch a line it was not made on.
    @Test("Random editing keeps the text a person sees", arguments: 1...40)
    func randomEditing(seed: Int) {
        var random = Random(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
        for sample in Self.samples {
            var editor = Editor("|" + sample)
            for step in 0..<60 {
                let length = editor.source.utf16.count
                func whole(_ offset: Int) -> Int {
                    offset >= length ? length : (editor.source as NSString).rangeOfComposedCharacterSequence(at: offset).location
                }
                let start = whole(Int.random(in: 0...length, using: &random))
                let end = Bool.random(using: &random) ? start : max(start, whole(start + Int.random(in: 0...12, using: &random)))
                editor.selection = editor.document.restingSelection(NSRange(location: start, length: end - start))
                editor.typingStyles = nil
                let before = editor
                let action = Int.random(in: 0..<6, using: &random)
                switch action {
                case 0: editor.type(["a", " ", "z b", "é"].randomElement(using: &random)!)
                case 1: editor.type("\n")
                case 2: editor.backspace()
                case 3: editor.deleteForward()
                default: editor.toggle(InlineTextStyle.allCases.randomElement(using: &random)!)
                }
                let note: Comment = "seed \(seed) step \(step) action \(action): \(before.marked.debugDescription) -> \(editor.marked.debugDescription)"
                #expect(NSMaxRange(editor.selection) <= editor.source.utf16.count, note)
                if action >= 4 {
                    #expect(editor.visible == before.visible, note)
                }
                // Symbols left without a partner can find one as the text around them changes, and
                // Markdown ignores more spaces at the start of a heading.
                if action == 0, before.selection.length == 0, !before.visible.contains(where: { "`*_~[".contains($0) }) {
                    #expect(editor.visible.utf16.count >= before.visible.utf16.count, note)
                }
                // Backspace can join a line to the one before it. Nothing earlier may change.
                let line = before.document.lineIndex(at: before.selection.location)
                let untouched = (before.source as NSString).substring(to: before.document.lines[max(0, line - 1)].location)
                #expect(Array(editor.source.utf16.prefix(untouched.utf16.count)) == Array(untouched.utf16), note)
            }
        }
    }

    /// Nothing a person reads in these has a symbol in it, so a symbol that shows was left behind.
    @Test("No edit of any selection leaves half a symbol", arguments: [
        "a **bold** and [my *soft* link](https://x.com) end", "a ***bold** soft* b *c **d*** ***e* f**", "# T **b**\n- [ ] ~~old~~ x\n> `code` q\n\nlast",
        "a **b** c\n```swift\nlet a\n\nlet b\n```\n> q\n---\nend",
    ])
    func everySelection(source: String) throws {
        let document = FormattedDocument(source)
        func check(_ result: FormattedEditing.Result?, _ plain: MarkdownEdit?, _ note: String) throws {
            guard let edit = result == nil ? plain : result?.edit else { return }
            let after = try #require(edit.applying(to: source))
            // A list item made into a heading shows its box as text, as Markdown has it.
            let visible = Editor(after).visible
                .replacingOccurrences(of: "[ ]", with: "")
            #expect(!visible.contains { "*`~[]()".contains($0) }, "\(note) -> \(after.debugDescription)")
            // Undo puts back what the edit says it took.
            let undo = MarkdownEdit(
                range: NSRange(location: edit.range.location, length: edit.replacement.utf16.count),
                replacement: (source as NSString).substring(with: edit.range), caret: 0
            )
            #expect(undo.applying(to: after) == source, "\(note)")
        }
        for start in 0...source.utf16.count {
            for end in start...source.utf16.count {
                let range = document.restingSelection(NSRange(location: start, length: end - start))
                let note = "\(range) from \(start)..<\(end)"
                for text in ["", "x", "two words", "one\ntwo", "**ld**", "*a* [t](v)", "**a**\n- *b*"] where range.length > 0 || !text.isEmpty {
                    // Code shows the symbols of what is pasted into it.
                    if text.contains("*"), !FormattedEditing.takesLinks(in: document, selection: range) { continue }
                    try check(
                        FormattedEditing.replace(range, with: text, in: document, selection: range),
                        MarkdownEdit(range: range, replacement: text, caret: 0), "\(note) \(text.debugDescription)"
                    )
                }
                guard range.length > 0 else { continue }
                for action in [MarkdownFormatAction.clearFormatting, .highlight, .heading(2), .blockquote, .bulletList] {
                    try check(FormattedEditing.format(action, in: document, selection: range), nil, "\(note) \(action)")
                }
                let link = FormattedEditing.setLink("https://y.com", in: document, selection: range)
                try check(link, nil, "\(note) link")
            }
        }
    }

    @Test("An address pasted into code does not become a link")
    func noLinksInCode() {
        let document = FormattedDocument("a\n```\nlet b\n```\n")
        for selection in [NSRange(location: 8, length: 0), NSRange(location: 6, length: 3), NSRange(location: 0, length: 9)] {
            #expect(!FormattedEditing.takesLinks(in: document, selection: selection))
            #expect(FormattedEditing.setLink("https://y.com", in: document, selection: selection) == nil)
        }
        #expect(FormattedEditing.takesLinks(in: document, selection: NSRange(location: 0, length: 1)))
    }

    @Test("A link cut where it meets a table stays whole")
    func joiningATableRow() {
        var editor = Editor("")
        editor.source = "| a | b |\n|---|---|\n| 1 | 2 |\nx [my *link*](u)\n"
        editor.selection = NSRange(location: 27, length: 6)
        editor.replace(editor.selection, with: "")
        #expect(editor.source == "| a | b |\n|---|---|\n| 1 | 2[my *link*](u)\n")
        editor.source = "x [link](u)\n| a | b |\n|---|---|\n"
        editor.selection = NSRange(location: 5, length: 9)
        editor.replace(editor.selection, with: "")
        #expect(editor.source == "x [li](u)a | b |\n|---|---|\n")
    }

    @Test("Pasted styles join the styles around them", arguments: [
        ("a **bo|ld** c", "**ld**", "a **boldld** c"), ("a b|c", "**ld**", "a b**ld**c"),
        ("**bo|ld**", "*a* [t](v)", "**bo*a* [t](v)ld**"), ("[a|b](u)", "x [t](v)", "[ax tb](u)"),
        ("`a|b`", "**ld**", "`aldb`"), ("`a|b` `c|d`", "x", "`axd`"), ("**a|b** **c|d**", "x", "**axd**"), ("***bold |\u{1F389}**| and*", "*a* [t](v)", "***bold a [t](v)** and*"),
        ("***bold |\u{1F389}**| and* __unde__", "*a* [t](v)", "***bold a [t](v)** and* __unde__"), ("|", "- **a**", "- **a**"), ("**a|**", "**b**\n**c**", "**ab**\n**c**"),
    ])
    func pastingStyles(marked: String, pasted: String, expected: String) {
        var editor = Editor(marked)
        editor.replace(editor.selection, with: pasted)
        #expect(editor.source == expected)
    }

    @Test("Code that holds a fence of its own gets longer fences around it", arguments: [
        ("```\na\n``|\nb\n```\nrest", "`", "````\na\n```|\nb\n````\nrest"),
        ("``` swift\n|\nb\n```  \nrest", "x\n````\ny", "````` swift\nx\n````\ny|\nb\n`````  \nrest"),
        ("````\n``|\nb\n````", "`", "````\n```|\nb\n````"),
        ("```|swift|\na\n```\nrest", "`", "```|swift|\na\n```\nrest"),
        ("```|swift|\na\n```\nrest", "`x`", "```|swift|\na\n```\nrest"),
        ("```sw|ift\na\n```\naf|ter", "`x`", "```sw|ift\na\n```\naf|ter"),
        ("```sw|ift\na\n```|\nafter", "`x`", "```sw|ift\na\n```|\nafter"),
        ("Hello |\nrest", "```swift\nb\n```\naf", "Hello \n```swift\nb\n```\naf|\nrest"),
        ("|bar\nrest", "fore\n```\na\n```", "fore\n```\na\n```\n|bar\nrest"),
        ("- |\nrest", "```\na\n```", "- \n```\na|\n```\nrest"),
        ("|\nrest", "```\na\n```", "```\na|\n```\nrest"),
    ])
    func fencesInCode(before: String, text: String, after: String) {
        #expect(edited(before) { $0.replace($0.selection, with: text) } == after)
    }

    @Test("Copied code brings both of its fences or neither", arguments: [
        ("```swift\nlet a\n|let b\n```\naf|ter", "```swift\nlet b\n```\naf"),
        ("be|fore\n```swift\nlet a|\nlet b\n```", "fore\n```swift\nlet a\n```"),
        ("be|fore\n```swift\nlet a\n|let b\n```", "fore\n```swift\nlet a\n```"),
        ("be|fore\n```|\nlet a\n```", "fore\n"),
        ("```\na|\n```\nmid\n```\nb|b\n```", "```\n\n```\nmid\n```\nb\n```"),
        ("```\na\n|```\naf|ter", "af"),
        ("```\n|a\nb|\n```", "a\nb"),
        ("```s|wif|t\na\n```", "wif"),
        ("|```swift\na\n```|", "```swift\na\n```"),
        ("a|b\n-|--\nc", "b\n---"),
    ])
    func copyingCode(marked: String, copied: String) {
        let editor = Editor(marked)
        #expect(FormattedEditing.markdown(in: editor.selection, of: editor.document) == copied)
    }

    @Test("No selection copies half a code block, and no fence put into code lets the code out", arguments: [
        "a\n```swift\nlet b\n\nlet c\n```\nmid\n```\nd\n```\nend", "```\r\na\r\nb\r\n```\r\nend\r\n", "~~~~ x\na\n~~\n~~~~  \nend",
    ])
    func everySelectionOfCode(note: String) {
        let document = FormattedDocument(note), length = note.utf16.count
        let places = (0...length).filter { $0 == 0 || $0 == length || document.text.character(at: $0 - 1) != 0x0D }
        for start in places {
            for end in places where end >= start {
                let range = document.restingSelection(NSRange(location: start, length: end - start))
                guard let block = document.codeBlocks.first(where: {
                    range.location > NSMaxRange($0.opening) && NSMaxRange(range) < $0.closing!.location
                }) else {
                    let copied = FormattedDocument(FormattedEditing.markdown(in: range, of: document) + "\nrest")
                    #expect(copied.lines.last?.isLiteral == false, "\(range): \(copied.source.debugDescription)")
                    continue
                }
                for text in ["```", "x\n~~~~\ny", "\n```\n"] {
                    let plain = MarkdownEdit(range: range, replacement: text, caret: 0)
                    let result = FormattedEditing.replace(range, with: text, in: document, selection: range)
                    let after = FormattedDocument((result == nil ? plain : result!.edit!).applying(to: note)!)
                    #expect(after.codeBlocks.count == document.codeBlocks.count, "\(range) \(text): \(after.source.debugDescription)")
                    #expect(after.codeBlocks.allSatisfy { $0.closing != nil }, "\(range) \(text): \(after.source.debugDescription)")
                    #expect(after.source.hasSuffix(document.text.substring(from: NSMaxRange(block.range))))
                }
            }
        }
    }

    @Test("Code pasted over any selection leaves the text after it as text", arguments: [
        "Hello there\n```\ncode\n```\nafter\nrest", "one **two**\n~~~ x\na\n~~~\n```\nb\n```\n- end\nrest",
    ])
    func pastingCodeAnywhere(note: String) {
        let document = FormattedDocument(note), limit = note.utf16.count - 5
        for start in 0...limit {
            for end in start...limit {
                let range = document.restingSelection(NSRange(location: start, length: end - start))
                for text in ["```\nx\n```", "a\n~~~\nx\n~~~\nb"] {
                    var editor = Editor("")
                    editor.source = note
                    editor.selection = range
                    editor.replace(range, with: text)
                    let after = FormattedDocument(editor.source)
                    #expect(after.lines.last?.isLiteral == false, "\(range) \(text.debugDescription): \(after.source.debugDescription)")
                    #expect(after.codeBlocks.allSatisfy { $0.closing != nil })
                }
            }
        }
    }

    @Test("Symbols of styles in a cell are hidden, apart or touching", arguments: [
        ("[docs](https://x.com)**new**", "docsnew"), ("`npm i`**required**", "npm irequired"),
        ("[a](`u`)", "a"), ("[a](`u`) and more", "a and more"), ("**a** *b*", "a b"), ("[](u)", "[](u)"),
    ])
    func cellSymbols(source: String, visible: String) {
        let text = NSMutableString(string: source)
        for range in FormattedDocument.hiddenRanges(inCell: source).reversed() { text.deleteCharacters(in: range) }
        #expect(text as String == visible)
    }

    @Test("Only a table, rule or opening fence around the whole selection is open")
    func openBlocks() {
        let document = FormattedDocument("a\n---\n```\nlet b\n```\n| a | b |\n|---|---|\n| 1 | 2 |\nend")
        func open(_ location: Int, _ length: Int = 0) -> Int? {
            document.openBlock(at: NSRange(location: location, length: length))
        }
        #expect(open(0) == nil)
        #expect(open(3) == 2)
        #expect(open(7) == 6)
        #expect(open(12) == nil)
        #expect(open(22) == 20)
        #expect(open(42) == 20)
        #expect(open(12, 12) == nil)
        #expect(open(51) == nil)
    }

    /// Notes with every kind of styling, and no symbol in the words a person reads.
    private static let styledNotes = [
        "# Trip *plan* one\n\nWe leave **Friday after work** and _get_ ~~back~~ late `now`.\n\n- Tent\n- **Stove** with `two` cans\n",
        "A [camp *ground* map](https://example.com/a_b) and ~~old~~ **new *mixed* text** here.\r\n\r\n> A **quote**\r\n> two\r\n",
        "- [ ] one **b**\n- [x] **two**\n  - deep [link](u)\n\n1. first\n2. *second*\n\n## ***both*** ways\n",
        "Emoji \u{1F469}\u{200D}\u{1F680} **bold \u{1F389}** and __under__ `a b` [**x**](https://y.com) end",
        "Say **hi**\n```swift\nlet a\n\nlet b\n```\n> q **r**\n>> deep\n---\n| x | yes |\n|---|---|\n| 1 | 2 |\nend *now*\n",
        "> q **r**\n> deep\n\n| x | yes |\n|---|---|\n| 1 | 2 |\nend *now* and [*a* link](u)\n- one **two**\n",
    ]

    /// Without the bullets and numbers that a list adds.
    private static func words(_ text: String) -> String {
        text.filter { !$0.isWhitespace && !$0.isNumber && !"-.[]".contains($0) }
    }

    private static func symbols(in source: String) -> String {
        let text = NSMutableString(string: source)
        for range in Editor.symbolRanges(in: source).sorted(by: { $0.location > $1.location }) {
            text.deleteCharacters(in: range)
        }
        return String((text as String).filter { "*_`~[]()#>".contains($0) })
    }

    /// Typing, deleting, replacing, pasting and formatting, hundreds of times over, each undone.
    @Test("Random edits leave no half symbols, touch nothing else and undo exactly", arguments: 1...60, [true, false])
    func randomEditsAndUndo(seed: Int, hidden: Bool) throws {
        var random = Random(state: UInt64(seed) &* 0xD134_2543_DE82_EF95)
        for note in Self.styledNotes {
            var editor = Editor("")
            editor.source = note
            var undo: [(edit: MarkdownEdit, source: String)] = []
            for step in 0..<40 {
                let before = editor.source, text = before as NSString
                func place(_ offset: Int) -> Int {
                    guard offset < text.length else { return text.length }
                    let isInLineEnding = offset > 0 && text.character(at: offset) == 0x0A && text.character(at: offset - 1) == 0x0D
                    return isInLineEnding ? offset - 1 : text.rangeOfComposedCharacterSequence(at: offset).location
                }
                let start = place(Int.random(in: 0...text.length, using: &random))
                let end = Bool.random(using: &random) ? start : max(start, place(start + Int.random(in: 0...25, using: &random)))
                var range = NSRange(location: start, length: end - start)
                let document = FormattedDocument(before)
                if hidden { range = document.restingSelection(range) }
                // A table's row shows its symbols and is edited as plain text, so a person can take
                // half of one on purpose.
                let lines = document.lines[document.lineIndex(at: range.location)...document.lineIndex(at: NSMaxRange(range))]
                let isStyledRow = lines.contains { line in
                    line.isLiteral && Editor.symbolRanges(in: before).contains { $0.location >= line.location && $0.location < line.end }
                }
                if isStyledRow { continue }
                let kind = Int.random(in: 0..<8, using: &random)
                var edit: MarkdownEdit?
                var typed = ""
                switch kind {
                case 0...4:
                    typed = ["", "x", " ", "two words", "\n", "one\ntwo", "\u{1F389}"].randomElement(using: &random)!
                    // Something copied with its styles. Code and tables would show its symbols.
                    if kind == 4, FormattedEditing.takesLinks(in: document, selection: range) {
                        typed = ["**ld**", "*a* [t](v)", "`c`"].randomElement(using: &random)!
                    }
                    guard range.length > 0 || !typed.isEmpty else { continue }
                    let plain = MarkdownEdit(range: range, replacement: typed, caret: range.location + typed.utf16.count)
                    edit = plain
                    if hidden, let result = FormattedEditing.replace(range, with: typed, in: document, selection: range) {
                        edit = result.edit
                    }
                    if hidden, kind < 4, Bool.random(using: &random) {
                        // The same edit, made by something that did not ask first.
                        let slipped = try #require(plain.applying(to: before))
                        let repaired = FormattedEditing.repair(from: before, to: slipped)?.edit?.applying(to: slipped) ?? slipped
                        #expect(Self.symbols(in: repaired) == "", "repair of \(before.debugDescription) \(range) \(typed.debugDescription)")
                    }
                case 5:
                    let style = InlineTextStyle.allCases.randomElement(using: &random)!
                    let action = [InlineTextStyle.bold: MarkdownFormatAction.bold, .italic: .italic, .code: .inlineCode][style] ?? .strikethrough
                    edit = hidden
                        ? FormattedEditing.toggle(style, in: document, selection: range)?.edit
                        : MarkdownFormatter.apply(action, to: before, selection: range)
                case 6:
                    edit = hidden
                        ? FormattedEditing.setLink("https://z.com", in: document, selection: range)?.edit
                        : MarkdownFormatter.pasteURL("https://z.com", into: before, selection: range)
                default:
                    let action = [MarkdownFormatAction.clearFormatting, .blockquote, .bulletList, .heading(2)].randomElement(using: &random)!
                    edit = hidden
                        ? FormattedEditing.format(action, in: document, selection: range)?.edit
                        : MarkdownFormatter.apply(action, to: before, selection: range)
                }
                guard let edit else { continue }
                let after = try #require(edit.applying(to: before))
                let what: Comment = "seed \(seed) step \(step) kind \(kind) \(typed.debugDescription) at \(range): \(before.debugDescription) -> \(after.debugDescription)"
                // Outside the lines it was made on, an edit changes nothing.
                let first = text.lineRange(for: NSRange(location: range.location, length: 0)).location
                let last = NSMaxRange(text.lineRange(for: NSRange(location: NSMaxRange(range), length: 0)))
                if kind < 7 {
                    #expect(after.utf16.starts(with: text.substring(to: first).utf16), what)
                    // A new item in a numbered list renumbers the ones after it.
                    func unnumbered(_ text: String) -> [Character] { text.filter { !$0.isNumber }.reversed() }
                    #expect(unnumbered(after).starts(with: unnumbered(text.substring(from: last))), what)
                }
                if hidden {
                    if kind != 7 { #expect(Self.symbols(in: after) == "", what) }
                    // The words that were not selected are all still there, in order.
                    if kind <= 4 {
                        let old = Editor("").reading(before, upTo: range.location), rest = Editor("").reading(before, from: NSMaxRange(range))
                        // A selection that starts before a code block and ends in it leaves the block its language.
                        let crossesFence = document.lines.contains {
                            $0.fence != nil && range.location < $0.next && NSMaxRange(range) > $0.location
                        }
                        let labels = crossesFence ? before.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("```") }
                            .map { Self.words($0.replacingOccurrences(of: "`", with: "")) } : []
                        let said = Self.words(Editor("").reading(after)), wanted = Self.words(old + Editor("").reading(typed) + rest)
                        #expect(said == wanted || labels.contains { !$0.isEmpty && said.replacingOccurrences(of: $0, with: "") == wanted.replacingOccurrences(of: $0, with: "") }, what)
                    }
                }
                let inverse = MarkdownEdit(
                    range: NSRange(location: edit.range.location, length: edit.replacement.utf16.count),
                    replacement: text.substring(with: edit.range), caret: 0
                )
                #expect(inverse.applying(to: after) == before, what)
                // A heading made of a list item shows the item's symbols, so it is not built on.
                guard kind < 7 else { continue }
                undo.append((inverse, before))
                editor.source = after
            }
            var source = editor.source
            for (edit, before) in undo.reversed() {
                source = try #require(edit.applying(to: source))
                #expect(source == before)
            }
            #expect(source == note)
        }
    }

    @Test("A long document stays quick to type in")
    func speed() {
        let source = String(repeating: Self.samples[0], count: 2_000)
        var editor = Editor("|" + source)
        editor.selection.location = source.utf16.count / 2
        let clock = ContinuousClock()
        let time = clock.measure { for _ in 0..<5 { editor.type("a") } }
        print("five keys in \(source.utf16.count) characters: \(time)")
        #expect(time < .seconds(5))
    }
}
