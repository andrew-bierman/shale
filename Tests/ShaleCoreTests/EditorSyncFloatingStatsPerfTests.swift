import Foundation
import Testing
@testable import ShaleCore

@Suite("EditorSourceSync and DocumentStats ASCII Fast Paths")
struct EditorSyncFloatingStatsPerfTests {
    private func referenceBasicStats(_ source: String) -> DocumentStats {
        guard !source.isEmpty else {
            return DocumentStats(words: 0, characters: 0, lines: 0)
        }
        var words = 0
        var inWord = false
        var lines = 1
        for ch in source {
            if ch.isNewline {
                lines += 1
                inWord = false
            } else if ch.isWhitespace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return DocumentStats(words: words, characters: source.count, lines: lines)
    }

    @Test("DocumentStats.compute and snapshot match reference Character semantics across all 128 ASCII bytes and CRLF combinations")
    func testDocumentStatsASCIIExhaustiveEquivalence() {
        for code in UInt8(0)...UInt8(127) {
            let single = String(UnicodeScalar(code))
            let surrounded = "a" + single + "b"
            #expect(DocumentStats.compute(single) == referenceBasicStats(single), "Mismatch on single byte \(code)")
            #expect(DocumentStats.compute(surrounded) == referenceBasicStats(surrounded), "Mismatch on surrounded byte \(code)")
        }

        let newlineSamples = [
            "",
            "\r",
            "\n",
            "\r\n",
            "\r\r\n",
            "\n\r",
            "one\r\ntwo\r\nthree\r\n",
            "  tab\tword\u{0B}vertical\u{0C}formfeed\rstandalone  ",
            "# Heading\r\n\r\n- [x] Task one\r\n- [ ] Task two --- ... !!! 42\r\n\r\n```swift\r\nlet x = 1 + 2\r\n```",
            "Mixed CJK 日本語テスト and Café 🪶\r\nSecond line"
        ]

        for sample in newlineSamples {
            let expected = referenceBasicStats(sample)
            let basic = DocumentStats.compute(sample)
            let snap = DocumentStats.snapshot(sample)
            #expect(basic == expected)
            #expect(snap.basic == expected)
        }

        // Punctuation-only ASCII tokens do not count as CJK/alphanumeric words, while alphanumeric tokens do.
        #expect(DocumentStats.cjkAwareWordCount("--- ... !!!") == 0)
        #expect(DocumentStats.cjkAwareWordCount("hello-world 2026 --- test_var") == 3)
    }

    @Test("EditorSourceSync short-circuits identical buffers and distinguishes publish vs reload")
    func testEditorSourceSyncTransitions() {
        let initial = "# Document\n\nBody text"
        var sync = EditorSourceSync(source: initial)

        #expect(sync.acceptDocument(initial) == false)
        #expect(sync.commit(editor: initial, document: initial) == .unchanged)

        let localEdit = initial + "\nEdited locally"
        #expect(sync.commit(editor: localEdit, document: initial) == .publishEditor)
        #expect(sync.commit(editor: localEdit, document: localEdit) == .unchanged)

        let externalDisk = "# External reload"
        #expect(sync.commit(editor: localEdit + "!", document: externalDisk) == .reloadDocument)
    }
}
