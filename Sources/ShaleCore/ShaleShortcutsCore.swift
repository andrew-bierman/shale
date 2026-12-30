import Foundation

/// Supported export formats addressable through Shortcuts and `shale://` deep links.
public enum ShaleExportFormat: String, Codable, Hashable, CaseIterable, Sendable {
    case html
    case pdf
    case rtf
    case markdown

    /// Canonical filename extension for this export format.
    public var fileExtension: String {
        switch self {
        case .html: return "html"
        case .pdf: return "pdf"
        case .rtf: return "rtf"
        case .markdown: return "md"
        }
    }
}

/// Lightweight, Codable outline heading projection returned by Shortcuts actions.
public struct ShaleShortcutHeading: Codable, Hashable, Sendable {
    public let level: Int
    public let title: String
    public let slug: String
    public let lineNumber: Int

    public init(level: Int, title: String, slug: String, lineNumber: Int) {
        self.level = level
        self.title = title
        self.slug = slug
        self.lineNumber = lineNumber
    }

    public init(heading: OutlineHeading) {
        self.level = heading.level
        self.title = heading.title
        self.slug = heading.slug
        self.lineNumber = heading.lineNumber
    }
}

/// A validated reference to a Markdown document and optional location within it.
public struct ShaleDocumentReference: Codable, Hashable, Sendable {
    public let path: String
    public let title: String?
    public let headingSlug: String?
    public let lineNumber: Int?

    public init(
        path: String,
        title: String? = nil,
        headingSlug: String? = nil,
        lineNumber: Int? = nil
    ) {
        self.path = path
        self.title = title
        self.headingSlug = headingSlug
        self.lineNumber = lineNumber
    }

    /// File URL resolved from `path`.
    public var fileURL: URL {
        URL(fileURLWithPath: path).standardizedFileURL
    }
}

/// App Intents / Shortcuts actions modeled in platform-neutral `ShaleCore`.
public enum ShaleShortcutAction: Codable, Hashable, Sendable {
    case openDocument(ShaleDocumentReference)
    case createDocument(title: String?, content: String, folderPath: String?)
    case searchDocuments(query: String, limit: Int)
    case listOutline(path: String)
    case exportDocument(path: String, format: ShaleExportFormat)
    case listRecentDocuments(limit: Int)
    case openSettings

    /// Stable reverse-DNS identifier for App Intents / Shortcuts telemetry and serialization.
    public var actionIdentifier: String {
        switch self {
        case .openDocument:
            return "com.andrewbierman.shale.shortcut.open-document"
        case .createDocument:
            return "com.andrewbierman.shale.shortcut.create-document"
        case .searchDocuments:
            return "com.andrewbierman.shale.shortcut.search-documents"
        case .listOutline:
            return "com.andrewbierman.shale.shortcut.list-outline"
        case .exportDocument:
            return "com.andrewbierman.shale.shortcut.export-document"
        case .listRecentDocuments:
            return "com.andrewbierman.shale.shortcut.list-recent-documents"
        case .openSettings:
            return "com.andrewbierman.shale.shortcut.open-settings"
        }
    }

    /// Whether executing this action avoids mutating files on disk.
    public var isReadOnly: Bool {
        switch self {
        case .createDocument:
            return false
        case .openDocument, .searchDocuments, .listOutline, .exportDocument, .listRecentDocuments, .openSettings:
            return true
        }
    }

    /// Equivalent `shale://` URL route for invoking this action via deep link.
    public var deepLinkRoute: ShaleURLRoute {
        switch self {
        case .openDocument(let reference):
            return .open(
                path: reference.path,
                headingSlug: reference.headingSlug,
                lineNumber: reference.lineNumber
            )
        case .createDocument(let title, let content, let folderPath):
            return .new(
                title: title,
                body: content.isEmpty ? nil : content,
                folderPath: folderPath
            )
        case .searchDocuments(let query, let limit):
            return .search(query: query, limit: limit)
        case .listOutline(let path):
            return .outline(path: path)
        case .exportDocument(let path, let format):
            return .export(path: path, format: format)
        case .listRecentDocuments(let limit):
            return .recent(limit: limit)
        case .openSettings:
            return .settings
        }
    }
}

/// Structured output returned by a Shortcuts action execution.
public enum ShaleShortcutPayload: Codable, Hashable, Sendable {
    case none
    case document(ShaleDocumentReference)
    case headings([ShaleShortcutHeading])
    case documents([ShaleDocumentReference])
    case exportedData(format: ShaleExportFormat, byteCount: Int, suggestedFilename: String)
}

/// Serializable result envelope for Shortcuts actions.
public struct ShaleShortcutResult: Codable, Hashable, Sendable {
    public let actionIdentifier: String
    public let summary: String
    public let payload: ShaleShortcutPayload

    public init(
        actionIdentifier: String,
        summary: String,
        payload: ShaleShortcutPayload = .none
    ) {
        self.actionIdentifier = actionIdentifier
        self.summary = summary
        self.payload = payload
    }
}

/// Validation errors emitted while parsing a `shale://` URL.
public enum ShaleURLRouteError: Error, Equatable, Hashable, Sendable {
    case unsupportedScheme(String?)
    case unknownRoute(String)
    case missingParameter(String)
    case invalidParameter(name: String, value: String)
    case unsafePath(String)
    case invalidCharacter(String)
}

/// Typed representation of every supported `shale://` deep link.
public enum ShaleURLRoute: Hashable, Sendable {
    public static let scheme = "shale"

    case open(path: String, headingSlug: String? = nil, lineNumber: Int? = nil)
    case new(title: String? = nil, body: String? = nil, folderPath: String? = nil)
    case search(query: String, limit: Int? = nil)
    case outline(path: String)
    case export(path: String, format: ShaleExportFormat)
    case recent(limit: Int? = nil)
    case settings

    /// Converts this route into the corresponding `ShaleShortcutAction` with canonical defaults.
    public var shortcutAction: ShaleShortcutAction {
        switch self {
        case .open(let path, let headingSlug, let lineNumber):
            return .openDocument(
                ShaleDocumentReference(
                    path: path,
                    headingSlug: headingSlug,
                    lineNumber: lineNumber
                )
            )
        case .new(let title, let body, let folderPath):
            return .createDocument(
                title: title,
                content: body ?? "",
                folderPath: folderPath
            )
        case .search(let query, let limit):
            return .searchDocuments(query: query, limit: limit ?? ShaleURLRouter.defaultSearchLimit)
        case .outline(let path):
            return .listOutline(path: path)
        case .export(let path, let format):
            return .exportDocument(path: path, format: format)
        case .recent(let limit):
            return .listRecentDocuments(limit: limit ?? RecentFiles.limit)
        case .settings:
            return .openSettings
        }
    }
}

/// Lossless, security-hardened parser and builder for `shale://` URLs.
public enum ShaleURLRouter: Sendable {
    public static let scheme = ShaleURLRoute.scheme
    public static let defaultSearchLimit = 20
    public static let maxLimit = 100
    public static let maxQueryLength = 512
    public static let maxBodyLength = 65_536

    /// Parses and validates a `shale://` deep-link URL.
    public static func parse(_ url: URL) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        guard let rawScheme = url.scheme, rawScheme.lowercased() == Self.scheme else {
            return .failure(.unsupportedScheme(url.scheme))
        }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.unknownRoute(url.absoluteString))
        }

        let host = (components.host ?? "").lowercased()
        let rawPath = components.path
        guard !host.isEmpty else {
            return .failure(.unknownRoute(rawPath))
        }
        guard rawPath.isEmpty || rawPath == "/" else {
            return .failure(.unknownRoute("\(host)\(rawPath)"))
        }

        let items = components.queryItems ?? []
        var params: [String: String] = [:]
        params.reserveCapacity(items.count)
        for item in items {
            let key = item.name.lowercased()
            if params[key] == nil, let value = item.value {
                params[key] = value
            }
        }

        switch host {
        case "open":
            return parseOpen(params)
        case "new":
            return parseNew(params)
        case "search":
            return parseSearch(params)
        case "outline":
            return parseOutline(params)
        case "export":
            return parseExport(params)
        case "recent":
            return parseRecent(params)
        case "settings":
            return .success(.settings)
        default:
            return .failure(.unknownRoute(host))
        }
    }

    /// Parses a `shale://` URL directly into a `ShaleShortcutAction`.
    public static func action(for url: URL) -> Result<ShaleShortcutAction, ShaleURLRouteError> {
        parse(url).map(\.shortcutAction)
    }

    /// Builds a canonical `shale://` URL for `route`, or returns `nil` if any field fails validation.
    public static func url(for route: ShaleURLRoute) -> URL? {
        var components = URLComponents()
        components.scheme = Self.scheme

        var queryItems: [URLQueryItem] = []

        switch route {
        case .open(let path, let headingSlug, let lineNumber):
            guard case .success(let validPath) = validatePath(path) else { return nil }
            components.host = "open"
            queryItems.append(URLQueryItem(name: "path", value: validPath))
            if let headingSlug {
                guard case .success(let validHeading) = validateSingleLineText(headingSlug, name: "heading", maxLength: maxQueryLength) else {
                    return nil
                }
                if !validHeading.isEmpty {
                    queryItems.append(URLQueryItem(name: "heading", value: validHeading))
                }
            }
            if let lineNumber {
                guard lineNumber >= 1 else { return nil }
                queryItems.append(URLQueryItem(name: "line", value: String(lineNumber)))
            }

        case .new(let title, let body, let folderPath):
            components.host = "new"
            if let title {
                guard case .success(let validTitle) = validateSingleLineText(title, name: "title", maxLength: maxQueryLength) else {
                    return nil
                }
                if !validTitle.isEmpty {
                    queryItems.append(URLQueryItem(name: "title", value: validTitle))
                }
            }
            if let body {
                guard case .success(let validBody) = validateMultilineText(body, name: "body", maxLength: maxBodyLength) else {
                    return nil
                }
                queryItems.append(URLQueryItem(name: "body", value: validBody))
            }
            if let folderPath {
                guard case .success(let validFolder) = validatePath(folderPath) else { return nil }
                queryItems.append(URLQueryItem(name: "folder", value: validFolder))
            }

        case .search(let query, let limit):
            guard case .success(let validQuery) = validateSingleLineText(query, name: "q", maxLength: maxQueryLength),
                  !validQuery.isEmpty else {
                return nil
            }
            components.host = "search"
            queryItems.append(URLQueryItem(name: "q", value: validQuery))
            if let limit {
                guard (1...maxLimit).contains(limit) else { return nil }
                queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
            }

        case .outline(let path):
            guard case .success(let validPath) = validatePath(path) else { return nil }
            components.host = "outline"
            queryItems.append(URLQueryItem(name: "path", value: validPath))

        case .export(let path, let format):
            guard case .success(let validPath) = validatePath(path) else { return nil }
            components.host = "export"
            queryItems.append(URLQueryItem(name: "path", value: validPath))
            queryItems.append(URLQueryItem(name: "format", value: format.rawValue))

        case .recent(let limit):
            components.host = "recent"
            if let limit {
                guard (1...maxLimit).contains(limit) else { return nil }
                queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
            }

        case .settings:
            components.host = "settings"
        }

        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

    // MARK: - Route Parsers

    private static func parseOpen(_ params: [String: String]) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        guard let rawPath = params["path"], !rawPath.isEmpty else {
            return .failure(.missingParameter("path"))
        }
        let path: String
        switch validatePath(rawPath) {
        case .success(let value): path = value
        case .failure(let error): return .failure(error)
        }

        var headingSlug: String?
        if let rawHeading = params["heading"] {
            switch validateSingleLineText(rawHeading, name: "heading", maxLength: maxQueryLength) {
            case .success(let value):
                headingSlug = value.isEmpty ? nil : value
            case .failure(let error):
                return .failure(error)
            }
        }

        var lineNumber: Int?
        if let rawLine = params["line"] {
            switch parsePositiveInt(rawLine, name: "line", max: Int.max) {
            case .success(let value): lineNumber = value
            case .failure(let error): return .failure(error)
            }
        }

        return .success(.open(path: path, headingSlug: headingSlug, lineNumber: lineNumber))
    }

    private static func parseNew(_ params: [String: String]) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        var title: String?
        if let rawTitle = params["title"] {
            switch validateSingleLineText(rawTitle, name: "title", maxLength: maxQueryLength) {
            case .success(let value):
                title = value.isEmpty ? nil : value
            case .failure(let error):
                return .failure(error)
            }
        }

        var body: String?
        if let rawBody = params["body"] {
            switch validateMultilineText(rawBody, name: "body", maxLength: maxBodyLength) {
            case .success(let value):
                body = value
            case .failure(let error):
                return .failure(error)
            }
        }

        var folderPath: String?
        if let rawFolder = params["folder"], !rawFolder.isEmpty {
            switch validatePath(rawFolder) {
            case .success(let value):
                folderPath = value
            case .failure(let error):
                return .failure(error)
            }
        }

        return .success(.new(title: title, body: body, folderPath: folderPath))
    }

    private static func parseSearch(_ params: [String: String]) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        guard let rawQuery = params["q"] ?? params["query"] else {
            return .failure(.missingParameter("q"))
        }
        let query: String
        switch validateSingleLineText(rawQuery, name: "q", maxLength: maxQueryLength) {
        case .success(let value):
            guard !value.isEmpty else {
                return .failure(.invalidParameter(name: "q", value: rawQuery))
            }
            query = value
        case .failure(let error):
            return .failure(error)
        }

        var limit: Int?
        if let rawLimit = params["limit"] {
            switch parsePositiveInt(rawLimit, name: "limit", max: maxLimit) {
            case .success(let value): limit = value
            case .failure(let error): return .failure(error)
            }
        }

        return .success(.search(query: query, limit: limit))
    }

    private static func parseOutline(_ params: [String: String]) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        guard let rawPath = params["path"], !rawPath.isEmpty else {
            return .failure(.missingParameter("path"))
        }
        switch validatePath(rawPath) {
        case .success(let path):
            return .success(.outline(path: path))
        case .failure(let error):
            return .failure(error)
        }
    }

    private static func parseExport(_ params: [String: String]) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        guard let rawPath = params["path"], !rawPath.isEmpty else {
            return .failure(.missingParameter("path"))
        }
        let path: String
        switch validatePath(rawPath) {
        case .success(let value): path = value
        case .failure(let error): return .failure(error)
        }

        guard let rawFormat = params["format"], !rawFormat.isEmpty else {
            return .failure(.missingParameter("format"))
        }
        guard let format = ShaleExportFormat(rawValue: rawFormat.lowercased()) else {
            return .failure(.invalidParameter(name: "format", value: rawFormat))
        }

        return .success(.export(path: path, format: format))
    }

    private static func parseRecent(_ params: [String: String]) -> Result<ShaleURLRoute, ShaleURLRouteError> {
        var limit: Int?
        if let rawLimit = params["limit"] {
            switch parsePositiveInt(rawLimit, name: "limit", max: maxLimit) {
            case .success(let value): limit = value
            case .failure(let error): return .failure(error)
            }
        }
        return .success(.recent(limit: limit))
    }

    // MARK: - Validation Helpers

    private static func validatePath(_ rawPath: String) -> Result<String, ShaleURLRouteError> {
        let trimmed = rawPath.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return .failure(.unsafePath(rawPath))
        }
        if containsDisallowedControlCharacter(trimmed, allowNewlinesAndTabs: false) {
            return .failure(.invalidCharacter("path"))
        }
        if trimmed.contains("\\") {
            return .failure(.unsafePath(rawPath))
        }

        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        for segment in segments {
            if segment == ".." {
                return .failure(.unsafePath(rawPath))
            }
        }

        // Collapse redundant slashes while preserving a leading `/` when present.
        let isAbsolute = trimmed.hasPrefix("/")
        let normalizedParts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        guard !normalizedParts.isEmpty else {
            return .failure(.unsafePath(rawPath))
        }
        let joined = normalizedParts.joined(separator: "/")
        return .success(isAbsolute ? "/\(joined)" : joined)
    }

    private static func validateSingleLineText(
        _ value: String,
        name: String,
        maxLength: Int
    ) -> Result<String, ShaleURLRouteError> {
        if containsDisallowedControlCharacter(value, allowNewlinesAndTabs: false) {
            return .failure(.invalidCharacter(name))
        }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.count <= maxLength else {
            return .failure(.invalidParameter(name: name, value: value))
        }
        return .success(trimmed)
    }

    private static func validateMultilineText(
        _ value: String,
        name: String,
        maxLength: Int
    ) -> Result<String, ShaleURLRouteError> {
        if containsDisallowedControlCharacter(value, allowNewlinesAndTabs: true) {
            return .failure(.invalidCharacter(name))
        }
        guard value.count <= maxLength else {
            return .failure(.invalidParameter(name: name, value: value))
        }
        return .success(value)
    }

    private static func parsePositiveInt(
        _ rawValue: String,
        name: String,
        max maxValue: Int
    ) -> Result<Int, ShaleURLRouteError> {
        let trimmed = rawValue.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy(\.isASCII),
              trimmed.allSatisfy(\.isNumber),
              let parsed = Int(trimmed),
              parsed >= 1,
              parsed <= maxValue else {
            return .failure(.invalidParameter(name: name, value: rawValue))
        }
        return .success(parsed)
    }

    private static func containsDisallowedControlCharacter(
        _ text: String,
        allowNewlinesAndTabs: Bool
    ) -> Bool {
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if allowNewlinesAndTabs && (value == 0x09 || value == 0x0A || value == 0x0D) {
                continue
            }
            if value < 0x20 || value == 0x7F {
                return true
            }
        }
        return false
    }
}
