import Foundation
import Testing
@testable import VellumCore

@Suite("GFM Preview parser")
struct PreviewParserTests {
    @Test("Converts the parsed tree in source order")
    func sourceOrder() throws {
        let blocks = PreviewParser.parse("""
        ## Heading

        Text *em*, **strong**, ~~strike~~, [link](https://swift.org), ![alt](icon.png), and `code`.\u{20}\u{20}
        Hard break
        Soft break <b>inline</b>.

        3. outer
           - inner

        | Left | Center | Right |
        | :--- | :----: | ----: |
        | One  | **Two** | Three |

        > Ordinary quote

        ~~~swift
        - [ ] literal
        ~~~

        ---

        <div>literal HTML</div>
        """)

        try #require(blocks.count == 8)
        #expect(blocks[0] == .heading(level: 2, content: [.text("Heading")]))
        guard case .paragraph(let spans) = blocks[1],
              case .list(let start, let items) = blocks[2],
              case .table(let table) = blocks[3],
              case .code(let body, let language) = blocks[5],
              case .literalHTML(let html) = blocks[7] else {
            Issue.record("Unexpected block sequence \(blocks)")
            return
        }
        #expect(spans.contains(.emphasis([.text("em")])))
        #expect(spans.contains(.strong([.text("strong")])))
        #expect(spans.contains(.strikethrough([.text("strike")])))
        #expect(spans.contains(.link(destination: "https://swift.org", label: [.text("link")])))
        #expect(spans.contains(.image(source: "icon.png", alt: [.text("alt")])))
        #expect(spans.contains(.code("code")))
        #expect(spans.contains(.hardBreak))
        #expect(spans.contains(.softBreak))
        #expect(spans.contains(.text("<b>")))
        #expect(start == 3)
        #expect(items[0].blocks == [
            .paragraph([.text("outer")]),
            .list(start: nil, items: [PreviewListItem(blocks: [.paragraph([.text("inner")])], task: nil)])
        ])
        #expect(table.alignments == [.left, .center, .right])
        #expect(table.header == [[.text("Left")], [.text("Center")], [.text("Right")]])
        #expect(table.rows == [[[.text("One")], [.strong([.text("Two")])], [.text("Three")]]])
        #expect(blocks[4] == .quote([.paragraph([.text("Ordinary quote")])]))
        #expect(language == "swift")
        #expect(body == "- [ ] literal\n")
        #expect(blocks[6] == .thematicBreak)
        #expect(html.trimmingCharacters(in: .newlines) == "<div>literal HTML</div>")
    }

    @Test("Converts all alert kinds and keeps their parsed body")
    func alertQuotes() {
        let source = AlertKind.allCases.map { "> [!\($0.rawValue)]\n> **Body**\n>\n> - item" }
            .joined(separator: "\n\n")
        let expected: [PreviewBlock] = AlertKind.allCases.map {
            .alert($0, [
                .paragraph([.strong([.text("Body")])]),
                .list(start: nil, items: [PreviewListItem(blocks: [.paragraph([.text("item")])], task: nil)])
            ])
        }
        #expect(PreviewParser.parse(source) == expected)
        #expect(PreviewParser.parse("> \\[!NOTE]\n> Text") == [
            .quote([.paragraph([.text("[!NOTE]"), .softBreak, .text("Text")])])
        ])
    }

    @Test("Links bare GFM destinations without relinking explicit link labels or code")
    func bareAutolinks() {
        let source = "https://swift.org, www.swift.org, person@example.org, [www.example.org](https://example.com) and \u{60}www.example.org\u{60}."
        guard case .paragraph(let spans) = PreviewParser.parse(source).first else {
            Issue.record("Expected a paragraph")
            return
        }
        #expect(spans.contains(.link(destination: "https://swift.org", label: [.text("https://swift.org")])))
        #expect(spans.contains(.link(destination: "http://www.swift.org", label: [.text("www.swift.org")])))
        #expect(spans.contains(.link(destination: "mailto:person@example.org", label: [.text("person@example.org")])))
        #expect(spans.contains(.link(destination: "https://example.com", label: [.text("www.example.org")])))
        #expect(spans.contains(.code("www.example.org")))
    }

    @Test("Finds exact state bytes across CRLF, Unicode, ordered, nested, and quoted items")
    func exactTaskLocations() throws {
        let source = [
            "😀 Préface", "", "3. [ ] same", "   - [X] same", "", "> 2) [x] same",
            ">    + [ ] nested", "", "- \\[ ] escaped", "- prefix [x] later",
            "", "~~~", "- [ ] fenced", "~~~", ""
        ].joined(separator: "\r\n")
        let blocks = PreviewParser.parse(source)
        let tasks = collectTasks(blocks)
        try #require(tasks.count == 4)
        #expect(tasks.map(\.isChecked) == [false, true, true, false])
        let positions = tasks.compactMap(\.location)
        try #require(positions.count == 4)
        let bytes = Array(source.utf8)
        for (location, opening) in zip(positions, ["3. [", "   - [", "> 2) [", ">    + ["]) {
            let marker = try #require(source.range(of: opening)?.upperBound)
            let utf8Index = try #require(marker.samePosition(in: source.utf8))
            #expect(location.utf8Offset == source.utf8.distance(from: source.utf8.startIndex, to: utf8Index))
            #expect(bytes[location.utf8Offset] == location.expectedByte)
        }
        #expect(positions.map(\.expectedByte) == [32, 88, 120, 32])
    }

    private func collectTasks(_ blocks: [PreviewBlock]) -> [PreviewTask] {
        blocks.flatMap { block in
            switch block {
            case .list(_, let items):
                return items.flatMap { item in
                    (item.task.map { [$0] } ?? []) + collectTasks(item.blocks)
                }
            case .quote(let children), .alert(_, let children):
                return collectTasks(children)
            default:
                return []
            }
        }
    }
}
