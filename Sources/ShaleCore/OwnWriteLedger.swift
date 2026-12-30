import CryptoKit
import Foundation
import Synchronization

/// Remembers what Shale itself wrote, so the file watcher does not mistake a save for an outside
/// change when the person keeps typing while it lands.
///
/// Each write vouches once within a bounded TTL window: seeing it on disk drops it and every older
/// one, and expired writes no longer vouch, so a later outside edit that puts old bytes back still
/// counts as an external change.
public final class OwnWriteLedger: Sendable {
    public static let shared = OwnWriteLedger()
    /// Default writes kept per document, for the case where nothing is watching the file.
    public static let limit = 32
    /// Default time window during which a recorded write may vouch for a disk observation.
    public static let defaultMaxAge: TimeInterval = 30
    /// Upper bound on distinct documents tracked concurrently before evicting stale buckets.
    public static let maxTrackedDocuments = 256

    private struct Entry: Sendable {
        let digest: SHA256Digest
        let recordedAt: Date
    }

    public let maxEntriesPerDocument: Int
    public let maxAge: TimeInterval
    private let writes = Mutex<[UUID: [Entry]]>([:])

    public init(
        maxEntriesPerDocument: Int = OwnWriteLedger.limit,
        maxAge: TimeInterval = OwnWriteLedger.defaultMaxAge
    ) {
        self.maxEntriesPerDocument = max(1, maxEntriesPerDocument)
        self.maxAge = max(0, maxAge)
    }

    /// Call with the bytes about to be written for `document`.
    public func record(_ data: Data, for document: UUID, at now: Date = Date()) {
        let digest = SHA256.hash(data: data)
        let maxEntries = maxEntriesPerDocument
        let ttl = maxAge
        writes.withLock { store in
            var entries = store[document, default: []]
            entries.removeAll { Self.isExpired($0, now: now, maxAge: ttl) }
            entries.append(Entry(digest: digest, recordedAt: now))
            if entries.count > maxEntries {
                entries.removeFirst(entries.count - maxEntries)
            }
            store[document] = entries

            if store.count > Self.maxTrackedDocuments {
                Self.pruneStore(&store, now: now, maxAge: ttl)
                while store.count > Self.maxTrackedDocuments {
                    guard let oldest = store
                        .filter({ $0.key != document })
                        .min(by: { ($0.value.last?.recordedAt ?? .distantPast) < ($1.value.last?.recordedAt ?? .distantPast) })
                    else { break }
                    store.removeValue(forKey: oldest.key)
                }
            }
        }
    }

    /// Call with every version of the file seen on disk. True when Shale wrote it within `maxAge`.
    public func consume(_ data: Data, for document: UUID, at now: Date = Date()) -> Bool {
        let digest = SHA256.hash(data: data)
        let ttl = maxAge
        return writes.withLock { store in
            guard var entries = store[document] else { return false }
            entries.removeAll { Self.isExpired($0, now: now, maxAge: ttl) }
            guard let index = entries.lastIndex(where: { $0.digest == digest }) else {
                if entries.isEmpty {
                    store.removeValue(forKey: document)
                } else {
                    store[document] = entries
                }
                return false
            }
            entries.removeFirst(index + 1)
            if entries.isEmpty {
                store.removeValue(forKey: document)
            } else {
                store[document] = entries
            }
            return true
        }
    }

    /// Removes all expired entries across all documents and drops empty document buckets.
    /// Returns the number of expired entries removed.
    @discardableResult
    public func pruneExpired(now: Date = Date()) -> Int {
        let ttl = maxAge
        return writes.withLock { store in
            Self.pruneStore(&store, now: now, maxAge: ttl)
        }
    }

    /// Number of active, non-expired write vouchers currently tracked for `document`.
    public func pendingCount(for document: UUID, at now: Date = Date()) -> Int {
        let ttl = maxAge
        return writes.withLock { store in
            guard let entries = store[document] else { return 0 }
            return entries.reduce(into: 0) { count, entry in
                if !Self.isExpired(entry, now: now, maxAge: ttl) {
                    count += 1
                }
            }
        }
    }

    /// Call when the document closes.
    public func forget(_ document: UUID) {
        writes.withLock { _ = $0.removeValue(forKey: document) }
    }

    private static func isExpired(_ entry: Entry, now: Date, maxAge: TimeInterval) -> Bool {
        now.timeIntervalSince(entry.recordedAt) > maxAge
    }

    @discardableResult
    private static func pruneStore(
        _ store: inout [UUID: [Entry]],
        now: Date,
        maxAge: TimeInterval
    ) -> Int {
        var pruned = 0
        var emptyKeys: [UUID] = []
        for (docID, var entries) in store {
            let before = entries.count
            entries.removeAll { isExpired($0, now: now, maxAge: maxAge) }
            pruned += before - entries.count
            if entries.isEmpty {
                emptyKeys.append(docID)
            } else if entries.count != before {
                store[docID] = entries
            }
        }
        for key in emptyKeys {
            store.removeValue(forKey: key)
        }
        return pruned
    }
}
