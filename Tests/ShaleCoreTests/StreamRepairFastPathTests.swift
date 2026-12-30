import Foundation
import Testing
@testable import ShaleCore

@Suite("MarkdownStreamRepair Fast Paths")
struct StreamRepairFastPathTests {
    @Test("ASCII trailing-line repair matches Character fallback across every streaming prefix")
    func testASCIITrailingLineDifferentialEquivalence() {
        let samples = [
            "- [ ] **Streaming *nested* `code` ~~strike~~ and [Shale](https://example.com/a_(b)_c)",
            "> ## Heading with __double__ and ___triple___ and snake_case_var",
            "1. Escaped \\*not italic\\* and ``double ` backtick",
            "Trailing CR **open bold\r",
            "Unicode fallback 🚀 **café `code"
        ]

        for sample in samples {
            for prefixLength in 0...sample.count {
                let prefix = String(sample.prefix(prefixLength))
                let fast = MarkdownStreamRepair.repairTrailingLineInlineSyntax(prefix)
                let fallback = MarkdownStreamRepair.repairTrailingLineInlineCharacterFallback(prefix)
                #expect(fast == fallback, "Mismatch at prefix \(prefixLength) of \(sample.debugDescription)")
            }
        }
    }

    @Test("UTF-8 display-math and fence scanners handle escaped dollars, $$$ prose, and Unicode math lines")
    func testDisplayMathAndFenceFastPaths() {
        // Escaped `\$` must not form `$$`
        #expect(MarkdownStreamRepair.repair("Cost \\$$50 is literal") == "Cost \\$$50 is literal")
        // Triple `$$$` is prose, not a display-math opener
        #expect(MarkdownStreamRepair.repair("$$$ not display math") == "$$$ not display math")
        // Display math with Unicode on the same line falls back cleanly and closes
        #expect(MarkdownStreamRepair.repair("$$ \\text{Café} + x^2") == "$$ \\text{Café} + x^2\n$$")
        // Closed display math with inline code `$$` stays untouched
        let closedMath = "Use `$$` then:\n$$\n\\alpha + \\beta\n$$"
        #expect(MarkdownStreamRepair.repair(closedMath) == closedMath)
    }
}
