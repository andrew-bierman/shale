import Foundation

public struct WikiLink: Equatable, Sendable {
    public let target: String
    public let range: NSRange

    public static func parse(_ source: String) -> [Self] {
        guard containsDoubleOpenBracket(source) else { return [] }
        var links: [Self] = []
        var paragraph = ""
        var paragraphLocation = 0
        for line in WritingSourceLine.read(source) {
            if line.isFenced || line.text.allSatisfy(\.isWhitespace) {
                links += tokens(in: paragraph, startingAt: paragraphLocation)
                paragraph = ""
            } else {
                if paragraph.isEmpty { paragraphLocation = line.location }
                paragraph += line.text + line.ending
            }
        }
        links += tokens(in: paragraph, startingAt: paragraphLocation)
        return links
    }

    private static func containsDoubleOpenBracket(_ source: String) -> Bool {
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
        let code = text.markdownCodeSpans()
        var tokens: [Self] = []
        // Spans are in source order and every query moves forward, so finished spans are dropped.
        var nextSpan = 0
        func isCode(_ position: String.Index) -> Bool {
            while nextSpan < code.count, code[nextSpan].upperBound <= position { nextSpan += 1 }
            return nextSpan < code.count && code[nextSpan].contains(position)
        }
        var index = text.startIndex
        while index < text.endIndex {
            let start = index
            index = text.index(after: index)
            guard text[start...].hasPrefix("[["), !text.isMarkdownEscaped(at: start),
                  !isCode(start) else { continue }
            let payloadStart = text.index(after: index)
            // A target holds no bracket or line break, so stop at the first one instead of
            // scanning the rest of the line for every `[[` (quadratic on long lines).
            var payloadEnd = payloadStart
            while payloadEnd < text.endIndex {
                let character = text[payloadEnd]
                if character == "[" || character == "]" || character.isNewline { break }
                payloadEnd = text.index(after: payloadEnd)
            }
            guard payloadEnd < text.endIndex, text[payloadEnd] == "]" else { continue }
            let secondBracket = text.index(after: payloadEnd)
            guard secondBracket < text.endIndex, text[secondBracket] == "]",
                  !isCode(payloadEnd) else { continue }
            let closeEnd = text.index(after: secondBracket)
            let target = text[payloadStart..<payloadEnd].trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty else { continue }
            let range = NSRange(start..<closeEnd, in: text)
            tokens.append(Self(target: target, range: NSRange(location: location + range.location, length: range.length)))
            index = closeEnd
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
