import Foundation
import Testing
@testable import ShaleCore

@Suite("InlineMarkdownStyler, SourceSearch & TitleExtractor Streaming Fast Paths")
struct StylerSearchAndTitlePerfTests {
    @Test("Streaming InlineMarkdownStyler handles consecutive non-table pipe rows before a real GFM table and multi-fence blocks")
    func stylerConsecutivePipesAndStreamingFences() {
        let doc = """
        | Not a table yet with **bold** |
        | Header A | Header B |
        | :--- | ---: |
        | Cell 1 | Cell 2 |

        Plain prose paragraph without any inline markers at all.

        ```swift
        let a = 1

        let b = 2
        ```

        ~~~python
        print("hi")
        ~~~
        """

        let runs = InlineMarkdownStyler.styleRuns(in: doc, activeSelection: NSRange(location: 0, length: 0))
        // Line 1 is styled as normal inline emphasis (`**bold**`), while Line 2 + Line 3 + Line 4 form the GFM table.
        #expect(runs.contains { $0.kind == .bold })
        #expect(runs.filter { $0.kind == .tableHeader }.count == 1)
        #expect(runs.filter { $0.kind == .tableDelimiter }.count == 1)
        #expect(runs.filter { $0.kind == .tableRow }.count == 1)

        let fences = InlineMarkdownStyler.codeFenceBlocks(in: doc)
        #expect(fences.count == 2)
        #expect(fences[0].language == "swift")
        #expect(fences[0].source == "let a = 1\n\nlet b = 2")
        #expect(fences[1].language == "python")
        #expect(fences[1].source == "print(\"hi\")")
    }

    @Test("Pure-ASCII literal SourceSearch fast path matches regex-backed search across case, whole-word, overlaps, and scopes")
    func pureASCIILiteralSearchParity() throws {
        let corpus = "Alpha alpha_1 ALPHA (alpha) aaaaa C++ c++20 end_alpha_end alpha"
        let queries: [SourceSearch.Query] = [
            .init("alpha", caseSensitive: false, wholeWord: false),
            .init("alpha", caseSensitive: true, wholeWord: false),
            .init("alpha", caseSensitive: false, wholeWord: true),
            .init("alpha", caseSensitive: true, wholeWord: true),
            .init("aa", caseSensitive: true, wholeWord: false),
            .init("C++", caseSensitive: false, wholeWord: true),
            .init("missing", caseSensitive: false, wholeWord: false)
        ]

        for q in queries {
            let fast = SourceSearch.search(corpus, for: q)
            let regexEquivalent = SourceSearch.search(
                corpus,
                for: .init(
                    NSRegularExpression.escapedPattern(for: q.text),
                    caseSensitive: q.caseSensitive,
                    regularExpression: true,
                    wholeWord: q.wholeWord
                )
            )
            #expect(fast.status == .valid)
            #expect(fast.ranges == regexEquivalent.ranges, "Mismatch on query \(q)")
        }

        // Scoped whole-word search respects transparent surrounding document boundaries (`foobar` at 0..<3 is not whole-word `foo`).
        let scoped = SourceSearch.search(
            "foobar foo",
            for: .init("foo", wholeWord: true),
            in: NSRange(location: 0, length: 3)
        )
        #expect(scoped.status == .valid)
        #expect(scoped.ranges.isEmpty)

        // Replacement on pure-ASCII literal search results treats `$1` literally.
        let hit = SourceSearch.search("alpha and ALPHA", for: .init("alpha"))
        let replaced = try #require(hit.replaceAll(with: "$1"))
        #expect(replaced.applying(to: "alpha and ALPHA") == "$1 and $1")
    }

    @Test("TitleExtractor Substring Setext and ATX heading extraction handles closing hashes and multi-line Setext titles")
    func titleExtractorSubstringHeadings() {
        let atxClosingHashes = "Intro line\n\n#   Clean Title   ###   \nBody"
        #expect(TitleExtractor.resolveTitle(from: atxClosingHashes) == .init(title: "Clean Title", source: .atxHeading(level: 1)))

        let setextMulti = """
        First plain paragraph that is not underlined.

          Multi-line **Setext**
          Document Heading  
        ====================
        """
        #expect(
            TitleExtractor.resolveTitle(from: setextMulti)
                == .init(title: "Multi-line Setext Document Heading", source: .setextHeading(level: 1))
        )
    }
}
