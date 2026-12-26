import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Standard Markdown UTType (`net.daringfireball.markdown`).
    public static let shaleMarkdown: UTType = {
        UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
    }()
}

/// A UTF-8 file-backed Markdown document for SwiftUI `DocumentGroup`.
public struct MarkdownDocument: FileDocument, Sendable, Equatable {
    public static let readableContentTypes: [UTType] = [.shaleMarkdown, .plainText]
    public static let writableContentTypes: [UTType] = [.shaleMarkdown, .plainText]

    /// Raw UTF-8 Markdown text.
    public var text: String {
        didSet {
            if !text.utf16.elementsEqual(oldValue.utf16) { sourceRevision = UUID() }
        }
    }

    public let identity = UUID()
    public private(set) var sourceRevision = UUID()

    public static func == (lhs: Self, rhs: Self) -> Bool {
        // Byte-exact, matching `sourceRevision`: `String ==` treats NFC and NFD text as equal even
        // though the two save as different files.
        lhs.text.utf8.elementsEqual(rhs.text.utf8)
    }

    public init(text: String = "") {
        self.text = text
    }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try self.init(utf8Data: data)
    }

    public init(utf8Data: Data) throws {
        guard let string = String(data: utf8Data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        self.text = string
    }

    public var utf8Data: Data { Data(text.utf8) }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = utf8Data
        OwnWriteLedger.shared.record(data, for: identity)
        return FileWrapper(regularFileWithContents: data)
    }
}
