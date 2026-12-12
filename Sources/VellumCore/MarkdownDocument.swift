import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Standard Markdown UTType (`net.daringfireball.markdown`).
    public static let vellumMarkdown: UTType = {
        UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
    }()
}

/// A UTF-8 file-backed Markdown document for SwiftUI `DocumentGroup`.
public struct MarkdownDocument: FileDocument, Sendable, Equatable {
    public static let readableContentTypes: [UTType] = [.vellumMarkdown, .plainText]
    public static let writableContentTypes: [UTType] = [.vellumMarkdown, .plainText]

    /// Raw UTF-8 Markdown text.
    public var text: String {
        didSet {
            if !text.utf16.elementsEqual(oldValue.utf16) { sourceRevision = UUID() }
        }
    }

    public let identity = UUID()
    public private(set) var sourceRevision = UUID()

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text
    }

    public init(text: String = "") {
        self.text = text
    }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let string = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        self.text = string
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = Data(text.utf8)
        return FileWrapper(regularFileWithContents: data)
    }
}
