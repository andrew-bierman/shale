import Foundation
import Testing
@testable import ShaleCore

@Suite("Draft store")
struct DraftStoreTests {
    private func makeStore() -> DraftStore {
        DraftStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("shale-drafts-\(UUID().uuidString)", isDirectory: true))
    }

    private func setModified(_ date: Date, _ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test("A written draft is read back byte for byte")
    func roundTrip() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let window = UUID()
        let text = "keep me\r\nand me — e\u{301}\n"

        try store.write(text, for: window)

        #expect(try Data(contentsOf: store.url(for: window)) == Data(text.utf8))
        #expect(store.text(for: window)?.utf8.elementsEqual(text.utf8) == true)
    }

    @Test("Writing empty text removes the draft")
    func emptyRemoves() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let window = UUID()
        try store.write("something", for: window)

        try store.write("", for: window)

        #expect(!FileManager.default.fileExists(atPath: store.url(for: window).path))
    }

    @Test("Deleting a window's draft leaves other windows' drafts alone")
    func deleteIsPerWindow() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let first = UUID()
        let second = UUID()
        try store.write("first", for: first)
        try store.write("second", for: second)

        try store.delete(first)
        try store.delete(first)

        #expect(store.text(for: first) == nil)
        #expect(store.text(for: second) == "second")
    }

    @Test("Adoption takes the newest draft that no live window owns and renames it")
    func adoptsNewestUnowned() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let old = UUID()
        let newer = UUID()
        let owned = UUID()
        try store.write("old", for: old)
        try store.write("newer", for: newer)
        try store.write("owned", for: owned)
        try setModified(Date(timeIntervalSinceNow: -300), store.url(for: old))
        try setModified(Date(timeIntervalSinceNow: -200), store.url(for: newer))
        try setModified(Date(timeIntervalSinceNow: -100), store.url(for: owned))
        let window = UUID()

        let text = store.adoptNewestDraft(as: window, excluding: [owned])

        #expect(text == "newer")
        #expect(store.text(for: window) == "newer")
        #expect(store.text(for: newer) == nil)
        #expect(store.text(for: owned) == "owned")
        #expect(store.text(for: old) == "old")
    }

    @Test("Two windows never adopt the same draft")
    func adoptionIsExclusive() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        try store.write("only", for: UUID())
        let first = UUID()
        let second = UUID()

        #expect(store.adoptNewestDraft(as: first) == "only")
        #expect(store.adoptNewestDraft(as: second, excluding: [first]) == nil)
    }

    @Test("Adoption with no drafts directory returns nothing")
    func adoptsNothingWhenEmpty() {
        #expect(makeStore().adoptNewestDraft(as: UUID()) == nil)
    }

    @Test("A failed write throws and a later write succeeds")
    func failedWriteCanBeRetried() throws {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let window = UUID()
        // A plain file where the drafts directory belongs makes every write fail.
        try Data("blocker".utf8).write(to: store.directory)
        #expect(throws: (any Error).self) { try store.write("text", for: window) }

        try FileManager.default.removeItem(at: store.directory)
        try store.write("text", for: window)

        #expect(store.text(for: window) == "text")
    }

    @Test("Adoption succeeds when adopting into the same window ID or replacing a stale target file")
    func adoptsSameWindowAndReplacesExistingTarget() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let sameWindow = UUID()
        try store.write("restored same window", for: sameWindow)

        #expect(store.unownedDraftCount() == 1)
        #expect(store.unownedDraftCount(excluding: [sameWindow]) == 0)
        #expect(store.adoptNewestDraft(as: sameWindow) == "restored same window")
        #expect(store.text(for: sameWindow) == "restored same window")

        let newerSource = UUID()
        let targetWithStaleFile = UUID()
        try store.write("stale target", for: targetWithStaleFile)
        try store.write("fresh draft", for: newerSource)
        try setModified(Date(timeIntervalSinceNow: -500), store.url(for: sameWindow))
        try setModified(Date(timeIntervalSinceNow: -400), store.url(for: targetWithStaleFile))
        try setModified(Date(timeIntervalSinceNow: -50), store.url(for: newerSource))

        let adopted = store.adoptNewestDraft(as: targetWithStaleFile, excluding: [sameWindow])
        #expect(adopted == "fresh draft")
        #expect(store.text(for: targetWithStaleFile) == "fresh draft")
        #expect(store.text(for: newerSource) == nil)
    }

    @Test("Identical rewrite preserves draft modification date and empty raw file is skipped on adoption")
    func skipsRedundantWriteAndZeroByteDraft() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let window = UUID()
        try store.write("unchanged", for: window)
        let pinnedDate = Date(timeIntervalSince1970: 1_700_000_000)
        try setModified(pinnedDate, store.url(for: window))

        try store.write("unchanged", for: window)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.url(for: window).path)
        #expect(attrs[.modificationDate] as? Date == pinnedDate)

        let zeroByteID = UUID()
        try Data().write(to: store.url(for: zeroByteID))
        try setModified(Date(timeIntervalSinceNow: 100), store.url(for: zeroByteID))

        let newWindow = UUID()
        #expect(store.adoptNewestDraft(as: newWindow) == "unchanged")
    }
}
