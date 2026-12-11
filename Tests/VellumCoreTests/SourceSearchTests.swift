import Foundation
import Testing
@testable import VellumCore

@Suite("Source search")
struct SourceSearchTests {
    @Test func literalMetacharactersAndIndependentOptions() {
        let source = "A.B a.b axb AXB"
        #expect(SourceSearch.search(source, for: .init("a.b")).ranges.map(\.location) == [0, 4])
        #expect(SourceSearch.search(source, for: .init("a.b", caseSensitive: true)).ranges.map(\.location) == [4])
        #expect(SourceSearch.search(source, for: .init("a.b", regularExpression: true)).ranges.map(\.location)
            == [0, 4, 8, 12])
        #expect(SourceSearch.search(source, for: .init("a.b", caseSensitive: true, regularExpression: true))
            .ranges.map(\.location) == [4, 8])
    }

    @Test func emptyMissingAndInvalidQueries() {
        let empty = SourceSearch.search("abc", for: .init("", regularExpression: true))
        #expect(empty.status == .emptyQuery)
        #expect(empty.ranges.isEmpty)
        #expect(empty.replaceAll(with: "x") == nil)

        let missing = SourceSearch.search("abc", for: .init("z"))
        #expect(missing.status == .valid)
        #expect(missing.ranges.isEmpty)
        #expect(missing.replaceAll(with: "x") == nil)

        let invalid = SourceSearch.search("abc", for: .init("(", regularExpression: true))
        guard case let .invalidPattern(message) = invalid.status else {
            Issue.record("Expected a regex pattern error")
            return
        }
        #expect(!message.isEmpty)
        #expect(invalid.ranges.isEmpty)
        #expect(invalid.replaceMatch(at: 0, with: "x") == nil)
    }

    @Test func zeroWidthEOFMixedWithRegularMatches() {
        let result = SourceSearch.search("a😀", for: .init(#"a|\z"#, regularExpression: true))
        #expect(result.ranges == [NSRange(location: 0, length: 1), NSRange(location: 3, length: 0)])
        #expect(result.hasZeroWidthMatches)
        #expect(!result.canReplace)
        #expect(result.replaceMatch(at: 0, with: "x") == nil)
        #expect(result.replaceAll(with: "x") == nil)

        let emptySource = SourceSearch.search("", for: .init(#"\z"#, regularExpression: true))
        #expect(emptySource.ranges == [NSRange(location: 0, length: 0)])
        #expect(!emptySource.canReplace)
    }

    @Test func unicodeBoundariesAndExactSnapshot() throws {
        let source = "😀e\u{301}\n😀é"
        let stamp = SourceSearch.search(source, for: .init("😀"))
        #expect(stamp.ranges == [NSRange(location: 0, length: 2), NSRange(location: 5, length: 2)])
        #expect(stamp.matchesSource(source))
        #expect(!stamp.matchesSource(source.precomposedStringWithCanonicalMapping))
        #expect(!stamp.matchesSource("😀e\u{301}\n😀x"))
        #expect(SourceSearch.Query("é") != SourceSearch.Query("e\u{301}"))

        let mark = SourceSearch.search(source, for: .init("\u{301}"))
        #expect(mark.ranges == [NSRange(location: 3, length: 1)])
        let edit = try #require(mark.replaceMatch(at: 0, with: "\u{300}"))
        let updated = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(updated.utf16.elementsEqual("😀e\u{300}\n😀é".utf16))
    }

    @Test func regexCapturesUseOriginalMultilineSnapshot() throws {
        let source = "before\nid=12\nid=3\nend"
        let result = SourceSearch.search(source, for: .init(#"(?m)^id=(\d+)$"#, regularExpression: true))
        #expect(result.canReplace)
        #expect(result.replaceMatch(at: -1, with: "none") == nil)
        #expect(result.replaceMatch(at: 2, with: "none") == nil)

        let single = try #require(result.replaceMatch(at: 1, with: "[$1]"))
        #expect(single.range == NSRange(location: 13, length: 4))
        #expect(single.replacement == "[3]")

        let all = try #require(result.replaceAll(with: "[$1]"))
        #expect(all.range == NSRange(location: 7, length: 10))
        #expect(all.replacement == "[12]\n[3]")
        #expect((source as NSString).replacingCharacters(in: all.range, with: all.replacement)
            == "before\n[12]\n[3]\nend")

        let lookahead = SourceSearch.search("ab", for: .init("a(?=(b))", regularExpression: true))
        let edit = try #require(lookahead.replaceAll(with: "$1"))
        #expect(edit.range == NSRange(location: 0, length: 1))
        #expect(edit.replacement == "b")
    }

    @Test func replacementEscapingAndNonOverlappingRanges() throws {
        let replacement = #"$1\path"#
        let literal = SourceSearch.search("aaaaa", for: .init("aa"))
        #expect(literal.ranges == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])
        let literalEdit = try #require(literal.replaceAll(with: replacement))
        #expect(literalEdit.range == NSRange(location: 0, length: 4))
        #expect(literalEdit.replacement == replacement + replacement)

        let regex = SourceSearch.search("aa-aa", for: .init("(aa)", regularExpression: true))
        let regexEdit = try #require(regex.replaceAll(with: replacement, mode: .literal))
        #expect(regexEdit.replacement == replacement + "-" + replacement)
        let templateEdit = try #require(regex.replaceMatch(at: 0, with: #"\$1\\$1"#))
        #expect(templateEdit.replacement == #"$1\aa"#)
    }

    @Test func unchangedUTF16EditsAreSkipped() throws {
        let source = "é e\u{301}"
        let result = SourceSearch.search(source, for: .init("(é|e\u{301})", regularExpression: true))
        #expect(result.ranges.count == 2)
        #expect(result.replaceMatch(at: 0, with: "$1") == nil)
        #expect(result.replaceAll(with: "$1") == nil)

        let edit = try #require(result.replaceAll(with: "é"))
        #expect(edit.replacement.utf16.elementsEqual("é é".utf16))
        #expect(!edit.replacement.utf16.elementsEqual(source.utf16))
    }
}
