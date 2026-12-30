import Foundation

/// Turns file bytes into text.
public enum MarkdownText {
    /// Strict UTF-8 that loses nothing: encoding the result gives back exactly `data`.
    ///
    /// Foundation's `String(data:encoding:)` may drop a leading byte order mark, and the next save
    /// would then silently remove it from the file. The standard library keeps it.
    public static func decode(_ data: Data) -> String? {
        String(validating: data, as: UTF8.self)
    }

    /// Text for a read-only preview, which never writes back and so may guess.
    ///
    /// Tries UTF-8, then UTF-16 when a byte order mark announces it, then Windows Latin 1. Bytes that
    /// fit none of them are repaired rather than refused.
    public static func decodeForDisplay(_ data: Data) -> String {
        decodeForDisplayWithValidity(data).text
    }

    /// Decodes `data` for display and reports in the same pass whether `data` was valid strict UTF-8.
    public static func decodeForDisplayWithValidity(_ data: Data) -> (text: String, isValidUTF8: Bool) {
        if let text = decode(data) {
            guard text.unicodeScalars.first == "\u{FEFF}" else { return (text, true) }
            return (String(String.UnicodeScalarView(text.unicodeScalars.dropFirst())), true)
        }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if isUTF16, let text = String(data: data, encoding: .utf16) { return (text, false) }
        let fallback = String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
        return (fallback, false)
    }

    /// Drops an incomplete trailing multi-byte UTF-8 sequence (1–3 bytes) in O(1) tail inspection.
    public static func trimIncompleteTrailingUTF8(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        var continuationCount = 0
        var cursor = data.endIndex
        while continuationCount < 3, cursor > data.startIndex {
            let prev = data.index(before: cursor)
            if (data[prev] & 0xC0) == 0x80 {
                continuationCount += 1
                cursor = prev
            } else {
                break
            }
        }
        guard cursor > data.startIndex else { return data }
        let lead = data[data.index(before: cursor)]
        let expectedLength: Int
        switch lead {
        case 0x00...0x7F:
            return data
        case 0xC2...0xDF:
            expectedLength = 2
        case 0xE0...0xEF:
            expectedLength = 3
        case 0xF0...0xF4:
            expectedLength = 4
        default:
            return data
        }
        let actualLength = 1 + continuationCount
        if actualLength < expectedLength {
            return Data(data.dropLast(actualLength))
        }
        return data
    }
}
