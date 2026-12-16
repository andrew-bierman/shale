import Testing
@testable import ShaleCore

@Suite("ExternalFileSyncPolicy")
struct ExternalFileSyncPolicyTests {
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
}
