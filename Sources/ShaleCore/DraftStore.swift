import Foundation

/// Compact metadata describing a persisted unsaved draft, written atomically alongside the draft.
public struct DraftSnapshotMetadata: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let byteCount: Int
    public let modifiedAt: Date
    public let previewSnippet: String

    public init(
        id: UUID,
        title: String,
        byteCount: Int,
        modifiedAt: Date,
        previewSnippet: String
    ) {
        self.id = id
        self.title = title
        self.byteCount = byteCount
        self.modifiedAt = modifiedAt
        self.previewSnippet = previewSnippet
    }
}

/// Keeps the text of never-saved documents on disk, one UTF-8 file per window, so that closing or
/// relaunching the app does not lose it. This is a safety net, not a library: a draft is removed as
/// soon as its text is saved to a real file or discarded.
public struct DraftStore: Sendable {
    public static let previewSnippetLimit = 140

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func url(for window: UUID) -> URL {
        directory.appendingPathComponent(window.uuidString).appendingPathExtension("md")
    }

    /// Sidecar URL storing atomic JSON metadata for `window`'s draft snapshot.
    public func metadataURL(for window: UUID) -> URL {
        directory.appendingPathComponent(window.uuidString).appendingPathExtension("meta.json")
    }

    /// The draft kept for `window`, or nil when there is none or it cannot be read.
    public func text(for window: UUID) -> String? {
        guard let data = try? Data(contentsOf: url(for: window)) else { return nil }
        return MarkdownText.decode(data)
    }

    /// Replaces the draft for `window` and updates its atomic metadata snapshot.
    /// Empty text removes both the draft and its metadata sidecar.
    public func write(_ text: String, for window: UUID) throws {
        _ = try writeSnapshot(text, for: window)
    }

    /// Atomically writes `text` and its `DraftSnapshotMetadata` sidecar for `window`.
    /// Passing an empty string deletes any existing draft and returns `nil`.
    @discardableResult
    public func writeSnapshot(
        _ text: String,
        for window: UUID,
        modifiedAt: Date? = nil
    ) throws -> DraftSnapshotMetadata? {
        guard !text.isEmpty else {
            try delete(window)
            return nil
        }
        let draftURL = url(for: window)
        let data = Data(text.utf8)
        if modifiedAt == nil,
           let existing = try? Data(contentsOf: draftURL),
           existing == data,
           FileManager.default.fileExists(atPath: metadataURL(for: window).path),
           let existingMetadata = snapshotMetadata(for: window) {
            return existingMetadata
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: draftURL, options: .atomic)

        if let modifiedAt {
            try? FileManager.default.setAttributes(
                [.modificationDate: modifiedAt],
                ofItemAtPath: draftURL.path
            )
        }

        let resolvedModified = modifiedAt
            ?? (try? draftURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date()
        let metadata = Self.buildMetadata(
            id: window,
            text: text,
            byteCount: data.count,
            modifiedAt: resolvedModified
        )
        try writeMetadataSidecar(metadata, for: window)
        return metadata
    }

    /// Reads the snapshot metadata for `window`, falling back to deriving it from the `.md` file
    /// if the sidecar is missing or corrupted, and always reflecting the `.md` file's real modification date.
    public func snapshotMetadata(for window: UUID) -> DraftSnapshotMetadata? {
        let draftURL = url(for: window)
        guard FileManager.default.fileExists(atPath: draftURL.path) else { return nil }
        let fileModified = (try? draftURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? .distantPast

        if let sidecarData = try? Data(contentsOf: metadataURL(for: window)),
           let decoded = try? JSONDecoder().decode(DraftSnapshotMetadata.self, from: sidecarData),
           decoded.id == window {
            return DraftSnapshotMetadata(
                id: decoded.id,
                title: decoded.title,
                byteCount: decoded.byteCount,
                modifiedAt: fileModified == .distantPast ? decoded.modifiedAt : fileModified,
                previewSnippet: decoded.previewSnippet
            )
        }

        guard let data = try? Data(contentsOf: draftURL),
              let text = MarkdownText.decode(data) else {
            return nil
        }
        return Self.buildMetadata(
            id: window,
            text: text,
            byteCount: data.count,
            modifiedAt: fileModified
        )
    }

    /// Lists available draft snapshots, newest first, optionally skipping live windows in `owned`.
    public func listSnapshots(excluding owned: Set<UUID> = []) -> [DraftSnapshotMetadata] {
        let entries = draftFileEntries(excluding: owned)
        return entries.compactMap { entry in
            snapshotMetadata(for: entry.id)
        }
        .sorted { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt > rhs.modifiedAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    public func delete(_ window: UUID) throws {
        do {
            try FileManager.default.removeItem(at: url(for: window))
        } catch CocoaError.fileNoSuchFile {
            // Nothing was kept for this window.
        }
        try? removeMetadataSidecar(for: window)
    }

    public func deleteAll() throws {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch CocoaError.fileNoSuchFile {
            // No draft was ever written.
        }
    }

    /// Number of non-empty persisted drafts not currently held by any window in `owned`.
    public func unownedDraftCount(excluding owned: Set<UUID> = []) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return files.reduce(into: 0) { count, file in
            guard file.pathExtension == "md",
                  let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !owned.contains(id) else { return }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 1
            if size > 0 {
                count += 1
            }
        }
    }

    /// Deletes unowned drafts older than `maxAge` relative to `now`, plus any orphaned sidecars.
    /// Returns the IDs of deleted drafts.
    @discardableResult
    public func pruneExpired(
        olderThan maxAge: TimeInterval,
        now: Date = Date(),
        excluding owned: Set<UUID> = []
    ) throws -> [UUID] {
        let cutoff = now.addingTimeInterval(-max(0, maxAge))
        let entries = draftFileEntries(excluding: owned)
        var pruned: [UUID] = []

        for entry in entries where entry.modified < cutoff {
            try delete(entry.id)
            pruned.append(entry.id)
        }

        cleanupOrphanSidecars()
        return pruned
    }

    /// Keeps at most `maxCount` newest unowned drafts and deletes any older unowned drafts.
    /// Owned drafts are never pruned. Returns the IDs of deleted drafts.
    @discardableResult
    public func pruneExcess(
        keeping maxCount: Int,
        excluding owned: Set<UUID> = []
    ) throws -> [UUID] {
        let keep = max(0, maxCount)
        let entries = draftFileEntries(excluding: owned)
        guard entries.count > keep else {
            cleanupOrphanSidecars()
            return []
        }

        var pruned: [UUID] = []
        for entry in entries.dropFirst(keep) {
            try delete(entry.id)
            pruned.append(entry.id)
        }

        cleanupOrphanSidecars()
        return pruned
    }

    /// Hands the newest draft that no window in `owned` holds to `window`, and returns its text.
    ///
    /// The file is renamed, not shared: a window that later comes back with the old identifier finds
    /// nothing, so two windows can never overwrite or delete each other's draft.
    public func adoptNewestDraft(as window: UUID, excluding owned: Set<UUID> = []) -> String? {
        let newestFirst = draftFileEntries(excluding: owned)
        for draft in newestFirst {
            guard let text = text(for: draft.id), !text.isEmpty else { continue }
            if draft.id == window {
                return text
            }
            let sourceURL = url(for: draft.id)
            let targetURL = url(for: window)
            if FileManager.default.fileExists(atPath: targetURL.path) {
                guard (try? FileManager.default.replaceItemAt(targetURL, withItemAt: sourceURL)) != nil else {
                    continue
                }
            } else {
                guard (try? FileManager.default.moveItem(at: sourceURL, to: targetURL)) != nil else {
                    continue
                }
            }
            try? removeMetadataSidecar(for: draft.id)
            let metadata = Self.buildMetadata(
                id: window,
                text: text,
                byteCount: text.utf8.count,
                modifiedAt: draft.modified
            )
            try? writeMetadataSidecar(metadata, for: window)
            return text
        }
        return nil
    }

    // MARK: - Private Helpers

    private func draftFileEntries(excluding owned: Set<UUID>) -> [(id: UUID, modified: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        )) ?? []
        return files
            .compactMap { file -> (id: UUID, modified: Date)? in
                guard file.pathExtension == "md",
                      let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      !owned.contains(id) else { return nil }
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                if let size = values?.fileSize, size == 0 {
                    return nil
                }
                return (id, values?.contentModificationDate ?? .distantPast)
            }
            .sorted { lhs, rhs in
                if lhs.modified != rhs.modified {
                    return lhs.modified > rhs.modified
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    private func writeMetadataSidecar(_ metadata: DraftSnapshotMetadata, for window: UUID) throws {
        let encoded = try JSONEncoder().encode(metadata)
        try encoded.write(to: metadataURL(for: window), options: .atomic)
    }

    private func removeMetadataSidecar(for window: UUID) throws {
        do {
            try FileManager.default.removeItem(at: metadataURL(for: window))
        } catch CocoaError.fileNoSuchFile {
            // No sidecar existed for this draft.
        }
    }

    private func cleanupOrphanSidecars() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        for file in files where file.lastPathComponent.hasSuffix(".meta.json") {
            let stem = String(file.lastPathComponent.dropLast(".meta.json".count))
            guard let id = UUID(uuidString: stem) else { continue }
            if !FileManager.default.fileExists(atPath: url(for: id).path) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func buildMetadata(
        id: UUID,
        text: String,
        byteCount: Int,
        modifiedAt: Date
    ) -> DraftSnapshotMetadata {
        let normalizedText: String
        if text.unicodeScalars.first == "\u{FEFF}" {
            normalizedText = String(String.UnicodeScalarView(text.unicodeScalars.dropFirst()))
        } else {
            normalizedText = text
        }
        let title = TitleExtractor.extractTitle(from: normalizedText)
        let preview = makePreviewSnippet(from: normalizedText, fallback: title)
        return DraftSnapshotMetadata(
            id: id,
            title: title,
            byteCount: byteCount,
            modifiedAt: modifiedAt,
            previewSnippet: preview
        )
    }

    private static func makePreviewSnippet(from text: String, fallback: String) -> String {
        var snippet = ""
        for rawLine in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if !snippet.isEmpty {
                snippet.append(" ")
            }
            snippet.append(trimmed)
            if snippet.count >= previewSnippetLimit + 16 {
                break
            }
        }

        let collapsed = snippet
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let source = collapsed.isEmpty ? fallback : collapsed
        guard source.count > previewSnippetLimit else { return source }
        let cutoff = source.index(source.startIndex, offsetBy: previewSnippetLimit - 1)
        return "\(source[..<cutoff].trimmingCharacters(in: .whitespaces))…"
    }
}
