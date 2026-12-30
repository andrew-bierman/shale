import Foundation
import Testing
@testable import ShaleCore

@Suite("Quick Look, Incremental MarkdownChunker, and Hardened Sync Policy")
struct QuickLookAndSyncExpansionTests {
    private func lines(_ count: Int, _ text: String = "paragraph line") -> String {
        Array(repeating: text, count: count).joined(separator: "\n")
    }

    // MARK: - MarkdownChunker Descriptors, Math Protection, and Incremental Re-Chunking

    @Test("chunkDescriptors preserves 1-based line ranges, exact bytes, and display math blocks")
    func chunkDescriptorsAndDisplayMath() {
        let mathBlock = "$$\n" + lines(220, "x_i = y_i + 1") + "\n$$"
        let source = lines(120, "intro") + "\n\n" + mathBlock + "\n\n" + lines(120, "outro")

        let descriptors = MarkdownChunker.chunkDescriptors(for: source, maxLines: 100)
        #expect(descriptors.count >= 2)
        #expect(descriptors.map(\.text).joined(separator: "\n") == source)
        #expect(descriptors.contains { $0.text.contains(mathBlock) })
        #expect(descriptors.first?.startLine == 1)
        #expect(descriptors.last?.endLine == source.split(separator: "\n", omittingEmptySubsequences: false).count)

        // Adjacent descriptors cover contiguous 1-based line ranges with no gaps.
        for pair in zip(descriptors, descriptors.dropFirst()) {
            #expect(pair.1.startLine == pair.0.endLine + 1)
        }
    }

    @Test("rechunk reuses untouched prefix and suffix chunks on mid-document edits")
    func incrementalRechunkPrefixAndSuffixReuse() {
        let section1 = lines(80, "alpha")
        let section2 = lines(80, "beta")
        let section3 = lines(80, "gamma")
        let section4 = lines(80, "delta")

        let original = [section1, section2, section3, section4].joined(separator: "\n\n")
        let edited = [section1, section2 + "\nupdated middle line", section3, section4].joined(separator: "\n\n")

        let previous = MarkdownChunker.chunkDescriptors(for: original, maxLines: 90)
        #expect(previous.count >= 4)

        let unchangedDiff = MarkdownChunker.rechunk(previous: previous, updatedSource: original, maxLines: 90)
        #expect(unchangedDiff.isUnchanged)
        #expect(unchangedDiff.unchangedPrefixCount == previous.count)
        #expect(unchangedDiff.unchangedSuffixCount == 0)

        let editedDiff = MarkdownChunker.rechunk(previous: previous, updatedSource: edited, maxLines: 90)
        #expect(!editedDiff.isUnchanged)
        #expect(editedDiff.unchangedPrefixCount >= 1)
        #expect(editedDiff.unchangedSuffixCount >= 1)
        #expect(editedDiff.reusedCount >= 2)
        #expect(editedDiff.changedRange.count < editedDiff.chunks.count)
        #expect(editedDiff.chunks.map(\.text).joined(separator: "\n") == edited)
    }

    // MARK: - OwnWriteLedger Bounded TTL Expiry

    @Test("OwnWriteLedger expires stale write vouchers after maxAge and prunes empty buckets")
    func ownWriteLedgerBoundedExpiry() {
        let ledger = OwnWriteLedger(maxEntriesPerDocument: 4, maxAge: 10)
        let doc = UUID()
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)

        ledger.record(Data("v1".utf8), for: doc, at: t0)
        ledger.record(Data("v2".utf8), for: doc, at: t0.addingTimeInterval(5))
        #expect(ledger.pendingCount(for: doc, at: t0.addingTimeInterval(6)) == 2)

        // At t0 + 12, v1 has expired (> 10s) while v2 (age 7s) is still valid.
        #expect(ledger.pendingCount(for: doc, at: t0.addingTimeInterval(12)) == 1)
        #expect(!ledger.consume(Data("v1".utf8), for: doc, at: t0.addingTimeInterval(12)))
        #expect(ledger.consume(Data("v2".utf8), for: doc, at: t0.addingTimeInterval(12)))
        #expect(ledger.pendingCount(for: doc, at: t0.addingTimeInterval(12)) == 0)
    }

    @Test("OwnWriteLedger.pruneExpired removes stale vouchers across documents and respects custom capacity")
    func ownWriteLedgerPruneAndCapacity() {
        let ledger = OwnWriteLedger(maxEntriesPerDocument: 2, maxAge: 15)
        let docA = UUID()
        let docB = UUID()
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)

        ledger.record(Data("a1".utf8), for: docA, at: t0)
        ledger.record(Data("a2".utf8), for: docA, at: t0.addingTimeInterval(1))
        ledger.record(Data("a3".utf8), for: docA, at: t0.addingTimeInterval(2))
        ledger.record(Data("b1".utf8), for: docB, at: t0.addingTimeInterval(20))

        // Capacity cap (2) dropped a1.
        #expect(ledger.pendingCount(for: docA, at: t0.addingTimeInterval(3)) == 2)
        #expect(!ledger.consume(Data("a1".utf8), for: docA, at: t0.addingTimeInterval(3)))

        // At t0 + 25, docA's entries (t0+1, t0+2) are expired while docB's (t0+20) stays live.
        let pruned = ledger.pruneExpired(now: t0.addingTimeInterval(25))
        #expect(pruned == 2)
        #expect(ledger.pendingCount(for: docA, at: t0.addingTimeInterval(25)) == 0)
        #expect(ledger.pendingCount(for: docB, at: t0.addingTimeInterval(25)) == 1)
    }

    // MARK: - ExternalFileSyncPolicy Modes & Line Ending Detection

    @Test("ExternalFileSyncPolicy honors autoReloadWhenClean, alwaysAsk, and disabled modes")
    func externalReloadModes() {
        #expect(ExternalFileReloadMode(configValue: "Always ask before reloading") == .alwaysAsk)
        #expect(ExternalFileReloadMode(configValue: "Disabled") == .disabled)
        #expect(ExternalFileReloadMode(configValue: "Unknown Value") == .autoReloadWhenClean)

        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: "v1",
                currentText: "v1",
                incomingDiskText: "v2",
                reloadMode: .autoReloadWhenClean
            ) == .reload("v2")
        )
        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: "v1",
                currentText: "v1",
                incomingDiskText: "v2",
                reloadMode: .alwaysAsk
            ) == .conflict(diskText: "v2")
        )
        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: "v1",
                currentText: "v1",
                incomingDiskText: "v2",
                reloadMode: .disabled
            ) == .unchanged
        )
        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: "v1",
                currentText: "v1 local",
                incomingDiskText: "v2",
                reloadMode: .disabled,
                isOwnWrite: true
            ) == .ownWrite("v2")
        )
    }

    @Test("ExternalFileSyncPolicy detects line ending styles and line-ending-only diffs")
    func lineEndingDetection() {
        #expect(ExternalFileSyncPolicy.detectLineEndingStyle("single line") == .none)
        #expect(ExternalFileSyncPolicy.detectLineEndingStyle("a\nb\nc\n") == .lf)
        #expect(ExternalFileSyncPolicy.detectLineEndingStyle("a\r\nb\r\n") == .crlf)
        #expect(ExternalFileSyncPolicy.detectLineEndingStyle("a\nb\r\nc") == .mixed)

        #expect(ExternalFileSyncPolicy.isLineEndingOnlyDifference("a\nb\n", "a\r\nb\r\n"))
        #expect(!ExternalFileSyncPolicy.isLineEndingOnlyDifference("a\nb\n", "a\nb\n"))
        #expect(!ExternalFileSyncPolicy.isLineEndingOnlyDifference("a\nb\n", "a\r\nc\r\n"))
    }
}
