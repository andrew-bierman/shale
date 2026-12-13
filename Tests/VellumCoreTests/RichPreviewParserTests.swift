import Testing
@testable import VellumCore

struct RichPreviewParserTests {
    @Test(arguments: ["x", "-x", "α"])
    func hyphenatedPriceDoesNotConsumeAdjacentMath(body: String) {
        let expression = "$\(body)$"
        #expect(PreviewParser.parse("A $20-per-month plan (\(expression)).") == [
            .paragraph([
                .text("A $20-per-month plan ("),
                .math(body: body, source: expression),
                .text(").")
            ])
        ])
    }

    @Test func hyphenatedPriceAndUnfinishedMathStayLiteral() {
        let source = "A $20-per-month plan ($x)."
        #expect(PreviewParser.parse(source) == [.paragraph([.text(source)])])
    }

    @Test(arguments: ["x", "-x"])
    func unfinishedBracketedMathDoesNotConsumeLaterMath(body: String) {
        let prose = "A $20-per-month plan ($\(body)), with "
        #expect(PreviewParser.parse(prose + "$y$.") == [
            .paragraph([.text(prose), .math(body: "y", source: "$y$"), .text(".")])
        ])
    }

    @Test(arguments: ["x", "α"], ["—", "\u{202F}"])
    func hyphenatedPriceKeepsAdjacentMathBeforeUnicodeBoundary(body: String, separator: String) {
        let prose = "A $20-per-month plan ("
        let expression = "$\(body)$"
        let trailing = "\(separator)before tax)."
        #expect(PreviewParser.parse(prose + expression + trailing) == [
            .paragraph([.text(prose), .math(body: body, source: expression), .text(trailing)])
        ])
    }

    @Test(arguments: [", ", "–", "—", "\u{202F}"])
    func openingBracketCanEndAnInlineExpression(separator: String) {
        let prose = "\(separator)then "
        #expect(PreviewParser.parse("Token $f($" + prose + "text.") == [
            .paragraph([.text("Token "), .math(body: "f(", source: "$f($"), .text(prose + "text.")])
        ])
        #expect(PreviewParser.parse("Token $f($" + prose + "$x$.") == [
            .paragraph([
                .text("Token "),
                .math(body: "f(", source: "$f($"),
                .text(prose),
                .math(body: "x", source: "$x$"),
                .text(".")
            ])
        ])
    }

    @Test(arguments: [" ", "\u{00A0}", "\u{202F}"])
    func whitespaceSeparatesPriceFromFollowingMath(separator: String) {
        let prose = "Price: $10\(separator)CAD—"
        #expect(PreviewParser.parse(prose + "$x$ total.") == [
            .paragraph([.text(prose), .math(body: "x", source: "$x$"), .text(" total.")])
        ])
    }

    @Test func subtractionKeepsPriceRangesLiteral() {
        #expect(PreviewParser.parse("Price: $10-$20. Math: $2-x$ and $2 - x$.") == [
            .paragraph([
                .text("Price: $10-$20. Math: "),
                .math(body: "2-x", source: "$2-x$"),
                .text(" and "),
                .math(body: "2 - x", source: "$2 - x$"),
                .text(".")
            ])
        ])
    }

    @Test func mathUsesOriginalSourceAfterMarkdownParsing() {
        let source = #"😀 **the $x_1 * x_2$ result** costs $12.50, or $10–$20. Keep \$x$, $12$, `$code$`, and $2x + 1$."#
        let blocks = PreviewParser.parse(source)
        guard case .paragraph(let content) = blocks.first else {
            Issue.record("Expected prose")
            return
        }
        #expect(content.contains(.strong([.text("the "), .math(body: "x_1 * x_2", source: "$x_1 * x_2$"), .text(" result")])))
        #expect(content.contains(.math(body: "2x + 1", source: "$2x + 1$")))
        #expect(content.filter {
            if case .math = $0 { return true }
            return false
        }.count == 1)
        #expect(content.contains(.code("$code$")))
        #expect(content.contains(.text(" costs $12.50, or $10–$20. Keep $x$, $12$, ")))
    }

    @Test func displayAndDiagramsKeepPositionAndOriginalBytes() {
        let source = [
            "Before", #"$$\frac{1}{2}$$"#, "After", "",
            "> $$", #"> \sqrt{3}"#, "> $$", "",
            "> ```mermaid", "> graph TD", "> A --> B", "> ```", "",
            "```swift", "let x = \"$price$\"", "```"
        ].joined(separator: "\r\n")
        let blocks = PreviewParser.parse(source)
        #expect(blocks == [
            .paragraph([.text("Before")]),
            .displayMath(body: #"\frac{1}{2}"#, source: #"$$\frac{1}{2}$$"#),
            .paragraph([.text("After")]),
            .quote([
                .displayMath(body: #"\sqrt{3}"#, source: "$$\r\n> \\sqrt{3}\r\n> $$")
            ]),
            .quote([
                .mermaid(body: "graph TD\nA --> B\n", source: "```mermaid\r\n> graph TD\r\n> A --> B\r\n> ```")
            ]),
            .code(body: "let x = \"$price$\"\n", language: "swift")
        ])
    }

    @Test func unfinishedMathLeavesFollowingConstructsAndTaskOffsetsIntact() throws {
        let source = "An unfinished $x\r\n\r\n$$\r\nstill unfinished\r\n\r\n😀 $y$\r\n\r\n- [ ] checked later"
        let blocks = PreviewParser.parse(source)
        #expect(blocks[0] == .paragraph([.text("An unfinished $x")]))
        #expect(blocks[1] == .paragraph([.text("$$"), .softBreak, .text("still unfinished")]))
        #expect(blocks[2] == .paragraph([.text("😀 "), .math(body: "y", source: "$y$")]))
        guard case .list(_, let items) = blocks.last else {
            Issue.record("Expected a list")
            return
        }
        let location = try #require(items.first?.task?.location)
        #expect(location.expectedByte == 32)
        #expect(location.utf8Offset == source.utf8.count - "] checked later".utf8.count - 1)
    }
}
