import Foundation

public struct WikiLink: Equatable, Sendable {
    public let target: String
    public let range: NSRange

    public static func parse(_ source: String) -> [Self] {
        guard containsDoubleOpenBracket(source[...]) else { return [] }
        var links: [Self] = []
        var paragraphStart: String.Index?
        var paragraphEnd = source.startIndex
        var paragraphLocation = 0
        var paragraphHasDoubleOpen = false

        func flushParagraph() {
            if let start = paragraphStart, paragraphHasDoubleOpen {
                links.append(contentsOf: tokens(in: String(source[start..<paragraphEnd]), startingAt: paragraphLocation))
            }
            paragraphStart = nil
            paragraphHasDoubleOpen = false
        }

        WritingSourceLine.forEach(in: source) { content, location, ending, isFenced in
            if isFenced || content.allSatisfy(\.isWhitespace) {
                flushParagraph()
            } else {
                if paragraphStart == nil {
                    paragraphStart = content.startIndex
                    paragraphLocation = location
                }
                if !paragraphHasDoubleOpen && containsDoubleOpenBracket(content) {
                    paragraphHasDoubleOpen = true
                }
                paragraphEnd = ending.endIndex
            }
            return true
        }
        flushParagraph()
        return links
    }

    private static func containsDoubleOpenBracket(_ source: Substring) -> Bool {
        var previousWasOpenBracket = false
        for byte in source.utf8 {
            if byte == UInt8(ascii: "[") {
                if previousWasOpenBracket { return true }
                previousWasOpenBracket = true
            } else {
                previousWasOpenBracket = false
            }
        }
        return false
    }

    private static func tokens(in text: String, startingAt location: Int) -> [Self] {
        let code = text.utf8.contains(UInt8(ascii: "`")) ? text.markdownCodeSpans() : []
        var tokens: [Self] = []
        // Spans are in source order and every query moves forward, so finished spans are dropped.
        var nextSpan = 0
        func isCode(_ position: String.Index) -> Bool {
            while nextSpan < code.count, code[nextSpan].upperBound <= position { nextSpan += 1 }
            return nextSpan < code.count && code[nextSpan].contains(position)
        }
        var utf16CursorIndex = text.startIndex
        var utf16CursorOffset = 0
        func utf16Offset(of target: String.Index) -> Int {
            utf16CursorOffset += text[utf16CursorIndex..<target].utf16.count
            utf16CursorIndex = target
            return utf16CursorOffset
        }

        let utf8 = text.utf8
        let openBracket = UInt8(ascii: "[")
        var byteIndex = utf8.startIndex
        while byteIndex < utf8.endIndex {
            guard utf8[byteIndex] == openBracket else {
                byteIndex = utf8.index(after: byteIndex)
                continue
            }
            let nextByte = utf8.index(after: byteIndex)
            guard nextByte < utf8.endIndex, utf8[nextByte] == openBracket else {
                byteIndex = nextByte
                continue
            }
            guard let start = byteIndex.samePosition(in: text),
                  text[start...].hasPrefix("[["),
                  !text.isMarkdownEscaped(at: start),
                  !isCode(start) else {
                byteIndex = nextByte
                continue
            }
            let secondOpen = text.index(after: start)
            let payloadStart = text.index(after: secondOpen)
            // A target holds no bracket or line break, so stop at the first one instead of
            // scanning the rest of the line for every `[[` (quadratic on long lines).
            var payloadEnd = payloadStart
            while payloadEnd < text.endIndex {
                let character = text[payloadEnd]
                if character == "[" || character == "]" || character.isNewline { break }
                payloadEnd = text.index(after: payloadEnd)
            }
            guard payloadEnd < text.endIndex, text[payloadEnd] == "]" else {
                byteIndex = nextByte
                continue
            }
            let secondBracket = text.index(after: payloadEnd)
            guard secondBracket < text.endIndex, text[secondBracket] == "]",
                  !isCode(payloadEnd) else {
                byteIndex = nextByte
                continue
            }
            let closeEnd = text.index(after: secondBracket)
            let target = text[payloadStart..<payloadEnd].trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty else {
                byteIndex = nextByte
                continue
            }
            let startUTF16 = utf16Offset(of: start)
            let endUTF16 = utf16Offset(of: closeEnd)
            tokens.append(Self(target: target, range: NSRange(location: location + startUTF16, length: endUTF16 - startUTF16)))
            byteIndex = closeEnd
        }
        return tokens
    }
}

public enum WikiLinkResolution: Equatable, Sendable {
    case found(URL)
    case unsaved, invalid, missing, ambiguous, inaccessible
}

public enum WikiLinkResolver {
    public static func canonicalURL(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
    }

    public static func resolve(_ token: String, from source: URL?, folder: URL? = nil) -> WikiLinkResolution {
        guard let source, source.isFileURL else { return .unsaved }
        guard !token.isEmpty, token != ".", token != "..",
              !token.contains("/"), !token.contains("\\"), !token.contains(":"),
              !token.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return .invalid
        }
        let parent = source.deletingLastPathComponent()
        let directory = folder ?? parent
        guard directory.isFileURL,
              canonicalURL(directory).pathComponents == canonicalURL(parent).pathComponents else {
            return .inaccessible
        }

        let extensions: Set<String> = ["md", "markdown"]
        let hasMarkdownExtension = extensions.contains((token as NSString).pathExtension.lowercased())
        let fileManager = FileManager.default
        do {
            let caseSensitive = (try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames) ?? true
            let children = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let candidates = children.filter { url in
                guard extensions.contains(url.pathExtension.lowercased()) else { return false }
                let name = hasMarkdownExtension ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
                return caseSensitive ? name == token : name.compare(token, options: .caseInsensitive) == .orderedSame
            }
            var targets: [URL] = []
            for candidate in candidates {
                let real = canonicalURL(candidate)
                guard real.deletingLastPathComponent().pathComponents == canonicalURL(directory).pathComponents,
                      extensions.contains(real.pathExtension.lowercased()) else { return .inaccessible }
                guard try real.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                guard fileManager.isReadableFile(atPath: real.path),
                      fileManager.isWritableFile(atPath: real.path) else { return .inaccessible }
                targets.append(candidate)
            }
            if targets.count > 1 { return .ambiguous }
            return targets.first.map(WikiLinkResolution.found) ?? .missing
        } catch {
            return .inaccessible
        }
    }
}
