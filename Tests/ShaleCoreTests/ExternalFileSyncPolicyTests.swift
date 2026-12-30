import Foundation
import Testing
@testable import ShaleCore

@Suite("ExternalFileSyncPolicy")
struct ExternalFileSyncPolicyTests {
    @Test("An unverified baseline never reloads over the editor")
    func unverifiedBaselineAsks() {
        let decision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: "unsaved edit",
            currentText: "unsaved edit",
            incomingDiskText: "older disk text",
            mayReload: false
        )
        #expect(decision == .conflict(diskText: "older disk text"))
    }

    @Test("Reloads cleanly when editor has no local edits and disk changed")
    func reloadsCleanEditor() {
        let decision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: "# Plan\n- [ ] Step 1",
            currentText: "# Plan\n- [ ] Step 1",
            incomingDiskText: "# Plan\n- [x] Step 1"
        )
        #expect(decision == .reload("# Plan\n- [x] Step 1"))
    }

    @Test("Returns unchanged when disk matches current or last disk state")
    func unchangedWhenNoExternalDiff() {
        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: "v1",
                currentText: "v1-local",
                incomingDiskText: "v1"
            ) == .unchanged
        )
        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: "v1",
                currentText: "v2",
                incomingDiskText: "v2"
            ) == .unchanged
        )
    }

    @Test("Reports conflict when both local editor and disk diverged")
    func conflictWhenBothDiverged() {
        let decision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "v1-local-edit",
            incomingDiskText: "v1-agent-edit"
        )
        #expect(decision == .conflict(diskText: "v1-agent-edit"))
    }

    @Test("Shale's own save, with newer text in the editor, moves the baseline without a conflict")
    func ownSaveWhileTyping() {
        let decision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "v2 and more typing",
            incomingDiskText: "v2",
            isOwnWrite: true
        )
        #expect(decision == .ownWrite("v2"))
    }

    @Test("An outside write after Shale's, with unsaved edits, still conflicts")
    func outsideWriteAfterOwnSave() {
        let decision = ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v2",
            currentText: "v2 local",
            incomingDiskText: "v2 from an agent",
            isOwnWrite: false
        )
        #expect(decision == .conflict(diskText: "v2 from an agent"))
    }

    @Test("sameBytes and MarkdownText UTF-8 boundary helpers preserve exact byte and display semantics")
    func sameBytesAndMarkdownTextUTF8Boundaries() {
        let shared = "# Document\nBody text"
        #expect(ExternalFileSyncPolicy.sameBytes(shared, shared))
        #expect(!ExternalFileSyncPolicy.sameBytes("Caf\u{00E9}", "Cafe\u{0301}"))

        let validBOM = Data([0xEF, 0xBB, 0xBF]) + Data("Hello".utf8)
        let decodedBOM = MarkdownText.decodeForDisplayWithValidity(validBOM)
        #expect(decodedBOM.isValidUTF8)
        #expect(decodedBOM.text == "Hello")

        let latin1 = Data([0x43, 0x61, 0x66, 0xE9])
        let decodedLatin1 = MarkdownText.decodeForDisplayWithValidity(latin1)
        #expect(!decodedLatin1.isValidUTF8)
        #expect(decodedLatin1.text.hasPrefix("Caf"))

        // 2-byte, 3-byte, and 4-byte scalars truncated at every internal byte offset
        for sample in ["aé", "a€", "a🪶"] {
            let full = Data(sample.utf8)
            #expect(MarkdownText.trimIncompleteTrailingUTF8(full) == full)
            for cutCount in 1..<(full.count - 1) {
                let truncated = Data(full.dropLast(cutCount))
                let trimmed = MarkdownText.trimIncompleteTrailingUTF8(truncated)
                #expect(MarkdownText.decode(trimmed) == "a")
            }
        }
    }
}
