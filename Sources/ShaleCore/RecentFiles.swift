import Foundation

/// A file the app can come back to. The bookmark restores access; the rest is what the person sees.
public struct RecentFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    public var bookmark: Data
    public var date: Date

    public var id: String { path }

    public var name: String { URL(fileURLWithPath: path).lastPathComponent }

    public var folder: String { URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent }

    public init(url: URL, bookmark: Data, date: Date = Date()) {
        self.path = url.standardizedFileURL.path
        self.bookmark = bookmark
        self.date = date
    }
}

/// The most recently opened files, newest first, one entry per file.
public struct RecentFiles: Codable, Sendable, Equatable {
    public static let limit = 10

    public private(set) var entries: [RecentFile] = []

    public init() {}

    public mutating func record(_ file: RecentFile) {
        entries.removeAll { $0.id == file.id }
        entries.insert(file, at: 0)
        if entries.count > Self.limit {
            entries.removeLast(entries.count - Self.limit)
        }
    }

    public mutating func remove(_ id: RecentFile.ID) {
        entries.removeAll { $0.id == id }
    }

    /// The file name, with its folder when another entry has the same name.
    public func title(for file: RecentFile) -> String {
        let isAmbiguous = entries.contains { $0.id != file.id && $0.name == file.name }
        return isAmbiguous ? "\(file.name) — \(file.folder)" : file.name
    }
}
