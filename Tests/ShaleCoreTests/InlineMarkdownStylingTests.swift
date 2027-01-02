import Foundation
import Testing
@testable import ShaleCore

@Suite("InlineMarkdownStyler")
struct InlineMarkdownStylingTests {
    @Test("Hides heading and bold markers on inactive lines, reveals on active line")
    func activeLineRevealsSyntaxMarkers() {
        let source = "# Title\n**bold** text"
        // Caret on line 2 (`**bold** text`)
        let line2Offset = ("# Title\n" as NSString).length
        let runs = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: line2Offset + 2, length: 0)
        )

        let headingPrefix = runs.first { $0.range == NSRange(location: 0, length: 2) }
        #expect(headingPrefix?.kind == .syntaxMarker(hidden: true))

        let headingContent = runs.first { $0.kind == .heading(level: 1) }
        #expect(headingContent?.range == NSRange(location: 2, length: 5))

        let boldOpen = runs.first { $0.range == NSRange(location: line2Offset, length: 2) }
        #expect(boldOpen?.kind == .syntaxMarker(hidden: false))

        let boldText = runs.first { $0.kind == .bold }
        #expect(boldText?.range == NSRange(location: line2Offset + 2, length: 4))
    }

    @Test("Skips markdown parsing inside fenced code blocks")
    func fencedCodeBlocksAreNotParsed() {
        let source = "```swift\n# Not a heading\n**not bold**\n```"
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.allSatisfy { $0.kind == .codeFence })
        #expect(runs.count == 4)
    }

    @Test("Parses links, inline code, strikethrough, task checkboxes, and blockquotes")
    func parsesRichInlineAndBlockConstructs() {
        let source = """
        > Quote with `code` and [link](https://example.com)
        - [x] Done ~~old~~ *new*
        """
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.contains { $0.kind == .blockquote })
        #expect(runs.contains { $0.kind == .inlineCode })
        #expect(runs.contains { $0.kind == .link(url: "https://example.com") })
        #expect(runs.contains { $0.kind == .taskCheckbox(checked: true) })
        #expect(runs.contains { $0.kind == .strikethrough })
        #expect(runs.contains { $0.kind == .italic })
    }

    @Test("Handles emoji and UTF-16 surrogate pairs without invalid ranges")
    func utf16SafetyWithEmoji() {
        let source = "# 🚀 Launch\nSome **🔥 hot** foo_bar_baz text"
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))
        let total = source.utf16.count

        for run in runs {
            #expect(run.range.location >= 0)
            #expect(NSMaxRange(run.range) <= total)
        }
        #expect(runs.contains { $0.kind == .bold })
        // Intraword underscores should not trigger italic
        #expect(!runs.contains { $0.kind == .italic })
    }

    @Test("A quote, heading or list item is not part of a table", arguments: ["> a | b", "# a | b", "- a | b", "1. a | b"])
    func otherBlocksAreNotTables(line: String) {
        func runs(_ source: String) -> [InlineStyleRun] {
            InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))
        }
        #expect(!runs(line + "\n|---|---|\n").contains { $0.kind == .tableHeader })
        #expect(!runs("a | b\n---|---\n" + line).contains { $0.kind == .tableRow })
        #expect(runs("1 | b\n---|---\n-1 | c").contains { $0.kind == .tableRow })
    }

    @Test("Styles GFM table headers, delimiters, rows, and pipe characters")
    func stylesGFMTables() {
        let source = """
        | Phase | Status |
        | :--- | :--- |
        | Local | Ready |
        """
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.contains { $0.kind == .tableHeader })
        #expect(runs.contains { $0.kind == .tableDelimiter })
        #expect(runs.contains { $0.kind == .tableRow })
        #expect(runs.filter { $0.kind == .tablePipe }.count == 9)
    }

    @Test("Extracts fenced code blocks with language tags and UTF-16 body ranges")
    func extractsCodeFenceBlocks() {
        let source = "Intro\n```swift\nlet x = 1\n```\nDone"
        let blocks = InlineMarkdownStyler.codeFenceBlocks(in: source)
        #expect(blocks.count == 1)
        #expect(blocks[0].language == "swift")
        #expect(blocks[0].source == "let x = 1")
        #expect((source as NSString).substring(with: blocks[0].bodyRange) == "let x = 1")
    }

    @Test("Moving active selection across a cached document updates only active line syntax markers")
    func activeSelectionMovesReuseCachedDocumentAccurately() {
        let line1 = "# Heading"
        let line2 = "Plain prose line"
        let line3 = "> Quote with **bold** and `code`"
        let line4 = "- [x] Done with *italic* and [link](https://example.com)"
        let line5 = "---"
        let source = [line1, line2, line3, line4, line5].joined(separator: "\n")

        let line1Start = 0
        let line2Start = (line1 as NSString).length + 1
        let line3Start = line2Start + (line2 as NSString).length + 1
        let line4Start = line3Start + (line3 as NSString).length + 1
        let line5Start = line4Start + (line4 as NSString).length + 1

        // Caret on plain prose line: every syntax marker should be hidden.
        let plainLineRuns = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: line2Start + 3, length: 0)
        )
        #expect(!plainLineRuns.isEmpty)
        #expect(plainLineRuns.allSatisfy { run in
            if case .syntaxMarker(hidden: false) = run.kind { return false }
            return true
        })

        // Caret on horizontal rule: still no active syntax markers.
        let hrRuns = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: line5Start, length: 0)
        )
        #expect(hrRuns == plainLineRuns)

        // Caret on line 3 reveals quote, bold, and code markers on line 3 only.
        let quoteRuns = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: line3Start + 4, length: 0)
        )
        let revealedOnLine3 = quoteRuns.filter { $0.kind == .syntaxMarker(hidden: false) }
        #expect(revealedOnLine3.count == 5)
        #expect(revealedOnLine3.allSatisfy {
            $0.range.location >= line3Start && NSMaxRange($0.range) <= line3Start + (line3 as NSString).length
        })
        let hiddenOnLine1 = quoteRuns.first { $0.range == NSRange(location: line1Start, length: 2) }
        #expect(hiddenOnLine1?.kind == .syntaxMarker(hidden: true))

        // Multi-line selection spanning lines 1 through 4 reveals markers on lines 1, 3, and 4.
        let spanRuns = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: line1Start + 1, length: (line4Start + 10) - (line1Start + 1))
        )
        let revealedSpan = spanRuns.filter { $0.kind == .syntaxMarker(hidden: false) }
        #expect(revealedSpan.contains { $0.range == NSRange(location: line1Start, length: 2) })
        #expect(revealedSpan.contains { $0.range.location >= line3Start && $0.range.location < line4Start })
        #expect(revealedSpan.contains { $0.range.location >= line4Start })

        // Repeated call with identical selection returns exact same runs.
        #expect(
            InlineMarkdownStyler.styleRuns(
                in: source,
                activeSelection: NSRange(location: line3Start + 4, length: 0)
            ) == quoteRuns
        )
    }

    @Test("Fast paths preserve exact behavior for plain prose, partial markers, and non-table pipes")
    func fastPathPreservesPlainAndPartialSyntax() {
        let noStyleInputs = [
            "Just plain text without markdown syntax",
            "Single * asterisk and single _ underscore and single ` backtick",
            "Unclosed ~~strikethrough and [broken] (link) and [unclosed](https://example.com",
            "Price 3 * 4 and snake_case_var",
            "Pipe | without | delimiter"
        ]
        for input in noStyleInputs {
            #expect(InlineMarkdownStyler.styleRuns(in: input, activeSelection: NSRange(location: 0, length: 0)).isEmpty)
            #expect(InlineMarkdownStyler.codeFenceBlocks(in: input).isEmpty)
        }

        // A pipe line not followed by a delimiter row still parses inline emphasis.
        let standalonePipe = "| **bold** |"
        let pipeRuns = InlineMarkdownStyler.styleRuns(
            in: standalonePipe,
            activeSelection: NSRange(location: 0, length: 0)
        )
        #expect(pipeRuns.contains { $0.kind == .bold && $0.range == NSRange(location: 4, length: 4) })
        #expect(!pipeRuns.contains { $0.kind == .tableHeader })

        // Two backticks or two tildes do not trigger fence extraction.
        #expect(InlineMarkdownStyler.codeFenceBlocks(in: "``inline`` and ~~strike~~").isEmpty)

        // Repeated fence extraction hits cache cleanly.
        let fenced = "~~~python\nprint(1)\n~~~"
        let first = InlineMarkdownStyler.codeFenceBlocks(in: fenced)
        let second = InlineMarkdownStyler.codeFenceBlocks(in: fenced)
        #expect(first == second)
        #expect(first.count == 1)
        #expect(first[0].language == "python")
        #expect(first[0].source == "print(1)")
    }

    @Test("NFC and NFD Unicode normalization forms do not alias in cache")
    func unicodeNormalizationFormsDoNotAliasInCache() {
        let nfc = "**\u{00E9}**"
        let nfd = "**e\u{0301}**"

        let nfcFirst = InlineMarkdownStyler.styleRuns(in: nfc, activeSelection: NSRange(location: 0, length: 0))
        let nfdRuns = InlineMarkdownStyler.styleRuns(in: nfd, activeSelection: NSRange(location: 0, length: 0))
        let nfcSecond = InlineMarkdownStyler.styleRuns(in: nfc, activeSelection: NSRange(location: 0, length: 0))

        #expect(nfcFirst == nfcSecond)
        #expect(nfcFirst.first { $0.kind == .bold }?.range == NSRange(location: 2, length: 1))
        #expect(nfdRuns.first { $0.kind == .bold }?.range == NSRange(location: 2, length: 2))
    }

    @Test("Live typing on a single line reuses unchanged lines and shifts offsets accurately")
    func liveTypingUpdatesEditedLineAndShiftsTrailingLines() {
        var lines = (0..<40).map { idx in
            idx % 2 == 0 ? "## Section \(idx)" : "Body with **bold \(idx)** and *italic*"
        }
        let editLineIndex = 20
        let edits = ["T", "Ty", "Typ", "Typi", "**Typing", "**Typing**", "**Typing** live"]

        for typed in edits {
            lines[editLineIndex] = typed
            let source = lines.joined(separator: "\n")
            let totalUTF16 = source.utf16.count
            let prefixUTF16 = (lines[..<editLineIndex].joined(separator: "\n") as NSString).length + 1
            let caret = NSRange(location: prefixUTF16 + (typed as NSString).length, length: 0)
            let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: caret)

            for run in runs {
                #expect(run.range.location >= 0)
                #expect(run.range.length > 0)
                #expect(NSMaxRange(run.range) <= totalUTF16)
            }

            // First line is inactive so its heading prefix stays hidden.
            let firstHeadingMarker = runs.first { $0.range == NSRange(location: 0, length: 3) }
            #expect(firstHeadingMarker?.kind == .syntaxMarker(hidden: true))

            if typed.hasPrefix("**Typing**") {
                #expect(runs.contains {
                    $0.kind == .bold && $0.range == NSRange(location: prefixUTF16 + 2, length: 6)
                })
                #expect(runs.contains {
                    $0.kind == .syntaxMarker(hidden: false) && $0.range == NSRange(location: prefixUTF16, length: 2)
                })
            }
        }
    }

    @Test("Oversized documents exceeding per-entry cache cap style accurately")
    func oversizedDocumentBypassesCacheCleanly() {
        let filler = String(repeating: "Plain filler sentence for oversized document testing.\n", count: 11_000)
        let source = "# Top\n" + filler + "**Bottom**"
        let totalUTF16 = source.utf16.count
        let runs = InlineMarkdownStyler.styleRuns(
            in: source,
            activeSelection: NSRange(location: totalUTF16, length: 0)
        )

        #expect(runs.first == InlineStyleRun(range: NSRange(location: 0, length: 2), kind: .syntaxMarker(hidden: true)))
        #expect(runs.contains { $0.kind == .heading(level: 1) && $0.range == NSRange(location: 2, length: 3) })
        #expect(runs.contains {
            $0.kind == .bold && $0.range == NSRange(location: totalUTF16 - 8, length: 6)
        })
        #expect(runs.contains {
            $0.kind == .syntaxMarker(hidden: false) && $0.range == NSRange(location: totalUTF16 - 2, length: 2)
        })
    }

    @Test("Concurrent styleRuns and codeFenceBlocks calls are thread-safe and deterministic")
    func concurrentStylingAndFenceExtraction() async {
        let docs = [
            "# Title\n**bold** and *italic* and `code` and [link](https://example.com)\n- [x] task",
            "> Quote with ~~strike~~ and __word__\n| A | B |\n| --- | --- |\n| 1 | 2 |",
            "Intro\n```swift\nlet value = 42\n```\nOutro with **🔥 hot**",
            "Plain prose line one\nPlain prose line two\nPlain prose line three"
        ]
        let expectedRuns = docs.map { doc in
            [
                InlineMarkdownStyler.styleRuns(in: doc, activeSelection: NSRange(location: 0, length: 0)),
                InlineMarkdownStyler.styleRuns(in: doc, activeSelection: NSRange(location: doc.utf16.count, length: 0))
            ]
        }
        let expectedFences = docs.map { InlineMarkdownStyler.codeFenceBlocks(in: $0) }

        let allMatched = await withTaskGroup(of: Bool.self) { group in
            for taskIndex in 0..<16 {
                group.addTask {
                    for iteration in 0..<40 {
                        let docIdx = (taskIndex + iteration) % docs.count
                        let doc = docs[docIdx]
                        let selIdx = iteration % 2
                        let selection = selIdx == 0
                            ? NSRange(location: 0, length: 0)
                            : NSRange(location: doc.utf16.count, length: 0)
                        let runs = InlineMarkdownStyler.styleRuns(in: doc, activeSelection: selection)
                        if runs != expectedRuns[docIdx][selIdx] {
                            return false
                        }
                        let fences = InlineMarkdownStyler.codeFenceBlocks(in: doc)
                        if fences != expectedFences[docIdx] {
                            return false
                        }
                        // Also exercise unique uncached lines under concurrent writes.
                        let unique = "Task \(taskIndex) iter \(iteration) **bold** and `tick`"
                        let uniqueRuns = InlineMarkdownStyler.styleRuns(
                            in: unique,
                            activeSelection: NSRange(location: 0, length: 0)
                        )
                        if !uniqueRuns.contains(where: { $0.kind == .bold }) ||
                            !uniqueRuns.contains(where: { $0.kind == .inlineCode }) {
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

    @Test("Excluded-span jumping and ASCII table delimiter fast paths preserve exact runs")
    func excludedSpanJumpAndTableDelimiterEdgeCases() {
        // Bold wrapping an inline code span (`**`code`**`) and long excluded code/link spans with markers inside.
        let longCode = "`" + String(repeating: "*not_italic* [not](link) ~~no~~ ", count: 8) + "`"
        let line = "**`wrapped`** \(longCode) [docs](https://example.com/__init__/*wild*) and *real*"
        let runs = InlineMarkdownStyler.styleRuns(in: line, activeSelection: NSRange(location: 0, length: 0))

        #expect(runs.filter { $0.kind == .inlineCode }.count == 2)
        #expect(runs.filter { $0.kind == .bold }.count == 1)
        #expect(runs.filter { $0.kind == .italic }.count == 1)
        #expect(runs.contains { $0.kind == .link(url: "https://example.com/__init__/*wild*") })
        #expect(!runs.contains { $0.kind == .strikethrough })

        // Valid GFM table delimiter alignments (left, center, right, unaligned, outer-pipe-less)
        let validTable = """
        A | B | C | D
        :--- | :---: | ---: | ---
        1 | 2 | 3 | 4
        """
        let validRuns = InlineMarkdownStyler.styleRuns(in: validTable, activeSelection: NSRange(location: 0, length: 0))
        #expect(validRuns.contains { $0.kind == .tableHeader })
        #expect(validRuns.contains { $0.kind == .tableDelimiter })
        #expect(validRuns.contains { $0.kind == .tableRow })

        // Invalid delimiter rows (whitespace-only cell, colons-only cell, pipes-only) must not classify as tables.
        for badDelim in ["|   | --- |", "| :: | --- |", "|||", "| -a- | --- |"] {
            let candidate = "| A | B |\n\(badDelim)\n| 1 | 2 |"
            let candidateRuns = InlineMarkdownStyler.styleRuns(
                in: candidate,
                activeSelection: NSRange(location: 0, length: 0)
            )
            #expect(!candidateRuns.contains { $0.kind == .tableDelimiter })
        }

        // EditorGeometry negative selection length & non-finite centeredOffset guards.
        #expect(EditorGeometry.paragraphs(in: "one\ntwo", selection: NSRange(location: 1, length: -5)) == [NSRange(location: 0, length: 4)])
        #expect(
            EditorGeometry.centeredOffset(
                lineMidpoint: .nan,
                viewportHeight: 600,
                topInset: 0,
                bottomInset: 0,
                contentHeight: 1200
            ) == 0
        )
    }
}
