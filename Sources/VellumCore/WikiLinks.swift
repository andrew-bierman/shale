import Foundation

public struct WikiLink: Equatable, Sendable {
    public let target: String
    public let range: NSRange

    public static func parse(_ source: String) -> [Self] {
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

    private static func tokens(in text: String, startingAt location: Int) -> [Self] {
        let code = text.markdownCodeSpans()
        var tokens: [Self] = []
        var index = text.startIndex
        while index < text.endIndex {
            let start = index
            index = text.index(after: index)
            guard text[start...].hasPrefix("[["), !text.isMarkdownEscaped(at: start),
                  !code.contains(where: { $0.contains(start) }) else { continue }
            let payloadStart = text.index(after: index)
            let restOfLine = text[payloadStart...].prefix(while: { !$0.isNewline })
            guard let close = restOfLine.range(of: "]]") else { continue }
            let target = text[payloadStart..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty, !target.contains("["), !target.contains("]") else { continue }
            let range = NSRange(start..<close.upperBound, in: text)
            tokens.append(Self(target: target, range: NSRange(location: location + range.location, length: range.length)))
            index = close.upperBound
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
                guard fileManager.isReadableFile(atPath: candidate.path),
                      fileManager.isWritableFile(atPath: candidate.path) else { return .inaccessible }
                targets.append(candidate)
            }
            if targets.count > 1 { return .ambiguous }
            return targets.first.map(WikiLinkResolution.found) ?? .missing
        } catch {
            return .inaccessible
        }
    }
}
