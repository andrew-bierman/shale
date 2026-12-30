import Foundation
internal import Markdown

public enum PreviewBlock: Equatable, Sendable {
    case heading(level: Int, content: [PreviewInline])
    case paragraph([PreviewInline])
    case list(start: UInt?, items: [PreviewListItem])
    case quote([PreviewBlock])
    case alert(AlertKind, [PreviewBlock])
    case table(PreviewTable)
    case code(body: String, language: String?)
    case mermaid(body: String, source: String)
    case displayMath(body: String, source: String)
    case thematicBreak
    case literalHTML(String)
}

public indirect enum PreviewInline: Equatable, Sendable {
    case text(String)
    case emphasis([PreviewInline])
    case strong([PreviewInline])
    case strikethrough([PreviewInline])
    case link(destination: String?, label: [PreviewInline])
    case image(source: String?, alt: [PreviewInline])
    case code(String)
    case math(body: String, source: String)
    case softBreak
    case hardBreak
}

public struct PreviewTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case left, center, right
    }

    public let alignments: [Alignment?]
    public let header: [[PreviewInline]]
    public let rows: [[[PreviewInline]]]
}

public struct PreviewListItem: Equatable, Sendable {
    public let blocks: [PreviewBlock]
    public let task: PreviewTask?
}

public struct PreviewTask: Equatable, Sendable {
    public let isChecked: Bool
    public let location: PreviewTaskLocation?
}

public struct PreviewTaskLocation: Equatable, Sendable {
    /// Zero-based UTF-8 offset of the space, lowercase x, or uppercase X inside the brackets.
    public let utf8Offset: Int
    public let expectedByte: UInt8
}

public enum PreviewParser {
    private final class CachedBlocks: NSObject {
        let blocks: [PreviewBlock]
        init(_ blocks: [PreviewBlock]) {
            self.blocks = blocks
        }
    }

    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, CachedBlocks> = {
            let cache = NSCache<NSString, CachedBlocks>()
            cache.countLimit = 64
            cache.totalCostLimit = 8 * 1024 * 1024
            return cache
        }()
    }

    private static let sharedCache = CacheBox()

    public static func parse(_ markdown: String) -> [PreviewBlock] {
        let key = markdown as NSString
        if let cached = sharedCache.cache.object(forKey: key) {
            return cached.blocks
        }
        let document = Document(parsing: markdown)
        let math = PreviewMathSource(markdown, document: document)
        let adapter = Adapter(math)
        let blocks = adapter.blocks(in: math.edits.isEmpty ? document : Document(parsing: math.markdown))
        sharedCache.cache.setObject(CachedBlocks(blocks), forKey: key, cost: markdown.utf8.count)
        return blocks
    }
}

private final class LazySourceLines: @unchecked Sendable {
    private let markdown: String
    private var cached: SourceLines?

    init(_ markdown: String) {
        self.markdown = markdown
    }

    var value: SourceLines {
        if let cached { return cached }
        let built = SourceLines(markdown)
        cached = built
        return built
    }
}

private struct Adapter: Sendable {
    let math: PreviewMathSource
    private let lazySource: LazySourceLines

    private static let threadDetectorKey = "ShaleCore.PreviewParser.linkDetector"

    var source: SourceLines {
        lazySource.value
    }

    init(_ math: PreviewMathSource) {
        self.math = math
        lazySource = LazySourceLines(math.markdown)
    }

    private static func sharedLinkDetector() -> NSDataDetector? {
        if let existing = Thread.current.threadDictionary[Self.threadDetectorKey] as? NSDataDetector {
            return existing
        }
        let created = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        if let created {
            Thread.current.threadDictionary[Self.threadDetectorKey] = created
        }
        return created
    }

    private static let mermaidBytes: [UInt8] = [0x6D, 0x65, 0x72, 0x6D, 0x61, 0x69, 0x64]

    private static func isMermaidLanguage(_ language: String?) -> Bool {
        guard let language, !language.isEmpty else { return false }
        let utf8 = language.utf8
        var start = utf8.startIndex
        let end = utf8.endIndex
        while start < end {
            let b = utf8[start]
            if b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A {
                start = utf8.index(after: start)
            } else if b >= 0x80 {
                return language.split(whereSeparator: \.isWhitespace).first?.lowercased() == "mermaid"
            } else {
                break
            }
        }
        var cursor = start
        var matched = 0
        while cursor < end && matched < mermaidBytes.count {
            let b = utf8[cursor]
            let lower = (b >= 0x41 && b <= 0x5A) ? (b + 0x20) : b
            if lower != mermaidBytes[matched] { return false }
            matched += 1
            cursor = utf8.index(after: cursor)
        }
        guard matched == mermaidBytes.count else { return false }
        if cursor == end { return true }
        let trailing = utf8[cursor]
        if trailing == 0x20 || trailing == 0x09 || trailing == 0x0D || trailing == 0x0A {
            return true
        }
        if trailing < 0x80 { return false }
        return language.split(whereSeparator: \.isWhitespace).first?.lowercased() == "mermaid"
    }

    func blocks(in markup: any Markup) -> [PreviewBlock] {
        var result: [PreviewBlock] = []
        appendBlocks(in: markup, into: &result)
        return result
    }

    private func appendBlocks(in markup: any Markup, into result: inout [PreviewBlock]) {
        for child in markup.children {
            if let paragraph = child as? Paragraph {
                appendParagraphBlocks(in: paragraph, into: &result)
            } else if let converted = block(child) {
                result.append(converted)
            }
        }
    }

    private func appendParagraphBlocks(in paragraph: Paragraph, into blocks: inout [PreviewBlock]) {
        var prose: [PreviewInline] = []
        var emittedForParagraph = false
        for span in inlines(in: paragraph) {
            if case .math(let body, let original) = span, original.hasPrefix("$$") {
                while prose.last == .softBreak || prose.last == .hardBreak { prose.removeLast() }
                if !prose.isEmpty {
                    blocks.append(.paragraph(prose))
                    emittedForParagraph = true
                    prose.removeAll(keepingCapacity: true)
                }
                blocks.append(.displayMath(body: body, source: original))
                emittedForParagraph = true
            } else if !prose.isEmpty || !emittedForParagraph || (span != .softBreak && span != .hardBreak) {
                prose.append(span)
            }
        }
        if !prose.isEmpty { blocks.append(.paragraph(prose)) }
    }

    func block(_ markup: any Markup) -> PreviewBlock? {
        switch markup {
        case let node as Heading:
            return .heading(level: node.level, content: inlines(in: node))
        case let node as OrderedList:
            return .list(start: node.startIndex, items: items(in: node))
        case let node as UnorderedList:
            return .list(start: nil, items: items(in: node))
        case let node as BlockQuote:
            return quote(node)
        case let node as Table:
            let alignments = node.columnAlignments.map { alignment -> PreviewTable.Alignment? in
                switch alignment {
                case .left: return .left
                case .center: return .center
                case .right: return .right
                case nil: return nil
                }
            }
            let header = node.head.children.map { inlines(in: $0) }
            let rows = node.body.children.map { row in row.children.map { inlines(in: $0) } }
            return .table(PreviewTable(alignments: alignments, header: header, rows: rows))
        case let node as CodeBlock:
            if Self.isMermaidLanguage(node.language),
               let range = node.range.flatMap(source.offsets) {
                return .mermaid(body: node.code, source: math.originalText(in: range))
            }
            return .code(body: node.code, language: node.language)
        case is ThematicBreak:
            return .thematicBreak
        case let node as HTMLBlock:
            return .literalHTML(node.rawHTML)
        default:
            return nil
        }
    }

    func quote(_ node: BlockQuote) -> PreviewBlock {
        var content = blocks(in: node)
        guard let paragraph = node.child(at: 0) as? Paragraph,
              let start = paragraph.range?.lowerBound,
              let rawLine = source.text(from: start),
              let kind = AlertParser.matchAlertHeader(rawLine),
              case .paragraph(let firstLine) = content.first else {
            return .quote(content)
        }

        content.removeFirst()
        if let lineBreak = firstLine.firstIndex(where: { $0 == .softBreak || $0 == .hardBreak }) {
            let body = firstLine.dropFirst(lineBreak + 1)
            if !body.isEmpty {
                content.insert(.paragraph(Array(body)), at: 0)
            }
        }
        return .alert(kind, content)
    }

    func items(in markup: any Markup) -> [PreviewListItem] {
        markup.children.compactMap { child in
            guard let item = child as? ListItem else { return nil }
            var content = blocks(in: item)
            let location = item.range.flatMap { source.taskMarker(at: $0.lowerBound) }.map {
                PreviewTaskLocation(utf8Offset: math.originalOffset($0.utf8Offset), expectedByte: $0.expectedByte)
            }
            if let checkbox = item.checkbox {
                let checked = checkbox == .checked
                let verified = location.flatMap { ($0.expectedByte != UInt8(ascii: " ")) == checked ? $0 : nil }
                return PreviewListItem(blocks: content, task: PreviewTask(isChecked: checked, location: verified))
            }
            if let location, consumeLiteralTaskMarker(location, in: &content) {
                return PreviewListItem(
                    blocks: content,
                    task: PreviewTask(isChecked: location.expectedByte != UInt8(ascii: " "), location: location)
                )
            }
            return PreviewListItem(blocks: content, task: nil)
        }
    }

    // Some parser configurations leave the marker as text inside an otherwise valid list item.
    func consumeLiteralTaskMarker(_ location: PreviewTaskLocation, in content: inout [PreviewBlock]) -> Bool {
        let marker = "[\(UnicodeScalar(location.expectedByte))]"
        guard case .paragraph(var spans) = content.first,
              case .text(let first) = spans.first,
              first.hasPrefix(marker) else { return false }
        let remainder = first.dropFirst(marker.count)
        guard remainder.isEmpty || remainder.first?.isWhitespace == true else { return false }
        spans.removeFirst()
        let text = String(remainder.drop(while: \.isWhitespace))
        if !text.isEmpty {
            spans.insert(.text(text), at: 0)
        }
        content[0] = .paragraph(spans)
        return true
    }

    func inlines(in markup: any Markup, detectLinks: Bool = true) -> [PreviewInline] {
        var result: [PreviewInline] = []
        appendInlines(in: markup, detectLinks: detectLinks, into: &result)
        return result
    }

    private func appendInlines(in markup: any Markup, detectLinks: Bool, into result: inout [PreviewInline]) {
        for child in markup.children {
            switch child {
            case let node as Markdown.Text:
                appendTextSpans(node.string, detectLinks: detectLinks, into: &result)
            case let node as Emphasis:
                result.append(.emphasis(inlines(in: node, detectLinks: detectLinks)))
            case let node as Strong:
                result.append(.strong(inlines(in: node, detectLinks: detectLinks)))
            case let node as Strikethrough:
                result.append(.strikethrough(inlines(in: node, detectLinks: detectLinks)))
            case let node as Link:
                result.append(.link(destination: node.destination, label: inlines(in: node, detectLinks: false)))
            case let node as Image:
                result.append(.image(source: node.source, alt: inlines(in: node, detectLinks: false)))
            case let node as InlineCode:
                result.append(.code(node.code))
            case let node as InlineHTML:
                result.append(.text(node.rawHTML))
            case is SoftBreak:
                result.append(.softBreak)
            case is LineBreak:
                result.append(.hardBreak)
            default:
                appendInlines(in: child, detectLinks: detectLinks, into: &result)
            }
        }
    }

    private func appendTextSpans(_ text: String, detectLinks: Bool, into spans: inout [PreviewInline]) {
        func appendProse(_ value: String) {
            if detectLinks {
                appendAutolinks(in: value, into: &spans)
            } else {
                spans.append(.text(value))
            }
        }
        guard !math.edits.isEmpty, text.contains(math.prefix) else {
            appendProse(text)
            return
        }
        var cursor = text.startIndex
        while let prefix = text.range(of: math.prefix, range: cursor..<text.endIndex),
              let end = text[prefix.upperBound...].firstIndex(of: "Z"),
              let index = Int(text[prefix.upperBound..<end]),
              math.edits.indices.contains(index) {
            let edit = math.edits[index]
            if cursor < prefix.lowerBound { appendProse(String(text[cursor..<prefix.lowerBound])) }
            spans.append(.math(body: edit.body, source: edit.source))
            cursor = text.index(after: end)
        }
        if cursor < text.endIndex { appendProse(String(text[cursor...])) }
    }

    /// Zero-allocation UTF-8 prefilter avoiding lowercased String copies on every text node.
    private static func mayContainAutolink(_ text: String) -> Bool {
        let utf8 = text.utf8
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            let b = utf8[idx]
            if b == UInt8(ascii: "@") {
                return true
            }
            if b == UInt8(ascii: ":") {
                let b1 = utf8.index(after: idx)
                if b1 < end, utf8[b1] == UInt8(ascii: "/") {
                    let b2 = utf8.index(after: b1)
                    if b2 < end, utf8[b2] == UInt8(ascii: "/") {
                        return true
                    }
                }
            } else if b == UInt8(ascii: "w") || b == UInt8(ascii: "W") {
                let b1 = utf8.index(after: idx)
                if b1 < end, utf8[b1] == UInt8(ascii: "w") || utf8[b1] == UInt8(ascii: "W") {
                    let b2 = utf8.index(after: b1)
                    if b2 < end, utf8[b2] == UInt8(ascii: "w") || utf8[b2] == UInt8(ascii: "W") {
                        let b3 = utf8.index(after: b2)
                        if b3 < end, utf8[b3] == UInt8(ascii: ".") {
                            return true
                        }
                    }
                }
            }
            idx = utf8.index(after: idx)
        }
        return false
    }

    // Swift Markdown enables several GFM extensions, with bare links handled here on text nodes.
    private func appendAutolinks(in text: String, into spans: inout [PreviewInline]) {
        guard Self.mayContainAutolink(text), let linkDetector = Self.sharedLinkDetector() else {
            spans.append(.text(text))
            return
        }
        let matches = linkDetector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var cursor = text.startIndex
        for match in matches {
            guard let range = Range(match.range, in: text), let url = match.url else { continue }
            let label = String(text[range])
            let lower = label.lowercased()
            switch url.scheme?.lowercased() {
            case "http", "https":
                guard lower.hasPrefix("https://") || lower.hasPrefix("http://") ||
                        lower.hasPrefix("www.") else { continue }
            case "mailto":
                guard label.contains("@") else { continue }
            default:
                continue
            }
            if cursor < range.lowerBound {
                spans.append(.text(String(text[cursor..<range.lowerBound])))
            }
            // GFM supplies an HTTP scheme for bare www links.
            let destination = lower.hasPrefix("www.") ? "http://\(label)" : url.absoluteString
            spans.append(.link(destination: destination, label: [.text(label)]))
            cursor = range.upperBound
        }
        if cursor < text.endIndex {
            spans.append(.text(String(text[cursor...])))
        }
    }
}

struct SourceLines: Sendable {
    let bytes: [UInt8]
    let lines: [Range<Int>]

    init(_ markdown: String) {
        let bytes = Array(markdown.utf8)
        self.bytes = bytes
        var lines: [Range<Int>] = []
        lines.reserveCapacity(max(16, bytes.count / 40))
        var start = 0
        var cursor = 0
        while cursor < bytes.count {
            let byte = bytes[cursor]
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") {
                lines.append(start..<cursor)
                if byte == UInt8(ascii: "\r") && cursor + 1 < bytes.count &&
                    bytes[cursor + 1] == UInt8(ascii: "\n") {
                    cursor += 1
                }
                start = cursor + 1
            }
            cursor += 1
        }
        lines.append(start..<bytes.count)
        self.lines = lines
    }

    func remainingLine(from position: SourceLocation) -> Range<Int>? {
        guard position.line > 0 && position.line <= lines.count && position.column > 0 else {
            return nil
        }
        let line = lines[position.line - 1]
        let start = line.lowerBound + position.column - 1
        guard start <= line.upperBound else { return nil }
        return start..<line.upperBound
    }

    func offsets(_ range: SourceRange) -> Range<Int>? {
        guard let start = remainingLine(from: range.lowerBound)?.lowerBound,
              let end = remainingLine(from: range.upperBound)?.lowerBound,
              start <= end else { return nil }
        return start..<end
    }

    func text(from position: SourceLocation) -> String? {
        remainingLine(from: position).map { String(decoding: bytes[$0], as: UTF8.self) }
    }

    func taskMarker(at position: SourceLocation) -> PreviewTaskLocation? {
        guard let line = remainingLine(from: position) else { return nil }
        var cursor = line.lowerBound
        let end = line.upperBound
        guard cursor < end else { return nil }
        if isDigit(bytes[cursor]) {
            repeat { cursor += 1 } while cursor < end && isDigit(bytes[cursor])
            guard cursor < end,
                  bytes[cursor] == UInt8(ascii: ".") || bytes[cursor] == UInt8(ascii: ")") else { return nil }
        } else {
            guard bytes[cursor] == UInt8(ascii: "-") || bytes[cursor] == UInt8(ascii: "+") ||
                    bytes[cursor] == UInt8(ascii: "*") else { return nil }
        }

        cursor += 1
        guard cursor < end && isSpace(bytes[cursor]) else { return nil }
        repeat { cursor += 1 } while cursor < end && isSpace(bytes[cursor])
        guard cursor + 2 < end,
              bytes[cursor] == UInt8(ascii: "["),
              bytes[cursor + 2] == UInt8(ascii: "]") else { return nil }
        guard cursor + 3 == end || isSpace(bytes[cursor + 3]) else { return nil }
        let state = bytes[cursor + 1]
        guard state == UInt8(ascii: " ") || state == UInt8(ascii: "X") ||
                state == UInt8(ascii: "x") else { return nil }
        return PreviewTaskLocation(utf8Offset: cursor + 1, expectedByte: state)
    }

    private func isSpace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
    }

    private func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
