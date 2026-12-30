import Foundation
import Testing
@testable import ShaleCore

@Suite("Editor buffer hardening")
struct EditorBufferHardeningTests {
    // MARK: - TaskListEditor

    @Test func fencedCheckboxLinesCannotBeToggledByLineNumber() {
        let source = "```\n- [ ] code\n```\n- [ ] real\n"
        #expect(TaskListEditor.parse(source).map(\.lineNumber) == [4])
        #expect(TaskListEditor.taskStateRange(in: source, onLine: 2) == nil)
        #expect(TaskListEditor.toggleTask(in: source, onLine: 2) == source)
        #expect(TaskListEditor.taskStateRange(in: source, onLine: 4) == NSRange(location: 22, length: 1))
        #expect(TaskListEditor.toggleTask(in: source, onLine: 4) == "```\n- [ ] code\n```\n- [x] real\n")
    }

    @Test func taskTogglesIgnoreOutOfRangeTargets() {
        let source = "- [ ] only"
        #expect(TaskListEditor.toggleTask(in: source, onLine: 0) == source)
        #expect(TaskListEditor.toggleTask(in: source, onLine: 99) == source)
        #expect(TaskListEditor.toggleTask(in: source, at: -1) == source)
        #expect(TaskListEditor.toggleTask(in: source, at: 5) == source)
        #expect(TaskListEditor.parse("").isEmpty)
        #expect(TaskListEditor.toggleTask(in: "", at: 0) == "")
        #expect(TaskListEditor.taskStateRange(in: "", onLine: 1) == nil)
    }

    @Test func taskMarkerVariantsAndNearMisses() {
        let source = "* [X] Done\n\t+ [ ] tab\n1. [ ] ordered\n- [] none\n- [x]no space\n-[ ] tight"
        let tasks = TaskListEditor.parse(source)
        #expect(tasks.map(\.lineNumber) == [1, 2])
        #expect(tasks.map(\.isChecked) == [true, false])
        #expect(tasks.map(\.text) == ["Done", "tab"])

        let unchecked = TaskListEditor.toggleTask(in: source, at: 0)
        #expect(unchecked.hasPrefix("* [ ] Done\n\t+ [ ] tab\n"))
        #expect(TaskListEditor.toggleTask(in: unchecked, at: 0).hasPrefix("* [x] Done\n\t+ [ ] tab\n"))

        let lower = "- [ ] a\r\n  - [x] b"
        let once = TaskListEditor.toggleTask(in: lower, at: 1)
        #expect(once.utf8.elementsEqual("- [ ] a\r\n  - [ ] b".utf8))
        #expect(TaskListEditor.toggleTask(in: once, at: 1).utf8.elementsEqual(lower.utf8))
    }

    @Test func taskFencesNeedAMatchingCloser() {
        let mixed = "- [ ] a\n~~~\n- [ ] b\n```\n- [ ] c"
        #expect(TaskListEditor.parse(mixed).map(\.lineNumber) == [1])

        let longer = "````\n- [ ] in\n```\n- [ ] still\n````\n- [ ] out"
        #expect(TaskListEditor.parse(longer).map(\.lineNumber) == [6])
        #expect(TaskListEditor.toggleTask(in: longer, onLine: 4) == longer)
    }

    @Test func taskStateRangeCountsUTF16BeforeTheCheckbox() throws {
        let source = "😀 intro\r\n  - [ ] ☑️ e\u{301}\r\n"
        let task = try #require(TaskListEditor.parse(source).first)
        #expect(task.lineNumber == 2)
        #expect(task.text == "☑️ e\u{301}")
        #expect(TaskListEditor.taskStateRange(in: source, onLine: 2) == NSRange(location: 15, length: 1))
    }

    // MARK: - EditorFolding

    @Test func indentedCodeCommentsAreNotFoldableHeadings() {
        let spaces = "# Title\nintro\n\n    # install deps\n    npm install\n\nmore"
        let spaceRegions = EditorFolding.regions(in: spaces)
        #expect(spaceRegions.count == 1)
        #expect(spaceRegions.first?.kind == .heading(level: 1))
        #expect(spaceRegions.first?.startLine == 1)
        #expect(spaceRegions.first?.endLine == 7)

        let tabRegions = EditorFolding.regions(in: "# A\n\t# not\nb")
        #expect(tabRegions.map(\.startLine) == [1])
        #expect(tabRegions.map(\.endLine) == [3])

        let shallow = EditorFolding.regions(in: "# A\nx\n   ## B\ny")
        #expect(shallow.map(\.kind) == [.heading(level: 1), .heading(level: 2)])
        #expect(shallow.map(\.startLine) == [1, 3])
        #expect(shallow.map(\.endLine) == [4, 4])
    }

    @Test func inlineCodeStartingALineDoesNotOpenAFence() {
        let source = "```inline``` text\n# H\nbody\n"
        let regions = EditorFolding.regions(in: source)
        #expect(regions.count == 1)
        #expect(regions.first?.kind == .heading(level: 1))
        #expect(regions.first?.startLine == 2)
        #expect(regions.first?.endLine == 3)
        #expect(regions.first?.headerRange == NSRange(location: 18, length: 3))
        #expect(regions.first?.bodyRange == NSRange(location: 21, length: 5))
    }

    @Test("Fold regions stay in bounds and nest for every line ending",
          arguments: ["\n", "\r\n", "\r"])
    func foldRegionInvariants(ending: String) {
        let lines = ["# A", "text", "## B", "```js", "code", "```", "", "# C", "tail"]
        for source in [lines.joined(separator: ending), lines.joined(separator: ending) + ending] {
            let text = source as NSString
            let regions = EditorFolding.regions(in: source)
            #expect(regions.map(\.kind) == [
                .heading(level: 1), .heading(level: 2), .codeFence(language: "js"), .heading(level: 1),
            ])
            #expect(regions.map(\.startLine) == [1, 3, 4, 8])
            #expect(regions.map(\.endLine) == [6, 6, 6, 9])
            guard regions.count == 4 else { continue }

            #expect(text.substring(with: regions[2].headerRange) == "```js")
            #expect(text.substring(with: regions[2].bodyRange).utf16
                .elementsEqual((ending + "code" + ending + "```").utf16))
            #expect(text.substring(with: regions[3].headerRange) == "# C")

            for region in regions {
                #expect(region.headerRange.location >= 0)
                #expect(region.bodyRange.location == NSMaxRange(region.headerRange))
                #expect(NSMaxRange(region.bodyRange) <= text.length)
                #expect(region.startLine < region.endLine)
            }
            for outer in regions.indices {
                for inner in regions.indices where inner > outer {
                    let outerEnd = NSMaxRange(regions[outer].bodyRange)
                    let disjoint = regions[inner].headerRange.location >= outerEnd
                    let nested = NSMaxRange(regions[inner].bodyRange) <= outerEnd
                    #expect(disjoint || nested)
                }
            }
        }
    }

    @Test func foldingAtTheLastLineAndOutOfRangeOffsets() {
        let unclosed = EditorFolding.regions(in: "# A\n```\ncode")
        #expect(unclosed.map(\.kind) == [.heading(level: 1)])
        #expect(unclosed.first?.endLine == 3)
        #expect(unclosed.first?.bodyRange == NSRange(location: 3, length: 9))

        let fence = EditorFolding.regions(in: "```\ncode\n```")
        #expect(fence.map(\.kind) == [.codeFence(language: nil)])
        #expect(fence.first?.startLine == 1)
        #expect(fence.first?.endLine == 3)
        #expect(fence.first?.bodyRange == NSRange(location: 3, length: 9))

        #expect(EditorFolding.regions(in: "\n\n").isEmpty)
        #expect(EditorFolding.regions(in: "```").isEmpty)

        let source = "# A\nb"
        #expect(EditorFolding.region(containing: 5, in: source)?.startLine == 1)
        #expect(EditorFolding.region(containing: 6, in: source) == nil)
        #expect(EditorFolding.region(containing: -1, in: source) == nil)
        #expect(EditorFolding.region(containing: 0, in: "") == nil)
    }

    // MARK: - EditorGeometry

    @Test func paragraphsClampInvalidSelections() {
        let source = "a\nb"
        #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: -5, length: 0))
            == [NSRange(location: 0, length: 2)])
        #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: NSNotFound, length: 0))
            == [NSRange(location: 2, length: 1)])
        #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: 1, length: 100))
            == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 1)])
        #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: 1, length: -3))
            == [NSRange(location: 0, length: 2)])
        #expect(EditorGeometry.paragraphs(in: "", selection: NSRange(location: 0, length: 0))
            == [NSRange(location: 0, length: 0)])
        #expect(EditorGeometry.paragraphs(in: "a\rb", selection: NSRange(location: 2, length: 0))
            == [NSRange(location: 2, length: 1)])
        #expect(EditorGeometry.paragraphs(in: "x\n😀", selection: NSRange(location: 4, length: 0))
            == [NSRange(location: 2, length: 2)])
    }

    // MARK: - EditorSourceSync

    @Test func sourceSyncDoesNotEchoItsOwnPublish() {
        var sync = EditorSourceSync(source: "a")
        #expect(sync.commit(editor: "a", document: "a") == .unchanged)
        #expect(sync.commit(editor: "ab", document: "a") == .publishEditor)
        let echoed = sync.acceptDocument("ab")
        #expect(!echoed)
        let external = sync.acceptDocument("abc")
        #expect(external)
        let repeated = sync.acceptDocument("abc")
        #expect(!repeated)

        var empty = EditorSourceSync(source: "")
        #expect(empty.commit(editor: "", document: "") == .unchanged)
        #expect(empty.commit(editor: "x", document: "") == .publishEditor)

        var endings = EditorSourceSync(source: "a\n")
        let lineEndingChanged = endings.acceptDocument("a\r\n")
        #expect(lineEndingChanged)
    }

    // MARK: - Source lines

    @Test func sourceLinesKeepUTF16OffsetsAcrossLineEndings() {
        let source = "a😀\r\nb\rc\n\nlast"
        let lines = MarkdownSourceLine.split(source)
        #expect(lines.map { String($0.content) } == ["a😀", "b\rc", "", "last"])
        #expect(lines.map(\.utf16Range) == [
            NSRange(location: 0, length: 3), NSRange(location: 5, length: 3),
            NSRange(location: 9, length: 0), NSRange(location: 10, length: 4),
        ])

        let empty = MarkdownSourceLine.split("")
        #expect(empty.map(\.utf16Range) == [NSRange(location: 0, length: 0)])
        #expect(MarkdownSourceLine.split("x\n").map(\.utf16Range)
            == [NSRange(location: 0, length: 1), NSRange(location: 2, length: 0)])
    }

    @Test func writingLinesTrackFencesAndEndings() {
        let lines = WritingSourceLine.read("a\r\n```\n1. x\n```\rz")
        #expect(lines.map(\.text) == ["a", "```", "1. x", "```", "z"])
        #expect(lines.map(\.location) == [0, 3, 7, 12, 16])
        #expect(lines.map(\.isFenced) == [false, true, true, true, false])
        #expect(lines.map { Array($0.ending.utf16) } == [[13, 10], [10], [10], [13], []])

        #expect(WritingSourceLine.read("```a`b\n# x").map(\.isFenced) == [false, false])
        let empty = WritingSourceLine.read("")
        #expect(empty.count == 1)
        #expect(empty.first?.text == "")
    }

    @Test func editorRangeRejectsOffsetsInsideCharacters() {
        let source = "e\u{301}😀\r\nz"
        #expect(source.utf16.count == 7)
        #expect(source.editorRange(NSRange(location: 0, length: 0)) != nil)
        #expect(source.editorRange(NSRange(location: 0, length: 2)) != nil)
        #expect(source.editorRange(NSRange(location: 2, length: 2)) != nil)
        #expect(source.editorRange(NSRange(location: 7, length: 0)) != nil)
        // Between a base letter and its combining mark, inside a surrogate pair, inside CRLF.
        #expect(source.editorRange(NSRange(location: 1, length: 0)) == nil)
        #expect(source.editorRange(NSRange(location: 3, length: 0)) == nil)
        #expect(source.editorRange(NSRange(location: 5, length: 0)) == nil)
        #expect(source.editorRange(NSRange(location: 8, length: 0)) == nil)
        #expect(source.editorRange(NSRange(location: 6, length: 5)) == nil)
        #expect(source.editorRange(NSRange(location: -1, length: 0)) == nil)
        #expect(source.editorRange(NSRange(location: 0, length: -1)) == nil)
        #expect(source.editorRange(NSRange(location: NSNotFound, length: 0)) == nil)
        #expect("".editorRange(NSRange(location: 0, length: 0)) != nil)
    }

    @Test func escapesAndCodeSpans() throws {
        let escaped = #"a\*"#
        let doubled = #"a\\*"#
        let escapedStar = try #require(escaped.firstIndex(of: "*"))
        let doubledStar = try #require(doubled.firstIndex(of: "*"))
        #expect(escaped.isMarkdownEscaped(at: escapedStar))
        #expect(!doubled.isMarkdownEscaped(at: doubledStar))
        #expect(!escaped.isMarkdownEscaped(at: escaped.startIndex))

        let source = #"`a` \`b` ``c``"#
        #expect(source.markdownCodeSpans().map { String(source[$0]) } == ["`a`", "``c``"])
        #expect("".markdownCodeSpans().isEmpty)
        #expect("```".markdownCodeSpans().isEmpty)
        #expect("Plain paragraph without any backticks or escapes".markdownCodeSpans().isEmpty)

        // O(1) editorRange handles ZWJ emoji, combining marks, CRLF, and large buffers identically.
        let zwj = "a👩‍👩‍👧‍👦b\r\nc"
        #expect(zwj.editorRange(NSRange(location: 0, length: 1)) != nil)
        #expect(zwj.editorRange(NSRange(location: 1, length: 11)) != nil) // full ZWJ cluster
        #expect(zwj.editorRange(NSRange(location: 3, length: 0)) == nil)  // mid-ZWJ cluster
        let large = String(repeating: "line of markdown text\r\n", count: 500)
        #expect(large.editorRange(NSRange(location: large.utf16.count - 2, length: 2)) != nil)
        #expect(large.editorRange(NSRange(location: large.utf16.count - 1, length: 0)) == nil)
    }

    // MARK: - MarkdownEdit

    @Test func typePairRejectsUnsafeCaretsAndHandlesEmoji() throws {
        #expect(MarkdownWritingTools.typePair(in: "ab", selection: NSRange(location: 5, length: 0), input: "(") == nil)
        #expect(MarkdownWritingTools.typePair(
            in: "ab", selection: NSRange(location: NSNotFound, length: 0), input: "("
        ) == nil)
        #expect(MarkdownWritingTools.typePair(in: "a\r\nb", selection: NSRange(location: 2, length: 0), input: "(") == nil)
        #expect(MarkdownWritingTools.typePair(in: "😀", selection: NSRange(location: 1, length: 0), input: "(") == nil)

        let open = try #require(MarkdownWritingTools.typePair(
            in: "😀", selection: NSRange(location: 2, length: 0), input: "["
        ))
        #expect(open.applying(to: "😀") == "😀[]")
        #expect(open.selection == NSRange(location: 3, length: 0))

        let skip = try #require(MarkdownWritingTools.typePair(
            in: "()😀", selection: NSRange(location: 1, length: 0), input: ")"
        ))
        #expect(skip.applying(to: "()😀") == "()😀")
        #expect(skip.selection == NSRange(location: 2, length: 0))
    }

    @Test func editsRejectStaleRanges() {
        let edit = MarkdownEdit(range: NSRange(location: 4, length: 2), replacement: "x", caret: 5)
        #expect(edit.applying(to: "abc") == nil)
        #expect(edit.applying(to: "abcdef") == "abcdx")
        #expect(MarkdownWritingTools.renumberList(
            in: "1. a", range: NSRange(location: 9, length: 0), replacement: "\n"
        ) == nil)
        #expect(MarkdownWritingTools.renumberList(
            in: "😀\n1. a", range: NSRange(location: 1, length: 0), replacement: "\n"
        ) == nil)
        // Splitting one list into two blocks is ambiguous and left alone.
        #expect(MarkdownWritingTools.renumberList(
            in: "1. a\n2. b", range: NSRange(location: 4, length: 0), replacement: "\n"
        ) == nil)
    }

    @Test func renumberEditIsInvertibleAcrossCRLFAndEmoji() throws {
        let source = "1. 😀 a\r\n2. b\r\n3. c"
        let edit = try #require(MarkdownWritingTools.renumberList(
            in: source, range: NSRange(location: 9, length: 6), replacement: ""
        ))
        #expect(edit.range == NSRange(location: 9, length: 7))
        #expect(edit.replacement == "2")
        #expect(edit.selection == NSRange(location: 9, length: 0))
        let result = try #require(edit.applying(to: source))
        #expect(result.utf16.elementsEqual("1. 😀 a\r\n2. c".utf16))

        let inverse = MarkdownEdit(
            range: NSRange(location: edit.range.location, length: edit.replacement.utf16.count),
            replacement: (source as NSString).substring(with: edit.range),
            caret: 9
        )
        let restored = try #require(inverse.applying(to: result))
        #expect(restored.utf16.elementsEqual(source.utf16))
    }

    @Test func renumberingALongListShiftsEveryFollowingItem() throws {
        let source = (1...400).map { "\($0). item" }.joined(separator: "\n")
        let edit = try #require(MarkdownWritingTools.renumberList(
            in: source, range: NSRange(location: 0, length: 0), replacement: "1. new\n"
        ))
        let expected = (["1. new"] + (2...401).map { "\($0). item" }).joined(separator: "\n")
        #expect(edit.applying(to: source) == expected)
        #expect(edit.selection == NSRange(location: 7, length: 0))
    }

    // MARK: - SourceSearch

    @Test func replaceAllWithGrowingShrinkingAndSelfContainingReplacements() throws {
        let growing = SourceSearch.search("a-a-a", for: .init("a"))
        let grown = try #require(growing.replaceAll(with: "aa"))
        #expect(grown.range == NSRange(location: 0, length: 5))
        #expect(grown.replacement == "aa-aa-aa")

        let commas = SourceSearch.search("a,b,c", for: .init(","))
        let removed = try #require(commas.replaceAll(with: ""))
        #expect(removed.range == NSRange(location: 1, length: 3))
        #expect(removed.replacement == "b")

        let source = String(repeating: "ab", count: 2_000)
        let many = SourceSearch.search(source, for: .init("a"))
        #expect(many.ranges.count == 2_000)
        let edit = try #require(many.replaceAll(with: "xyz"))
        #expect(edit.range == NSRange(location: 0, length: 3_999))
        #expect(edit.replacement == String(repeating: "xyzb", count: 1_999) + "xyz")
    }

    @Test func searchRangesAfterCRLFAndEmoji() throws {
        let source = "😀\r\nfoo\r\n😀foo"
        let result = SourceSearch.search(source, for: .init("FOO"))
        #expect(result.ranges == [NSRange(location: 4, length: 3), NSRange(location: 11, length: 3)])
        #expect(SourceSearch.search(source, for: .init("FOO", caseSensitive: true)).ranges.isEmpty)

        let edit = try #require(result.replaceAll(with: "é"))
        #expect(edit.range == NSRange(location: 4, length: 10))
        let updated = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(updated.utf16.elementsEqual("😀\r\né\r\n😀é".utf16))
    }

    @Test func literalMetacharactersAndSingleRegexReplacement() throws {
        #expect(SourceSearch.search("1+1=2 (1+1)", for: .init("1+1")).ranges.map(\.location) == [0, 7])
        let paren = SourceSearch.search("f(x)", for: .init("("))
        #expect(paren.status == .valid)
        #expect(paren.ranges == [NSRange(location: 1, length: 1)])

        let regex = SourceSearch.search("x1 x2 x3", for: .init(#"x(\d)"#, regularExpression: true))
        let middle = try #require(regex.replaceMatch(at: 1, with: "$1$1"))
        #expect(middle.range == NSRange(location: 3, length: 2))
        #expect(middle.replacement == "22")
    }
}
