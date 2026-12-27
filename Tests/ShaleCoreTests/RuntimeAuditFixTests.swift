import Foundation
import Testing
@testable import ShaleCore

@Suite("Runtime audit fixes")
struct RuntimeAuditFixTests {
    // MARK: - Decoding

    @Test("A UTF-8 byte order mark survives loading, saving, disk checks and drafts")
    func byteOrderMarkSurvives() throws {
        let bytes = Data([0xEF, 0xBB, 0xBF]) + Data("# Title\r\nBody\n".utf8)
        let document = try MarkdownDocument(utf8Data: bytes)
        #expect(document.utf8Data == bytes)

        guard case .text(let text) = SaveDiskState.decoding(bytes) else {
            Issue.record("A file with a byte order mark is valid UTF-8")
            return
        }
        #expect(Data(text.utf8) == bytes)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DraftStore(directory: directory)
        let window = UUID()
        try store.write(document.text, for: window)
        let draft = try #require(store.text(for: window))
        #expect(Data(draft.utf8) == bytes)
    }

    @Test("Strict decoding refuses bytes that are not UTF-8")
    func strictDecoding() {
        #expect(MarkdownText.decode(Data()) == "")
        #expect(MarkdownText.decode(Data([0x63, 0x61, 0x66, 0xE9])) == nil)
        #expect(MarkdownText.decode(Data([0x61, 0xE2, 0x82])) == nil)
    }

    @Test("Display decoding shows other encodings and drops the byte order mark")
    func displayDecoding() {
        #expect(MarkdownText.decodeForDisplay(Data("# é".utf8)) == "# é")

        let marked = MarkdownText.decodeForDisplay(Data([0xEF, 0xBB, 0xBF]) + Data("# A".utf8))
        #expect(marked.utf8.elementsEqual("# A".utf8))

        #expect(MarkdownText.decodeForDisplay(Data([0xFF, 0xFE, 0x23, 0x00, 0x41, 0x00])) == "#A")
        #expect(MarkdownText.decodeForDisplay(Data([0xFE, 0xFF, 0x00, 0x23, 0x00, 0x41])) == "#A")
        // Windows Latin 1: "café" and a curly apostrophe.
        #expect(MarkdownText.decodeForDisplay(Data([0x63, 0x61, 0x66, 0xE9, 0x92])) == "caf\u{E9}\u{2019}")
    }

    // MARK: - Watching

    @Test("A single change waits for the quiet period, and each further change starts it again")
    func debounceWaitsForQuiet() {
        var debounce = ChangeDebounce(quiet: .milliseconds(150), maximumWait: .seconds(1))
        let start = ContinuousClock.now
        #expect(debounce.delay(forChangeAt: start) == .milliseconds(150))
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(100))) == .milliseconds(150))
    }

    @Test("A file that never goes quiet is still looked at by the deadline")
    func debounceIsBounded() {
        var debounce = ChangeDebounce(quiet: .milliseconds(150), maximumWait: .seconds(1))
        let start = ContinuousClock.now
        _ = debounce.delay(forChangeAt: start)
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(900))) == .milliseconds(100))
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(1500))) == .zero)

        debounce.reset()
        #expect(debounce.delay(forChangeAt: start.advanced(by: .milliseconds(1600))) == .milliseconds(150))
    }

    @Test("The deadline is never shorter than the quiet period")
    func debounceDeadlineCoversQuiet() {
        var debounce = ChangeDebounce(quiet: .seconds(2), maximumWait: .seconds(1))
        #expect(debounce.maximumWait == .seconds(2))
        #expect(debounce.delay(forChangeAt: .now) == .seconds(2))
    }

    // MARK: - Clean state

    @Test("A file is clean only when its text is known to be on disk")
    func cleanNeedsVerifiedDiskText() {
        #expect(ExternalFileSyncPolicy.isClean(currentText: "a", verifiedDiskText: "a", hasFile: true))
        #expect(!ExternalFileSyncPolicy.isClean(currentText: "b", verifiedDiskText: "a", hasFile: true))
        #expect(!ExternalFileSyncPolicy.isClean(currentText: "a", verifiedDiskText: nil, hasFile: true))
        // Canonically equal, but different bytes in the file.
        #expect(!ExternalFileSyncPolicy.isClean(currentText: "\u{E9}", verifiedDiskText: "e\u{301}", hasFile: true))
    }

    @Test("Emptying a file is an edit, while an empty untitled document is clean")
    func emptyTextIsCleanOnlyWithoutFile() {
        #expect(!ExternalFileSyncPolicy.isClean(currentText: "", verifiedDiskText: nil, hasFile: true))
        #expect(ExternalFileSyncPolicy.isClean(currentText: "", verifiedDiskText: nil, hasFile: false))
        #expect(!ExternalFileSyncPolicy.isClean(currentText: "draft", verifiedDiskText: nil, hasFile: false))
    }

    // MARK: - Joined saves

    private func afterJoined(
        succeeded: Bool, unsaved: Bool, autosave: Bool = false, keeping: Bool = false
    ) -> JoinedSaveOutcome {
        ExternalFileSyncPolicy.afterJoinedSave(
            succeeded: succeeded, hasUnsavedChanges: unsaved, isAutosave: autosave, keepingLocalEdits: keeping
        )
    }

    @Test("Edits typed while a save was running are saved by the request that waited for it")
    func joinedSaveCoversLaterEdits() {
        #expect(afterJoined(succeeded: true, unsaved: false) == .finished(true))
        #expect(afterJoined(succeeded: true, unsaved: true) == .saveAgain)
        #expect(afterJoined(succeeded: true, unsaved: true, autosave: true) == .saveAgain)
    }

    @Test("A save someone asked for is tried again after a failure, and an autosave is not")
    func joinedSaveFailure() {
        #expect(afterJoined(succeeded: false, unsaved: true, autosave: true) == .finished(false))
        #expect(afterJoined(succeeded: false, unsaved: true) == .saveAgain)
    }

    @Test("Keeping local edits always runs its own save")
    func joinedSaveKeepingEdits() {
        for succeeded in [true, false] {
            for unsaved in [true, false] {
                #expect(afterJoined(succeeded: succeeded, unsaved: unsaved, keeping: true) == .saveAgain)
            }
        }
    }

    // MARK: - Folding

    @Test("Folds follow their headers when lines are added or removed above them")
    func foldsFollowEditsAbove() {
        let old = "# A\nbody\n# B\nbody b\n"
        #expect(EditorFolding.remapStartLines([3], from: old, to: "intro\n" + old) == [4])
        #expect(EditorFolding.remapStartLines([3], from: old, to: "# A\n# B\nbody b\n") == [2])
        #expect(EditorFolding.remapStartLines([1, 3], from: old, to: "# A\nbody\nmore\n# B\nbody b\n") == [1, 4])
        #expect(EditorFolding.remapStartLines([3], from: "a\r\n\r\n# B\r\nx", to: "a\r\nb\r\n\r\n# B\r\nx") == [4])
    }

    @Test("Editing below or inside a folded header keeps the fold")
    func foldsSurviveHeaderEdits() {
        let old = "# A\nbody\n# B\nbody b"
        #expect(EditorFolding.remapStartLines([1], from: old, to: old + "\nmore") == [1])
        #expect(EditorFolding.remapStartLines([3], from: old, to: "# A\nbody\n# Bee\nbody b") == [3])
        #expect(EditorFolding.remapStartLines([1, 3], from: old, to: old) == [1, 3])
    }

    @Test("A fold is dropped with its header")
    func foldsDropRemovedHeaders() {
        let old = "# A\nbody\n# B\nbody b"
        #expect(EditorFolding.remapStartLines([3], from: old, to: "# A\nbody\nbody b").isEmpty)
        #expect(EditorFolding.remapStartLines([1], from: old, to: "").isEmpty)
        #expect(EditorFolding.remapStartLines([], from: old, to: "x").isEmpty)
    }

    // MARK: - Task lists

    private func toggledTasks(_ source: String) -> String? {
        let all = NSRange(location: 0, length: source.utf16.count)
        return MarkdownFormatter.apply(.taskList, to: source, selection: all).applying(to: source)
    }

    @Test("Task lists skip blank lines, so a selection with gaps toggles on and off")
    func taskListSkipsBlankLines() {
        #expect(toggledTasks("a\n\nb") == "- [ ] a\n\n- [ ] b")
        #expect(toggledTasks("- [ ] a\n\n- [ ] b") == "a\n\nb")
        #expect(toggledTasks("a\r\n\r\nb\r\n") == "- [ ] a\r\n\r\n- [ ] b\r\n")
    }

    @Test("Task lists replace any list marker and recognise tasks under every bullet")
    func taskListReplacesMarkers() {
        #expect(toggledTasks("1. a\n* b\n+ c") == "- [ ] a\n- [ ] b\n- [ ] c")
        #expect(toggledTasks("* [x] a\nb") == "* [x] a\n- [ ] b")
        #expect(toggledTasks("* [x] a\n+ [ ] b") == "a\nb")
    }
}
