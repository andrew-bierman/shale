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
}
