import Foundation
import Testing
@testable import ShaleCore

@Suite("MarkdownChunker")
struct MarkdownChunkerTests {
    private func lines(_ count: Int, _ text: String = "word") -> String {
        Array(repeating: text, count: count).joined(separator: "\n")
    }

    @Test("Chunks join back into the source")
    func keepsEveryByte() {
        let source = lines(150) + "\n\n" + lines(500) + "\n"
        let chunks = MarkdownChunker.chunks(for: source)
        #expect(chunks.count > 1)
        #expect(chunks.joined(separator: "\n") == source)
    }

    @Test("A long fenced block stays in one piece", arguments: ["```", "~~~~"])
    func keepsFences(fence: String) {
        let block = fence + "swift\n" + lines(250) + "\n\n" + lines(250) + "\n" + fence
        let chunks = MarkdownChunker.chunks(for: "intro\n\n" + block + "\n\nafter")
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("A CRLF file is split and keeps its line endings")
    func splitsCRLF() {
        let source = Array(repeating: "word", count: 500).joined(separator: "\r\n")
        let chunks = MarkdownChunker.chunks(for: source)
        #expect(chunks.count > 1)
        #expect(Data(chunks.joined(separator: "\n").utf8) == Data(source.utf8))
    }

    @Test("Indented and quoted fences stay in one piece", arguments: ["      ", "> "])
    func keepsPrefixedFences(prefix: String) {
        let block = (["```"] + Array(repeating: "code", count: 250) + [""] + Array(repeating: "code", count: 250) + ["```"])
            .map { prefix + $0 }.joined(separator: "\n")
        let chunks = MarkdownChunker.chunks(for: "- item\n\n" + block + "\n\nafter")
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("A quoted fence that is never closed ends with its quote")
    func endsQuotedFence() {
        let source = "> ```\n> code\n\n" + lines(500)
        #expect(MarkdownChunker.chunks(for: source).count > 1)
    }

    @Test("A fence-like line inside a block does not close it", arguments: ["    ```", "> ```", "\t```"])
    func ignoresDeeperFences(content: String) {
        let block = "```\n" + lines(5) + "\n" + content + "\n" + lines(250) + "\n\n" + lines(250) + "\n```"
        let chunks = MarkdownChunker.chunks(for: "intro\n\n" + block + "\n\nafter")
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("Backticks in an indented code block open nothing")
    func ignoresIndentedCode() {
        let opening = "text\n\n    ```\n\n"
        #expect(MarkdownChunker.chunks(for: opening + lines(500)).count > 1)

        let block = "```\n" + lines(150) + "\n\n" + lines(150) + "\n```"
        let chunks = MarkdownChunker.chunks(for: opening + "text\n\n" + block)
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("A fence opened on a list line stays in one piece", arguments: ["- ", "12. "])
    func keepsListLineFences(marker: String) {
        let indent = String(repeating: " ", count: marker.count)
        let inside = (Array(repeating: "code", count: 250) + [""] + Array(repeating: "code", count: 250) + ["```"])
            .map { indent + $0 }.joined(separator: "\n")
        let block = marker + "```\n" + inside
        let chunks = MarkdownChunker.chunks(for: "intro\n\n" + block + "\n\nafter")
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("Inline triple backticks open nothing", arguments: ["- ```npm i``` installs", "```npm i``` installs"])
    func ignoresInlineBackticks(line: String) {
        #expect(MarkdownChunker.chunks(for: line + "\n\n" + lines(500)).count > 1)
    }

    @Test("A fence on a list line ends with its list item")
    func endsListFence() {
        let block = "```\n" + lines(150) + "\n\n" + lines(150) + "\n```"
        let chunks = MarkdownChunker.chunks(for: "- ```\n  code\n" + block + "\n\nafter")
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("Content indented four cannot close a slightly indented fence")
    func keepsIndentedFence() {
        let block = " ```\n    ```\n" + lines(250) + "\n\n" + lines(250) + "\n ```"
        let chunks = MarkdownChunker.chunks(for: "intro\n\n" + block + "\n\nafter")
        #expect(chunks.contains { $0.contains(block) })
    }

    @Test("A long table is not cut")
    func keepsTables() {
        let table = "| a | b |\n| - | - |\n" + lines(500, "| 1 | 2 |")
        #expect(MarkdownChunker.chunks(for: table).count == 1)
    }

    @Test("Reference links keep the document whole")
    func keepsDefinitions() {
        let source = "[link][a]\n\n" + lines(500) + "\n\n[a]: https://example.com"
        #expect(MarkdownChunker.chunks(for: source) == [source])
    }

    @Test("Short sections bypass splitting and concurrent cached chunking stays consistent")
    func shortCircuitAndConcurrentCache() async {
        let short = lines(25, "Short prose line")
        #expect(MarkdownChunker.chunks(for: short, maxLines: 200) == [short])
        #expect(MarkdownChunker.chunks(for: short, maxLines: 0) == [short])

        let longSource = lines(180, "Paragraph one") + "\n\n" + lines(260, "Paragraph two")
        let expected = MarkdownChunker.chunks(for: longSource, maxLines: 120)
        #expect(expected.count > 1)
        #expect(expected.joined(separator: "\n") == longSource)

        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    MarkdownChunker.chunks(for: longSource, maxLines: 120) == expected
                }
            }
            for await matched in group {
                #expect(matched)
            }
        }
    }
}
