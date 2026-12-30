import Foundation
import Testing
@testable import ShaleCore

@Suite("DraftStore, RecentFiles, and ChangeDebounce Enhancements")
struct DraftAndRecentFilesTests {
    private func makeStore() -> DraftStore {
        DraftStore(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("shale-drafts-enhanced-\(UUID().uuidString)", isDirectory: true)
        )
    }

    private func file(
        _ path: String,
        bookmark: String = "b",
        date: Date = Date(),
        isPinned: Bool = false
    ) -> RecentFile {
        RecentFile(
            url: URL(fileURLWithPath: path),
            bookmark: Data(bookmark.utf8),
            date: date,
            isPinned: isPinned
        )
    }

    // MARK: - DraftStore Snapshots & Pruning

    @Test("writeSnapshot writes atomic metadata sidecar and listSnapshots sorts newest first")
    func atomicSnapshotMetadataAndListing() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let olderID = UUID()
        let newerID = UUID()
        let ownedID = UUID()

        let olderDate = Date(timeIntervalSince1970: 1_750_000_100)
        let newerDate = Date(timeIntervalSince1970: 1_750_000_200)
        let ownedDate = Date(timeIntervalSince1970: 1_750_000_300)

        let rawOlderMeta = try store.writeSnapshot("# First Draft\n\nBody text for first draft.", for: olderID, modifiedAt: olderDate)
        let olderMeta = try #require(rawOlderMeta)
        let rawNewerMeta = try store.writeSnapshot("# **Second** Draft\n\nFresh content here.", for: newerID, modifiedAt: newerDate)
        let newerMeta = try #require(rawNewerMeta)
        _ = try store.writeSnapshot("# Live Window", for: ownedID, modifiedAt: ownedDate)

        #expect(FileManager.default.fileExists(atPath: store.metadataURL(for: olderID).path))
        #expect(olderMeta.title == "First Draft")
        #expect(olderMeta.byteCount == "# First Draft\n\nBody text for first draft.".utf8.count)
        #expect(newerMeta.title == "Second Draft")
        #expect(newerMeta.previewSnippet.contains("Fresh content here."))

        let unowned = store.listSnapshots(excluding: [ownedID])
        #expect(unowned.map(\.id) == [newerID, olderID])

        // Empty write removes both the `.md` file and `.meta.json` sidecar.
        let cleared = try store.writeSnapshot("", for: olderID)
        #expect(cleared == nil)
        #expect(!FileManager.default.fileExists(atPath: store.url(for: olderID).path))
        #expect(!FileManager.default.fileExists(atPath: store.metadataURL(for: olderID).path))
    }

    @Test("snapshotMetadata falls back cleanly when metadata sidecar is missing or corrupted")
    func snapshotMetadataFallback() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }
        let id = UUID()

        try store.write("# Fallback Title\n\nParagraph text", for: id)
        try Data("not-json".utf8).write(to: store.metadataURL(for: id), options: .atomic)

        let recovered = try #require(store.snapshotMetadata(for: id))
        #expect(recovered.id == id)
        #expect(recovered.title == "Fallback Title")
        #expect(recovered.byteCount == "# Fallback Title\n\nParagraph text".utf8.count)
        #expect(recovered.previewSnippet.contains("Paragraph text"))

        try FileManager.default.removeItem(at: store.metadataURL(for: id))
        let missingSidecar = try #require(store.snapshotMetadata(for: id))
        #expect(missingSidecar.title == "Fallback Title")
    }

    @Test("pruneExpired and pruneExcess protect owned drafts and remove orphan sidecars")
    func pruningPolicies() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let now = Date(timeIntervalSince1970: 1_750_010_000)
        let ancient = UUID()
        let oldOwned = UUID()
        let mid = UUID()
        let recent = UUID()
        let newest = UUID()

        _ = try store.writeSnapshot("ancient", for: ancient, modifiedAt: now.addingTimeInterval(-7_200))
        _ = try store.writeSnapshot("owned", for: oldOwned, modifiedAt: now.addingTimeInterval(-7_200))
        _ = try store.writeSnapshot("mid", for: mid, modifiedAt: now.addingTimeInterval(-600))
        _ = try store.writeSnapshot("recent", for: recent, modifiedAt: now.addingTimeInterval(-300))
        _ = try store.writeSnapshot("newest", for: newest, modifiedAt: now.addingTimeInterval(-60))

        // Create an orphan metadata sidecar without a matching `.md` file.
        let orphanID = UUID()
        try Data("{}".utf8).write(to: store.metadataURL(for: orphanID), options: .atomic)

        let expired = try store.pruneExpired(olderThan: 3_600, now: now, excluding: [oldOwned])
        #expect(expired == [ancient])
        #expect(store.text(for: ancient) == nil)
        #expect(store.text(for: oldOwned) == "owned")
        #expect(!FileManager.default.fileExists(atPath: store.metadataURL(for: orphanID).path))

        let excess = try store.pruneExcess(keeping: 2, excluding: [oldOwned])
        #expect(excess == [mid])
        #expect(store.text(for: mid) == nil)
        #expect(store.text(for: recent) == "recent")
        #expect(store.text(for: newest) == "newest")
        #expect(store.text(for: oldOwned) == "owned")
    }

    @Test("adoptNewestDraft migrates metadata sidecar away from adopted draft ID")
    func adoptMigratesSidecar() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let oldID = UUID()
        let adoptedID = UUID()
        try store.write("# Adopted Draft\n\nBody", for: oldID)
        #expect(FileManager.default.fileExists(atPath: store.metadataURL(for: oldID).path))

        let text = store.adoptNewestDraft(as: adoptedID)
        #expect(text == "# Adopted Draft\n\nBody")
        #expect(!FileManager.default.fileExists(atPath: store.metadataURL(for: oldID).path))
        #expect(FileManager.default.fileExists(atPath: store.metadataURL(for: adoptedID).path))
        #expect(store.snapshotMetadata(for: adoptedID)?.title == "Adopted Draft")
    }

    // MARK: - RecentFiles Pinning, Dedup, Backward-Compat, and Fuzzy Search

    @Test("RecentFiles protects pinned entries from eviction and preserves pins across re-opens")
    func recentFilesPinningAndEvictionProtection() {
        var recents = RecentFiles()
        recents.record(file("/notes/pinned-a.md"))
        recents.record(file("/notes/pinned-b.md"))
        #expect(recents.togglePin("/notes/pinned-a.md") == true)
        #expect(recents.setPinned(true, for: "/notes/pinned-b.md") == true)

        for index in 1...12 {
            recents.record(file("/notes/file-\(index).md"))
        }

        #expect(recents.entries.count == RecentFiles.limit)
        #expect(recents.pinnedEntries.map(\.name) == ["pinned-b.md", "pinned-a.md"])
        #expect(recents.unpinnedEntries.count == RecentFiles.limit - 2)
        #expect(recents.orderedEntries.prefix(2).map(\.name) == ["pinned-b.md", "pinned-a.md"])

        // Re-recording a pinned file preserves its pin state and updates its bookmark.
        recents.record(file("/notes/pinned-a.md", bookmark: "updated"))
        #expect(recents.entries.first?.isPinned == true)
        #expect(recents.entries.first?.bookmark == Data("updated".utf8))

        // Clearing unpinned keeps only pinned entries.
        recents.clearUnpinned()
        #expect(recents.entries.map(\.name) == ["pinned-a.md", "pinned-b.md"])
    }

    @Test("RecentFiles decodes legacy JSON without isPinned and deduplicates canonical paths")
    func recentFilesLegacyDecodeAndDedup() throws {
        let legacyJSON = """
        {
          "entries": [
            { "path": "/notes/./alpha.md", "bookmark": "YQ==", "date": 100 },
            { "path": "/notes/alpha.md", "bookmark": "Yg==", "date": 90 },
            { "path": "/notes/beta.md", "bookmark": "Yw==", "date": 80 }
          ]
        }
        """

        var decoded = try JSONDecoder().decode(RecentFiles.self, from: Data(legacyJSON.utf8))
        #expect(decoded.entries.map(\.path) == ["/notes/alpha.md", "/notes/beta.md"])
        #expect(decoded.entries.allSatisfy { !$0.isPinned })

        // Recording via unstandardized path deduplicates against canonical entry.
        decoded.record(file("/notes/sub/../alpha.md", bookmark: "fresh"))
        #expect(decoded.entries.count == 2)
        #expect(decoded.entries.first?.path == "/notes/alpha.md")
        #expect(decoded.entries.first?.bookmark == Data("fresh".utf8))
    }

    @Test("RecentFiles ranked fuzzy search prioritizes exact, prefix, substring, and subsequence matches")
    func recentFilesFuzzySearch() {
        var recents = RecentFiles()
        recents.record(file("/projects/web/deployment-checklist.md"))
        recents.record(file("/projects/ios/architecture-notes.md"))
        recents.record(file("/notes/arch.md"))
        recents.record(file("/notes/search-index.md"))
        _ = recents.setPinned(true, for: "/projects/web/deployment-checklist.md")

        // Empty query returns orderedEntries (pinned first).
        #expect(recents.search("   ").first?.name == "deployment-checklist.md")

        // Exact stem match beats prefix beats substring.
        let archMatches = recents.search("arch")
        #expect(archMatches.map(\.name) == ["arch.md", "architecture-notes.md", "search-index.md"])

        // Fuzzy subsequence matches word boundaries (`dc` -> `deployment-checklist.md`).
        let fuzzyMatches = recents.search("dc")
        #expect(fuzzyMatches.first?.name == "deployment-checklist.md")

        // Folder match finds entries inside `/projects/ios/`.
        let folderMatches = recents.search("ios")
        #expect(folderMatches.map(\.name) == ["architecture-notes.md"])

        // Unmatched query returns empty.
        #expect(recents.search("zzzz-nonexistent").isEmpty)
    }

    // MARK: - ChangeDebounce Max-Wait Coalescing

    @Test("ChangeDebounce tracks pending counts, elapsed/remaining deadlines, and flushNow")
    func changeDebounceCoalescingDiagnostics() {
        let t0 = ContinuousClock.now
        var debounce = ChangeDebounce(quiet: .milliseconds(150), maximumWait: .milliseconds(500))

        #expect(!debounce.hasPendingChange)
        #expect(debounce.pendingChangeCount == 0)
        #expect(debounce.deadline() == nil)
        #expect(debounce.remainingUntilDeadline(at: t0) == nil)
        #expect(!debounce.isAtDeadline(at: t0))

        #expect(debounce.action(forChangeAt: t0) == .wait(.milliseconds(150)))
        #expect(debounce.hasPendingChange)
        #expect(debounce.pendingChangeCount == 1)
        #expect(debounce.firstChange == t0)
        #expect(debounce.lastChange == t0)

        let t200 = t0.advanced(by: .milliseconds(200))
        #expect(debounce.pendingElapsed(at: t200) == .milliseconds(200))
        #expect(debounce.remainingUntilDeadline(at: t200) == .milliseconds(300))
        #expect(!debounce.isAtDeadline(at: t200))
        #expect(debounce.action(forChangeAt: t200) == .wait(.milliseconds(150)))
        #expect(debounce.pendingChangeCount == 2)
        #expect(debounce.lastChange == t200)

        // Manual flush returns coalesced count and clears state.
        #expect(debounce.flushNow() == 2)
        #expect(!debounce.hasPendingChange)
        #expect(debounce.pendingChangeCount == 0)
        #expect(debounce.flushNow() == 0)
    }

    @Test("ChangeDebounce.action flushes at deadline and begins a fresh window on subsequent writes")
    func changeDebounceActionDeadlineCycle() {
        let t0 = ContinuousClock.now
        var debounce = ChangeDebounce(quiet: .milliseconds(150), maximumWait: .milliseconds(400))

        #expect(debounce.action(forChangeAt: t0) == .wait(.milliseconds(150)))
        #expect(debounce.action(forChangeAt: t0.advanced(by: .milliseconds(300))) == .wait(.milliseconds(100)))
        #expect(debounce.isAtDeadline(at: t0.advanced(by: .milliseconds(400))))

        // Deadline hit triggers `.flushNow` and automatically resets the window.
        #expect(debounce.action(forChangeAt: t0.advanced(by: .milliseconds(400))) == .flushNow)
        #expect(!debounce.hasPendingChange)
        #expect(debounce.pendingChangeCount == 0)

        // Next write starts a clean quiet window.
        let t450 = t0.advanced(by: .milliseconds(450))
        #expect(debounce.action(forChangeAt: t450) == .wait(.milliseconds(150)))
        #expect(debounce.pendingChangeCount == 1)
        #expect(debounce.firstChange == t450)
    }

    @Test("ChangeDebounce clamps negative quiet durations safely to zero")
    func changeDebounceNegativeClamping() {
        var debounce = ChangeDebounce(quiet: .milliseconds(-50), maximumWait: .milliseconds(-10))
        #expect(debounce.quiet == .zero)
        #expect(debounce.maximumWait == .zero)
        #expect(debounce.action(forChangeAt: .now) == .flushNow)
    }
}
