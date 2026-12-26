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
        return String(data: data, encoding: .utf8)
    }

    /// Replaces the draft for `window`. Empty text removes it: there is nothing to keep.
    public func write(_ text: String, for window: UUID) throws {
        guard !text.isEmpty else {
            try delete(window)
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(for: window), options: .atomic)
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

    /// Hands the newest draft that no window in `owned` holds to `window`, and returns its text.
    ///
    /// The file is renamed, not shared: a window that later comes back with the old identifier finds
    /// nothing, so two windows can never overwrite or delete each other's draft.
    public func adoptNewestDraft(as window: UUID, excluding owned: Set<UUID> = []) -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let newestFirst = files
            .compactMap { file -> (id: UUID, modified: Date)? in
                guard file.pathExtension == "md",
                      let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      !owned.contains(id) else { return nil }
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                return (id, values?.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.modified > $1.modified }
        for draft in newestFirst {
            guard let text = text(for: draft.id), !text.isEmpty else { continue }
            guard (try? FileManager.default.moveItem(at: url(for: draft.id), to: url(for: window))) != nil else {
                continue
            }
            return text
        }
        return nil
    }
}
