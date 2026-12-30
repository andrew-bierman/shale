import Foundation
import Testing
@testable import ShaleCore

@Suite("EditorFolding, TaskListEditor & AlertParser Hot Paths")
struct FoldingTasksAlertPerfTests {
    @Test("EditorFolding pure-LF remapStartLines matches reference NSString line-info implementation across edge cases")
    func remapStartLinesDifferentialEquivalence() {
        let corpora = [
            "",
            "\n",
            "\n\n",
            "# A",
            "# A\n",
            "# A\nbody\n# B\nmore",
            "# A\nbody\n# B\nmore\n",
            "intro\n# A\nbody\n# B\nmore\n",
            "# A\nbody\n\n# B\n📝 emoji\n# C\ntail\n",
            "# A\r\nbody\r\n# B\r\ntail",
            "# A\u{2028}subline\n# B\ntail"
        ]
        let foldSets: [Set<Int>] = [
            [],
            [1],
            [2],
            [1, 3],
            [1, 2, 3, 4, 5, 6]
        ]

        for old in corpora {
            for new in corpora {
                for folded in foldSets {
                    let actual = EditorFolding.remapStartLines(folded, from: old, to: new)
                    let expected = EditorFolding.remapStartLinesWithLineInfos(folded, from: old, to: new)
                    #expect(actual == expected, "Mismatch remapping \(folded) from \(old.debugDescription) to \(new.debugDescription)")
                }
            }
        }
    }

    @Test("EditorFolding pure-LF UTF-8 scanner computes exact UTF-16 ranges with supplementary Unicode scalars")
    func foldingUTF16RangesWithEmojiAndNestedFences() {
        let source = """
        # 🚀 Launch Plan
        Intro with café and 🧪 emoji.

        ## 📋 Checklist
        ```swift
        let rocket = "🚀"
        ```

        ## ✅ Done
        Final note.
        """
        let ns = source as NSString
        let regions = EditorFolding.regions(in: source)
        #expect(regions.count == 4)
        #expect(ns.substring(with: regions[0].headerRange) == "# 🚀 Launch Plan")
        #expect(ns.substring(with: regions[1].headerRange) == "## 📋 Checklist")
        #expect(ns.substring(with: regions[2].headerRange) == "```swift")
        #expect(ns.substring(with: regions[3].headerRange) == "## ✅ Done")

        let rocketLoc = ns.range(of: "rocket").location
        #expect(EditorFolding.region(containing: rocketLoc, in: source)?.kind == .codeFence(language: "swift"))
        let checklistLoc = ns.range(of: "Checklist").location
        #expect(EditorFolding.region(containing: checklistLoc, in: source)?.kind == .heading(level: 2))
    }

    @Test("TaskListEditor binary-searched line targeting handles multi-task documents, comments, and CRLF")
    func taskListEditorDirectLineTargeting() throws {
        let markdown = [
            "# Tasks",
            "<!-- - [ ] hidden comment task -->",
            "- [ ] First item   ",
            "  * [X] Second item\t",
            "```md",
            "- [ ] Fenced decoy",
            "```",
            "+ [ ] Third 📝 item"
        ].joined(separator: "\r\n")

        let items = TaskListEditor.parse(markdown)
        #expect(items.map(\.lineNumber) == [3, 4, 8])
        #expect(items.map(\.text) == ["First item", "Second item", "Third 📝 item"])
        #expect(items.map(\.isChecked) == [false, true, false])

        // Non-task lines (including comment/fence decoys and out-of-range lines) return nil
        #expect(TaskListEditor.taskStateRange(in: markdown, onLine: 0) == nil)
        #expect(TaskListEditor.taskStateRange(in: markdown, onLine: 2) == nil)
        #expect(TaskListEditor.taskStateRange(in: markdown, onLine: 6) == nil)
        #expect(TaskListEditor.taskStateRange(in: markdown, onLine: 99) == nil)

        let thirdRange = try #require(TaskListEditor.taskStateRange(in: markdown, onLine: 8))
        #expect((markdown as NSString).substring(with: thirdRange) == " ")

        let toggled = TaskListEditor.toggleTask(in: markdown, onLine: 8)
        #expect(toggled.hasSuffix("+ [x] Third 📝 item"))
    }

    @Test("AlertParser Substring matcher handles case-insensitive headers and ignores ordinary blockquotes")
    func alertParserCaseInsensitiveAndPlainQuotes() {
        let markdown = """
        > Plain quote line 1
        > Plain quote line 2

        > [!note]
        > Lowercase header works.

        >   [!ImPoRtAnT]   
        > Mixed-case header with padding works.

        > [!UNKNOWN]
        > Unknown tag is not an alert.
        """

        let alerts = AlertParser.parse(markdown)
        #expect(alerts == [
            GitHubAlert(kind: .note, body: "Lowercase header works.", startLine: 4, endLine: 5),
            GitHubAlert(kind: .important, body: "Mixed-case header with padding works.", startLine: 7, endLine: 8)
        ])
    }
}
