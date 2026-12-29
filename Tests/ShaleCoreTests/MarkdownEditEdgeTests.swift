import Foundation
import Testing
@testable import ShaleCore

@Suite("MarkdownEdit & ChangeDebounce Edge Cases")
struct MarkdownEditEdgeTests {
    @Test("MarkdownEdit applying validates UTF-16 bounds")
    func applyingBounds() {
        let valid = MarkdownEdit(range: NSRange(location: 0, length: 5), replacement: "Hello", caret: 5)
        #expect(valid.applying(to: "World!") == "Hello!")

        let outOfBounds = MarkdownEdit(range: NSRange(location: 10, length: 2), replacement: "x", caret: 10)
        #expect(outOfBounds.applying(to: "Short") == nil)
    }

    @Test("typePair pairs delimiters, skips closers, and respects escapes and word adjacency")
    func typePairEdgeCases() {
        let paired = MarkdownWritingTools.typePair(in: "hello ", selection: NSRange(location: 6, length: 0), input: "(")
        #expect(paired == MarkdownEdit(range: NSRange(location: 6, length: 0), replacement: "()", caret: 7))

        let skipCloser = MarkdownWritingTools.typePair(in: "(x)", selection: NSRange(location: 2, length: 0), input: ")")
        #expect(skipCloser == MarkdownEdit(range: NSRange(location: 2, length: 0), replacement: "", caret: 3))

        #expect(MarkdownWritingTools.typePair(in: "\\", selection: NSRange(location: 1, length: 0), input: "(") == nil)
        #expect(MarkdownWritingTools.typePair(in: "don", selection: NSRange(location: 3, length: 0), input: "'") == nil)
        #expect(MarkdownWritingTools.typePair(in: "a_b", selection: NSRange(location: 2, length: 0), input: "\"") == nil)
        #expect(MarkdownWritingTools.typePair(in: "abc", selection: NSRange(location: 0, length: 1), input: "(") == nil)
    }

    @Test("ChangeDebounce clamps maximumWait and counts down to zero until reset")
    func changeDebounceDeadline() {
        var debounce = ChangeDebounce(quiet: .milliseconds(200), maximumWait: .milliseconds(100))
        #expect(debounce.maximumWait == .milliseconds(200))

        var bounded = ChangeDebounce(quiet: .milliseconds(200), maximumWait: .milliseconds(350))
        let t0 = ContinuousClock.now
        #expect(bounded.delay(forChangeAt: t0) == .milliseconds(200))
        #expect(bounded.delay(forChangeAt: t0.advanced(by: .milliseconds(250))) == .milliseconds(100))
        #expect(bounded.delay(forChangeAt: t0.advanced(by: .milliseconds(400))) == .zero)

        bounded.reset()
        #expect(bounded.delay(forChangeAt: t0.advanced(by: .milliseconds(500))) == .milliseconds(200))
    }
}
