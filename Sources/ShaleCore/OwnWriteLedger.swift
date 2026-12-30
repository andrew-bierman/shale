import CryptoKit
import Foundation
import Synchronization

/// Remembers what Shale itself wrote, so the file watcher does not mistake a save for an outside
/// change when the person keeps typing while it lands.
///
/// Each write vouches once: seeing it on disk drops it and every older one, so an outside write that
/// later puts an earlier version back still counts as a change.
public final class OwnWriteLedger: Sendable {
    public static let shared = OwnWriteLedger()
    /// Writes kept per document, for the case where nothing is watching the file.
    static let limit = 32

    private let writes = Mutex<[UUID: [SHA256Digest]]>([:])

    public init() {}

    /// Call with the bytes about to be written for `document`.
    public func record(_ data: Data, for document: UUID) {
        let digest = SHA256.hash(data: data)
        writes.withLock {
            var entries = $0[document, default: []]
            entries.append(digest)
            if entries.count > Self.limit {
                entries.removeFirst(entries.count - Self.limit)
            }
            $0[document] = entries
        }
    }

    /// Call with every version of the file seen on disk. True when Shale wrote it.
    public func consume(_ data: Data, for document: UUID) -> Bool {
        let digest = SHA256.hash(data: data)
        return writes.withLock {
            guard var entries = $0[document], let index = entries.lastIndex(of: digest) else {
                return false
            }
            entries.removeFirst(index + 1)
            if entries.isEmpty {
                $0.removeValue(forKey: document)
            } else {
                $0[document] = entries
            }
            return true
        }
    }

    /// Call when the document closes.
    public func forget(_ document: UUID) {
        writes.withLock { _ = $0.removeValue(forKey: document) }
    }
}
