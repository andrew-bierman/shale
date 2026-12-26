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
}
