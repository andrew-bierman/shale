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
        if let text = decode(data) {
            guard text.unicodeScalars.first == "\u{FEFF}" else { return text }
            return String(String.UnicodeScalarView(text.unicodeScalars.dropFirst()))
        }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if isUTF16, let text = String(data: data, encoding: .utf16) { return text }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }
}
