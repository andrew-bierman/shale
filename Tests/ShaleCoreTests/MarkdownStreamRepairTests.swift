import Foundation
import Testing
@testable import ShaleCore

@Suite("MarkdownStreamRepair")
struct MarkdownStreamRepairTests {
    private struct FixtureCase: Decodable, Sendable {
        let name: String
        let input: String
        let expected: String
    }

    @Test("Leaves complete Markdown and snake_case identifiers unchanged")
    func leavesCompleteMarkdownUnchanged() {
        let complete = """
        # Plan

        Use `snake_case_name` and **bold** plus *italic* and ~~old~~.

        * List item with _emphasis_

        ```swift
        let x = 1 * 2
        ```

        See [Shale](https://example.com).
        """
        #expect(MarkdownStreamRepair.repair(complete) == complete)
    }

    @Test("Closes unclosed bold, italic, bold-italic, strikethrough, and inline code")
    func closesInlineDelimiters() {
        #expect(MarkdownStreamRepair.repair("Hello **world") == "Hello **world**")
        #expect(MarkdownStreamRepair.repair("Hello *world") == "Hello *world*")
        #expect(MarkdownStreamRepair.repair("Hello ***world") == "Hello ***world***")
        #expect(MarkdownStreamRepair.repair("Hello ~~world") == "Hello ~~world~~")
        #expect(MarkdownStreamRepair.repair("Run `git status") == "Run `git status`")
        #expect(MarkdownStreamRepair.repair("Hello **bold and *italic") == "Hello **bold and *italic***")
    }

    @Test("Closes unclosed fenced code blocks without altering code inside")
    func closesUnclosedCodeFence() {
        let partial = "Intro\n\n```swift\nlet value = 2 * 3"
        #expect(MarkdownStreamRepair.repair(partial) == "Intro\n\n```swift\nlet value = 2 * 3\n```")
    }

    @Test("Closes unclosed display math and inline links")
    func closesMathAndLinks() {
        #expect(MarkdownStreamRepair.repair("$$\nE = mc^2") == "$$\nE = mc^2\n$$")
        #expect(MarkdownStreamRepair.repair("See [docs](https://example.com") == "See [docs](https://example.com)")
    }

    @Test("Does not close bare trailing openers or snake_case words")
    func ignoresBareOpenersAndSnakeCase() {
        #expect(MarkdownStreamRepair.repair("Hello **") == "Hello **")
        #expect(MarkdownStreamRepair.repair("* bullet") == "* bullet")
        #expect(MarkdownStreamRepair.repair("my_variable_name") == "my_variable_name")
        #expect(MarkdownStreamRepair.repair("my__var and my___var") == "my__var and my___var")
    }

    @Test("Skips inline code spans when counting display math delimiters")
    func skipsInlineCodeForDisplayMath() {
        #expect(MarkdownStreamRepair.repair("Use `$$` to start math") == "Use `$$` to start math")
        #expect(MarkdownStreamRepair.repair("Use `` `$$` `` to start math") == "Use `` `$$` `` to start math")
        #expect(MarkdownStreamRepair.repair("Use `$$` then\n$$\nE = mc^2") == "Use `$$` then\n$$\nE = mc^2\n$$")
    }

    @Test("Applies CommonMark fence rules for backtick info strings and indentation")
    func appliesCommonMarkFenceRules() {
        #expect(MarkdownStreamRepair.repair("```inline```") == "```inline```")
        #expect(MarkdownStreamRepair.repair("    ```swift\n    let x = 1") == "    ```swift\n    let x = 1")
        #expect(MarkdownStreamRepair.repair("   ```swift\nlet x = 1") == "   ```swift\nlet x = 1\n```")
    }

    @Test("Handles CRLF, double/triple underscores, nested link parens, and outer delimiters")
    func handlesHardenedInlineEdgeCases() {
        #expect(MarkdownStreamRepair.repair("Hello **world\r") == "Hello **world**\r")
        #expect(MarkdownStreamRepair.repair("Hello __world") == "Hello __world__")
        #expect(MarkdownStreamRepair.repair("Hello ___world") == "Hello ___world___")
        #expect(
            MarkdownStreamRepair.repair("[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language))")
                == "[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language))"
        )
        #expect(
            MarkdownStreamRepair.repair("[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language")
                == "[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language))"
        )
        #expect(MarkdownStreamRepair.repair("**bold with `code") == "**bold with `code`**")
    }

    @Test("Skips ordered list markers and task list checkboxes")
    func skipsOrderedAndTaskListPrefixes() {
        #expect(MarkdownStreamRepair.repair("1. *item") == "1. *item*")
        #expect(MarkdownStreamRepair.repair("1) **bold") == "1) **bold**")
        #expect(MarkdownStreamRepair.repair("1. ") == "1. ")
        #expect(MarkdownStreamRepair.repair("- [ ] **task") == "- [ ] **task**")
        #expect(MarkdownStreamRepair.repair("- [x] *done") == "- [x] *done*")
        #expect(MarkdownStreamRepair.repair("- [X] ~~old") == "- [X] ~~old~~")
    }

    @Test("Matches all fixture cases and preserves idempotence")
    func matchesFixtureCasesAndIsIdempotent() throws {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/fixtures/streaming-repair-cases.json")
        let data = try Data(contentsOf: fixtureURL)
        let cases = try JSONDecoder().decode([FixtureCase].self, from: data)
        #expect(!cases.isEmpty)

        for fixtureCase in cases {
            let repaired = MarkdownStreamRepair.repair(fixtureCase.input)
            #expect(repaired == fixtureCase.expected, "Case '\(fixtureCase.name)' failed")
            #expect(
                MarkdownStreamRepair.repair(repaired) == repaired,
                "Case '\(fixtureCase.name)' is not idempotent"
            )
        }
    }

    @Test("Repairs large multi-section streaming documents consistently across cached and concurrent calls")
    func repairsLargeStreamingDocumentConcurrently() async {
        let proseChunk = Array(repeating: "Plain paragraph without fences or math delimiters.", count: 250)
            .joined(separator: "\n")
        let streamingCode = proseChunk + "\n\n```swift\nstruct Streamed {\n    let count = 42"
        let streamingMath = proseChunk + "\n\n$$\n\\sum_{i=1}^{n} x_i"
        let streamingInline = proseChunk + "\n- [ ] **Finish streaming optimization"

        let expectedCode = streamingCode + "\n```"
        let expectedMath = streamingMath + "\n$$"
        let expectedInline = streamingInline + "**"

        #expect(MarkdownStreamRepair.repair(streamingCode) == expectedCode)
        #expect(MarkdownStreamRepair.repair(streamingMath) == expectedMath)
        #expect(MarkdownStreamRepair.repair(streamingInline) == expectedInline)

        await withTaskGroup(of: Bool.self) { group in
            for idx in 0..<16 {
                group.addTask {
                    switch idx % 3 {
                    case 0:
                        return MarkdownStreamRepair.repair(streamingCode) == expectedCode
                    case 1:
                        return MarkdownStreamRepair.repair(streamingMath) == expectedMath
                    default:
                        return MarkdownStreamRepair.repair(streamingInline) == expectedInline
                    }
                }
            }
            for await matched in group {
                #expect(matched)
            }
        }
    }

    @Test("Fast-path UTF-8 prefilters skip delimiter-free trailing lines and single-dollar currency prose")
    func fastPathPrefiltersPreservePlainAndCurrencyText() {
        let samples = [
            "Total cost is $42.50 today and $19.99 tomorrow.",
            "Line one **closed**\nPlain trailing line without inline openers",
            "Trailing CRLF plain prose\r",
            "Unicode café 🚀 日本語 with ) and ] but no openers",
            "> Quoted plain text without markers",
            "- [x] Finished plain task item"
        ]
        for sample in samples {
            #expect(MarkdownStreamRepair.repair(sample) == sample)
        }
        #expect(MarkdownStreamRepair.repair("Price $5 then\n$$\nx^2 + y^2") == "Price $5 then\n$$\nx^2 + y^2\n$$")
    }
}
