import Foundation
import Testing
import ShaleCore

@Suite("Code fence highlighting", .serialized)
struct CodeFenceHighlighterTests {
    private static let grammarExamples = [
        "swift": "let answer = 42\n",
        "python": "def answer():\n    return 42\n",
        "typescript": "interface Answer { value: number }\n",
        "javascript": "const answer = true;\n",
        "rust": "fn main() { let value = 42; }\n",
        "go": "package main\nfunc answer() int { return 42 }\n",
        "json": "{\"answer\": true}\n",
        "yaml": "answer: true\n",
        "toml": "[app]\nanswer = 42\n",
        "bash": "if true; then echo \"$HOME\"; fi\n",
        "sql": "SELECT 'answer' FROM items WHERE id = 42;\n",
        "html": "<strong class=\"answer\">Hello &amp; goodbye</strong>\n",
        "css": "body { color: red; }\n",
        "markdown": "# Title\n\n**strong**\n",
        "c": "int main(void) { return 42; }\n",
        "cpp": "namespace demo { constexpr int answer = 42; }\n",
        "java": "public class Answer { private int value = 42; }\n",
        "kotlin": "fun answer(): Int = 42\n",
        "ruby": "def answer\n  puts \"hello\"\nend\n",
        "diff": "@@ -1 +1 @@\n-old\n+new\n",
        "shell": "$ echo \"hello\"\nhello\n",
        "lua": "local function answer() return 42 end\n",
        "csharp": "public class Answer { private int value = 42; }\n"
    ]

    @Test("Every supported grammar produces styled tokens in both themes")
    func stylesGrammarMatrix() async throws {
        #expect(Set(CodeFenceLanguage.allCases.map(\.rawValue)) == Set(Self.grammarExamples.keys))
        #expect(Self.grammarExamples.count == 23)
        let highlighter = CodeFenceHighlighter()

        for (tag, source) in Self.grammarExamples.sorted(by: { $0.key < $1.key }) {
            let light = await highlighter.highlight(source, fenceTag: tag, appearance: .light)
            let dark = await highlighter.highlight(source, fenceTag: tag, appearance: .dark)
            for result in [light, dark] {
                let text = try #require(result.styledText, "Expected the \(tag) grammar to style code")
                #expect(result.source.utf8.elementsEqual(source.utf8), "Source for \(tag)")
                #expect(String(text.characters).utf8.elementsEqual(source.utf8), "Styled text for \(tag)")
                #if os(macOS)
                let colors = text.runs.compactMap { $0.appKit.foregroundColor }
                #else
                let colors = text.runs.compactMap { $0.uiKit.foregroundColor }
                #endif
                #expect(Set(colors).count > 1, "Expected distinct token colors for \(tag)")
            }
            #expect(light.styledText != dark.styledText, "Theme styling for \(tag)")
            #expect(light.backgroundColor != dark.backgroundColor, "Theme background for \(tag)")
        }
    }

    @Test("Required aliases are case insensitive and distinguish scripts from transcripts")
    func resolvesAliases() {
        let aliases: [String: CodeFenceLanguage] = [
            "JS": .javascript, "Ts": .typescript, "PY": .python, "RS": .rust,
            "SH": .bash, "YML": .yaml, "XML": .html, "C++": .cpp, "SHELL": .shell
        ]
        for (tag, language) in aliases {
            #expect(CodeFenceLanguage(fenceTag: tag) == language)
        }
        #expect(CodeFenceLanguage(fenceTag: "  SWIFT {1,3} ") == .swift)
        #expect(CodeFenceLanguage(fenceTag: "js,title=demo") == .javascript)
        #expect(CodeFenceLanguage(fenceTag: "postgresql title=\"q\"") == .sql)
        #expect(CodeFenceLanguage(fenceTag: "waytoolongunknowntag") == nil)
    }

    @Test("Unknown, absent and cancelled requests preserve the exact source as plain text")
    func fallsBackToPlainText() async {
        let source = "\t<em>cafe\u{301} & tea</em>\r\n\r\n"
        let highlighter = CodeFenceHighlighter()
        for tag in [nil, "", "unrecognised"] as [String?] {
            let result = await highlighter.highlight(source, fenceTag: tag, appearance: .light)
            #expect(result.source.utf8.elementsEqual(source.utf8))
            #expect(result.styledText == nil)
            #expect(result.backgroundColor == nil)
        }

        let result = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await highlighter.highlight(source, fenceTag: "html", appearance: .dark)
        }.value
        #expect(result.source.utf8.elementsEqual(source.utf8))
        #expect(result.styledText == nil)
        #expect(result.backgroundColor == nil)
    }

    @Test("Known fences keep significant whitespace and literal markup in the source")
    func preservesSource() async throws {
        let body = "\t<strong>cafe\u{301} &amp; tea</strong>\r\n\r\n"
        let result = await CodeFenceHighlighter().highlight(body, fenceTag: "HTML", appearance: .dark)
        #expect(result.source.utf8.elementsEqual(body.utf8))
        let styled = try #require(result.styledText)
        #expect(String(styled.characters).utf8.elementsEqual(body.utf8))
    }

    @Test("Extended language aliases map cleanly and concurrent identical requests coalesce")
    func extendedAliasesAndConcurrentCoalescing() async {
        let extended: [String: CodeFenceLanguage] = [
            "python3": .python, "mts": .typescript, "cts": .typescript,
            "jsonc": .json, "jsonl": .json, "fish": .bash,
            "postgresql": .sql, "sqlite": .sql, "svg": .html,
            "scss": .css, "mdx": .markdown, "h": .c, "hxx": .cpp
        ]
        for (tag, expected) in extended {
            #expect(CodeFenceLanguage(fenceTag: tag) == expected, "Alias \(tag)")
        }

        let snippet = "struct Coalesced {\n    let count = 99\n}\n"
        let highlighter = CodeFenceHighlighter()
        let results = await withTaskGroup(of: CodeFenceHighlighter.Result.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await highlighter.highlight(snippet, fenceTag: "swift", appearance: .dark)
                }
            }
            var collected: [CodeFenceHighlighter.Result] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }
        #expect(results.count == 8)
        for item in results {
            #expect(item.source == snippet)
            #if os(macOS)
            #expect(item.styledText != nil)
            #endif
        }
    }
}
