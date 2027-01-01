import Foundation

/// A file the app can come back to. The bookmark restores access; the rest is what the person sees.
public struct RecentFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    public var bookmark: Data
    public var date: Date
    public var isPinned: Bool

    public var id: String { path }

    public var name: String {
        if let fast = Self.fastLastComponent(of: path) {
            return fast
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    public var folder: String {
        let folder = directoryName
        // Files keeps these under names of its own that it never shows anyone.
        switch folder {
        case "File Provider Storage": return "On This Device"
        case "com~apple~CloudDocs": return "iCloud Drive"
        default: return folder
        }
    }

    private var directoryName: String {
        if let fast = Self.fastParentComponent(of: path) {
            return fast
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
    }

    public init(url: URL, bookmark: Data, date: Date = Date(), isPinned: Bool = false) {
        self.path = url.standardizedFileURL.path
        self.bookmark = bookmark
        self.date = date
        self.isPinned = isPinned
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case bookmark
        case date
        case isPinned
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawPath = try container.decode(String.self, forKey: .path)
        self.path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        self.bookmark = try container.decode(Data.self, forKey: .bookmark)
        self.date = try container.decode(Date.self, forKey: .date)
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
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

/// The most recently opened files, newest first, one entry per canonical file path.
public struct RecentFiles: Codable, Sendable, Equatable {
    public static let limit = 10

    public private(set) var entries: [RecentFile] = []

    public init() {}

    /// Pinned files, newest first.
    public var pinnedEntries: [RecentFile] {
        entries.filter(\.isPinned)
    }

    /// Unpinned files, newest first.
    public var unpinnedEntries: [RecentFile] {
        entries.filter { !$0.isPinned }
    }

    /// Display-ordered entries with pinned files first, followed by unpinned files newest first.
    public var orderedEntries: [RecentFile] {
        pinnedEntries + unpinnedEntries
    }

    private enum CodingKeys: String, CodingKey {
        case entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try container.decodeIfPresent([RecentFile].self, forKey: .entries) ?? []
        var indexByID: [String: Int] = [:]
        indexByID.reserveCapacity(decoded.count)
        var deduped: [RecentFile] = []
        deduped.reserveCapacity(decoded.count)

        for var entry in decoded {
            entry.path = Self.canonicalPath(entry.path)
            if let existingIndex = indexByID[entry.id] {
                if entry.isPinned {
                    deduped[existingIndex].isPinned = true
                }
            } else {
                indexByID[entry.id] = deduped.count
                deduped.append(entry)
            }
        }
        self.entries = deduped
    }

    /// Records a file as the most recently opened, deduplicating by canonical path,
    /// preserving any existing pin state, and evicting oldest unpinned entries first.
    public mutating func record(_ file: RecentFile) {
        var normalized = file
        normalized.path = Self.canonicalPath(file.path)

        let wasPinned = entries.first(where: { $0.id == normalized.id })?.isPinned ?? false
        normalized.isPinned = normalized.isPinned || wasPinned

        entries.removeAll { $0.id == normalized.id }
        entries.insert(normalized, at: 0)

        trimToLimit()
    }

    public mutating func remove(_ id: RecentFile.ID) {
        let canonical = Self.canonicalPath(id)
        entries.removeAll { $0.id == id || $0.id == canonical }
    }

    /// Sets the pinned state for an entry. Returns `true` if a matching entry existed.
    @discardableResult
    public mutating func setPinned(_ pinned: Bool, for id: RecentFile.ID) -> Bool {
        let canonical = Self.canonicalPath(id)
        guard let index = entries.firstIndex(where: { $0.id == id || $0.id == canonical }) else {
            return false
        }
        entries[index].isPinned = pinned
        if !pinned {
            trimToLimit()
        }
        return true
    }

    /// Toggles the pinned state for an entry and returns the new state, or `nil` if not found.
    @discardableResult
    public mutating func togglePin(_ id: RecentFile.ID) -> Bool? {
        let canonical = Self.canonicalPath(id)
        guard let index = entries.firstIndex(where: { $0.id == id || $0.id == canonical }) else {
            return nil
        }
        let next = !entries[index].isPinned
        entries[index].isPinned = next
        if !next {
            trimToLimit()
        }
        return next
    }

    /// Clears all unpinned entries while keeping pinned entries intact.
    public mutating func clearUnpinned() {
        entries.removeAll { !$0.isPinned }
    }

    /// Searches recent files using ranked case-insensitive exact, prefix, substring, and fuzzy subsequence matching.
    /// Empty queries return `orderedEntries`.
    public func search(_ query: String) -> [RecentFile] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else {
            return orderedEntries
        }

        var ranked: [(entry: RecentFile, score: Int, index: Int)] = []
        ranked.reserveCapacity(entries.count)

        for (index, entry) in entries.enumerated() {
            if let score = Self.matchScore(needle: needle, entry: entry) {
                ranked.append((entry, score, index))
            }
        }

        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.entry.isPinned != rhs.entry.isPinned {
                return lhs.entry.isPinned && !rhs.entry.isPinned
            }
            return lhs.index < rhs.index
        }

        return ranked.map(\.entry)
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

    // MARK: - Private Helpers

    private mutating func trimToLimit() {
        while entries.count > Self.limit {
            // Evict the oldest unpinned entry without dropping the newest entry at index 0.
            guard let evictIndex = entries.indices.reversed().first(where: { $0 > 0 && !entries[$0].isPinned }) else {
                break
            }
            entries.remove(at: evictIndex)
        }
    }

    private static func canonicalPath(_ path: String) -> String {
        guard !path.isEmpty else { return path }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func matchScore(needle: String, entry: RecentFile) -> Int? {
        let nameLower = entry.name.lowercased()
        let stemLower = URL(fileURLWithPath: entry.path).deletingPathExtension().lastPathComponent.lowercased()
        let folderLower = entry.folder.lowercased()
        let pathLower = entry.path.lowercased()

        if nameLower == needle || stemLower == needle {
            return 10_000
        }
        if nameLower.hasPrefix(needle) {
            return 8_000 - nameLower.count
        }
        if let range = nameLower.range(of: needle) {
            let offset = nameLower.distance(from: nameLower.startIndex, to: range.lowerBound)
            return 6_000 - offset * 10 - nameLower.count
        }
        if folderLower.contains(needle) {
            return 4_500 - folderLower.count
        }
        if pathLower.contains(needle) {
            return 4_000 - pathLower.count
        }
        if let nameFuzzy = subsequenceScore(needle: needle, haystack: nameLower) {
            return 2_000 + nameFuzzy
        }
        if let pathFuzzy = subsequenceScore(needle: needle, haystack: pathLower) {
            return 1_000 + pathFuzzy
        }
        return nil
    }

    private static func subsequenceScore(needle: String, haystack: String) -> Int? {
        let needleChars = Array(needle)
        let haystackChars = Array(haystack)
        guard !needleChars.isEmpty, needleChars.count <= haystackChars.count else { return nil }

        var needleIndex = 0
        var score = 0
        var previousMatchIndex: Int?

        for (hayIndex, ch) in haystackChars.enumerated() {
            if ch == needleChars[needleIndex] {
                score += 10
                if hayIndex == 0 || isWordBoundary(haystackChars[hayIndex - 1]) {
                    score += 15
                }
                if let prev = previousMatchIndex {
                    if hayIndex == prev + 1 {
                        score += 12
                    } else {
                        score -= min(10, hayIndex - prev - 1)
                    }
                }
                previousMatchIndex = hayIndex
                needleIndex += 1
                if needleIndex == needleChars.count {
                    return score
                }
            }
        }
        return nil
    }

    private static func isWordBoundary(_ ch: Character) -> Bool {
        ch == "/" || ch == "-" || ch == "_" || ch == "." || ch == " "
    }
}
