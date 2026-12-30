import Foundation

/// A file the app can come back to. The bookmark restores access; the rest is what the person sees.
public struct RecentFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    public var bookmark: Data
    public var date: Date

    public var id: String { path }

    public var name: String {
        if let fast = Self.fastLastComponent(of: path) {
            return fast
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    public var folder: String {
        if let fast = Self.fastParentComponent(of: path) {
            return fast
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
    }

    public init(url: URL, bookmark: Data, date: Date = Date()) {
        self.path = url.standardizedFileURL.path
        self.bookmark = bookmark
        self.date = date
    }

    private static func fastLastComponent(of path: String) -> String? {
        let bytes = path.utf8
        guard bytes.first == UInt8(ascii: "/"), bytes.last != UInt8(ascii: "/") else { return nil }
        guard let slash = bytes.lastIndex(of: UInt8(ascii: "/")) else { return nil }
        let nameStart = bytes.index(after: slash)
        guard nameStart < bytes.endIndex else { return nil }
        let component = path[nameStart..<bytes.endIndex]
        guard component != ".", component != ".." else { return nil }
        return String(component)
    }

    private static func fastParentComponent(of path: String) -> String? {
        let bytes = path.utf8
        guard bytes.first == UInt8(ascii: "/"), bytes.last != UInt8(ascii: "/") else { return nil }
        guard let lastSlash = bytes.lastIndex(of: UInt8(ascii: "/")),
              lastSlash > bytes.startIndex else { return nil }
        let parentBytes = bytes[..<lastSlash]
        guard let prevSlash = parentBytes.lastIndex(of: UInt8(ascii: "/")) else { return nil }
        let folderStart = bytes.index(after: prevSlash)
        guard folderStart < lastSlash else { return nil }
        let component = path[folderStart..<lastSlash]
        guard component != ".", component != ".." else { return nil }
        return String(component)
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
        let fileName = file.name
        let isAmbiguous = entries.contains { $0.id != file.id && $0.name == fileName }
        return isAmbiguous ? "\(fileName) — \(file.folder)" : fileName
    }

    /// Precomputes disambiguated display titles for all recorded entries in a single linear pass.
    public var titlesByID: [RecentFile.ID: String] {
        guard !entries.isEmpty else { return [:] }
        var nameCounts: [String: Int] = [:]
        nameCounts.reserveCapacity(entries.count)
        let names = entries.map(\.name)
        for name in names {
            nameCounts[name, default: 0] += 1
        }
        var result: [RecentFile.ID: String] = [:]
        result.reserveCapacity(entries.count)
        for (entry, name) in zip(entries, names) {
            result[entry.id] = (nameCounts[name, default: 0] > 1) ? "\(name) — \(entry.folder)" : name
        }
        return result
    }
}
