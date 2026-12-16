import Testing
@testable import ShaleCore

@Suite("DocumentStats")
struct DocumentStatsTests {
    @Test("Returns zero counts for empty string")
    func emptyDocument() {
        let stats = DocumentStats.compute("")
        #expect(stats == DocumentStats(words: 0, characters: 0, lines: 0))
    }

    @Test("Counts words, characters, and lines across multiline Unicode text")
    func multilineUnicodeCounts() {
        let text = "# 🚀 Plan\nShip **Shale** today\nDone."
        let stats = DocumentStats.compute(text)
        #expect(stats.words == 7)
        #expect(stats.characters == text.count)
        #expect(stats.lines == 3)
    }
}
