import Foundation

/// Keeps the text of never-saved documents on disk, one UTF-8 file per window, so that closing or
/// relaunching the app does not lose it. This is a safety net, not a library: a draft is removed as
/// soon as its text is saved to a real file or discarded.
public struct DraftStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func url(for window: UUID) -> URL {
        directory.appendingPathComponent(window.uuidString).appendingPathExtension("md")
    }

    /// The draft kept for `window`, or nil when there is none or it cannot be read.
    public func text(for window: UUID) -> String? {
        guard let data = try? Data(contentsOf: url(for: window)) else { return nil }
        return MarkdownText.decode(data)
    }

    /// Replaces the draft for `window`. Empty text removes it: there is nothing to keep.
    public func write(_ text: String, for window: UUID) throws {
        guard !text.isEmpty else {
            try delete(window)
            return
        }
        let targetURL = url(for: window)
        let payload = Data(text.utf8)
        if let existing = try? Data(contentsOf: targetURL), existing == payload {
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try payload.write(to: targetURL, options: .atomic)
    }

    public func delete(_ window: UUID) throws {
        do {
            try FileManager.default.removeItem(at: url(for: window))
        } catch CocoaError.fileNoSuchFile {
            // Nothing was kept for this window.
        }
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

    /// Hands the newest draft that no window in `owned` holds to `window`, and returns its text.
    ///
    /// The file is renamed, not shared: a window that later comes back with the old identifier finds
    /// nothing, so two windows can never overwrite or delete each other's draft.
    public func adoptNewestDraft(as window: UUID, excluding owned: Set<UUID> = []) -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        )) ?? []
        let newestFirst = files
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
            .sorted { $0.modified > $1.modified }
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
            return text
        }
        return nil
    }
}
