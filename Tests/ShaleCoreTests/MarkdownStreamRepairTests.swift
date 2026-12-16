import Testing
@testable import ShaleCore

@Suite("MarkdownStreamRepair")
struct MarkdownStreamRepairTests {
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
    }
}
