import Foundation
import Testing
@testable import ShaleCore

@Suite("Preview math source")
struct PreviewMathSourceTests {
    @Test("Literal SHALETEX text survives placeholder collision avoidance")
    func literalPlaceholderPrefixStaysIntact() {
        let source = "SHALETEX and SHALETEXxxxx and SHALETEXXXX with $x$.\n\n$$y$$"
        #expect(PreviewParser.parse(source) == [
            .paragraph([
                .text("SHALETEX and SHALETEXxxxx and SHALETEXXXX with "),
                .math(body: "x", source: "$x$"),
                .text(".")
            ]),
            .displayMath(body: "y", source: "$$y$$")
        ])
    }

    @Test("Display math in a blockquote keeps its exact source and body")
    func blockquoteDisplayMathSource() {
        let source = "> $$\n> \\frac{a}{b}\n> $$"
        #expect(PreviewParser.parse(source) == [
            .quote([
                .displayMath(body: "\\frac{a}{b}", source: "$$\n> \\frac{a}{b}\n> $$")
            ])
        ])
    }

    @Test("Math in table cells keeps its exact source and body")
    func tableCellMathSource() throws {
        let source = "| A | B |\n| --- | --- |\n| $x_1$ | $\\frac{1}{2}$ |"
        let blocks = PreviewParser.parse(source)
        try #require(blocks.count == 1)
        guard case .table(let table) = blocks[0] else {
            Issue.record("Expected a table, got \(blocks)")
            return
        }
        #expect(table.header == [[.text("A")], [.text("B")]])
        #expect(table.rows == [[
            [.math(body: "x_1", source: "$x_1$")],
            [.math(body: "\\frac{1}{2}", source: "$\\frac{1}{2}$")]
        ]])
    }

    @Test("Escaped dollars and non-ASCII neighbors keep exact math and offsets")
    func escapedDollarsAndUnicodeOffsets() throws {
        let source = "Escaped \\$x\\$ and 😀$α$😀 with $β$.\n\n- [ ] done"
        let blocks = PreviewParser.parse(source)
        #expect(blocks.first == .paragraph([
            .text("Escaped $x$ and 😀"),
            .math(body: "α", source: "$α$"),
            .text("😀 with "),
            .math(body: "β", source: "$β$"),
            .text(".")
        ]))

        guard case .list(_, let items) = blocks.last else {
            Issue.record("Expected a list, got \(blocks)")
            return
        }
        let location = try #require(items.first?.task?.location)
        let marker = try #require(source.range(of: "- [ ] done"))
        let markerStart = source.utf8.distance(
            from: source.utf8.startIndex,
            to: try #require(marker.lowerBound.samePosition(in: source.utf8))
        )
        #expect(location.utf8Offset == markerStart + 3)
        #expect(location.expectedByte == UInt8(ascii: " "))
    }

    @Test("Empty and truncated dollar inputs fall back to literal text")
    func truncatedDollarInputsStayLiteral() {
        let cases: [(String, [PreviewBlock])] = [
            ("", []),
            ("$", [.paragraph([.text("$")])]),
            ("$$", [.paragraph([.text("$$")])]),
            ("$$$", [.paragraph([.text("$$$")])]),
            ("$$$$", [.paragraph([.text("$$$$")])]),
            ("$x", [.paragraph([.text("$x")])]),
            ("$$x", [.paragraph([.text("$$x")])]),
            ("$$x$", [.paragraph([.text("$$x$")])]),
            ("$x$$", [.paragraph([.text("$x$$")])]),
            ("$$\nx", [.paragraph([.text("$$"), .softBreak, .text("x")])]),
            ("$$\n$$", [.paragraph([.text("$$"), .softBreak, .text("$$")])])
        ]
        for (input, expected) in cases {
            #expect(PreviewParser.parse(input) == expected)
        }
    }

    @Test("Dollar-free fast path skips scanning while keeping prefix collision avoidance and originalText")
    func dollarFreeFastPathPreservesPrefixAndOriginalText() {
        let plain = "# Heading\n\nJust regular prose without any math."
        let plainMath = PreviewMathSource(plain)
        #expect(plainMath.edits.isEmpty)
        #expect(plainMath.markdown == plain)
        #expect(plainMath.prefix == "SHALETEX")
        #expect(plainMath.originalOffset(12) == 12)
        #expect(plainMath.originalText(in: 0..<9) == "# Heading")

        let withPlaceholder = "Literal SHALETEX and SHALETEXXX without dollars."
        let placeholderMath = PreviewMathSource(withPlaceholder)
        #expect(placeholderMath.edits.isEmpty)
        #expect(placeholderMath.markdown == withPlaceholder)
        #expect(placeholderMath.prefix == "SHALETEXXXX")
        #expect(placeholderMath.originalText(in: 8..<16) == "SHALETEX")
    }

    @Test("Cache hits return identical edits and keep NFC and NFD forms distinct")
    func cacheHitAndNormalizationNonAliasing() throws {
        let nfc = "Value $\u{00E9}$ end"
        let nfd = "Value $e\u{0301}$ end"

        let nfcFirst = PreviewMathSource(nfc)
        let nfdMath = PreviewMathSource(nfd)
        let nfcSecond = PreviewMathSource(nfc)

        #expect(nfcFirst.edits == nfcSecond.edits)
        #expect(nfcFirst.markdown == nfcSecond.markdown)
        #expect(nfcFirst.prefix == nfcSecond.prefix)

        let nfcEdit = try #require(nfcFirst.edits.first)
        let nfdEdit = try #require(nfdMath.edits.first)
        #expect(nfcEdit.range == 6..<10)
        #expect(nfdEdit.range == 6..<11)
        #expect(nfcEdit.source == "$\u{00E9}$")
        #expect(nfdEdit.source == "$e\u{0301}$")

        let nfcEndOffset = nfcFirst.markdown.utf8.count
        let nfdEndOffset = nfdMath.markdown.utf8.count
        #expect(nfcFirst.originalText(in: (nfcEndOffset - 3)..<nfcEndOffset) == "end")
        #expect(nfdMath.originalText(in: (nfdEndOffset - 3)..<nfdEndOffset) == "end")
    }

    @Test("Prunes dollar-free blocks while preserving prices, bracketed math, code spans, and mermaid ranges")
    func prunesDollarFreeBlocksAndPreservesMixedMath() {
        let source = """
        # Intro without dollars

        ```swift
        let literal = "$not_math$"
        ```

        Costs $20-per-month plan ($-x$) and $12 each, while $2 + 1$ and `$code$` differ.

        ```mermaid
        graph TD
        A-->B
        ```
        """

        let math = PreviewMathSource(source)
        #expect(math.edits.map(\.body) == ["-x", "2 + 1"])
        #expect(math.edits.map(\.source) == ["$-x$", "$2 + 1$"])

        let blocks = PreviewParser.parse(source)
        #expect(blocks.contains { block in
            if case .mermaid(let body, let raw) = block {
                return body.contains("graph TD") && raw.contains("```mermaid")
            }
            return false
        })
        #expect(blocks.contains { block in
            if case .paragraph(let inlines) = block {
                return inlines.contains(.math(body: "-x", source: "$-x$"))
                    && inlines.contains(.math(body: "2 + 1", source: "$2 + 1$"))
                    && inlines.contains(.code("$code$"))
            }
            return false
        })
    }

    @Test("Oversized sources exceeding cache cost cap still mask math and map offsets accurately")
    func oversizedSourceBypassesCacheCleanly() throws {
        let filler = String(repeating: "Plain paragraph line without math delimiters.\n\n", count: 12_000)
        let source = filler + "Result $a + b$ done"
        let math = PreviewMathSource(source)

        #expect(math.edits.count == 1)
        let edit = try #require(math.edits.first)
        #expect(edit.body == "a + b")
        #expect(edit.source == "$a + b$")

        let maskedEnd = math.markdown.utf8.count
        #expect(math.originalText(in: (maskedEnd - 4)..<maskedEnd) == "done")
    }

    @Test("Concurrent PreviewMathSource and PreviewParser calls are thread-safe and deterministic")
    func concurrentMathSourceAndPreviewParsing() async {
        let docs = [
            "Plain prose with no dollar signs at all.",
            "SHALETEX and $x + y$ with $$z^2$$",
            "> $$\n> \\frac{a}{b}\n> $$\n\n- [ ] task",
            "| A | B |\n| --- | --- |\n| $x_1$ | $12 each |"
        ]
        let expectedEdits = docs.map { PreviewMathSource($0).edits }
        let expectedMarkdown = docs.map { PreviewMathSource($0).markdown }
        let expectedBlocks = docs.map { PreviewParser.parse($0) }

        let allMatched = await withTaskGroup(of: Bool.self) { group in
            for taskIndex in 0..<16 {
                group.addTask {
                    for iteration in 0..<30 {
                        let idx = (taskIndex + iteration) % docs.count
                        let doc = docs[idx]
                        let math = PreviewMathSource(doc)
                        if math.edits != expectedEdits[idx] || math.markdown != expectedMarkdown[idx] {
                            return false
                        }
                        if PreviewParser.parse(doc) != expectedBlocks[idx] {
                            return false
                        }
                        let unique = "Item \(taskIndex)-\(iteration): $x_{\(iteration)}$ tail"
                        let uniqueMath = PreviewMathSource(unique)
                        guard uniqueMath.edits.count == 1,
                              uniqueMath.edits[0].body == "x_{\(iteration)}" else {
                            return false
                        }
                        let end = uniqueMath.markdown.utf8.count
                        if uniqueMath.originalText(in: (end - 4)..<end) != "tail" {
                            return false
                        }
                    }
                    return true
                }
            }
            var ok = true
            for await result in group {
                ok = ok && result
            }
            return ok
        }

        #expect(allMatched)
    }

    @Test("Binary-searched protected ranges skip inline code/links and preserve bracketed math closing boundaries")
    func protectedRangesAndClosingBoundaries() {
        let source = "Check `$a$`, [link `$b$`](https://example.com/$c$), `$d$`, and ($x + y$). Compare $p + ($q$), ok."
        let math = PreviewMathSource(source)

        #expect(math.edits.map(\.body) == ["x + y", "q"])
        #expect(math.edits.map(\.source) == ["$x + y$", "$q$"])
    }
}
