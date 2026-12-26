import Foundation
import Testing
@testable import ShaleCore

@Suite("Serialization Hardening")
struct SerializationHardeningTests {
    // MARK: - MarkdownDocument

    @Test("MarkdownDocument round-trips valid UTF-8 byte-for-byte")
    func documentRoundTripsBytes() throws {
        let samples: [String] = [
            "",
            "no trailing newline",
            "trailing newline\n",
            "crlf\r\nlf\nlone cr\rmixed\r\n",
            "nul\u{0}byte\n",
            "decomposed e\u{301} and composed \u{E9} 🪶\n",
            "\n\n\n",
            String(repeating: "line é 🪶\r\n", count: 20_000)
        ]

        for sample in samples {
            let bytes = Data(sample.utf8)
            let document = try MarkdownDocument(utf8Data: bytes)
            #expect(document.utf8Data == bytes)
            #expect(document.text.utf8.elementsEqual(sample.utf8))
            #expect(MarkdownDocument(text: document.text).utf8Data == bytes)
        }
    }

    @Test("MarkdownDocument refuses non-UTF-8 data instead of loading lossy text")
    func documentRejectsNonUTF8() {
        let invalid: [[UInt8]] = [
            [0x48, 0xFF, 0x49],             // stray 0xFF
            [0xFF, 0xFE, 0x48, 0x00],       // UTF-16 LE with BOM
            [0x63, 0x61, 0x66, 0xE9],       // Latin-1 "café"
            [0x61, 0xE2, 0x82]              // truncated three-byte sequence
        ]

        for bytes in invalid {
            #expect(throws: (any Error).self) {
                _ = try MarkdownDocument(utf8Data: Data(bytes))
            }
        }
    }

    @Test("MarkdownDocument equality and source revision are byte-exact")
    func documentEqualityIsByteExact() {
        let composed = MarkdownDocument(text: "caf\u{E9}")
        let decomposed = MarkdownDocument(text: "cafe\u{301}")
        #expect(composed != decomposed)
        #expect(composed == MarkdownDocument(text: "caf\u{E9}"))

        var document = composed
        let revision = document.sourceRevision
        document.text = "caf\u{E9}"
        #expect(document.sourceRevision == revision)
        document.text = "cafe\u{301}"
        #expect(document.sourceRevision != revision)
    }

    // MARK: - ShaleConfig

    @Test("ShaleConfig keeps valid keys when other keys hold the wrong JSON type")
    func configWrongTypesFallBackPerKey() throws {
        let json = """
        {
          "theme": "Nord",
          "fontSize": "17",
          "showOutlineByDefault": 0,
          "contentPadding": true,
          "lineSpacing": 42,
          "hideTitleBar": "yes",
          "windowTransparency": null,
          "readingWidth": null,
          "titleBarStyle": ["Solid"],
          "previewStyle": "Default"
        }
        """
        let defaults = ShaleConfig()
        let decoded = try ShaleConfig.decode(Data(json.utf8))

        #expect(decoded.theme == "Nord")
        #expect(decoded.previewStyle == "Default")
        #expect(decoded.fontSize == defaults.fontSize)
        #expect(decoded.showOutlineByDefault == defaults.showOutlineByDefault)
        #expect(decoded.contentPadding == defaults.contentPadding)
        #expect(decoded.lineSpacing == defaults.lineSpacing)
        #expect(decoded.hideTitleBar == defaults.hideTitleBar)
        #expect(decoded.windowTransparency == defaults.windowTransparency)
        #expect(decoded.readingWidth == defaults.readingWidth)
        #expect(decoded.titleBarStyle == defaults.titleBarStyle)
        #expect(decoded.validate().isEmpty)
    }

    @Test("ShaleConfig decodes an empty object to defaults and rejects non-object JSON")
    func configEmptyObjectAndNonObjects() throws {
        let empty = try ShaleConfig.decode(Data("{}".utf8))
        #expect(empty == ShaleConfig())

        let rejected = ["", "[]", "42", "{\"theme\": \"Nord\""]
        for text in rejected {
            #expect(throws: (any Error).self) {
                _ = try ShaleConfig.decode(Data(text.utf8))
            }
        }
    }

    @Test("ShaleConfig clamps out-of-range numbers decoded from JSON")
    func configClampsDecodedNumbers() throws {
        let json = """
        { "fontSize": 400, "contentPadding": -3, "windowTransparency": 2 }
        """
        let decoded = try ShaleConfig.decode(Data(json.utf8))
        #expect(Set(decoded.validate().map(\.key)) == ["fontSize", "contentPadding", "windowTransparency"])

        let sanitized = decoded.sanitized()
        #expect(sanitized.fontSize == 22)
        #expect(sanitized.contentPadding == 12)
        #expect(sanitized.windowTransparency == 0.85)
        #expect(sanitized.sanitized() == sanitized)
    }

    @Test("ShaleConfig encoding is deterministic and round-trips")
    func configEncodingIsDeterministic() throws {
        var config = ShaleConfig()
        config.theme = "Rosé Pine"
        config.fontSize = 17.5
        config.windowTransparency = 0.35
        config.showOutlineByDefault = false
        config.titleBarStyle = TitleBarStyle.transparent.rawValue

        let first = try config.encodedJSON()
        let second = try config.encodedJSON()
        #expect(second == first)

        let decoded = try ShaleConfig.decode(first)
        #expect(decoded == config)
        let reencoded = try decoded.encodedJSON()
        #expect(reencoded == first)
    }

    // MARK: - ExternalFileSyncPolicy

    @Test("ExternalFileSyncPolicy never reloads over local edits for any state combination")
    func syncPolicyIsTotalAndSafe() {
        let states = ["", "v1", "v2", "v3"]
        for last in states {
            for current in states {
                for incoming in states {
                    let decision = ExternalFileSyncPolicy.evaluate(
                        lastDiskText: last,
                        currentText: current,
                        incomingDiskText: incoming
                    )
                    let label = "last='\(last)' current='\(current)' incoming='\(incoming)'"
                    switch decision {
                    case .unchanged:
                        #expect(incoming == current || incoming == last, "\(label)")
                    case .ownWrite:
                        Issue.record("Unexpected .ownWrite when isOwnWrite is false (\(label))")
                    case .reload(let text):
                        #expect(text == incoming, "\(label)")
                        #expect(current == last, "\(label)")
                        #expect(incoming != last, "\(label)")
                    case .conflict(let diskText):
                        #expect(diskText == incoming, "\(label)")
                        #expect(current != last, "\(label)")
                        #expect(incoming != current, "\(label)")
                        #expect(incoming != last, "\(label)")
                    case .ownWrite(let text):
                        Issue.record("Unexpected .ownWrite(\(text)) when isOwnWrite is false (\(label))")
                    }
                }
            }
        }
    }

    @Test("ExternalFileSyncPolicy compares bytes, not canonically equivalent text")
    func syncPolicyIsByteExact() {
        let composed = "caf\u{E9}\n"
        let decomposed = "cafe\u{301}\n"

        // Disk was re-normalized while the editor is clean: adopt the new bytes.
        let cleanDecision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: composed,
            currentText: composed,
            incomingDiskText: decomposed
        )
        #expect(cleanDecision != .unchanged)
        if case .reload(let text) = cleanDecision {
            #expect(text.utf8.elementsEqual(decomposed.utf8))
        } else {
            Issue.record("Expected reload, got \(cleanDecision)")
        }

        // Disk was re-normalized while the editor has unsaved edits: that is a conflict.
        let dirtyDecision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: composed,
            currentText: composed + "local edit\n",
            incomingDiskText: decomposed
        )
        #expect(dirtyDecision != .unchanged)
        if case .conflict(let diskText) = dirtyDecision {
            #expect(diskText.utf8.elementsEqual(decomposed.utf8))
        } else {
            Issue.record("Expected conflict, got \(dirtyDecision)")
        }

        // A local normalization-only edit is still an unsaved edit and must not be reloaded over.
        let localNormalization = ExternalFileSyncPolicy.evaluate(
            lastDiskText: composed,
            currentText: decomposed,
            incomingDiskText: "rewritten\n"
        )
        #expect(localNormalization == .conflict(diskText: "rewritten\n"))

        // Line-ending conversion on disk is a real change.
        let lineEndings = ExternalFileSyncPolicy.evaluate(
            lastDiskText: "a\nb\n",
            currentText: "a\nb\n",
            incomingDiskText: "a\r\nb\r\n"
        )
        #expect(lineEndings != .unchanged)
    }

    // MARK: - MarkdownStreamRepair

    @Test("Stream repair only inspects the last line of CRLF documents")
    func repairIsolatesLastLineInCRLFDocuments() {
        let complete = "Tip: use *args and **kwargs\r\nDone.\r\n"
        #expect(MarkdownStreamRepair.repair(complete) == complete)

        #expect(
            MarkdownStreamRepair.repair("Tip: *args\r\nHello **world")
                == "Tip: *args\r\nHello **world**"
        )
        #expect(
            MarkdownStreamRepair.repair("Tip: *args\r\nHello **world\r")
                == "Tip: *args\r\nHello **world**\r"
        )

        let completeDocument = [
            "# Plan",
            "",
            "Use `snake_case_name` and **bold** plus *italic* and ~~old~~.",
            "",
            "* List item with _emphasis_",
            "",
            "```swift",
            "let x = 1 * 2",
            "```",
            "",
            "See [Shale](https://example.com)."
        ].joined(separator: "\r\n")
        #expect(MarkdownStreamRepair.repair(completeDocument) == completeDocument)
    }

    @Test("Stream repair closes fences and math after a trailing CRLF without an extra blank line")
    func repairClosesBlocksAfterTrailingCRLF() {
        #expect(
            MarkdownStreamRepair.repair("```swift\r\nlet s = \"é\"\r\n")
                == "```swift\r\nlet s = \"é\"\r\n```"
        )
        #expect(
            MarkdownStreamRepair.repair("$$\r\nα = 1\r\n")
                == "$$\r\nα = 1\r\n$$"
        )
    }

    @Test("Stream repair ignores emphasis markers inside link destinations")
    func repairIgnoresDelimitersInLinkDestinations() {
        let underscore = "[x](https://e.com/_private)"
        #expect(MarkdownStreamRepair.repair(underscore) == underscore)

        let asterisk = "See [docs](https://example.com/a*b) now"
        #expect(MarkdownStreamRepair.repair(asterisk) == asterisk)

        #expect(
            MarkdownStreamRepair.repair("[x](https://e.com/_private")
                == "[x](https://e.com/_private)"
        )
        #expect(
            MarkdownStreamRepair.repair("**see [a](https://e.com/~~x")
                == "**see [a](https://e.com/~~x)**"
        )
    }

    @Test("Stream repair separates a code-span closer from trailing backticks")
    func repairSeparatesCodeCloserFromTrailingBackticks() {
        #expect(MarkdownStreamRepair.repair("Use `` `") == "Use `` ` ``")
        #expect(MarkdownStreamRepair.repair("Run `") == "Run ` `")
        #expect(MarkdownStreamRepair.repair("**bold `") == "**bold ` `**")
        #expect(MarkdownStreamRepair.repair("Run `git status") == "Run `git status`")
    }

    @Test("Stream repair closes unclosed math that precedes an unclosed fence in one call")
    func repairClosesFenceThenMath() {
        let repaired = MarkdownStreamRepair.repair("$$\nx = 1\n```swift\nlet y = 2")
        #expect(repaired == "$$\nx = 1\n```swift\nlet y = 2\n```\n$$")
        #expect(MarkdownStreamRepair.repair(repaired) == repaired)
    }

    @Test("Stream repair leaves lone markers, whitespace, and emoji alone")
    func repairLeavesLoneMarkersUnchanged() {
        let untouched = [
            "*", "_", "~", "$", "[", "]", "(", "\\", "#", ">", "-",
            "**", "***", "~~", "__", "\r", "\n", "\r\n", " ", "🪶"
        ]
        for input in untouched {
            #expect(MarkdownStreamRepair.repair(input) == input, "Input \(input.debugDescription) changed")
        }

        #expect(MarkdownStreamRepair.repair("👨‍👩‍👧 **fam") == "👨‍👩‍👧 **fam**")
        #expect(MarkdownStreamRepair.repair("| a | **b") == "| a | **b**")
    }

    @Test("Stream repair is idempotent for awkward inputs")
    func repairIsIdempotentForAwkwardInputs() {
        let inputs = [
            "`", "``", "```", "````", "$$", "*a\\", "[a](b\\", "`a``", "x ``` y `",
            "**bold `", "*a **b ~~c __d", "Price $$5\n```swift\nlet x", "~~~\n```", "$$\n```",
            "> quote **bold", "# *heading", "- [ ] `task", "1. [link](https://e.com/(a",
            "```\r\ncode\r", "a\r\n**b\r", "***a*", "**a***b", "_a*b_c*", "\\*a *b", "[a](`b"
        ]
        for input in inputs {
            let once = MarkdownStreamRepair.repair(input)
            #expect(
                MarkdownStreamRepair.repair(once) == once,
                "Input \(input.debugDescription) is not idempotent"
            )
        }
    }

    @Test("Stream repair is idempotent for every streamed prefix of a document")
    func repairIsIdempotentForEveryPrefix() {
        let document = [
            "# Title with `code` and **bold**",
            "",
            "> Quote with *emphasis* and a [link](https://example.com/a_(b)).",
            "",
            "- [x] Done ~~old~~ and ``a ` b``",
            "1. Math $$x^2$$ and __strong__ 🪶",
            "",
            "| Col | Val |",
            "| --- | --- |",
            "| `a` | ***b*** |",
            "",
            "```swift",
            "let value = \"**not bold**\"",
            "```",
            "",
            "$$",
            "E = mc^2",
            "$$",
            ""
        ].joined(separator: "\n")

        for text in [document, document.replacingOccurrences(of: "\n", with: "\r\n")] {
            var prefix = ""
            for scalar in text.unicodeScalars {
                prefix.unicodeScalars.append(scalar)
                let once = MarkdownStreamRepair.repair(prefix)
                #expect(
                    MarkdownStreamRepair.repair(once) == once,
                    "Prefix \(prefix.debugDescription) is not idempotent"
                )
            }
            #expect(MarkdownStreamRepair.repair(text) == text)
        }
    }

    @Test("Stream repair handles large documents and long lines")
    func repairHandlesLargeInputs() {
        let body = String(repeating: "word *a* `c` [l](u)\n", count: 20_000)
        #expect(MarkdownStreamRepair.repair(body) == body)
        #expect(MarkdownStreamRepair.repair(body + "tail **bold") == body + "tail **bold**")

        let longLine = String(repeating: "*a ", count: 20_000)
        #expect(MarkdownStreamRepair.repair(longLine) == longLine)
    }
}
